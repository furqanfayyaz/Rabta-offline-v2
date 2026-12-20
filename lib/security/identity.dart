import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Errors shown to the user never include private keys or message content.
class SecureMessagingException implements Exception {
  const SecureMessagingException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// An offline identity card. Importing a card does not establish trust.
/// Compare [fingerprint] with its owner over an independent, trusted channel.
class IdentityBundle {
  IdentityBundle._(
    this.nodeId,
    this.agreementKey,
    this.signingKey,
    this.fingerprint,
  );

  static const int version = 1;
  static const int maxEncodedLength = 2048;
  static final RegExp _nodePattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  final String nodeId;
  final SimplePublicKey agreementKey;
  final SimplePublicKey signingKey;
  final String fingerprint;

  String get displayFingerprint => RegExp(
    r'.{4}',
  ).allMatches(fingerprint.toUpperCase()).map((m) => m.group(0)).join(' ');

  static Future<IdentityBundle> fromKeys({
    required String nodeId,
    required SimplePublicKey agreementKey,
    required SimplePublicKey signingKey,
  }) async {
    if (!_nodePattern.hasMatch(nodeId) ||
        agreementKey.type != KeyPairType.x25519 ||
        signingKey.type != KeyPairType.ed25519 ||
        agreementKey.bytes.length != 32 ||
        signingKey.bytes.length != 32) {
      throw const FormatException('Invalid identity card');
    }
    final agreement = SimplePublicKey(
      List<int>.unmodifiable(agreementKey.bytes),
      type: KeyPairType.x25519,
    );
    final signing = SimplePublicKey(
      List<int>.unmodifiable(signingKey.bytes),
      type: KeyPairType.ed25519,
    );
    final digest = await Sha256().hash(
      utf8.encode(
        jsonEncode([
          'rabta-identity',
          version,
          nodeId,
          base64Encode(agreement.bytes),
          base64Encode(signing.bytes),
        ]),
      ),
    );
    final fingerprint = digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return IdentityBundle._(nodeId, agreement, signing, fingerprint);
  }

  Map<String, dynamic> toJson() => {
    'v': version,
    'nodeId': nodeId,
    'agreementKey': base64Encode(agreementKey.bytes),
    'signingKey': base64Encode(signingKey.bytes),
  };

  String encode() => jsonEncode(toJson());

  static Future<IdentityBundle> decode(String encoded) async {
    if (encoded.length > maxEncodedLength) {
      throw const FormatException('Identity card is too large');
    }
    final decoded = jsonDecode(encoded);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid identity card');
    }
    return fromJson(decoded);
  }

  static Future<IdentityBundle> fromJson(Map<String, dynamic> json) async {
    if (json.length != 4 ||
        json['v'] is! int ||
        json['v'] != version ||
        json['nodeId'] is! String ||
        json['agreementKey'] is! String ||
        json['signingKey'] is! String) {
      throw const FormatException('Invalid or unsupported identity card');
    }
    return fromKeys(
      nodeId: json['nodeId'] as String,
      agreementKey: SimplePublicKey(
        decodeFixedBytes(json['agreementKey'], 32),
        type: KeyPairType.x25519,
      ),
      signingKey: SimplePublicKey(
        decodeFixedBytes(json['signingKey'], 32),
        type: KeyPairType.ed25519,
      ),
    );
  }
}

/// The private half of an identity. Only [publicBundle] may be shared.
class LocalIdentity {
  LocalIdentity._(
    this.publicBundle,
    this.agreementKeyPair,
    this.signingKeyPair,
  );

  final IdentityBundle publicBundle;
  final SimpleKeyPair agreementKeyPair;
  final SimpleKeyPair signingKeyPair;

  String get nodeId => publicBundle.nodeId;

  static Future<LocalIdentity> generate(String nodeId) async {
    final agreement = await X25519().newKeyPair();
    final signing = await Ed25519().newKeyPair();
    final bundle = await IdentityBundle.fromKeys(
      nodeId: nodeId,
      agreementKey: await agreement.extractPublicKey(),
      signingKey: await signing.extractPublicKey(),
    );
    return LocalIdentity._(bundle, agreement, signing);
  }

  /// Store this only through the platform secure-storage adapter.
  Future<Map<String, dynamic>> toSecretJson() async => {
    'v': 1,
    'nodeId': nodeId,
    'agreementPrivate': base64Encode(
      await agreementKeyPair.extractPrivateKeyBytes(),
    ),
    'signingPrivate': base64Encode(
      await signingKeyPair.extractPrivateKeyBytes(),
    ),
  };

  static Future<LocalIdentity> fromSecretJson(Map<String, dynamic> json) async {
    if (json.length != 4 ||
        json['v'] is! int ||
        json['v'] != 1 ||
        json['nodeId'] is! String) {
      throw const FormatException('Invalid stored identity');
    }
    // Recompute public keys from the private seeds using the library. Do not
    // accept independently stored public keys that could disagree with them.
    final agreement = await X25519().newKeyPairFromSeed(
      decodeFixedBytes(json['agreementPrivate'], 32),
    );
    final signing = await Ed25519().newKeyPairFromSeed(
      decodeFixedBytes(json['signingPrivate'], 32),
    );
    final bundle = await IdentityBundle.fromKeys(
      nodeId: json['nodeId'] as String,
      agreementKey: await agreement.extractPublicKey(),
      signingKey: await signing.extractPublicKey(),
    );
    return LocalIdentity._(bundle, agreement, signing);
  }
}

/// Strict, bounded, canonical Base64 prevents alternate wire representations.
List<int> decodeFixedBytes(Object? encoded, int length) {
  if (encoded is! String || encoded.length != ((length + 2) ~/ 3) * 4) {
    throw const FormatException('Invalid encoded field');
  }
  final bytes = base64Decode(encoded);
  if (bytes.length != length || base64Encode(bytes) != encoded) {
    throw const FormatException('Invalid encoded field');
  }
  return bytes;
}

String normalizeFingerprint(String value) =>
    value.replaceAll(RegExp(r'[\s:-]'), '').toLowerCase();
