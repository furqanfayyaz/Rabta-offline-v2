import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nearby_connections/nearby_connections.dart';

import '../models/mesh_models.dart';

class IncomingPacket {
  IncomingPacket(this.packet, {this.audioPath, this.durationMs = 0});
  final MeshPacket packet;
  final String? audioPath;
  final int durationMs;
}

/// One file transfer from one neighbour. The metadata packet and the file can
/// arrive in either order.
class _Transfer {
  final DateTime created = DateTime.now();
  MeshPacket? meta;
  String? uri;
  bool complete = false;
}

/// A text or SOS packet this phone is holding for phones that are not here yet.
class _Carried {
  _Carried(this.packet) : stored = DateTime.now();
  final MeshPacket packet;
  final DateTime stored;
}

class MeshService extends ChangeNotifier {
  MeshService({this._sendBytes});

  static const String serviceId = 'com.comsats.rabta_offline';
  static const Strategy strategy = Strategy.P2P_CLUSTER;
  static const int maxVoiceBytes = 1024 * 1024;
  static const int _maxBytesPayload = 32 * 1024;
  static const int _maxCarried = 100;

  final Nearby _nearby = Nearby();
  // Injection at the byte transport boundary lets tests exercise this actual
  // router with multiple nodes, without claiming to test Nearby radio links.
  final Future<void> Function(String, Uint8List)? _sendBytes;
  final Map<String, PeerDevice> peers = {};
  final Map<String, MeshNode> nodes = {};
  final Set<String> _seen = <String>{}; // Insertion ordered.
  final Map<String, _Transfer> _transfers = {};
  final Map<String, int> _failures = {};
  final Map<String, _Carried> _carried = {};
  final StreamController<IncomingPacket> _incoming =
      StreamController<IncomingPacket>.broadcast();
  final StreamController<String> _acks = StreamController<String>.broadcast();
  final StreamController<PeerDevice> _peerReady =
      StreamController<PeerDevice>.broadcast();

  late String Function(String packetId) audioPathFor;

  /// Set by the app: true if this message is already in the chat log, so a
  /// re-send is confirmed again but not shown twice.
  bool Function(String packetId) alreadyHave = (_) => false;

  /// Called whenever a phone is heard from (name and node id).
  void Function(String nodeId, String name)? onNodeHeard;

  /// The endpoint validates, decrypts and durably stores secure messages.
  /// True means authentication/storage succeeded, not merely radio reception.
  Future<bool> Function(MeshPacket packet)? onSecurePacket;
  int _pendingSecure = 0;

  String _nodeId = '';
  String _callsign = '';
  Timer? _heartbeat;
  bool running = false;
  bool _busy = false;
  String? error;

  Stream<IncomingPacket> get incoming => _incoming.stream;

  /// Packet ids of our direct messages that the recipient confirmed.
  Stream<String> get acks => _acks.stream;

  /// A neighbour finished connecting.
  Stream<PeerDevice> get peerReady => _peerReady.stream;

  List<PeerDevice> get connectedPeers =>
      peers.values.where((p) => p.status == PeerStatus.connected).toList();

  int get maxHops => nodes.values.fold(0, (m, n) => n.hops > m ? n.hops : m);

  int get carriedPacketCount => _carried.length;

  void configureLocalIdentity(String nodeId, String callsign) {
    _nodeId = nodeId;
    _callsign = callsign;
  }

  /// True if [nodeId] was heard recently, directly or through relays.
  bool isReachable(String nodeId) =>
      nodes.containsKey(nodeId) ||
      connectedPeers.any((p) => p.nodeId == nodeId);

  String get _endpointName => '$_callsign|$_nodeId';

  void markSeen(String key) {
    _seen.add(key);
    if (_seen.length > 3000) _seen.remove(_seen.first);
  }

  Future<void> start(String nodeId, String callsign) async {
    if (running || _busy) return;
    _busy = true;
    configureLocalIdentity(nodeId, callsign);
    error = null;
    final problems = <String>[];

    try {
      await _nearby.startAdvertising(
        _endpointName,
        strategy,
        serviceId: serviceId,
        onConnectionInitiated: _onInitiated,
        onConnectionResult: _onResult,
        onDisconnected: _onDisconnected,
      );
    } catch (e) {
      problems.add('Advertising failed: $e');
    }
    try {
      await _nearby.startDiscovery(
        _endpointName,
        strategy,
        serviceId: serviceId,
        onEndpointFound: _onFound,
        onEndpointLost: _onLost,
      );
    } catch (e) {
      problems.add('Discovery failed: $e');
    }

    running = problems.length < 2;
    if (problems.isNotEmpty) error = problems.join('\n');
    if (running) {
      _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) => _tick());
    }
    _busy = false;
    notifyListeners();
  }

  Future<void> stop() async {
    _heartbeat?.cancel();
    running = false;
    try {
      await _nearby.stopAdvertising();
      await _nearby.stopDiscovery();
      await _nearby.stopAllEndpoints();
    } catch (e) {
      debugPrint('Stop failed: $e');
    }
    peers.clear();
    nodes.clear();
    _transfers.clear();
    _failures.clear();
    notifyListeners();
  }

  void _tick() {
    final now = DateTime.now();
    nodes.removeWhere((_, n) => now.difference(n.lastSeen).inSeconds > 70);
    _transfers.removeWhere((_, t) => now.difference(t.created).inMinutes >= 3);
    _carried.removeWhere((_, c) => _carryExpired(c, now));
    _sendPing();
    notifyListeners();
  }

  bool _carryExpired(_Carried c, DateTime now) {
    final limit = c.packet.type == PacketType.sos
        ? const Duration(hours: 1)
        : kRetryWindow;
    return now.difference(c.stored) > limit;
  }

  void _sendPing() {
    final ping = MeshPacket.create(
      senderId: _nodeId,
      senderName: _callsign,
      type: PacketType.ping,
    );
    markSeen(ping.seenKey);
    unawaited(_broadcast(ping));
  }

  (String, String) _parseName(String raw) {
    final i = raw.lastIndexOf('|');
    var name = i < 0 ? raw : raw.substring(0, i);
    final id = i < 0 ? '' : raw.substring(i + 1);
    if (name.length > 32) name = name.substring(0, 32);
    return (name, id);
  }

  // ---- Connection lifecycle -------------------------------------------

  void _onFound(String endpointId, String rawName, String service) {
    if (service != serviceId) return;
    final (name, nodeId) = _parseName(rawName);
    if (nodeId == _nodeId) return;
    final peer = peers.putIfAbsent(
      endpointId,
      () => PeerDevice(endpointId: endpointId, deviceName: name),
    );
    peer
      ..deviceName = name
      ..nodeId = nodeId
      ..lastSeen = DateTime.now();
    if (nodeId.isNotEmpty) onNodeHeard?.call(nodeId, name);
    notifyListeners();
    // If both phones call requestConnection at once, both can fail. The lower
    // node id goes first; the other side only steps in if nothing happens.
    final delay = _nodeId.compareTo(nodeId) < 0 ? 1 : 8;
    _scheduleConnect(endpointId, Duration(seconds: delay));
  }

  void _scheduleConnect(String endpointId, Duration delay) {
    Timer(delay, () {
      if (running && peers[endpointId]?.status == PeerStatus.discovered) {
        connect(endpointId);
      }
    });
  }

  Future<void> connect(String endpointId) async {
    final peer = peers[endpointId];
    if (peer == null || peer.status != PeerStatus.discovered) return;
    peer.status = PeerStatus.connecting;
    notifyListeners();
    try {
      await _nearby.requestConnection(
        _endpointName,
        endpointId,
        onConnectionInitiated: _onInitiated,
        onConnectionResult: _onResult,
        onDisconnected: _onDisconnected,
      );
    } catch (e) {
      debugPrint('requestConnection: $e');
      if (e.toString().contains('ALREADY_CONNECTED')) {
        peer.status = PeerStatus.connected;
        notifyListeners();
      } else {
        _retry(endpointId);
      }
    }
  }

  void _retry(String endpointId) {
    final peer = peers[endpointId];
    if (peer == null || peer.status == PeerStatus.connected) return;
    peer.status = PeerStatus.discovered;
    final count = (_failures[endpointId] ?? 0) + 1;
    _failures[endpointId] = count;
    if (count <= 3) {
      final jitter = DateTime.now().millisecond;
      _scheduleConnect(
        endpointId,
        Duration(milliseconds: 2000 * count + jitter),
      );
    }
    notifyListeners();
  }

  /// Every peer using our service id is accepted automatically.
  Future<void> _onInitiated(String endpointId, ConnectionInfo info) async {
    final (name, nodeId) = _parseName(info.endpointName);
    final peer = peers.putIfAbsent(
      endpointId,
      () => PeerDevice(endpointId: endpointId, deviceName: name),
    );
    peer
      ..deviceName = name
      ..nodeId = nodeId
      ..status = PeerStatus.connecting;
    notifyListeners();
    try {
      await _nearby.acceptConnection(
        endpointId,
        onPayLoadRecieved: _onPayload,
        onPayloadTransferUpdate: _onTransferUpdate,
      );
    } catch (e) {
      debugPrint('acceptConnection: $e');
      _retry(endpointId);
    }
  }

  void _onResult(String endpointId, Status status) {
    final peer = peers[endpointId];
    if (peer == null) return;
    if (status == Status.CONNECTED) {
      peer
        ..status = PeerStatus.connected
        ..lastSeen = DateTime.now();
      _failures.remove(endpointId);
      if (peer.nodeId.isNotEmpty) {
        onNodeHeard?.call(peer.nodeId, peer.deviceName);
      }
      _sendPing();
      unawaited(offerCarriedTo(peer));
      _peerReady.add(peer);
      notifyListeners();
    } else {
      _retry(endpointId);
    }
  }

  void _onDisconnected(String endpointId) {
    final gone = peers.remove(endpointId);
    if (gone != null) nodes.remove(gone.nodeId);
    _transfers.removeWhere((k, _) => k.startsWith('$endpointId:'));
    notifyListeners();
  }

  void _onLost(String? endpointId) {
    if (peers[endpointId]?.status == PeerStatus.discovered) {
      peers.remove(endpointId);
      notifyListeners();
    }
  }

  // ---- Receiving -------------------------------------------------------

  void _onPayload(String endpointId, Payload payload) {
    peers[endpointId]?.lastSeen = DateTime.now();
    if (payload.type == PayloadType.BYTES) {
      unawaited(receiveBytes(endpointId, payload.bytes));
    } else if (payload.type == PayloadType.FILE) {
      final t = _transfers.putIfAbsent(
        '$endpointId:${payload.id}',
        _Transfer.new,
      );
      t.uri = payload.uri;
      unawaited(_tryFinish('$endpointId:${payload.id}'));
    }
  }

  Future<void> receiveBytes(String endpointId, Uint8List? bytes) async {
    if (bytes == null || bytes.length > _maxBytesPayload) return;
    final MeshPacket packet;
    try {
      packet = MeshPacket.fromJson(
        jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
      );
    } catch (e) {
      debugPrint('Dropped malformed mesh packet');
      return;
    }
    if (packet.senderId == _nodeId) return;

    final forMe = packet.recipientId == _nodeId;

    if (packet.isSecure) {
      if (forMe) {
        // Authenticate even duplicates before re-acknowledging. In particular,
        // an invalid first copy cannot poison the endpoint's seen cache.
        final handler = onSecurePacket;
        if (handler == null || _pendingSecure >= 64) return;
        _pendingSecure++;
        try {
          if (await handler(packet)) {
            markSeen(packet.seenKey);
            _noteNode(packet);
          }
        } catch (_) {
          debugPrint('Secure packet was not accepted');
        } finally {
          _pendingSecure--;
        }
        return;
      }
      if (_seen.contains(packet.seenKey)) return;
      markSeen(packet.seenKey);
      _noteNode(packet);
      final next = packet.relayed();
      if (next != null) {
        // Relay/store the original opaque envelope, including secure ACKs.
        // Relays have no basis for treating an ACK as an eviction authority.
        _carry(next);
        await _broadcast(next, except: endpointId);
      }
      return;
    }

    if (_seen.contains(packet.seenKey)) return;
    // No implicit fallback to the old plaintext private-text protocol.
    if (forMe && packet.type == PacketType.text) return;

    if (packet.type == PacketType.voice) {
      // Held until the file arrives; not marked seen until then, so another
      // route can still deliver it if this transfer fails.
      final payloadId = _voiceMeta(packet)['payloadId'];
      if (payloadId is! int) return;
      final key = '$endpointId:$payloadId';
      _transfers.putIfAbsent(key, _Transfer.new).meta = packet;
      unawaited(_tryFinish(key));
      return;
    }

    markSeen(packet.seenKey);
    _noteNode(packet);

    if (packet.type == PacketType.ack) {
      if (_carried[packet.content]?.packet.isSecure == false) {
        _carried.remove(packet.content);
      }
      if (forMe) {
        _acks.add(packet.content);
        return;
      }
    } else if (forMe) {
      // A direct message for us: show it, confirm it, and do not relay.
      if (!alreadyHave(packet.packetId)) _incoming.add(IncomingPacket(packet));
      _sendAck(packet);
      return;
    } else if (packet.type != PacketType.ping && !packet.isDirect) {
      if (!alreadyHave(packet.packetId)) _incoming.add(IncomingPacket(packet));
    }

    final next = packet.relayed();
    if (next != null) {
      if (packet.type == PacketType.text || packet.type == PacketType.sos) {
        _carry(next);
      }
      unawaited(_broadcast(next, except: endpointId));
    }
  }

  void _sendAck(MeshPacket received) {
    final ack = MeshPacket.create(
      senderId: _nodeId,
      senderName: _callsign,
      type: PacketType.ack,
      content: received.packetId,
      recipientId: received.senderId,
    );
    markSeen(ack.seenKey);
    unawaited(_broadcast(ack));
  }

  void _onTransferUpdate(String endpointId, PayloadTransferUpdate update) {
    final key = '$endpointId:${update.id}';
    if (update.totalBytes > maxVoiceBytes) {
      _transfers.remove(key);
      unawaited(_nearby.cancelPayload(update.id));
      return;
    }
    if (update.status == PayloadStatus.SUCCESS) {
      // Also fires for byte payloads, which never create a _Transfer.
      _transfers[key]?.complete = true;
      unawaited(_tryFinish(key));
    } else if (update.status == PayloadStatus.FAILURE ||
        update.status == PayloadStatus.CANCELED) {
      _transfers.remove(key);
    }
  }

  Future<void> _tryFinish(String key) async {
    final t = _transfers[key];
    final meta = t?.meta;
    final uri = t?.uri;
    if (t == null || !t.complete || meta == null || uri == null) return;
    _transfers.remove(key);

    final attemptSeen = _seen.contains(meta.seenKey);
    markSeen(meta.seenKey);
    final forMe = meta.recipientId == _nodeId;
    final foreignDirect = meta.isDirect && !forMe;
    final have = alreadyHave(meta.packetId);

    // Keep the file only when it is new to us, or we must pass it on.
    final keep = !attemptSeen && (forMe ? !have : (foreignDirect || !have));
    final base = audioPathFor(meta.packetId);
    final path = keep ? (foreignDirect ? '$base.relay' : base) : '$base.tmp';
    try {
      await _nearby.copyFileAndDeleteOriginal(uri, path);
    } catch (e) {
      // Deleting the original can fail after the copy has succeeded.
      debugPrint('File move: $e');
    }
    final file = File(path);
    final ok = await file.exists() && await file.length() > 0;
    if (!ok) {
      _seen.remove(meta.seenKey); // Let another route deliver it.
      return;
    }
    if (!keep) {
      await file.delete();
      if (forMe && !attemptSeen) _sendAck(meta); // Re-confirm a re-send.
      return;
    }

    _noteNode(meta);
    final duration = _voiceMeta(meta)['durationMs'];
    final ms = duration is int ? duration.clamp(0, 60000) : 0;

    if (forMe) {
      _incoming.add(IncomingPacket(meta, audioPath: path, durationMs: ms));
      _sendAck(meta);
    } else {
      if (!foreignDirect) {
        _incoming.add(IncomingPacket(meta, audioPath: path, durationMs: ms));
      }
      final next = meta.relayed();
      if (next != null) {
        final from = key.substring(0, key.lastIndexOf(':'));
        await _sendVoiceFile(next, path, ms, except: from);
      }
      if (foreignDirect) {
        // Only here to be passed on. Give the transfers time to finish.
        Timer(const Duration(minutes: 3), () {
          try {
            file.deleteSync();
          } catch (_) {}
        });
      }
    }
    notifyListeners();
  }

  Map<String, dynamic> _voiceMeta(MeshPacket packet) {
    try {
      return jsonDecode(packet.content) as Map<String, dynamic>;
    } catch (_) {
      return const {};
    }
  }

  void _noteNode(MeshPacket p) {
    onNodeHeard?.call(p.senderId, p.senderName);
    final hops = p.hopCount + 1;
    final node = nodes[p.senderId];
    if (node == null) {
      if (nodes.length >= 200) return;
      nodes[p.senderId] = MeshNode(
        p.senderId,
        p.senderName,
        hops,
        DateTime.now(),
      );
    } else {
      // Prefer the shortest path, unless it has gone stale.
      final stale = DateTime.now().difference(node.lastSeen).inSeconds > 30;
      if (stale || hops <= node.hops) {
        node
          ..hops = hops
          ..lastSeen = DateTime.now();
      }
      node.name = p.senderName;
    }
    notifyListeners();
  }

  // ---- Store and forward ------------------------------------------------

  void _carry(MeshPacket packet) {
    if (packet.recipientId == _nodeId) return;
    _carried[packet.packetId] = _Carried(packet);
    while (_carried.length > _maxCarried) {
      _carried.remove(_carried.keys.first);
    }
  }

  /// A new neighbour appeared: hand over what we are holding for the phones
  /// that were out of reach when it passed through.
  Future<void> offerCarriedTo(PeerDevice peer) async {
    final now = DateTime.now();
    _carried.removeWhere((_, c) => _carryExpired(c, now));
    for (final c in _carried.values.toList()) {
      if (c.packet.senderId == peer.nodeId) continue;
      await _sendTo(peer, c.packet);
    }
  }

  // ---- Sending ---------------------------------------------------------

  /// A direct message goes only to the recipient when it is a neighbour;
  /// otherwise (and for everything else) to all neighbours.
  List<PeerDevice> _targets(MeshPacket packet, String? except) {
    final all = connectedPeers.where((p) => p.endpointId != except).toList();
    final to = packet.recipientId;
    if (to != null) {
      final direct = all.where((p) => p.nodeId == to).toList();
      if (direct.isNotEmpty) return direct;
    }
    return all;
  }

  Future<bool> _sendTo(PeerDevice peer, MeshPacket packet) async {
    final bytes = Uint8List.fromList(utf8.encode(packet.encode()));
    if (bytes.length > _maxBytesPayload) return false;
    try {
      final sender = _sendBytes;
      if (sender != null) {
        await sender(peer.endpointId, bytes);
      } else {
        await _nearby.sendBytesPayload(peer.endpointId, bytes);
      }
      return true;
    } catch (e) {
      debugPrint('Send failed: $e');
      return false;
    }
  }

  /// Returns the number of direct neighbours the packet was handed to.
  /// This is not a delivery receipt.
  Future<int> _broadcast(MeshPacket packet, {String? except}) async {
    var sent = 0;
    for (final peer in _targets(packet, except)) {
      if (await _sendTo(peer, packet)) sent++;
    }
    return sent;
  }

  Future<int> _sendVoiceFile(
    MeshPacket packet,
    String path,
    int durationMs, {
    String? except,
  }) async {
    var sent = 0;
    for (final peer in _targets(packet, except)) {
      try {
        final payloadId = await _nearby.sendFilePayload(peer.endpointId, path);
        // The payload id differs per neighbour, so each gets its own header.
        final header = packet.copyWith(
          content: jsonEncode({
            'payloadId': payloadId,
            'durationMs': durationMs,
          }),
        );
        if (await _sendTo(peer, header)) sent++;
      } catch (e) {
        debugPrint('Voice send failed: $e');
      }
    }
    return sent;
  }

  /// Sends a locally created text or SOS packet.
  Future<int> send(MeshPacket packet) {
    if (packet.type == PacketType.text && packet.isDirect) {
      throw StateError('Direct text must be encrypted before dispatch');
    }
    if (packet.type == PacketType.secureAck) _carry(packet);
    markSeen(packet.seenKey);
    return _broadcast(packet);
  }

  Future<int> sendVoice(MeshPacket packet, String path, int durationMs) {
    markSeen(packet.seenKey);
    return _sendVoiceFile(packet, path, durationMs);
  }

  @override
  void dispose() {
    _heartbeat?.cancel();
    _incoming.close();
    _acks.close();
    _peerReady.close();
    super.dispose();
  }
}
