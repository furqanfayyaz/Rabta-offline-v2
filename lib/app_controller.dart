import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'models/mesh_models.dart';
import 'models/outbox.dart';
import 'security/identity.dart';
import 'security/identity_store.dart';
import 'security/secure_codec.dart';
import 'security/secure_messaging.dart';
import 'services/audio_service.dart';
import 'services/local_storage_service.dart';
import 'services/mesh_service.dart';
import 'services/secure_key_value_store.dart';
import 'services/transcription_service.dart';

/// Connects radio, audio and storage, and owns the chat log and outbox.
class AppController extends ChangeNotifier {
  static const MethodChannel _device = MethodChannel('rabta/device');
  static const String openKey = 'open';

  final LocalStorageService storage = LocalStorageService();
  final AudioService audio = AudioService();
  final MeshService mesh = MeshService();
  final TranscriptionService transcriber = TranscriptionService();

  final List<ChatMessage> messages = [];
  final Map<String, Contact> contacts = {};
  final Map<String, int> unread = {};
  final Set<String> transcribing = {};
  final Set<String> _ids = {};
  final Set<String> _dispatching = {};
  final Map<String, DateTime> _lastAttempt = {};
  final StreamController<ChatMessage> _sos =
      StreamController<ChatMessage>.broadcast();

  final List<StreamSubscription<Object?>> _subs = [];
  Timer? _timer;
  Timer? _contactSave;
  bool _flushing = false;
  String? _recordingId;
  String? _recordingTo;

  bool autoSpeaker = true;
  bool autoTranscribe = true;

  /// Chat currently selected: null is the open frequency, else a node id.
  String? activeChat;

  /// True while the Walkie tab is on screen.
  bool walkieVisible = false;

  bool onWifi = false;
  bool wifiHasInternet = false;

  IdentityStore? _identities;
  SecureMessagingService? _secureMessages;
  String? securityProblem;

  String? get myIdentityBundle => _identities?.identity.publicBundle.encode();
  String? get myIdentityFingerprint =>
      _identities?.identity.publicBundle.fingerprint;

  bool isVerified(String nodeId) =>
      _secureMessages != null && _identities?.verifiedPeer(nodeId) != null;

  Stream<ChatMessage> get sosAlerts => _sos.stream;
  String get callsign => storage.callsign ?? '';
  String get myId => storage.nodeId;

  /// Messages saved but not yet handed to any phone.
  int get pendingCount =>
      messages.where((m) => m.mine && m.status == MessageStatus.queued).length;

  int get totalUnread => unread.values.fold(0, (a, b) => a + b);

  Future<void> init() async {
    await storage.init();
    await audio.init();
    autoSpeaker = storage.autoSpeaker;
    autoTranscribe = storage.autoTranscribe;
    transcriber.language = storage.transcribeLanguage;
    contacts.addAll(storage.loadContacts());
    messages.addAll(await storage.loadHistory());
    try {
      final identities = IdentityStore(FlutterSecureKeyValueStore());
      await identities.init(
        myId,
        identityExpected:
            storage.identityExpected ||
            await File(storage.secureStatePath).exists(),
      );
      await storage.markIdentityCreated();
      final secure = SecureMessagingService(
        codec: SecureCodec(identities),
        storage: FileSecureStateStorage(storage.secureStatePath),
      );
      await secure.init();
      _identities = identities;
      _secureMessages = secure;
      _syncSecureMessages();
    } catch (_) {
      securityProblem =
          'Encrypted text is locked because secure identity or '
          'message storage could not be opened. Existing keys and messages '
          'have been kept. Restore access before sending encrypted text.';
    }
    mesh.configureLocalIdentity(myId, callsign);
    mesh.audioPathFor = storage.audioPathFor;
    mesh.alreadyHave = _ids.contains;
    mesh.onNodeHeard = _rememberContact;
    mesh.onSecurePacket = _onSecurePacket;
    for (final m in messages) {
      _ids.add(m.packet.packetId);
      if (m.packet.isSecure) continue; // Endpoint duplicates still need ACKs.
      for (var retry = 0; retry <= m.attempts; retry++) {
        mesh.markSeen('${m.packet.packetId}#$retry');
      }
    }
    _subs
      ..add(mesh.incoming.listen(_onIncoming))
      ..add(mesh.acks.listen(_onAck))
      ..add(
        mesh.peerReady.listen((_) {
          // Give both sides a moment to finish setting up the link.
          Timer(
            const Duration(seconds: 2),
            () => flushOutbox(newConnection: true),
          );
        }),
      );
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      flushOutbox();
      refreshNetwork();
    });
    unawaited(refreshNetwork());
  }

  Future<void> refreshNetwork() async {
    try {
      final state = await _device.invokeMapMethod<String, bool>('networkState');
      onWifi = state?['wifi'] ?? false;
      wifiHasInternet = state?['internet'] ?? false;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setCallsign(String name) async {
    await storage.saveCallsign(name);
    notifyListeners();
  }

  Future<void> startMesh() => mesh.start(storage.nodeId, callsign);

  Future<void> toggleAutoSpeaker(bool value) async {
    autoSpeaker = value;
    notifyListeners();
    await storage.saveAutoSpeaker(value);
  }

  Future<void> setAutoTranscribe(bool value) async {
    autoTranscribe = value;
    notifyListeners();
    await storage.saveAutoTranscribe(value);
  }

  Future<void> setTranscribeLanguage(String value) async {
    transcriber.language = value;
    notifyListeners();
    await storage.saveTranscribeLanguage(value);
  }

  Future<({String nodeId, String fingerprint, bool keyChanged})>
  inspectIdentityBundle(String exported, String expectedNodeId) async {
    final identities = _identities;
    if (identities == null) {
      throw const SecureMessagingException(
        'Secure identity storage is unavailable.',
      );
    }
    final bundle = await IdentityBundle.decode(exported);
    if (bundle.nodeId != expectedNodeId || bundle.nodeId == myId) {
      throw const SecureMessagingException(
        'The identity belongs to a different contact.',
      );
    }
    final previous = identities.verifiedPeer(bundle.nodeId);
    return (
      nodeId: bundle.nodeId,
      fingerprint: bundle.fingerprint,
      keyChanged:
          previous != null && previous.fingerprint != bundle.fingerprint,
    );
  }

  Future<void> verifyContactIdentity(
    String exported,
    String expectedFingerprint,
    String expectedNodeId,
  ) async {
    await inspectIdentityBundle(exported, expectedNodeId);
    final bundle = await IdentityBundle.decode(exported);
    await _identities!.verify(bundle, expectedFingerprint: expectedFingerprint);
    await _secureMessages!.refreshPlaintext();
    _syncSecureMessages();
    notifyListeners();
    unawaited(flushOutbox(newConnection: true));
  }

  Future<void> forgetContactIdentity(String nodeId) async {
    final identities = _identities;
    if (identities == null) {
      throw const SecureMessagingException(
        'Secure identity storage is unavailable.',
      );
    }
    await identities.removePeer(nodeId);
    await _secureMessages!.refreshPlaintext();
    _syncSecureMessages();
    notifyListeners();
  }

  // ---- Contacts and chats ---------------------------------------------

  void _rememberContact(String nodeId, String name) {
    if (nodeId.isEmpty || nodeId == myId) return;
    final existing = contacts[nodeId];
    final now = DateTime.now().millisecondsSinceEpoch;
    if (existing == null) {
      contacts[nodeId] = Contact(nodeId, name, now);
    } else {
      existing.name = name;
      existing.lastSeen = now;
    }
    _contactSave ??= Timer(const Duration(seconds: 5), () {
      _contactSave = null;
      unawaited(storage.saveContacts(contacts.values));
      notifyListeners();
    });
  }

  String nameOf(String nodeId) => contacts[nodeId]?.name ?? 'Unknown phone';

  bool isOnline(String nodeId) => mesh.isReachable(nodeId);

  /// Contacts with those reachable now first, then most recently seen.
  List<Contact> get sortedContacts {
    final list = contacts.values.toList();
    list.sort((a, b) {
      final oa = isOnline(a.nodeId) ? 0 : 1;
      final ob = isOnline(b.nodeId) ? 0 : 1;
      return oa != ob ? oa - ob : b.lastSeen.compareTo(a.lastSeen);
    });
    return list;
  }

  void selectChat(String? nodeId) {
    activeChat = nodeId;
    unread.remove(nodeId ?? openKey);
    notifyListeners();
  }

  List<ChatMessage> conversation(String? nodeId) =>
      messages.where((m) => m.conversationWith() == nodeId).toList();

  // ---- Receiving --------------------------------------------------------

  void _syncSecureMessages() {
    final secure = _secureMessages;
    if (secure == null) return;
    messages.removeWhere((m) => m.packet.isSecure);
    messages.addAll(secure.messages);
    messages.sort((a, b) => a.packet.timestamp.compareTo(b.packet.timestamp));
    _ids
      ..clear()
      ..addAll(messages.map((m) => m.packet.packetId));
  }

  Future<bool> _onSecurePacket(MeshPacket packet) async {
    final secure = _secureMessages;
    if (secure == null) return false;
    try {
      final result = await secure.receive(packet, senderName: callsign);
      _syncSecureMessages();
      if (result.message != null) {
        final chat = result.message!.conversationWith();
        if (!(walkieVisible && chat == activeChat)) {
          final key = chat ?? openKey;
          unread[key] = (unread[key] ?? 0) + 1;
        }
      }
      notifyListeners();
      if (result.ack != null) await mesh.send(result.ack!);
      return true;
    } catch (_) {
      // Invalid/unverified messages and failed disk writes are not delivered
      // and never receive an ACK. Do not log private payloads or key material.
      debugPrint('Secure message was not accepted');
      return false;
    }
  }

  void _onIncoming(IncomingPacket incoming) {
    final message = ChatMessage(
      packet: incoming.packet,
      mine: false,
      audioPath: incoming.audioPath,
      durationMs: incoming.durationMs,
    );
    _add(message);

    final chat = message.conversationWith();
    if (!(walkieVisible && chat == activeChat)) {
      final key = chat ?? openKey;
      unread[key] = (unread[key] ?? 0) + 1;
    }

    if (incoming.packet.type == PacketType.sos) {
      unawaited(audio.startAlarm());
      _sos.add(message);
    } else if (incoming.audioPath != null) {
      if (autoSpeaker) {
        audio.enqueue(incoming.packet.packetId, incoming.audioPath!);
      }
      if (autoTranscribe) unawaited(transcribeMessage(message));
    }
  }

  void _onAck(String packetId) {
    for (final m in messages) {
      if (m.mine &&
          !m.packet.isSecure &&
          m.packet.packetId == packetId &&
          m.status != MessageStatus.delivered) {
        m.status = MessageStatus.delivered;
        notifyListeners();
        unawaited(storage.saveHistory(messages));
        return;
      }
    }
  }

  void _add(ChatMessage message) {
    messages.add(message);
    _ids.add(message.packet.packetId);
    while (messages.where((m) => !m.packet.isSecure).length >
        LocalStorageService.maxMessages) {
      final index = messages.indexWhere((m) => !m.packet.isSecure);
      final old = messages.removeAt(index);
      _ids.remove(old.packet.packetId);
      unawaited(storage.deleteAudio(old.audioPath));
    }
    notifyListeners();
    unawaited(storage.saveHistory(messages));
  }

  // ---- Transcription ----------------------------------------------------

  Future<void> transcribeMessage(ChatMessage message) async {
    final path = message.audioPath;
    final id = message.packet.packetId;
    if (path == null || !transcribing.add(id)) return;
    notifyListeners();
    try {
      final result = await transcriber.transcribe(path);
      if (result != null) {
        message.transcript = result.display;
        message.transcriptRaw = result.raw;
        unawaited(storage.saveHistory(messages));
      }
    } finally {
      transcribing.remove(id);
      notifyListeners();
    }
  }

  // ---- Sending and outbox ----------------------------------------------

  MeshPacket _packet(
    PacketType type,
    String content,
    String? to, {
    String? id,
  }) => MeshPacket.create(
    senderId: myId,
    senderName: callsign,
    type: type,
    content: content,
    recipientId: to,
    packetId: id,
  );

  /// Saves the message first, then tries to send it. If nobody is connected
  /// it stays queued and goes out automatically later. Returns how many
  /// nearby phones got it right now (0 means queued).
  Future<int> _saveAndSend(ChatMessage message) {
    message.status = MessageStatus.queued;
    _add(message);
    return _dispatch(message);
  }

  Future<int> sendText(String text) async {
    final recipient = activeChat;
    if (recipient == null) {
      return _saveAndSend(
        ChatMessage(packet: _packet(PacketType.text, text, null), mine: true),
      );
    }
    final secure = _secureMessages;
    if (secure == null || !isVerified(recipient)) {
      throw const SecureMessagingException(
        'Verify this contact in person before sending encrypted text.',
      );
    }
    final message = await secure.queueText(
      text: text,
      senderName: callsign,
      recipientId: recipient,
    );
    _syncSecureMessages();
    notifyListeners();
    try {
      return await _dispatch(message);
    } catch (_) {
      // The accepted message is already durable. Keep it queued and avoid
      // telling the compose UI to submit a second copy after a radio error.
      debugPrint('Encrypted message saved for a later dispatch');
      return 0;
    }
  }

  Future<int> sendSos(String note) => _saveAndSend(
    ChatMessage(
      packet: _packet(
        PacketType.sos,
        note.isEmpty ? 'Emergency! I need help.' : note,
        null,
      ),
      mine: true,
    ),
  );

  Future<int> _dispatch(ChatMessage m) async {
    if (!_dispatching.add(m.packet.packetId)) return 0;
    try {
      if (m.packet.type == PacketType.secureText) {
        final secure = _secureMessages;
        if (secure == null) return 0;
        final packet = await secure.prepareAttempt(m.packet.packetId);
        if (packet == null) return 0;
        _lastAttempt[m.packet.packetId] = DateTime.now();
        final sent = await mesh.send(packet);
        if (sent > 0) await secure.markSent(m.packet.packetId);
        notifyListeners();
        return sent;
      }
      if (m.packet.type == PacketType.text && m.packet.isDirect) return 0;
      return await _dispatchLegacy(m);
    } finally {
      _dispatching.remove(m.packet.packetId);
    }
  }

  Future<int> _dispatchLegacy(ChatMessage m) async {
    final resend = m.status == MessageStatus.sent;
    if (resend) m.attempts++;
    final packet = resend ? m.packet.copyWith(retry: m.attempts) : m.packet;
    _lastAttempt[m.packet.packetId] = DateTime.now();

    var sent = 0;
    if (packet.type == PacketType.voice) {
      final path = m.audioPath;
      if (path != null && File(path).existsSync()) {
        sent = await mesh.sendVoice(packet, path, m.durationMs);
      }
    } else {
      sent = await mesh.send(packet);
    }
    if (sent > 0 && m.status == MessageStatus.queued) {
      m.status = MessageStatus.sent;
    }
    notifyListeners();
    unawaited(storage.saveHistory(messages));
    return sent;
  }

  /// Sends whatever is waiting. Called when a phone connects and every 30 s.
  Future<void> flushOutbox({bool newConnection = false}) async {
    if (_flushing || mesh.connectedPeers.isEmpty) return;
    _flushing = true;
    try {
      final due = messagesDueForSend(
        messages: messages,
        now: DateTime.now(),
        lastAttempt: _lastAttempt,
        newConnection: newConnection,
      );
      for (final m in due) {
        if (mesh.connectedPeers.isEmpty) break;
        try {
          await _dispatch(m);
        } catch (_) {
          // Keep the saved ciphertext queued when a pin has been revoked or
          // persistence is unavailable. No fallback to a legacy text packet.
          debugPrint('Saved message could not be dispatched');
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    } finally {
      _flushing = false;
    }
  }

  // ---- Push to talk -----------------------------------------------------

  Future<bool> startTalking() {
    if (audio.busy) return Future.value(false);
    _recordingId = newUuid();
    _recordingTo = activeChat;
    return audio.startRecording(storage.audioPathFor(_recordingId!), () {
      unawaited(stopTalking());
    });
  }

  /// Returns null if nothing was recorded, otherwise how many nearby phones
  /// got the voice note right away (0 means it is queued).
  Future<int?> stopTalking() async {
    final recording = await audio.stopRecording();
    final id = _recordingId;
    if (recording == null || id == null) return null;
    _recordingId = null;
    final message = ChatMessage(
      packet: _packet(PacketType.voice, '', _recordingTo, id: id),
      mine: true,
      audioPath: recording.path,
      durationMs: recording.durationMs,
    );
    return _saveAndSend(message);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _timer?.cancel();
    _contactSave?.cancel();
    _sos.close();
    mesh.dispose();
    audio.dispose();
    transcriber.dispose();
    super.dispose();
  }
}
