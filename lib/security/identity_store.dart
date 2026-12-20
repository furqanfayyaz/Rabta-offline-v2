import 'dart:convert';

import 'identity.dart';

/// The production implementation must protect values with OS secure storage.
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Persistent local keys and explicitly verified remote public keys.
///
/// A single secure record keeps these together. Writes are serialized, and
/// in-memory state changes only after a successful write. Corruption, missing
/// previously-created keys, and storage failures never generate replacement
/// identities silently.
class IdentityStore {
  IdentityStore(this._storage);

  static const String storageKey = 'rabta.identity.v1';
  static const int maxPeers = 500;
  static const int _maxStoredLength = 1024 * 1024;

  final SecureKeyValueStore _storage;
  LocalIdentity? _identity;
  Map<String, dynamic>? _localJson;
  Map<String, IdentityBundle> _peers = {};
  Future<void> _writeQueue = Future<void>.value();

  LocalIdentity get identity =>
      _identity ??
      (throw const SecureMessagingException('Identity is unavailable.'));

  IdentityBundle? verifiedPeer(String nodeId) => _peers[nodeId];

  List<IdentityBundle> get verifiedPeers => List.unmodifiable(_peers.values);

  Future<void> init(String nodeId, {bool identityExpected = false}) =>
      _serialized(() async {
        if (_identity != null) {
          if (identity.nodeId != nodeId) {
            throw const SecureMessagingException(
              'The local identity has changed.',
            );
          }
          return;
        }
        final raw = await _storage.read(storageKey);
        if (raw == null) {
          if (identityExpected) {
            throw const SecureMessagingException(
              'Private identity keys are missing. Secure messaging is locked.',
            );
          }
          final generated = await LocalIdentity.generate(nodeId);
          final localJson = await generated.toSecretJson();
          await _storage.write(storageKey, _encode(localJson, const {}));
          _identity = generated;
          _localJson = localJson;
          return;
        }
        if (raw.length > _maxStoredLength) {
          throw const FormatException('Stored identity is too large');
        }
        final json = jsonDecode(raw);
        if (json is! Map<String, dynamic> ||
            json.length != 3 ||
            json['v'] is! int ||
            json['v'] != 1 ||
            json['local'] is! Map<String, dynamic> ||
            json['peers'] is! List ||
            (json['peers'] as List).length > maxPeers) {
          throw const FormatException('Invalid stored identity');
        }
        final localJson = json['local'] as Map<String, dynamic>;
        final local = await LocalIdentity.fromSecretJson(localJson);
        if (local.nodeId != nodeId) {
          throw const SecureMessagingException(
            'Stored keys belong to a different local identity.',
          );
        }
        final peers = <String, IdentityBundle>{};
        for (final encoded in json['peers'] as List) {
          if (encoded is! Map<String, dynamic>) {
            throw const FormatException('Invalid stored contact');
          }
          final peer = await IdentityBundle.fromJson(encoded);
          if (peer.nodeId == nodeId || peers.containsKey(peer.nodeId)) {
            throw const FormatException('Invalid stored contact');
          }
          peers[peer.nodeId] = peer;
        }
        _identity = local;
        _localJson = localJson;
        _peers = peers;
      });

  /// Call only after the user independently compares the FULL fingerprint.
  /// Supplying the card's own fingerprint without comparison establishes no
  /// person-to-key authentication; the UI must explain this to the user.
  Future<void> verify(
    IdentityBundle bundle, {
    required String expectedFingerprint,
  }) => _serialized(() async {
    final local = identity;
    if (bundle.nodeId == local.nodeId) {
      throw const SecureMessagingException('This is your own identity card.');
    }
    final expected = normalizeFingerprint(expectedFingerprint);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expected) ||
        expected != bundle.fingerprint) {
      throw const SecureMessagingException(
        'The full fingerprints do not match.',
      );
    }
    final existing = _peers[bundle.nodeId];
    if (existing != null && existing.fingerprint != bundle.fingerprint) {
      throw const SecureMessagingException(
        'This contact has different keys. Forget the old verification, '
        'then verify the new identity in person.',
      );
    }
    if (existing == null && _peers.length >= maxPeers) {
      throw const SecureMessagingException(
        'The verified-contact limit was reached.',
      );
    }
    final updated = {..._peers, bundle.nodeId: bundle};
    await _storage.write(storageKey, _encode(_localJson!, updated));
    _peers = updated;
  });

  Future<void> removePeer(String nodeId) => _serialized(() async {
    identity; // Require initialized, usable local keys.
    final updated = {..._peers}..remove(nodeId);
    await _storage.write(storageKey, _encode(_localJson!, updated));
    _peers = updated;
  });

  String _encode(
    Map<String, dynamic> local,
    Map<String, IdentityBundle> peers,
  ) => jsonEncode({
    'v': 1,
    'local': local,
    'peers': peers.values.map((p) => p.toJson()).toList(),
  });

  Future<void> _serialized(Future<void> Function() action) {
    final operation = _writeQueue.then((_) => action());
    // A failed operation is returned to its caller but does not poison the
    // queue. Its tentative changes were never published to in-memory state.
    _writeQueue = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }
}
