import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/models/mesh_models.dart';
import 'package:rabta_offline/services/mesh_service.dart';

import 'support/secure_test_context.dart';

/// Simulates bytes only. The production MeshService routing, bounds, holding
/// cache and the real cryptographic/storage coordinator run unchanged.
/// It does not model Nearby Connections, Android keystore, radio or battery.
class _Network {
  final Map<String, _Node> nodes = {};
  final List<({String from, String to, MeshPacket packet})> trace = [];
  bool dropAcks = false;

  _Node add(String id, [SecureTestContext? context]) {
    final node = _Node(id, this, context);
    nodes[id] = node;
    return node;
  }

  void connect(String a, String b) {
    void peer(String from, String to) {
      nodes[from]!.mesh.peers[to] = PeerDevice(
        endpointId: to,
        deviceName: to.toUpperCase(),
        nodeId: to,
        status: PeerStatus.connected,
      );
    }

    peer(a, b);
    peer(b, a);
  }

  void disconnect(String a, String b) {
    nodes[a]!.mesh.peers.remove(b);
    nodes[b]!.mesh.peers.remove(a);
  }

  Future<void> send(String from, String to, Uint8List bytes) async {
    if (!nodes[from]!.mesh.peers.containsKey(to)) {
      throw StateError('Disconnected');
    }
    final packet = MeshPacket.fromJson(
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
    );
    trace.add((from: from, to: to, packet: packet));
    if (dropAcks && packet.type == PacketType.secureAck) return;
    await nodes[to]!.mesh.receiveBytes(from, bytes);
  }

  void dispose() {
    for (final node in nodes.values) {
      node.mesh.dispose();
    }
  }
}

class _Node {
  _Node(this.id, _Network network, this.context) {
    mesh = MeshService(sendBytes: (to, bytes) => network.send(id, to, bytes));
    mesh.configureLocalIdentity(id, id.toUpperCase());
    mesh.onSecurePacket = (packet) async {
      final secure = context;
      if (secure == null) return false;
      try {
        final result = await secure.service.receive(
          packet,
          senderName: id.toUpperCase(),
        );
        if (result.message != null) shown++;
        if (result.ack != null) {
          acknowledgements++;
          await mesh.send(result.ack!);
        }
        return true;
      } catch (_) {
        rejections++;
        return false;
      }
    };
  }

  final String id;
  final SecureTestContext? context;
  late final MeshService mesh;
  int shown = 0;
  int acknowledgements = 0;
  int rejections = 0;

  Future<ChatMessage> sendText(String text, String to) async {
    final service = context!.service;
    final message = await service.queueText(
      text: text,
      senderName: id.toUpperCase(),
      recipientId: to,
    );
    final packet = await service.prepareAttempt(message.packet.packetId);
    final sent = await mesh.send(packet!);
    if (sent > 0) await service.markSent(message.packet.packetId);
    return message;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'three nodes relay only ciphertext and return an authenticated receipt',
    () async {
      final (a, c) = await verifiedPair();
      final network = _Network();
      addTearDown(network.dispose);
      final sender = network.add('a', a);
      final relay = network.add('b'); // No verified keys or crypto service.
      final recipient = network.add('c', c);
      network.connect('a', 'b');
      network.connect('b', 'c');
      final m = await sender.sendText('Private Urdu: السلام علیکم', 'c');
      expect(m.status, MessageStatus.delivered);
      expect(recipient.shown, 1);
      expect(
        c.service.messages.single.displayContent,
        'Private Urdu: السلام علیکم',
      );
      expect(relay.shown, 0);
      final outgoing = network.trace
          .where((t) => t.packet.type == PacketType.secureText)
          .toList();
      expect(outgoing.map((t) => '${t.from}-${t.to}'), ['a-b', 'b-c']);
      expect(outgoing.map((t) => t.packet.ttl), [3, 2]);
      expect(outgoing.map((t) => t.packet.hopCount), [0, 1]);
      expect(
        outgoing.every((t) => t.packet.content == m.packet.content),
        isTrue,
      );
      expect(
        network.trace.any((t) => t.packet.encode().contains('السلام')),
        isFalse,
      );
      expect(
        network.trace.where((t) => t.packet.type == PacketType.secureAck),
        hasLength(2),
      );
    },
  );

  test(
    'offline relay holds text and later holds the receipt for the absent sender',
    () async {
      final (a, c) = await verifiedPair();
      final network = _Network();
      addTearDown(network.dispose);
      final sender = network.add('a', a);
      final relay = network.add('b');
      final recipient = network.add('c', c);
      network.connect('a', 'b');
      final m = await sender.sendText('Carry me offline', 'c');
      expect(m.status, MessageStatus.sent);
      expect(relay.mesh.carriedPacketCount, 1);
      network.disconnect('a', 'b');
      network.connect('b', 'c');
      await relay.mesh.offerCarriedTo(relay.mesh.peers['c']!);
      expect(recipient.shown, 1);
      expect(m.status, MessageStatus.sent);
      expect(relay.mesh.carriedPacketCount, 2);
      network.disconnect('b', 'c');
      network.connect('a', 'b');
      await relay.mesh.offerCarriedTo(relay.mesh.peers['a']!);
      expect(m.status, MessageStatus.delivered);
    },
  );

  test(
    'lost receipt retry preserves envelope and displays the message once',
    () async {
      final (a, c) = await verifiedPair();
      final network = _Network()..dropAcks = true;
      addTearDown(network.dispose);
      final sender = network.add('a', a);
      network.add('b');
      final recipient = network.add('c', c);
      network.connect('a', 'b');
      network.connect('b', 'c');
      final m = await sender.sendText('Retry this ciphertext', 'c');
      expect(m.status, MessageStatus.sent);
      network.dropAcks = false;
      final retry = await a.service.prepareAttempt(m.packet.packetId);
      expect(retry!.retry, 1);
      expect(retry.content, m.packet.content);
      await sender.mesh.send(retry);
      expect(m.status, MessageStatus.delivered);
      expect(recipient.shown, 1);
      expect(recipient.acknowledgements, 2);
    },
  );

  test('legacy ACK cannot evict carried encrypted text', () async {
    final (a, c) = await verifiedPair();
    final network = _Network();
    addTearDown(network.dispose);
    final sender = network.add('a', a);
    final relay = network.add('b');
    final recipient = network.add('c', c);
    network.connect('a', 'b');
    final m = await sender.sendText('Keep until recipient appears', 'c');
    final legacy = MeshPacket.create(
      senderId: 'c',
      senderName: 'C',
      recipientId: 'a',
      type: PacketType.ack,
      content: m.packet.packetId,
    );
    await relay.mesh.receiveBytes(
      'unknown',
      Uint8List.fromList(utf8.encode(legacy.encode())),
    );
    expect(relay.mesh.carriedPacketCount, 1);
    expect(m.status, MessageStatus.sent);
    network.connect('b', 'c');
    await relay.mesh.offerCarriedTo(relay.mesh.peers['c']!);
    expect(recipient.shown, 1);
    expect(m.status, MessageStatus.delivered);
  });

  test(
    'failed recipient persistence sends no ACK and a later retry succeeds',
    () async {
      final (a, c) = await verifiedPair();
      final network = _Network();
      addTearDown(network.dispose);
      final sender = network.add('a', a);
      final recipient = network.add('c', c);
      network.connect('a', 'c');
      c.state.failWrites = true;
      final m = await sender.sendText('No false delivery', 'c');
      expect(m.status, MessageStatus.sent);
      expect(recipient.acknowledgements, 0);
      expect(recipient.shown, 0);
      c.state.failWrites = false;
      await sender.mesh.send(
        (await a.service.prepareAttempt(m.packet.packetId))!,
      );
      expect(m.status, MessageStatus.delivered);
      expect(recipient.shown, 1);
    },
  );

  test(
    'invalid first copy does not prevent a valid same-attempt delivery',
    () async {
      final (a, c) = await verifiedPair();
      final network = _Network();
      addTearDown(network.dispose);
      final sender = network.add('a', a);
      final recipient = network.add('c', c);
      network.connect('a', 'c');
      final m = await a.service.queueText(
        text: 'Valid copy',
        senderName: 'A',
        recipientId: 'c',
      );
      final bad = m.packet.copyWith(content: '{}');
      await sender.mesh.send(bad);
      expect(recipient.shown, 0);
      expect(recipient.acknowledgements, 0);
      await sender.mesh.send(m.packet);
      expect(recipient.shown, 1);
      expect(m.status, MessageStatus.delivered);
    },
  );

  test('hop budget stops a route longer than three radio links', () async {
    final (a, c) = await verifiedPair();
    final network = _Network();
    addTearDown(network.dispose);
    final sender = network.add('a', a);
    network.add('b');
    network.add('d');
    network.add('e');
    final recipient = network.add('c', c);
    network.connect('a', 'b');
    network.connect('b', 'd');
    network.connect('d', 'e');
    network.connect('e', 'c');
    final m = await sender.sendText('Bounded forwarding', 'c');
    expect(recipient.shown, 0);
    expect(m.status, MessageStatus.sent);
    expect(network.trace.map((t) => t.packet.ttl), [3, 2, 1]);
  });

  test(
    'unverified endpoint and plaintext fallback never produce a secure delivery',
    () async {
      final (a, c) = await verifiedPair();
      final network = _Network();
      addTearDown(network.dispose);
      final sender = network.add('a', a);
      final recipient = network.add('c', c);
      network.connect('a', 'c');
      await c.identities.removePeer('a');
      final m = await sender.sendText('Unverified recipient policy', 'c');
      expect(recipient.shown, 0);
      expect(m.status, MessageStatus.sent);
      final plaintext = MeshPacket.create(
        senderId: 'a',
        senderName: 'A',
        type: PacketType.text,
        recipientId: 'c',
        content: 'Legacy downgrade',
      );
      expect(() => sender.mesh.send(plaintext), throwsStateError);
      await recipient.mesh.receiveBytes(
        'a',
        Uint8List.fromList(utf8.encode(plaintext.encode())),
      );
      expect(recipient.shown, 0);
      expect(recipient.acknowledgements, 0);
    },
  );
}
