import 'dart:convert';
import 'dart:io';

import '../models/mesh_models.dart';
import 'identity.dart';
import 'secure_codec.dart';

/// Persistence boundary used by the real app and the simulated mesh tests.
abstract interface class SecureStateStorage {
  Future<String?> read();
  Future<void> write(String value);
}

/// A separate file prevents legacy history writes from overwriting secure
/// outbox/deduplication state. Writes fail visibly, never acknowledge on error.
class FileSecureStateStorage implements SecureStateStorage {
  FileSecureStateStorage(String path) : _file = File(path);
  final File _file;

  @override
  Future<String?> read() async {
    if (!await _file.exists()) return null;
    if (await _file.length() > SecureMessagingService.maxStateBytes) {
      throw const FormatException('Secure message state is too large');
    }
    return _file.readAsString();
  }

  @override
  Future<void> write(String value) async {
    final temporary = File('${_file.path}.tmp');
    await temporary.writeAsString(value, flush: true);
    await temporary.rename(_file.path);
  }
}

class SecureReceiveResult {
  const SecureReceiveResult({this.message, this.ack, this.deliveredId});
  final ChatMessage? message;
  final MeshPacket? ack;
  final String? deliveredId;
}

class _ReceiptRecord {
  const _ReceiptRecord(
    this.senderId,
    this.packetId,
    this.digest,
    this.expiresAt,
  );
  final String senderId;
  final String packetId;
  final String digest;
  final int expiresAt;

  String get key => '$senderId:$packetId';

  Map<String, dynamic> toJson() => {
    'senderId': senderId,
    'packetId': packetId,
    'digest': digest,
    'expiresAt': expiresAt,
  };

  factory _ReceiptRecord.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['senderId'] is! String ||
        (value['senderId'] as String).isEmpty ||
        (value['senderId'] as String).length > 64 ||
        value['packetId'] is! String ||
        !RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(value['packetId'] as String) ||
        value['digest'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(value['digest'] as String) ||
        value['expiresAt'] is! int ||
        (value['expiresAt'] as int).abs() > 8640000000000000) {
      throw const FormatException('Invalid saved receipt');
    }
    return _ReceiptRecord(
      value['senderId'] as String,
      value['packetId'] as String,
      value['digest'] as String,
      value['expiresAt'] as int,
    );
  }
}

/// Owns encrypted outbox, received text, and durable duplicate records.
///
/// All state changes are serialized. The candidate state is written before
/// being published to callers, so storage failure cannot produce a receipt or
/// lose an outbox entry. Only ciphertext is serialized; plaintext is a display
/// cache. Old history and unencrypted voice/SOS use the existing legacy store.
class SecureMessagingService {
  SecureMessagingService({
    required this.codec,
    required this._storage,
    DateTime Function()? clock,
    this.messageLimit = 300,
    this.receiptLimit = 3000,
  }) : _clock = clock ?? DateTime.now {
    if (messageLimit < 1 ||
        messageLimit > 300 ||
        receiptLimit < 1 ||
        receiptLimit > 3000) {
      throw ArgumentError('Invalid secure storage limits');
    }
  }

  static const int maxStateBytes = 12 * 1024 * 1024;
  static const Duration clockTolerance = Duration(minutes: 5);

  final SecureCodec codec;
  final SecureStateStorage _storage;
  final DateTime Function() _clock;
  final int messageLimit;
  final int receiptLimit;
  List<ChatMessage> _messages = [];
  Map<String, _ReceiptRecord> _receipts = {};
  Future<void> _queue = Future<void>.value();
  bool _ready = false;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  String get _nodeId => codec.identities.identity.nodeId;

  Future<void> init() => _serialized(() async {
    if (_ready) return;
    final raw = await _storage.read();
    if (raw != null) {
      if (utf8.encode(raw).length > maxStateBytes) {
        throw const FormatException('Secure message state is too large');
      }
      final state = jsonDecode(raw);
      if (state is! Map<String, dynamic> ||
          state['v'] != 1 ||
          state['messages'] is! List ||
          state['receipts'] is! List ||
          (state['messages'] as List).length > messageLimit ||
          (state['receipts'] as List).length > receiptLimit) {
        throw const FormatException('Invalid secure message state');
      }
      final messages = <ChatMessage>[];
      final messageIds = <String>{};
      for (final value in state['messages'] as List) {
        if (value is! Map<String, dynamic>) {
          throw const FormatException('Invalid saved secure message');
        }
        final m = ChatMessage.fromJson(value);
        final packet = m.packet;
        if (packet.type != PacketType.secureText ||
            (m.mine
                ? packet.senderId != _nodeId
                : packet.recipientId != _nodeId) ||
            m.attempts < 0 ||
            m.attempts > 100000 ||
            !messageIds.add('${packet.senderId}:${packet.packetId}')) {
          throw const FormatException('Invalid saved secure message');
        }
        messages.add(m);
      }
      final receipts = <String, _ReceiptRecord>{};
      for (final value in state['receipts'] as List) {
        final record = _ReceiptRecord.fromJson(value);
        if (receipts.containsKey(record.key)) {
          throw const FormatException('Duplicate saved receipt');
        }
        receipts[record.key] = record;
      }
      _messages = messages;
      _receipts = _prune(receipts);
    }
    _ready = true;
    await _refreshPlaintext();
  });

  Future<void> refreshPlaintext() => _serialized(() async {
    _requireReady();
    await _refreshPlaintext();
  });

  Future<void> _refreshPlaintext() async {
    for (final m in _messages) {
      m.decryptedText = null;
      try {
        m.decryptedText = await codec.openText(m.packet);
      } catch (_) {
        // Keep ciphertext if keys were forgotten/changed. Never downgrade it.
      }
    }
  }

  Future<ChatMessage> queueText({
    required String text,
    required String senderName,
    required String recipientId,
  }) => _serialized(() async {
    _requireReady();
    final plaintext = MeshPacket(
      packetId: newUuid(),
      senderId: _nodeId,
      senderName: senderName,
      type: PacketType.text,
      content: text,
      recipientId: recipientId,
      timestamp: _clock().millisecondsSinceEpoch,
    );
    final encrypted = await codec.sealText(plaintext);
    final message = ChatMessage(
      packet: encrypted,
      mine: true,
      status: MessageStatus.queued,
      decryptedText: text,
    );
    final updated = _withMessage(message);
    final receipts = _prune(_receipts);
    await _persist(updated, receipts);
    _messages = updated;
    _receipts = receipts;
    return message;
  });

  /// Persist the attempt counter before handing the stored ciphertext to the
  /// transport. A crash or an uncertain radio send still gets a new seenKey.
  Future<MeshPacket?> prepareAttempt(String packetId) => _serialized(() async {
    _requireReady();
    final m = _outgoing(packetId);
    if (m == null ||
        m.status == MessageStatus.delivered ||
        _clock().millisecondsSinceEpoch - m.packet.timestamp >
            kRetryWindow.inMilliseconds) {
      return null;
    }
    // Re-check current verification pins: revoking/changing a contact
    // blocks pending messages encrypted to that contact's old identity.
    await codec.openText(m.packet);
    if (m.attempts >= 100000) {
      throw const SecureMessagingException(
        'The message retry limit was reached.',
      );
    }
    final packet = m.packet.copyWith(retry: m.attempts);
    final old = m.attempts;
    m.attempts++;
    try {
      await _persist(_messages, _receipts);
    } catch (_) {
      m.attempts = old;
      rethrow;
    }
    return packet;
  });

  Future<void> markSent(String packetId) => _serialized(() async {
    _requireReady();
    final m = _outgoing(packetId);
    // A fast returning receipt may already have marked it delivered.
    if (m == null || m.status != MessageStatus.queued) return;
    m.status = MessageStatus.sent;
    try {
      await _persist(_messages, _receipts);
    } catch (_) {
      m.status = MessageStatus.queued;
      rethrow;
    }
  });

  Future<SecureReceiveResult> receive(
    MeshPacket packet, {
    required String senderName,
  }) => _serialized(() async {
    _requireReady();
    if (!packet.isSecure ||
        packet.recipientId != _nodeId ||
        packet.senderId == _nodeId) {
      throw const FormatException('Unexpected secure packet');
    }
    final age = _clock().millisecondsSinceEpoch - packet.timestamp;
    if (age > kRetryWindow.inMilliseconds ||
        age < -clockTolerance.inMilliseconds) {
      throw const FormatException(
        'Secure packet is outside its delivery window',
      );
    }
    if (packet.type == PacketType.secureAck) {
      final id = codec.acknowledgementTarget(packet);
      final message = _outgoing(id);
      if (message == null || !await codec.verifyAck(packet, message.packet)) {
        throw const SecureMessagingException(
          'Secure receipt authentication failed.',
        );
      }
      if (message.status != MessageStatus.delivered) {
        final previous = message.status;
        message.status = MessageStatus.delivered;
        try {
          await _persist(_messages, _receipts);
        } catch (_) {
          message.status = previous;
          rethrow;
        }
      }
      return SecureReceiveResult(deliveredId: id);
    }

    // Authentication/decryption happens before either deduplication or ACK.
    final text = await codec.openText(packet);
    final digest = await codec.envelopeDigest(packet);
    final receipts = _prune(_receipts);
    final key = '${packet.senderId}:${packet.packetId}';
    final prior = receipts[key];
    ChatMessage? received;
    if (prior != null) {
      if (prior.digest != digest) {
        throw const FormatException('Message ID refers to different content');
      }
    } else {
      if (receipts.length >= receiptLimit) {
        throw const SecureMessagingException(
          'The secure receipt store is full. Please try again later.',
        );
      }
      // History may outlive the 24-hour ledger; never display it twice.
      final existing = _messages
          .where(
            (m) =>
                !m.mine &&
                m.packet.senderId == packet.senderId &&
                m.packet.packetId == packet.packetId,
          )
          .firstOrNull;
      if (existing != null &&
          await codec.envelopeDigest(existing.packet) != digest) {
        throw const FormatException('Message ID refers to different content');
      }
      if (existing == null) {
        received = ChatMessage(
          packet: packet,
          mine: false,
          decryptedText: text,
        );
      }
      receipts[key] = _ReceiptRecord(
        packet.senderId,
        packet.packetId,
        digest,
        packet.timestamp +
            kRetryWindow.inMilliseconds +
            clockTolerance.inMilliseconds,
      );
      final updated = received == null ? _messages : _withMessage(received);
      // Ciphertext and its duplicate record are committed in one snapshot.
      await _persist(updated, receipts);
      _messages = updated;
      _receipts = receipts;
    }
    final ack = await codec.createAck(
      packet,
      senderName: senderName,
      timestamp: _clock().millisecondsSinceEpoch,
    );
    return SecureReceiveResult(message: received, ack: ack);
  });

  ChatMessage? _outgoing(String id) =>
      _messages.where((m) => m.mine && m.packet.packetId == id).firstOrNull;

  List<ChatMessage> _withMessage(ChatMessage message) {
    final updated = [..._messages, message];
    while (updated.length > messageLimit) {
      final removable = updated.indexWhere(
        (m) =>
            !identical(m, message) &&
            (!m.mine ||
                m.status == MessageStatus.delivered ||
                _clock().millisecondsSinceEpoch - m.packet.timestamp >
                    kRetryWindow.inMilliseconds),
      );
      if (removable < 0) {
        throw const SecureMessagingException(
          'The encrypted outbox is full. Wait for delivery before sending more.',
        );
      }
      updated.removeAt(removable);
    }
    return updated;
  }

  Map<String, _ReceiptRecord> _prune(Map<String, _ReceiptRecord> records) => {
    for (final entry in records.entries)
      if (entry.value.expiresAt >= _clock().millisecondsSinceEpoch)
        entry.key: entry.value,
  };

  Future<void> _persist(
    List<ChatMessage> messages,
    Map<String, _ReceiptRecord> receipts,
  ) {
    final encoded = jsonEncode({
      'v': 1,
      'messages': messages.map((m) => m.toJson()).toList(),
      'receipts': receipts.values.map((r) => r.toJson()).toList(),
    });
    if (utf8.encode(encoded).length > maxStateBytes) {
      throw const SecureMessagingException('The secure message store is full.');
    }
    return _storage.write(encoded);
  }

  void _requireReady() {
    if (!_ready) {
      throw const SecureMessagingException(
        'Secure message storage is unavailable.',
      );
    }
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final operation = _queue.then((_) => action());
    _queue = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }
}
