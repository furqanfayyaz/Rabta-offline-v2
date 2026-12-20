import 'package:rabta_offline/security/identity_store.dart';
import 'package:rabta_offline/security/secure_codec.dart';
import 'package:rabta_offline/security/secure_messaging.dart';

import 'memory_secure_store.dart';

class MemoryMessageState implements SecureStateStorage {
  String? value;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    if (failWrites) throw StateError('Simulated disk failure');
    writes++;
    this.value = value;
  }
}

class SecureTestContext {
  SecureTestContext(this.name);
  final String name;
  final keys = MemorySecureStore();
  final state = MemoryMessageState();
  late IdentityStore identities;
  late SecureCodec codec;
  late SecureMessagingService service;
  DateTime now = DateTime.now();
  int messageLimit = 300;
  int receiptLimit = 3000;

  Future<void> init() async {
    identities = IdentityStore(keys);
    await identities.init(name, identityExpected: keys.values.isNotEmpty);
    codec = SecureCodec(identities);
    service = SecureMessagingService(
      codec: codec,
      storage: state,
      clock: () => now,
      messageLimit: messageLimit,
      receiptLimit: receiptLimit,
    );
    await service.init();
  }

  Future<void> trust(SecureTestContext other) => identities.verify(
    other.identities.identity.publicBundle,
    expectedFingerprint: other.identities.identity.publicBundle.fingerprint,
  );
}

Future<(SecureTestContext, SecureTestContext)> verifiedPair() async {
  final a = SecureTestContext('a');
  final c = SecureTestContext('c');
  await a.init();
  await c.init();
  await a.trust(c);
  await c.trust(a);
  return (a, c);
}
