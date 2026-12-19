# RabtaOffline v2

Offline mesh walkie-talkie and emergency messenger (Flutter, Android only).

## What is new in v2

- **Direct messages** to one person, next to the **open frequency** (everyone). Text and voice both work in either.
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

- **Open frequency** chip: everyone on the mesh hears you. Tap a person's chip to switch to a private chat. The push-to-talk button and the text box then go to that person only.
- A green dot on a chip means that phone is reachable now. A grey dot means it is out of range; messages wait.
- Tick labels on your messages: *Saved, waiting for a connection* / *Sent* / *Sent, not yet confirmed* / *Delivered*.
- The subtitle icon beside the Auto-Speaker switch sets voice-to-text: on/off and language (auto-detect is best for mixed Roman Urdu and English).
- The first transcription after install copies the model into app storage and takes longer.

## Versions

| Item | Used | Why |
|---|---|---|
| AGP / Gradle / Kotlin | 8.11.1 / 8.14.3 / 2.3.20 | Flutter 3.47 minimums are 8.11.1 / 8.14 / 2.2.20 |
| compileSdk / targetSdk / minSdk | 36 / 34 / 24 | |
| permission_handler | 12.0.1 | 13.x needs compileSdk 37 |
| sherpa_onnx | 1.13.6 | Offline Whisper runtime, prebuilt native libraries |

## Verification status

Done here:
- `dart analyze` (Dart 3.13.7, against the Flutter 3.47.9 and plugin sources): no issues in `lib/` and `test/`.
- 12 logic tests pass under plain Dart: packet format, hop limit, bad-id rejection, direct-message and ack rules, outbox and retry rules, Roman Urdu conversion.
- The Whisper base model, with the same file names and settings the app uses, transcribed an English test clip correctly through sherpa-onnx on Linux (auto-detect and English).

**Not done:** `flutter pub get`, the Gradle/APK build, any run on a phone, the radio code (direct messages, receipts, store-and-forward over real Nearby Connections), Kotlin audio decoding, and Urdu transcription quality (no Urdu audio was available).

Build risk to know about: the sherpa_onnx Android plugin ships older Gradle settings (AGP 7.3 classpath, Java 8). They normally build under AGP 8, but if `flutter build apk` fails, send me the first error block.

## Field test

1. Two phones: connect, then send text and voice on the open frequency and as direct messages. Check Delivered appears on the sender.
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
- Direct messages are private in the app but **not encrypted**: phones that relay them handle the plain text, and anyone can pick any callsign. There is no group password yet.
- Voice is record-then-send (30 s max), not live streaming.
- Transcription: Urdu spelling in Roman letters is a best guess, because Urdu writing omits short vowels. Accuracy depends on the model size, accents and noise, and mixed-language sentences are the hardest. Each note takes a few seconds on a phone. The model needs about 160 MB of extra storage.
- SOS has no GPS coordinates. Type your location.
- Not a substitute for emergency services or a satellite beacon. Tell someone your route.
