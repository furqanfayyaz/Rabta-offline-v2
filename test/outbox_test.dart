import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/models/mesh_models.dart';
import 'package:rabta_offline/models/outbox.dart';

void main() {
  final now = DateTime(2026, 12, 18, 12);

  ChatMessage msg(
    String id,
    MessageStatus status, {
    String? to,
    int ageMinutes = 1,
    PacketType type = PacketType.text,
  }) => ChatMessage(
    packet: MeshPacket(
      packetId: id,
      senderId: 'me',
      senderName: 'Me',
      type: type,
      content: 'x',
      timestamp: now
          .subtract(Duration(minutes: ageMinutes))
          .millisecondsSinceEpoch,
      recipientId: to,
    ),
    mine: true,
    status: status,
  );

  String ids(List<ChatMessage> l) => l.map((m) => m.packet.packetId).join(',');

  final list = [
    msg('queued', MessageStatus.queued),
    msg('sent-open', MessageStatus.sent),
    msg('sent-dm', MessageStatus.sent, to: 'bob', type: PacketType.secureText),
    msg(
      'done-dm',
      MessageStatus.delivered,
      to: 'bob',
      type: PacketType.secureText,
    ),
    msg('too-old', MessageStatus.queued, ageMinutes: 60 * 30),
  ];

  test('queued messages go out, delivered and old ones do not', () {
    final due = messagesDueForSend(
      messages: list,
      now: now,
      lastAttempt: {},
      newConnection: false,
    );
    expect(ids(due), 'queued,sent-dm');
  });

  test('an unconfirmed direct message is retried on a new connection', () {
    final due = messagesDueForSend(
      messages: list,
      now: now,
      lastAttempt: {'sent-dm': now},
      newConnection: true,
    );
    expect(ids(due), 'queued,sent-dm');
  });

  test('retries are rate limited between connections', () {
    final due = messagesDueForSend(
      messages: list,
      now: now,
      lastAttempt: {'sent-dm': now},
      newConnection: false,
    );
    expect(ids(due), 'queued');
  });

  test('voice notes wait longer between retries', () {
    final voice = [
      msg('v', MessageStatus.sent, to: 'bob', type: PacketType.voice),
    ];
    final soon = now.subtract(const Duration(minutes: 4));
    expect(
      messagesDueForSend(
        messages: voice,
        now: now,
        lastAttempt: {'v': soon},
        newConnection: false,
      ),
      isEmpty,
    );
  });

  test('legacy private text is never silently retried in plaintext', () {
    final due = messagesDueForSend(
      messages: [
        msg('old-queued', MessageStatus.queued, to: 'bob'),
        msg('old-sent', MessageStatus.sent, to: 'bob'),
        msg(
          'new-queued',
          MessageStatus.queued,
          to: 'bob',
          type: PacketType.secureText,
        ),
      ],
      now: now,
      lastAttempt: {},
      newConnection: true,
    );
    expect(ids(due), 'new-queued');
  });
}
