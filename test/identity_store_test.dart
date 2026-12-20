import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/security/identity.dart';
import 'package:rabta_offline/security/identity_store.dart';

import 'support/memory_secure_store.dart';

void main() {
  late MemorySecureStore memory;
  late IdentityStore alice;
  late IdentityBundle bob;

  setUp(() async {
    memory = MemorySecureStore();
    alice = IdentityStore(memory);
    await alice.init('alice');
    bob = (await LocalIdentity.generate('bob')).publicBundle;
  });

  test('public identity card round trips without private material', () async {
    final identity = alice.identity;
    final encoded = identity.publicBundle.encode();
    final restored = await IdentityBundle.decode(encoded);
    expect(restored.nodeId, 'alice');
    expect(restored.fingerprint, identity.publicBundle.fingerprint);
    expect(restored.fingerprint.length, 64);
    final secrets = await identity.toSecretJson();
    expect(encoded, isNot(contains(secrets['agreementPrivate'] as String)));
    expect(encoded, isNot(contains(secrets['signingPrivate'] as String)));
    expect(
      (jsonDecode(encoded) as Map).keys,
      unorderedEquals(['v', 'nodeId', 'agreementKey', 'signingKey']),
    );
  });

  test('local identity and verification pins survive a restart', () async {
    expect(alice.verifiedPeer('bob'), isNull);
    await alice.verify(bob, expectedFingerprint: bob.displayFingerprint);
    final restarted = IdentityStore(memory);
    await restarted.init('alice', identityExpected: true);
    expect(
      restarted.identity.publicBundle.fingerprint,
      alice.identity.publicBundle.fingerprint,
    );
    expect(restarted.verifiedPeer('bob')?.fingerprint, bob.fingerprint);
  });

  test('fingerprint comparison requires all 64 hex digits', () async {
    for (final value in [bob.fingerprint.substring(0, 16), '0' * 64, '']) {
      await expectLater(
        alice.verify(bob, expectedFingerprint: value),
        throwsA(isA<SecureMessagingException>()),
      );
    }
    expect(alice.verifiedPeer('bob'), isNull);
  });

  test(
    'a changed pinned key requires explicit removal and new verification',
    () async {
      await alice.verify(bob, expectedFingerprint: bob.fingerprint);
      final changed = (await LocalIdentity.generate('bob')).publicBundle;
      final before = memory.values[IdentityStore.storageKey];
      await expectLater(
        alice.verify(changed, expectedFingerprint: changed.fingerprint),
        throwsA(isA<SecureMessagingException>()),
      );
      expect(memory.values[IdentityStore.storageKey], before);
      expect(alice.verifiedPeer('bob')?.fingerprint, bob.fingerprint);
      await alice.removePeer('bob');
      await alice.verify(changed, expectedFingerprint: changed.fingerprint);
      expect(alice.verifiedPeer('bob')?.fingerprint, changed.fingerprint);
    },
  );

  test(
    'a failed verification write is not published and the queue recovers',
    () async {
      memory.failWrites = true;
      await expectLater(
        alice.verify(bob, expectedFingerprint: bob.fingerprint),
        throwsStateError,
      );
      expect(alice.verifiedPeer('bob'), isNull);
      memory.failWrites = false;
      await alice.verify(bob, expectedFingerprint: bob.fingerprint);
      expect(alice.verifiedPeer('bob')?.fingerprint, bob.fingerprint);
    },
  );

  test('a failed removal does not remove the verified key in memory', () async {
    await alice.verify(bob, expectedFingerprint: bob.fingerprint);
    memory.failWrites = true;
    await expectLater(alice.removePeer('bob'), throwsStateError);
    expect(alice.verifiedPeer('bob')?.fingerprint, bob.fingerprint);
  });

  test('concurrent verification writes preserve both contacts', () async {
    final charlie = (await LocalIdentity.generate('charlie')).publicBundle;
    await Future.wait([
      alice.verify(bob, expectedFingerprint: bob.fingerprint),
      alice.verify(charlie, expectedFingerprint: charlie.fingerprint),
    ]);
    final restarted = IdentityStore(memory);
    await restarted.init('alice');
    expect(
      restarted.verifiedPeers.map((p) => p.nodeId),
      unorderedEquals(['bob', 'charlie']),
    );
  });

  test(
    'missing expected keys lock secure messaging instead of regenerating',
    () async {
      final empty = MemorySecureStore();
      final store = IdentityStore(empty);
      await expectLater(
        store.init('alice', identityExpected: true),
        throwsA(isA<SecureMessagingException>()),
      );
      expect(empty.writes, 0);
      expect(() => store.identity, throwsA(isA<SecureMessagingException>()));
    },
  );

  test('corrupt identity storage is preserved and not replaced', () async {
    memory.values[IdentityStore.storageKey] = '{corrupt';
    final writes = memory.writes;
    final restarted = IdentityStore(memory);
    await expectLater(restarted.init('alice'), throwsFormatException);
    expect(memory.writes, writes);
    expect(memory.values[IdentityStore.storageKey], '{corrupt');
  });

  test('storage read failures never generate keys', () async {
    memory.failReads = true;
    final writes = memory.writes;
    await expectLater(IdentityStore(memory).init('alice'), throwsStateError);
    expect(memory.writes, writes);
  });

  test('stored keys cannot be silently attached to another node id', () async {
    final writes = memory.writes;
    await expectLater(
      IdentityStore(memory).init('someone-else'),
      throwsA(isA<SecureMessagingException>()),
    );
    expect(memory.writes, writes);
  });

  test('self verification is rejected', () async {
    final own = alice.identity.publicBundle;
    await expectLater(
      alice.verify(own, expectedFingerprint: own.fingerprint),
      throwsA(isA<SecureMessagingException>()),
    );
  });

  test(
    'identity card version, sizes and exact field set are validated',
    () async {
      final valid = bob.toJson();
      for (final candidate in [
        {...valid, 'v': 2},
        {...valid, 'nodeId': ''},
        {
          ...valid,
          'agreementKey': base64Encode([1, 2, 3]),
        },
        {...valid, 'extra': true},
      ]) {
        await expectLater(
          IdentityBundle.decode(jsonEncode(candidate)),
          throwsFormatException,
        );
      }
      await expectLater(
        IdentityBundle.decode('x' * 2049),
        throwsFormatException,
      );
    },
  );
}
