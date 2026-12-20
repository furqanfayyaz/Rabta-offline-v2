import 'package:rabta_offline/security/identity_store.dart';

/// Test double only. Production uses FlutterSecureKeyValueStore.
class MemorySecureStore implements SecureKeyValueStore {
  final Map<String, String> values = {};
  bool failReads = false;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> read(String key) async {
    if (failReads) throw StateError('Simulated storage failure');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('Simulated storage failure');
    writes++;
    values[key] = value;
  }
}
