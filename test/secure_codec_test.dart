import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/models/mesh_models.dart';
import 'package:rabta_offline/security/identity.dart';
import 'package:rabta_offline/security/identity_store.dart';
import 'package:rabta_offline/security/secure_codec.dart';

import 'support/memory_secure_store.dart';

void main() {
  late IdentityStore alice;
  late IdentityStore bob;
  late MemorySecureStore aliceMemory;
  late SecureCodec aliceCodec;
  late SecureCodec bobCodec;

  Future<void> verify(IdentityStore local, IdentityStore remote) =>
      local.verify(
        remote.identity.publicBundle,
        expectedFingerprint: remote.identity.publicBundle.fingerprint,
      );

  MeshPacket text(String message, {String recipient = 'bob'}) =>
      MeshPacket.create(
        senderId: 'alice',
        senderName: 'Alice',
        type: PacketType.text,
        content: message,
        recipientId: recipient,
      );

  MeshPacket alterEnvelope(
    MeshPacket packet,
    void Function(Map<String, dynamic>) edit,
  ) {
    final content = jsonDecode(packet.content) as Map<String, dynamic>;
    edit(content);
    return packet.copyWith(content: jsonEncode(content));
  }

  MeshPacket alterHeader(MeshPacket packet, String field, Object value) =>
      MeshPacket.fromJson({...packet.toJson(), field: value});

  setUp(() async {
    aliceMemory = MemorySecureStore();
    alice = IdentityStore(aliceMemory);
    bob = IdentityStore(MemorySecureStore());
    await alice.init('alice');
    await bob.init('bob');
    await verify(alice, bob);
    await verify(bob, alice);
    aliceCodec = SecureCodec(alice);
    bobCodec = SecureCodec(bob);
  });

  test(
    'English and Urdu survive encryption, wire JSON and decryption',
    () async {
      for (final clear in [
        'Hello Bob!',
        'السلام علیکم! کیسے ہو؟',
        'Roman Urdu + English 🐢',
      ]) {
        final sealed = await aliceCodec.sealText(text(clear));
        final wire = MeshPacket.fromJson(
          jsonDecode(sealed.encode()) as Map<String, dynamic>,
        );
        expect(wire.type, PacketType.secureText);
        expect(await bobCodec.openText(wire), clear);
        expect(await aliceCodec.openText(wire), clear);
        expect(wire.encode(), isNot(contains(clear)));
        expect(wire.content, isNot(contains(base64Encode(utf8.encode(clear)))));
      }
    },
  );

  test(
    'a restarted sender opens its encrypted outbox with persistent keys',
    () async {
      final sealed = await aliceCodec.sealText(text('Saved while offline'));
      final persisted = sealed.encode();
      final restarted = IdentityStore(aliceMemory);
      await restarted.init('alice', identityExpected: true);
      final loaded = MeshPacket.fromJson(
        jsonDecode(persisted) as Map<String, dynamic>,
      );
      expect(
        await SecureCodec(restarted).openText(loaded),
        'Saved while offline',
      );
      expect(loaded.content, sealed.content);
    },
  );

  test('unverified recipients cannot be encrypted to', () async {
    await expectLater(
      aliceCodec.sealText(text('blocked', recipient: 'charlie')),
      throwsA(isA<SecureMessagingException>()),
    );
    await alice.removePeer('bob');
    await expectLater(
      aliceCodec.sealText(text('blocked')),
      throwsA(isA<SecureMessagingException>()),
    );
  });

  test('relays without endpoint keys cannot open encrypted messages', () async {
    final relay = IdentityStore(MemorySecureStore());
    await relay.init('relay');
    final sealed = await aliceCodec.sealText(text('Only endpoints read this'));
    await expectLater(
      SecureCodec(relay).openText(sealed),
      throwsA(isA<SecureMessagingException>()),
    );
  });

  test(
    'a different key with the same node id cannot decrypt old ciphertext',
    () async {
      final sealed = await aliceCodec.sealText(text('Original key only'));
      final replacement = IdentityStore(MemorySecureStore());
      await replacement.init('bob');
      await verify(replacement, alice);
      await expectLater(
        SecureCodec(replacement).openText(sealed),
        throwsA(isA<SecureMessagingException>()),
      );
    },
  );

  test('recipient rejects an unverified sender', () async {
    final sealed = await aliceCodec.sealText(text('Verify both ways'));
    await bob.removePeer('alice');
    await expectLater(
      bobCodec.openText(sealed),
      throwsA(isA<SecureMessagingException>()),
    );
  });

  test('immutable routing metadata is authenticated', () async {
    final sealed = await aliceCodec.sealText(text('Bound header'));
    for (final field in <String, Object>{
      'packetId': newUuid(),
      'senderName': 'Different name',
      'timestamp': sealed.timestamp + 1,
      'to': 'charlie',
      'senderId': 'charlie',
    }.entries) {
      await expectLater(
        bobCodec.openText(alterHeader(sealed, field.key, field.value)),
        throwsA(isA<SecureMessagingException>()),
        reason: field.key,
      );
    }
  });

  test(
    'ciphertext, tag, nonce, salt and signature changes are rejected',
    () async {
      final sealed = await aliceCodec.sealText(text('Authenticated data'));
      for (final field in ['ciphertext', 'tag', 'nonce', 'salt', 'signature']) {
        final changed = alterEnvelope(sealed, (envelope) {
          final bytes = base64Decode(envelope[field] as String);
          bytes[0] ^= 1;
          envelope[field] = base64Encode(bytes);
        });
        await expectLater(
          bobCodec.openText(changed),
          throwsA(isA<SecureMessagingException>()),
          reason: field,
        );
      }
    },
  );

  test(
    'relay hops and retry counters preserve ciphertext and authentication',
    () async {
      final sealed = await aliceCodec.sealText(text('A to relay to B'));
      final relayed = sealed.relayed()!.relayed()!.copyWith(retry: 3);
      expect(relayed.content, sealed.content);
      expect(relayed.relayed(), isNull);
      expect(await bobCodec.openText(relayed), 'A to relay to B');
      expect(
        await aliceCodec.envelopeDigest(relayed),
        await aliceCodec.envelopeDigest(sealed),
      );
    },
  );

  test('different encryptions get fresh salts and nonces', () async {
    final original = text('Same message');
    final first =
        jsonDecode((await aliceCodec.sealText(original)).content) as Map;
    final second =
        jsonDecode((await aliceCodec.sealText(original)).content) as Map;
    expect(first['salt'], isNot(second['salt']));
    expect(first['nonce'], isNot(second['nonce']));
    expect(first['ciphertext'], isNot(second['ciphertext']));
  });

  test(
    'receipt validates only for its exact intended outgoing message',
    () async {
      final first = await aliceCodec.sealText(text('First'));
      final second = await aliceCodec.sealText(text('Second'));
      final ack = await bobCodec.createAck(first, senderName: 'Bob');
      expect(aliceCodec.acknowledgementTarget(ack), first.packetId);
      expect(await aliceCodec.verifyAck(ack, first), isTrue);
      expect(await aliceCodec.verifyAck(ack, second), isFalse);
      expect(
        await aliceCodec.verifyAck(ack.relayed()!.copyWith(retry: 2), first),
        isTrue,
      );
    },
  );

  test(
    'receipt also binds encrypted content when a packet id is reused',
    () async {
      final original = text('Original text');
      final first = await aliceCodec.sealText(original);
      final different = await aliceCodec.sealText(
        original.copyWith(content: 'Different text'),
      );
      final ack = await bobCodec.createAck(first, senderName: 'Bob');
      expect(await aliceCodec.verifyAck(ack, different), isFalse);
    },
  );

  test('plain acknowledgements never confirm encrypted messages', () async {
    final sealed = await aliceCodec.sealText(text('Secure receipt required'));
    final legacy = MeshPacket.create(
      senderId: 'bob',
      senderName: 'Bob',
      type: PacketType.ack,
      recipientId: 'alice',
      content: sealed.packetId,
    );
    expect(await aliceCodec.verifyAck(legacy, sealed), isFalse);
  });

  test(
    'modified receipt signatures and immutable receipt headers are rejected',
    () async {
      final sealed = await aliceCodec.sealText(text('Receipt test'));
      final ack = await bobCodec.createAck(sealed, senderName: 'Bob');
      final changed = alterEnvelope(ack, (envelope) {
        final bytes = base64Decode(envelope['signature'] as String);
        bytes[0] ^= 1;
        envelope['signature'] = base64Encode(bytes);
      });
      expect(await aliceCodec.verifyAck(changed, sealed), isFalse);
      expect(
        await aliceCodec.verifyAck(
          alterHeader(ack, 'senderName', 'Changed'),
          sealed,
        ),
        isFalse,
      );
      expect(
        await aliceCodec.verifyAck(
          alterHeader(ack, 'senderId', 'relay'),
          sealed,
        ),
        isFalse,
      );
    },
  );

  test('invalid messages cannot be acknowledged', () async {
    final sealed = await aliceCodec.sealText(text('Persist first'));
    final changed = alterHeader(sealed, 'senderName', 'Changed');
    await expectLater(
      bobCodec.createAck(changed, senderName: 'Bob'),
      throwsA(isA<SecureMessagingException>()),
    );
    await expectLater(
      aliceCodec.createAck(sealed, senderName: 'Alice'),
      throwsA(isA<SecureMessagingException>()),
    );
  });

  test(
    'duplicate retry may produce a new valid receipt for the same envelope',
    () async {
      final sealed = await aliceCodec.sealText(text('Lost receipt retry'));
      final first = await bobCodec.createAck(sealed, senderName: 'Bob');
      final second = await bobCodec.createAck(
        sealed.copyWith(retry: 1),
        senderName: 'Bob',
      );
      expect(first.packetId, isNot(second.packetId));
      expect(await aliceCodec.verifyAck(first, sealed), isTrue);
      expect(await aliceCodec.verifyAck(second, sealed), isTrue);
    },
  );

  test(
    'unknown versions, extra fields, malformed and oversized envelopes fail',
    () async {
      final sealed = await aliceCodec.sealText(text('Validate envelopes'));
      for (final invalid in [
        alterEnvelope(sealed, (j) => j['v'] = 2),
        alterEnvelope(sealed, (j) => j['extra'] = true),
        alterEnvelope(sealed, (j) => j['nonce'] = 'bad'),
        sealed.copyWith(content: 'not json'),
        sealed.copyWith(content: 'x' * (SecureCodec.maxEnvelopeLength + 1)),
      ]) {
        await expectLater(bobCodec.openText(invalid), throwsFormatException);
      }
    },
  );

  test(
    'UTF8 message limits retain 4000 Urdu characters within radio budget',
    () async {
      final sealed = await aliceCodec.sealText(text('ا' * 4000));
      expect(await bobCodec.openText(sealed), 'ا' * 4000);
      expect(utf8.encode(sealed.encode()).length, lessThan(32 * 1024));
      await expectLater(
        aliceCodec.sealText(text('a' * 4001)),
        throwsA(isA<SecureMessagingException>()),
      );
    },
  );
}
