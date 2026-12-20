import 'dart:convert';
import 'dart:math';

enum PacketType { text, voice, sos, ping, ack, secureText, secureAck }

enum PeerStatus { discovered, connecting, connected }

/// Delivery state of a message we sent.
///  queued    - saved, not handed to any phone yet; sent automatically later
///  sent      - handed to at least one nearby phone
///  delivered - the recipient confirmed receipt (direct messages only)
enum MessageStatus { queued, sent, delivered }

const int kDefaultTtl = 3;

/// Messages older than this are no longer retried.
const Duration kRetryWindow = Duration(hours: 24);

final Random _random = Random.secure();

/// RFC 4122 version 4 UUID.
String newUuid() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

final RegExp _uuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

class MeshPacket {
  MeshPacket({
    required this.packetId,
    required this.senderId,
    required this.senderName,
    required this.type,
    required this.content,
    required this.timestamp,
    this.recipientId,
    this.ttl = kDefaultTtl,
    this.hopCount = 0,
    this.retry = 0,
  });

  factory MeshPacket.create({
    required String senderId,
    required String senderName,
    required PacketType type,
    String content = '',
    String? recipientId,
    String? packetId,
  }) => MeshPacket(
    packetId: packetId ?? newUuid(),
    senderId: senderId,
    senderName: senderName,
    type: type,
    content: content,
    recipientId: recipientId,
    timestamp: DateTime.now().millisecondsSinceEpoch,
  );

  final String packetId;
  final String senderId;
  final String senderName;
  final PacketType type;

  /// Message text, JSON file metadata for voice, or the acknowledged packet
  /// id for an ack.
  final String content;
  final int timestamp;

  /// Node id of the one phone this is for, or null for the open frequency.
  final String? recipientId;
  final int ttl;
  final int hopCount;

  /// Bumped on every re-send, so relays that already forwarded an earlier
  /// attempt do not discard the new one as a duplicate.
  final int retry;

  bool get isDirect => recipientId != null;

  bool get isSecure =>
      type == PacketType.secureText || type == PacketType.secureAck;

  /// Identity used to stop broadcast loops.
  String get seenKey => '$packetId#$retry';

  MeshPacket copyWith({String? content, int? ttl, int? hopCount, int? retry}) =>
      MeshPacket(
        packetId: packetId,
        senderId: senderId,
        senderName: senderName,
        type: type,
        content: content ?? this.content,
        timestamp: timestamp,
        recipientId: recipientId,
        ttl: ttl ?? this.ttl,
        hopCount: hopCount ?? this.hopCount,
        retry: retry ?? this.retry,
      );

  /// The copy to forward to neighbours, or null when the packet has expired.
  MeshPacket? relayed() =>
      ttl > 1 ? copyWith(ttl: ttl - 1, hopCount: hopCount + 1) : null;

  Map<String, dynamic> toJson() => {
    'packetId': packetId,
    'senderId': senderId,
    'senderName': senderName,
    'type': type.name,
    'content': content,
    'timestamp': timestamp,
    'to': recipientId,
    'ttl': ttl,
    'hopCount': hopCount,
    'retry': retry,
  };

  /// Throws [FormatException] on malformed input. Peers are untrusted, and
  /// [packetId] is later used as a file name, so it is strictly validated.
  factory MeshPacket.fromJson(Map<String, dynamic> json) {
    final id = json['packetId'];
    final senderId = json['senderId'];
    final name = json['senderName'];
    final type = PacketType.values.asNameMap()[json['type']];
    final content = json['content'];
    final to = json['to'];
    final timestamp = json['timestamp'];
    final ttl = json['ttl'];
    final hops = json['hopCount'];
    final retry = json['retry'] ?? 0;
    final secure =
        type == PacketType.secureText || type == PacketType.secureAck;
    if (id is! String ||
        !_uuidPattern.hasMatch(id) ||
        senderId is! String ||
        senderId.length > 64 ||
        name is! String ||
        type == null ||
        content is! String ||
        content.length > (secure ? 24576 : 4000) ||
        (to != null && (to is! String || to.length > 64)) ||
        timestamp is! int ||
        timestamp.abs() > 8640000000000000 ||
        ttl is! int ||
        hops is! int ||
        retry is! int) {
      throw const FormatException('Invalid mesh packet');
    }
    // Secure framing must survive serialization without any name truncation.
    // Authentication is performed at the endpoints, after these wire bounds.
    if (secure &&
        (senderId.isEmpty ||
            to is! String ||
            to.isEmpty ||
            name.length > 32 ||
            senderId == to ||
            ttl < 0 ||
            ttl > kDefaultTtl ||
            hops < 0 ||
            hops > 16 ||
            retry < 0 ||
            retry > 100000)) {
      throw const FormatException('Invalid secure packet header');
    }
    if (type == PacketType.ack && !_uuidPattern.hasMatch(content)) {
      throw const FormatException('Invalid ack');
    }
    return MeshPacket(
      packetId: id,
      senderId: senderId,
      senderName: name.length > 32 ? name.substring(0, 32) : name,
      type: type,
      content: content,
      recipientId: to as String?,
      timestamp: timestamp,
      ttl: ttl.clamp(0, kDefaultTtl),
      hopCount: hops.clamp(0, 16),
      retry: retry.clamp(0, 100000),
    );
  }

  String encode() => jsonEncode(toJson());
}

class PeerDevice {
  PeerDevice({
    required this.endpointId,
    required this.deviceName,
    this.nodeId = '',
    this.status = PeerStatus.discovered,
    DateTime? lastSeen,
  }) : lastSeen = lastSeen ?? DateTime.now();

  final String endpointId;
  String deviceName;
  String nodeId;
  PeerStatus status;
  DateTime lastSeen;
}

/// Any phone heard from right now, directly or through relays.
class MeshNode {
  MeshNode(this.nodeId, this.name, this.hops, this.lastSeen);

  final String nodeId;
  String name;

  /// Radio links between us and this node (1 = direct neighbour).
  int hops;
  DateTime lastSeen;
}

/// A phone we have heard before. Saved so we can message it while it is away.
class Contact {
  Contact(this.nodeId, this.name, this.lastSeen);

  final String nodeId;
  String name;
  int lastSeen;

  Map<String, dynamic> toJson() => {
    'nodeId': nodeId,
    'name': name,
    'lastSeen': lastSeen,
  };

  factory Contact.fromJson(Map<String, dynamic> json) => Contact(
    json['nodeId'] as String,
    json['name'] as String,
    json['lastSeen'] as int? ?? 0,
  );
}

/// A chat or SOS entry as shown on screen and saved to disk.
class ChatMessage {
  ChatMessage({
    required this.packet,
    required this.mine,
    this.audioPath,
    this.durationMs = 0,
    this.status = MessageStatus.sent,
    this.attempts = 0,
    this.transcript,
    this.transcriptRaw,
    this.decryptedText,
  });

  final MeshPacket packet;
  final bool mine;
  final String? audioPath;
  final int durationMs;

  MessageStatus status;

  /// How many times a sent-but-unconfirmed message has been re-sent.
  int attempts;

  /// Voice-to-text result, in Roman script where possible.
  String? transcript;

  /// What the speech model actually returned (may be Urdu script).
  String? transcriptRaw;

  /// Display-only text. Never serialized into history or the wire packet.
  String? decryptedText;

  String get displayContent => packet.type == PacketType.secureText
      ? decryptedText ??
            'Encrypted message — verified keys are required to open it.'
      : packet.content;

  /// Which chat this belongs to: null for the open frequency (and SOS),
  /// otherwise the other phone's node id.
  String? conversationWith() {
    if (packet.recipientId == null || packet.type == PacketType.sos) {
      return null;
    }
    return mine ? packet.recipientId : packet.senderId;
  }

  Map<String, dynamic> toJson() => {
    'packet': packet.toJson(),
    'mine': mine,
    'audioPath': audioPath,
    'durationMs': durationMs,
    'status': status.name,
    'attempts': attempts,
    'transcript': packet.isSecure ? null : transcript,
    'transcriptRaw': packet.isSecure ? null : transcriptRaw,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    packet: MeshPacket.fromJson(json['packet'] as Map<String, dynamic>),
    mine: json['mine'] as bool,
    audioPath: json['audioPath'] as String?,
    durationMs: json['durationMs'] as int? ?? 0,
    status:
        MessageStatus.values.asNameMap()[json['status']] ?? MessageStatus.sent,
    attempts: json['attempts'] as int? ?? 0,
    transcript: json['transcript'] as String?,
    transcriptRaw: json['transcriptRaw'] as String?,
  );
}
