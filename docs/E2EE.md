# Direct text encryption prototype

This branch adds experimental end-to-end encryption for **direct text**. It
uses the existing mesh transport and established cryptographic libraries. The
message framing, offline identity workflow, persistence and receipt handling
are application code; this is not an independently audited messaging protocol.

**Verification status (2026-12-20): 75/75 automated Flutter tests passed locally**
with exit code 0 on Flutter 3.47.9 / Dart 3.13.7, with coverage collected.
`flutter analyze --no-pub` also passed with **no issues found**, exit code 0.
Dependency resolution and `flutter pub get --offline` plugin generation
completed. The APK was not built locally; the draft PR's Actions build result
is pending. No physical Android device, real-radio relay or native platform
secure-storage behavior has been verified for this prototype. See
[DEVICE-TESTS.md](DEVICE-TESTS.md).

## What is protected

New direct text is encrypted before it enters the persistent outbox or the
transport. Intermediate phones forward the encrypted envelope without the
endpoint keys. A receiving endpoint authenticates the sender's verified key,
decrypts the message, persists the ciphertext and duplicate record, and then
creates a signed delivery receipt. The sender accepts that receipt only for
the exact pending message and its original verified recipient.

| Feature | Behavior in this prototype |
| --- | --- |
| Direct text | Requires an explicitly verified contact; encrypted and signed |
| Secure receipt | Signed by the recipient; binds the original message ID and ciphertext digest |
| Relaying | Forward and hold opaque secure text and secure receipts |
| Outbox | Ciphertext persisted before sending; retries reuse the saved envelope |
| Received secure history | Ciphertext persisted; decrypted text is a memory-only display cache |
| Peer identity | Public keys and node ID verified through an independent in-person fingerprint comparison |
| Voice, open frequency and SOS | Existing unencrypted behavior; clearly labeled in the UI |
| Legacy direct text history | Retained and labeled unencrypted; old pending text is not silently resent |

This does not encrypt the complete legacy history database or recorded audio.
It does not hide who is communicating, traffic timing or message lengths.

## Libraries and identity lifecycle

The dependency versions are pinned in [pubspec.yaml](../pubspec.yaml):

- [`cryptography` 2.9.0](https://pub.dev/packages/cryptography/versions/2.9.0)
  supplies X25519, HKDF-SHA256, AES-256-GCM, Ed25519 and SHA-256.
- [`flutter_secure_storage` 10.3.4](https://pub.dev/packages/flutter_secure_storage/versions/10.3.4)
  supplies the platform-backed storage adapter for private identity keys and
  verified public-key pins. The adapter uses a dedicated namespace and
  `resetOnError: false`.

On first use, [IdentityStore](../lib/security/identity_store.dart) creates a
persistent X25519 agreement key pair and Ed25519 signing key pair. Their
private seed material and the explicitly verified contact bundles are stored
together through the secure-storage adapter. The public identity export
contains the protocol version, node ID and two public keys; it never exports
private keys. A SHA-256 fingerprint covers a deterministic representation of
the public bundle including its node ID.

The local app saves a separate marker that an identity has been created. A
missing expected identity, corrupt secure record or platform storage error
locks encrypted messaging instead of silently making replacement keys.
Clearing app data or reinstalling may create a new identity, which contacts
must verify again in person. There is no account-based key recovery or backup
workflow in this prototype.

Secure storage protects the serialized keys at rest. The implementation loads
private keys into Dart memory to perform cryptographic operations. It does
not claim non-exportable hardware-backed signing/agreement keys or guaranteed
memory zeroization. Android backup is disabled in the application manifest;
actual backup/restore and device-transfer behavior still needs device testing.

## Offline verification workflow

Both endpoints need to complete this workflow. Relay phones do not need to
verify either endpoint to forward an opaque secure packet.

1. Install this prototype on all participating phones, including relays.
2. Discover the intended contact and select its chip in **Walkie**.
3. Open **Verify text identities** using the shield icon or **Verify contact**.
4. On the other phone, choose **Copy public identity**. Transfer that public
   bundle through an offline mechanism and paste it into the selected
   contact's verification screen.
5. Choose **Inspect identity**. The app checks that the bundle belongs to the
   selected node and shows its full fingerprint. Inspection alone grants no
   trust and does not enable sending.
6. Read the fingerprint shown under **My public identity** on the other
   person's phone. Independently enter all 64 hexadecimal characters on this
   phone; spaces and uppercase letters are accepted. Do not copy the value
   from the imported bundle displayed on this same phone.
7. Confirm the in-person comparison and choose **Verify and save identity**.
8. Repeat in the other direction. Both users must independently associate
   their contact with the correct public keys.

The verification input is never prefilled. A different key for an already
verified node is rejected. To intentionally replace a contact identity, use
**Forget verified identity**, confirm the consequences, then repeat the
in-person verification of the new bundle. Pending messages encrypted to the
old key do not silently retarget themselves to the replacement key. Forgetting
or changing a key can also make existing encrypted history unavailable.

The prototype uses public-bundle copy/paste and manual fingerprint comparison.
It does not include a QR scanner, an online key directory or automatic trust
based on a callsign or nearby discovery result.

## Packet and cryptographic boundaries

[SecureCodec](../lib/security/secure_codec.dart) introduces two distinct packet
types, `secureText` and `secureAck`, rather than disguising ciphertext as a
legacy plaintext message.

For a direct text message, the codec uses the local X25519 private key and the
verified recipient's X25519 public key to establish the shared secret. HKDF
derives a 32-byte encryption key using a fresh 32-byte random per-message salt
and a context that binds the direction, identities and immutable packet
header. The library generates the AES-GCM nonce. AES-256-GCM protects the text
and authenticates the header as associated data. Ed25519 signs the canonical
header and the encrypted envelope fields. The receiving endpoint verifies
the signature against the pinned sender key before decrypting.

The authenticated header contains:

- Protocol identifier, version, algorithm suite and packet type.
- Packet ID, sender node ID and recipient node ID.
- Sender name and original timestamp.
- Sender and recipient identity fingerprints.

Canonical JSON arrays define the signed and derived-key contexts. Wire
envelopes enforce supported versions, expected field counts, bounded lengths
and canonical Base64. Unknown versions and malformed envelopes fail closed.
There is no plaintext fallback when verification or decryption fails.

`ttl`, `hopCount` and `retry` are outside end-to-end authentication because the
transport changes them while forwarding or retrying. They govern best-effort
routing, not message authenticity. Honest forwarding retains the configured
three-link limit; this is not a cryptographic guarantee that an untrusted
relay cannot alter routing fields or discard traffic.

The following information remains visible: node IDs, sender name, packet
type, packet ID, timestamp, key fingerprints, envelope size, route counters,
and transmission timing. Secure receipts also expose the acknowledged
message ID and ciphertext digest. Receipts are authenticated but not encrypted.

## Relays, retries and delivery receipts

```mermaid
sequenceDiagram
    participant A as Sender
    participant R as Relay
    participant B as Recipient
    Note over A,B: Both endpoints verify identities offline
    A->>A: Encrypt and persist ciphertext
    A->>R: Secure text packet
    R->>R: Hold opaque envelope
    R->>B: Forward when a route is available
    B->>B: Authenticate, decrypt and persist
    B->>R: Signed receipt
    R->>A: Forward receipt
    A->>A: Verify recipient and message digest
    Note over A: Mark Delivered
```

This diagram describes the implemented application flow; it is not evidence
of a real-device run.

[MeshService](../lib/services/mesh_service.dart) handles secure packets before
the legacy receive path. At the intended endpoint, even a duplicate is
authenticated before the app reissues a receipt. An invalid first arrival
therefore cannot establish an accepted-message record. At a relay, the
encrypted content stays unchanged while the hop fields are adjusted.

The sender encrypts only once. Every retry uses the original ciphertext,
salt, nonce, tag and signature; the persisted attempt counter provides the
new transport duplicate key. A lost receipt therefore triggers another
authenticated receipt without displaying the message twice. Secure text and
receipts can be held by relays, but relay caches remain bounded and in memory.
Restarting a relay loses its held packets. The sender's durable outbox and
the recipient's durable duplicate ledger handle the endpoint restart cases.

The original retry window remains 24 hours. Endpoints reject secure packets
older than that window and packets more than five minutes in the future, so
reasonably synchronized phone clocks are required. Relay retention for SOS
remains one hour; the other carried packet types use the existing 24-hour
retention policy. Retention is best effort and does not promise delivery.

| Label | Meaning |
| --- | --- |
| Saved, waiting for a connection | Encrypted packet has been durably queued; no successful handoff is recorded |
| Sent, not yet confirmed | The transport handed the packet to at least one neighbor; recipient delivery is still unconfirmed |
| Delivered · authenticated receipt | The sender validated the intended recipient's signature, original message ID and exact envelope digest |

An acknowledgement packet from the legacy protocol cannot mark secure text
as delivered or evict secure content from a relay cache. A secure receipt
does not authorize a relay to delete other secure packets either: the relay
does not perform endpoint trust decisions.

## Persistence and bounded state

[SecureMessagingService](../lib/security/secure_messaging.dart) owns a separate
secure message snapshot, `rabta_secure_messages_v1.json`. It includes encrypted
outgoing and incoming message packets, delivery status, retry state and
duplicate records. The snapshot does not serialize `ChatMessage.decryptedText`
or secure-text transcript fields. The ordinary legacy history writer cannot
overwrite this secure state file.

State-changing operations are serialized. The filesystem adapter writes and
flushes a temporary file, then renames it into place. The receiver commits the
encrypted message and duplicate record together before issuing a receipt.
A failed save does not produce a successful receive result or delivery
acknowledgement. Platform-specific crash and power-loss behavior still needs
device verification.

The default secure history limit is 300 messages; the duplicate ledger limit
is 3,000 entries and the serialized state limit is 12 MiB. Nonexpired pending
outgoing messages are not silently discarded to make space for a new message.
When the bounded outbox or receipt store cannot accept a new entry, the
operation fails visibly rather than pretending it succeeded. Duplicate
records are keyed by sender ID and packet ID, with an envelope digest that
must match an already accepted packet.

The text codec permits at most 4,000 Dart string code units and 12,000 UTF-8
bytes per message. The current composer remains limited to 500 characters.
The secure envelope is capped at 24,576 characters and the mesh byte payload
at 32 KiB. These are application resource limits, not measured radio capacity.

## Upgrade behavior

All endpoints and relay phones participating in encrypted delivery must run
the updated packet parser. Older versions do not recognize the secure packet
types. New direct text sending requires verification and cannot be dispatched
through the old plaintext direct-text path. Upgraded recipients reject
incoming legacy direct text instead of silently treating it as encrypted.

Existing plaintext history remains readable and labeled unencrypted. Pending
legacy direct text is not retried after the upgrade. Its status instructs the
user to compose it again after verification, which creates a new encrypted
message. Voice, SOS, open-frequency messages and their existing receipt rules
remain outside the secure-text protocol.

## Practical limits

- **No forward secrecy or post-compromise recovery.** The identity agreement
  keys are persistent and there is no ratchet. Fresh salts and nonces do not
  make the protocol forward secret. Endpoint private-key compromise can
  expose previously captured traffic protected by those keys.
- **Endpoints remain trusted.** A compromised phone can access its displayed
  messages and in-process keys. This change does not protect against endpoint
  compromise, screenshots or a user sharing plaintext.
- **Availability is best effort.** Relays can fail, disappear, discard packets
  or exhaust bounded caches. The scheme authenticates delivery receipts but
  cannot force a route to deliver a message.
- **Routing is not anonymous.** Identifiers, metadata and traffic patterns are
  visible. Nearby peer discovery and callsigns are not cryptographically
  authenticated identities on their own.
- **The complete application is not encrypted.** Audio files, voice
  transcripts, legacy plaintext history, open-frequency traffic and SOS are
  outside this encryption scope.
- **No external audit or device assurance is claimed.** Automated tests
  demonstrate specific program behavior, not a security proof or real radio
  reliability. Native secure storage, Android backup behavior and real
  two/three-device operation require separately recorded evidence.

## Automated verification and CI

Run the actual Flutter project without editing its SDK or dependency
constraints:

```sh
flutter pub get
flutter analyze
flutter test --coverage
```

The recorded local execution on 2026-12-20 used
`flutter test --no-pub --coverage --reporter expanded` and completed **75/75
tests successfully, exit 0**, on Flutter 3.47.9 / Dart 3.13.7:

| Test group | Passed |
| --- | ---: |
| Identity lifecycle and verification | 13 |
| Envelope and receipt codec | 18 |
| Durable secure state | 15 |
| Mesh transport simulation | 8 |
| Identity verification widgets | 8 |
| Original and regression behavior | 13 |
| **Total** | **75** |

The suite covers identity persistence and verification, encryption round
trips, rejected invalid packets, receipt binding, retry/deduplication
behavior, transport simulation and the verification UI. See the `test/`
directory for the implemented cases. These are simulated application
checks; they do not exercise real Nearby Connections radios or Android's
native secure-storage implementation. Coverage was collected, but no
coverage percentage is claimed here.

The full suite passed again after the analyzer style fixes. The final
`flutter analyze --no-pub` run reported **no issues found**, exit 0. Dependency
resolution completed, and `flutter pub get --offline` generated the plugin
metadata used by these checks. These results used the project's actual SDK
and dependency constraints.

The GitHub workflow validates pull requests targeting `main`, then attempts
an Android debug build. PR builds omit the optional Whisper model download;
they can exercise text and voice transport but need a model-equipped build
for transcription testing. A draft PR or a passing unit-test run is not
physical-device verification.

## Portfolio explanation

> I implemented an experimental end-to-end encrypted direct-text layer for
> an offline Android mesh application. I integrated established libraries
> for X25519 key agreement, HKDF, authenticated encryption and signatures,
> and added an offline public-key verification workflow. The design keeps
> encrypted payloads separate from mutable routing fields so intermediate
> phones can relay messages without endpoint keys. I also implemented durable
> ciphertext queues, duplicate handling and recipient-authenticated delivery
> receipts, with automated tests for normal delivery and failure handling.
> The project documents its static-key and metadata limitations and keeps
> automated validation separate from physical-device evidence.

When presenting the project, append the actual test count, CI link, commit
and device-test results only after collecting them. Do not describe it as a
production-audited messenger or a forward-secret protocol.

### Source map

| Concern | Implementation |
| --- | --- |
| Public identity and private-key reconstruction | [identity.dart](../lib/security/identity.dart) |
| Persistent keys and verification pins | [identity_store.dart](../lib/security/identity_store.dart) |
| Platform secure storage | [secure_key_value_store.dart](../lib/services/secure_key_value_store.dart) |
| Envelope and receipt codec | [secure_codec.dart](../lib/security/secure_codec.dart) |
| Durable queue and duplicate ledger | [secure_messaging.dart](../lib/security/secure_messaging.dart) |
| Wire routing and legacy separation | [mesh_service.dart](../lib/services/mesh_service.dart) |
| Application integration | [app_controller.dart](../lib/app_controller.dart) |
| Verification UI | [identity_screen.dart](../lib/screens/identity_screen.dart) |
