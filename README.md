# RabtaOffline v2

<img src="assets/branding/rabta_logo.png" alt="RabtaOffline logo" width="96" />

Offline mesh walkie-talkie and emergency messenger (Flutter, Android only).

The emerald R/chat emblem appears in the Android launcher, onboarding screen
and app header. Android adaptive and legacy launcher resources use the same
source artwork. Actual launcher appearance still needs device verification.

## Experimental encrypted direct text

This branch adds end-to-end encrypted direct **text**, offline public-key
verification and recipient-authenticated delivery receipts. Intermediate
phones relay ciphertext, and the sender retains a persistent encrypted outbox.
Both endpoints must verify each other's full fingerprint in person before
exchanging secure text. All participating phones, including relays, must run
this updated version.

Voice, open-frequency messages, SOS and legacy plaintext history remain
outside this encryption scope. There is no silent plaintext fallback and no
forward secrecy. This is an experimental library-based implementation, not an
independently audited secure messenger.

Read the [implementation and portfolio explanation](docs/E2EE.md) and the
[unverified Android device test procedure](docs/DEVICE-TESTS.md). Physical-device
verification is **not claimed**.

## What is new in v2

- **Direct messages** to one person, next to the **open frequency** (everyone). Direct text in this prototype requires offline identity verification and uses E2EE. Voice remains unencrypted.
- **Saved, then sent**: every message is stored first. If nobody is connected it waits and goes out automatically when a phone connects. Direct messages are re-sent until the recipient confirms (Delivered). SOS works the same way.
- **Phones in between hold messages** for people who are not in range yet and hand them over when they meet.
- **Voice to text on the receiving phone**, offline (Whisper model). Urdu and Hindi script is shown in Roman letters as well.
- **Same Wi-Fi, no internet**: Nearby Connections uses a shared Wi-Fi network automatically when both phones are on it. The Radar screen shows whether the phone is on Wi-Fi.

## Update an existing project (PowerShell)

Save `rabta_offline_v2.zip` to Downloads. This overwrites the files in the zip, so keep a copy of anything you edited.

```powershell
Set-Location D:\
Expand-Archive -Path "$env:USERPROFILE\Downloads\rabta_offline_v2.zip" -DestinationPath D:\ -Force
Set-Location D:\rabta_offline

# One-time: download the speech model into assets\whisper (about 160 MB)
powershell -ExecutionPolicy Bypass -File scripts\fetch_whisper_model.ps1
#   weak phone?  add: -Model tiny      most accurate: -Model small (needs a strong phone)

flutter clean
flutter pub get
flutter analyze
flutter build apk --debug --target-platform android-arm64
```

APK: `D:\rabta_offline\build\app\outputs\flutter-apk\app-debug.apk`

`--target-platform android-arm64` keeps the APK smaller and fits almost every phone from the last several years. Skip it only for an old 32-bit phone.

The app also works without the model (build without running the fetch script); voice notes just cannot be transcribed.

## How to use it

- **Open frequency** chip: everyone on the mesh hears you. Tap a person's chip to select direct messaging. The push-to-talk button and the text box then target that person; voice remains unencrypted.
- **Verify text identities** shield icon: exchange the public identity bundles offline, inspect the selected contact's bundle, and enter its full fingerprint by reading it from the other person's phone. Confirm the in-person comparison. Both people must perform verification. A changed key requires explicit removal of the old verification before re-verifying.
- New direct text is encrypted before saving or sending. Old queued plaintext direct text is not automatically resent after an upgrade; compose it again after verification.
- A green dot on a chip means that phone is reachable now. A grey dot means it is out of range; messages wait.
- Tick labels on your messages: *Saved, waiting for a connection* / *Sent* / *Sent, not yet confirmed* / *Delivered*. Secure text adds *authenticated receipt* to its Delivered label; a radio handoff alone does not mean delivery.
- The subtitle icon beside the Auto-Speaker switch sets voice-to-text: on/off and language (auto-detect is best for mixed Roman Urdu and English).
- The first transcription after install copies the model into app storage and takes longer.

## Versions

| Item | Used | Why |
|---|---|---|
| AGP / Gradle / Kotlin | 8.11.1 / 8.14.3 / 2.3.20 | Flutter 3.47 minimums are 8.11.1 / 8.14 / 2.2.20 |
| compileSdk / targetSdk / minSdk | 36 / 34 / 24 | |
| permission_handler | 12.0.1 | 13.x needs compileSdk 37 |
| sherpa_onnx | 1.13.6 | Offline Whisper runtime, prebuilt native libraries |
| cryptography | 2.9.0 | Established X25519, HKDF-SHA256, AES-256-GCM, Ed25519 and SHA-256 implementations |
| flutter_secure_storage | 10.3.4 | Platform secure storage for private keys and verification pins; separate namespace, no automatic reset on error |

## Verification status

### This E2EE prototype

| Check | Recorded status |
| --- | --- |
| Dependency resolution | Completed locally, including `flutter pub get --offline` and plugin generation |
| Flutter analysis | **Passed: no issues found**, exit 0 (`flutter analyze --no-pub`) |
| Automated tests | **75/75 passed locally**, exit 0; Flutter 3.47.9 / Dart 3.13.7; coverage collected |
| Android APK build | Not built locally; draft PR Actions result pending |
| Real two/three-phone operation | **UNVERIFIED** |
| Native secure storage / backup behavior | **UNVERIFIED** |
| Urdu device transcription quality | **UNVERIFIED** |

Local test evidence recorded on 2026-12-20:
`flutter test --no-pub --coverage --reporter expanded`. This includes
31 identity/codec tests, 15 secure-state tests, 8 mesh tests, 8 identity UI
tests and 13 original/regression tests. These results are application tests,
not physical-device or native-plugin verification.

The workflow now runs analysis, tests with coverage and an Android build for
pull requests targeting `main`. PR builds omit the optional speech-model
download. A passing CI job does not establish device or radio verification.

### Historical checks before the E2EE prototype

The original README at base commit `270b8c45913aa7208e1dd1c8305222c4d47b765c`
recorded the following. These are retained as historical context, **not as
validation of the encrypted prototype**:

- `dart analyze` (Dart 3.13.7, against the Flutter 3.47.9 and plugin sources): no issues in `lib/` and `test/`.
- 12 logic tests pass under plain Dart: packet format, hop limit, bad-id rejection, direct-message and ack rules, outbox and retry rules, Roman Urdu conversion.
- The Whisper base model, with the same file names and settings the app uses, transcribed an English test clip correctly through sherpa-onnx on Linux (auto-detect and English).

The original record also listed `flutter pub get`, the Gradle/APK build, any run on a phone, the radio code (direct messages, receipts, store-and-forward over real Nearby Connections), Kotlin audio decoding and Urdu transcription quality as not done in that inspection. Consult the current prototype status above and actual Actions runs for newer evidence.

Build risk to know about: the sherpa_onnx Android plugin ships older Gradle settings (AGP 7.3 classpath, Java 8). They normally build under AGP 8, but if `flutter build apk` fails, send me the first error block.

## Field test

For the encrypted prototype, use [DEVICE-TESTS.md](docs/DEVICE-TESTS.md) and record the exact commit, APK, devices and observed results. Every device case starts unverified.

1. Two phones: connect and verify both public identities in person. Send encrypted direct text and check the authenticated Delivered label. Test open-frequency text and unencrypted voice separately.
2. Queue test: switch Bluetooth and Wi-Fi off on phone B, send A to B (shows *Saved, waiting*), switch B back on. It should arrive and flip to Delivered within a minute.
3. Three phones in a line, ends out of range of each other: relayed text, voice, direct message and SOS.
4. Store-and-forward: A sends to C while out of range of everyone but B. Move A away, bring C near B. C should receive it from B.
5. Same Wi-Fi: both phones on one router with no internet, Bluetooth off. Check they still find each other. If not, the router may block device-to-device traffic ("AP/client isolation").
6. Transcription: record a short Roman Urdu note and an English note, compare the text.

## Limitations

- Works only while the app is open (no background service). The screen stays on, so carry a power bank.
- Needs Google Play Services (Nearby Connections). Nearby does not tell the app whether Bluetooth or Wi-Fi carried a link, so the app only shows whether the phone is on Wi-Fi.
- Range is short, typically tens of metres.
- A message travels at most 3 radio links. Held messages last 24 hours (SOS 1 hour) and are kept in memory only: a phone that restarts forgets what it was holding. The sender still re-sends its own unconfirmed direct messages.
- Open-frequency messages are not confirmed: *Sent* only means a nearby phone received it.
- Only verified direct text uses the E2EE prototype. Voice, SOS, open-frequency traffic and old plaintext history are not end-to-end encrypted. Nearby discovery and callsigns alone do not authenticate a person.
- The E2EE protocol uses persistent identity keys and has no forward secrecy or post-compromise recovery. Keys are protected at rest through the secure-storage plugin but are available in Dart memory during use. Routing metadata remains visible. See [E2EE.md](docs/E2EE.md) for the exact scope.
- All relays and endpoints need the updated packet parser. Missing or changed verified keys block encrypted text; the app does not downgrade to plaintext. Missing/corrupt previously created private keys lock secure messaging instead of being silently replaced.
- Voice is record-then-send (30 s max), not live streaming.
- Transcription: Urdu spelling in Roman letters is a best guess, because Urdu writing omits short vowels. Accuracy depends on the model size, accents and noise, and mixed-language sentences are the hardest. Each note takes a few seconds on a phone. The model needs about 160 MB of extra storage.
- SOS has no GPS coordinates. Type your location.
- Not a substitute for emergency services or a satellite beacon. Tell someone your route.
