import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/models/mesh_models.dart';
import 'package:rabta_offline/security/secure_messaging.dart';

import 'support/secure_test_context.dart';

void main() {
  test(
    'ciphertext-only outbox survives restart with its original envelope',
    () async {
      final (a, _) = await verifiedPair();
      const text = 'Meet at the bridge — السلام علیکم';
      final m = await a.service.queueText(
        text: text,
        senderName: 'A',
        recipientId: 'c',
      );
      expect(a.state.value, isNot(contains(text)));
      expect(a.state.value, isNot(contains('decryptedText')));
      final before = m.packet.content;
      final first = await a.service.prepareAttempt(m.packet.packetId);
      expect(first!.retry, 0);
      await a.init();
      final restored = a.service.messages.single;
      expect(restored.displayContent, text);
      expect(restored.packet.content, before);
      expect(restored.status, MessageStatus.queued);
      final retry = await a.service.prepareAttempt(m.packet.packetId);
      expect(retry!.retry, 1);
      expect(retry.content, before);
      expect(retry.packetId, first.packetId);
    },
  );

  test(
    'receipt is returned only after ciphertext and duplicate record are saved',
    () async {
      final (a, c) = await verifiedPair();
      final m = await a.service.queueText(
        text: 'Saved before ACK',
        senderName: 'A',
        recipientId: 'c',
      );
      final received = await c.service.receive(m.packet, senderName: 'C');
      expect(received.ack, isNotNull);
      expect(received.message!.displayContent, 'Saved before ACK');
      expect(c.state.writes, 1);
      final saved = jsonDecode(c.state.value!) as Map<String, dynamic>;
      expect((saved['messages'] as List).length, 1);
      expect((saved['receipts'] as List).length, 1);
      expect(c.state.value, isNot(contains('Saved before ACK')));
      expect(await a.codec.verifyAck(received.ack!, m.packet), isTrue);
    },
  );

  test(
    'failed inbox persistence produces no receipt or visible message',
    () async {
      final (a, c) = await verifiedPair();
      final m = await a.service.queueText(
        text: 'Durable',
        senderName: 'A',
        recipientId: 'c',
      );
      c.state.failWrites = true;
      await expectLater(
        c.service.receive(m.packet, senderName: 'C'),
        throwsStateError,
      );
      expect(c.service.messages, isEmpty);
      expect(c.state.value, isNull);
      c.state.failWrites = false;
      final accepted = await c.service.receive(m.packet, senderName: 'C');
      expect(accepted.message, isNotNull);
      expect(accepted.ack, isNotNull);
    },
  );

  test('duplicate after recipient restart is re-acknowledged without another message', () async {
    final (a, c) = await verifiedPair();
    final m = await a.service.queueText(
      text: 'Only once',
      senderName: 'A',
      recipientId: 'c',
    );
    await c.service.receive(m.packet, senderName: 'C');
    await c.init();
    final duplicate = await c.service.receive(
      m.packet.copyWith(retry: 1),
      senderName: 'C',
    );
    expect(duplicate.message, isNull);
    expect(duplicate.ack, isNotNull);
    expect(c.service.messages, hasLength(1));
    expect(c.service.messages.single.displayContent, 'Only once');
  });

  test('concurrent deliveries serialize to one visible message', () async {
    final (a, c) = await verifiedPair();
    final m = await a.service.queueText(
      text: 'Concurrent routes',
      senderName: 'A',
      recipientId: 'c',
    );
    final results = await Future.wait([
      c.service.receive(m.packet, senderName: 'C'),
      c.service.receive(
        m.packet.copyWith(hopCount: 1, ttl: 2),
        senderName: 'C',
      ),
    ]);
    expect(results.where((r) => r.message != null), hasLength(1));
    expect(results.where((r) => r.ack != null), hasLength(2));
    expect(c.service.messages, hasLength(1));
  });

  test('duplicate records survive history eviction', () async {
    final (a, c) = await verifiedPair();
    c.messageLimit = 1;
    await c.init();
    final first = await a.service.queueText(
      text: 'First',
      senderName: 'A',
      recipientId: 'c',
    );
    final second = await a.service.queueText(
      text: 'Second',
      senderName: 'A',
      recipientId: 'c',
    );
    await c.service.receive(first.packet, senderName: 'C');
    await c.service.receive(second.packet, senderName: 'C');
    await c.init();
    final duplicate = await c.service.receive(
      first.packet.copyWith(retry: 2),
      senderName: 'C',
    );
    expect(duplicate.message, isNull);
    expect(duplicate.ack, isNotNull);
    expect(c.service.messages.single.displayContent, 'Second');
  });

  test(
    'a full receipt ledger fails closed instead of forgetting live duplicates',
    () async {
      final (a, c) = await verifiedPair();
      c.receiptLimit = 1;
      await c.init();
      final first = await a.service.queueText(
        text: 'First',
        senderName: 'A',
        recipientId: 'c',
      );
      final second = await a.service.queueText(
        text: 'Second',
        senderName: 'A',
        recipientId: 'c',
      );
      await c.service.receive(first.packet, senderName: 'C');
      await expectLater(
        c.service.receive(second.packet, senderName: 'C'),
        throwsException,
      );
      expect(c.service.messages.single.packet.packetId, first.packet.packetId);
      expect(
        (await c.service.receive(first.packet, senderName: 'C')).ack,
        isNotNull,
      );
    },
  );

  test('pending outbox entries are not evicted to make room', () async {
    final (a, _) = await verifiedPair();
    a.messageLimit = 1;
    await a.init();
    final first = await a.service.queueText(
      text: 'Keep this',
      senderName: 'A',
      recipientId: 'c',
    );
    await expectLater(
      a.service.queueText(text: 'Full', senderName: 'A', recipientId: 'c'),
      throwsException,
    );
    expect(a.service.messages.single.packet.packetId, first.packet.packetId);
  });

  test('attempt and sent status roll back after failed persistence', () async {
    final (a, _) = await verifiedPair();
    final m = await a.service.queueText(
      text: 'Retry',
      senderName: 'A',
      recipientId: 'c',
    );
    a.state.failWrites = true;
    await expectLater(
      a.service.prepareAttempt(m.packet.packetId),
      throwsStateError,
    );
    expect(m.attempts, 0);
    await expectLater(a.service.markSent(m.packet.packetId), throwsStateError);
    expect(m.status, MessageStatus.queued);
    a.state.failWrites = false;
    expect((await a.service.prepareAttempt(m.packet.packetId))!.retry, 0);
    await a.service.markSent(m.packet.packetId);
    expect(m.status, MessageStatus.sent);
  });

  test(
    'valid authenticated receipt persists delivered and stops further attempts',
    () async {
      final (a, c) = await verifiedPair();
      final m = await a.service.queueText(
        text: 'Receipt',
        senderName: 'A',
        recipientId: 'c',
      );
      final received = await c.service.receive(m.packet, senderName: 'C');
      final result = await a.service.receive(received.ack!, senderName: 'A');
      expect(result.deliveredId, m.packet.packetId);
      await a.service.markSent(
        m.packet.packetId,
      ); // Fast ACK must not be downgraded.
      expect(m.status, MessageStatus.delivered);
      await a.init();
      expect(a.service.messages.single.status, MessageStatus.delivered);
      expect(await a.service.prepareAttempt(m.packet.packetId), isNull);
    },
  );

  test(
    'legacy acknowledgement cannot change encrypted delivery state',
    () async {
      final (a, _) = await verifiedPair();
      final m = await a.service.queueText(
        text: 'Receipt',
        senderName: 'A',
        recipientId: 'c',
      );
      final legacy = MeshPacket.create(
        senderId: 'c',
        senderName: 'C',
        type: PacketType.ack,
        recipientId: 'a',
        content: m.packet.packetId,
      );
      await expectLater(
        a.service.receive(legacy, senderName: 'A'),
        throwsFormatException,
      );
      expect(m.status, MessageStatus.queued);
    },
  );

  test('old or future-dated messages are not acknowledged', () async {
    final (a, c) = await verifiedPair();
    final m = await a.service.queueText(
      text: 'Time window',
      senderName: 'A',
      recipientId: 'c',
    );
    c.now = a.now.add(const Duration(hours: 25));
    await expectLater(
      c.service.receive(m.packet, senderName: 'C'),
      throwsFormatException,
    );
    c.now = a.now.subtract(const Duration(minutes: 6));
    await expectLater(
      c.service.receive(m.packet, senderName: 'C'),
      throwsFormatException,
    );
    expect(c.state.value, isNull);
    a.now = a.now.add(const Duration(hours: 25));
    expect(await a.service.prepareAttempt(m.packet.packetId), isNull);
  });

  test(
    'forgetting a contact blocks queued ciphertext and clears display cache',
    () async {
      final (a, c) = await verifiedPair();
      final m = await a.service.queueText(
        text: 'Do not resend yet',
        senderName: 'A',
        recipientId: 'c',
      );
      await a.identities.removePeer('c');
      await a.service.refreshPlaintext();
      expect(m.decryptedText, isNull);
      await expectLater(
        a.service.prepareAttempt(m.packet.packetId),
        throwsException,
      );
      await a.trust(c);
      await a.service.refreshPlaintext();
      expect(m.decryptedText, 'Do not resend yet');
      expect(await a.service.prepareAttempt(m.packet.packetId), isNotNull);
    },
  );

  test(
    'corrupt state is preserved and does not reset the encrypted outbox',
    () async {
      final (a, _) = await verifiedPair();
      a.state.value = '{broken';
      await expectLater(a.init(), throwsFormatException);
      expect(a.state.value, '{broken');
      await expectLater(
        a.service.queueText(text: 'Blocked', senderName: 'A', recipientId: 'c'),
        throwsException,
      );
    },
  );

  test(
    'file store atomically writes and reads ciphertext state on this host',
    () async {
      final (a, _) = await verifiedPair();
      final directory = await Directory.systemTemp.createTemp(
        'rabta-e2ee-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/state.json';
      final service = SecureMessagingService(
        codec: a.codec,
        storage: FileSecureStateStorage(path),
      );
      await service.init();
      await service.queueText(
        text: 'Disk secret',
        senderName: 'A',
        recipientId: 'c',
      );
      expect(await File(path).readAsString(), isNot(contains('Disk secret')));
      expect(await File('$path.tmp').exists(), isFalse);
      final restarted = SecureMessagingService(
        codec: a.codec,
        storage: FileSecureStateStorage(path),
      );
      await restarted.init();
      expect(restarted.messages.single.displayContent, 'Disk secret');
    },
  );
}
