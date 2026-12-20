import 'mesh_models.dart';

/// Decides which saved messages should be (re)sent right now.
///
/// Rules:
///  - `queued` messages go out whenever a phone is connected.
///  - A `sent` direct message that nobody has confirmed is retried, because the
///    recipient may have been out of reach. It is retried when a phone
///    connects, and otherwise at most once per [retryGap].
///  - Open-frequency messages are not retried once sent: there is no receipt.
///  - Nothing older than [kRetryWindow] is retried.
List<ChatMessage> messagesDueForSend({
  required List<ChatMessage> messages,
  required DateTime now,
  required Map<String, DateTime> lastAttempt,
  required bool newConnection,
  Duration retryGap = const Duration(minutes: 3),
}) {
  final due = <ChatMessage>[];
  for (final m in messages) {
    if (!m.mine) continue;
    final type = m.packet.type;
    if (type != PacketType.text &&
        type != PacketType.secureText &&
        type != PacketType.voice &&
        type != PacketType.sos) {
      continue;
    }
    // Old queued private text must never be silently sent in plaintext after
    // upgrading. The user can compose it again after offline verification.
    if (type == PacketType.text && m.packet.isDirect) continue;
    final age = now.difference(
      DateTime.fromMillisecondsSinceEpoch(m.packet.timestamp),
    );
    if (age > kRetryWindow) continue;

    if (m.status == MessageStatus.queued) {
      due.add(m);
    } else if (m.status == MessageStatus.sent && m.packet.isDirect) {
      // Voice notes are large, so they are retried less often.
      final gap = type == PacketType.voice ? retryGap * 5 : retryGap;
      final last = lastAttempt[m.packet.packetId];
      final waited = last == null ? gap : now.difference(last);
      if (newConnection || waited >= gap) due.add(m);
    }
  }
  due.sort((a, b) => a.packet.timestamp.compareTo(b.packet.timestamp));
  return due;
}
