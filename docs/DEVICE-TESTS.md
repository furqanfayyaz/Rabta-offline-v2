# E2EE prototype: Android device verification

**Status: NOT RUN.** This checklist is a test procedure, not a record of
successful device verification. Automated tests and an APK build do not
establish physical-device results. Leave every result **UNVERIFIED** until
someone performs the procedure and records evidence.

## Record the setup

| Item | Value to record |
| --- | --- |
| Tester and date/time/timezone | Pending |
| Commit SHA and branch | Pending; use the exact prototype commit |
| APK source / Actions run URL | Pending |
| APK checksum | Pending |
| Phone A / Android version | Pending |
| Phone B / Android version | Pending |
| Phone C / Android version | Pending |
| Google Play Services versions | Pending |
| Optional Whisper model included? | Yes / No; record actual artifact |
| Connectivity setup | Bluetooth, local Wi-Fi, router isolation, no-internet check |
| Clock comparison | Record phone times; keep clocks reasonably synchronized |

Install the same prototype on all three phones. Use A and C as message
endpoints and B as a relay. Do not assume an older application version can
forward the new secure packet types. Keep each app open because this project
does not include an Android background service.

Use harmless test text, such as `Rabta device test 01` and `السلام علیکم`.
Store screenshots or logs with the commit and test ID. Do not publish private
keys or real personal message content as portfolio evidence. Packet inspection
should use a test build that records ciphertext/metadata only; the automated
serialization tests can supply complementary application-level evidence.

## Identity and direct delivery

Before starting, check that the RabtaOffline emblem appears in the launcher,
onboarding screen and app header. Check normal, round and themed launcher
icons where supported, and verify that the header fits a narrow phone display.
These visual checks are also **UNVERIFIED** until performed on the recorded APK.

| ID | Procedure | Expected behavior | Result / evidence |
| --- | --- | --- | --- |
| D01 | Select C on A before exchanging identities. Enter a text draft. | Direct text send is disabled; a verification action is offered. The draft remains available. | UNVERIFIED |
| D02 | Exchange A/C public bundles offline. Inspect the selected contact's bundle. | Node identity must match the selected contact. Inspecting alone does not enable sending. | UNVERIFIED |
| D03 | Enter an incorrect full fingerprint, then a correct fingerprint without confirming the in-person comparison. | Incorrect fingerprint cannot be saved; consent is required for correct verification. No automatic trust is granted. | UNVERIFIED |
| D04 | Read each fingerprint from the other person's phone, enter all 64 hex characters and confirm the comparison on both A and C. | Both contacts become verified. No internet connection or key directory is required. | UNVERIFIED |
| D05 | Send English and Urdu direct text from A to C and C to A. | Exact text appears at the intended endpoint; sender reaches **Delivered · authenticated receipt**. Record elapsed times. | UNVERIFIED |
| D06 | Close and restart both endpoints after successful verification. | Public fingerprints and verification pins remain the same; saved secure text can be reopened with retained verified keys. | UNVERIFIED |
| D07 | Use **Forget verified identity** on a contact, first canceling and then confirming. | Cancel retains verification. Confirm blocks new secure text and makes unavailable history explicit; re-verification is required. | UNVERIFIED |
| D08 | On a disposable test install, intentionally create a new identity for C and attempt to import it into A's existing pin. | Different keys do not replace A's saved verification automatically. Explicit removal and a new in-person comparison are required. | UNVERIFIED |

D08 changes the identity of a test installation. Use an expendable test app
installation and preserve any needed test evidence first. The prototype has
no key-recovery feature.

## Queue, relays and receipts

| ID | Procedure | Expected behavior | Result / evidence |
| --- | --- | --- | --- |
| D09 | Verify A/C, disconnect A from every neighbor, compose a direct text, then restart A. | The encrypted packet remains queued with the same message ID and envelope. Reconnect and confirm eventual delivery. | UNVERIFIED |
| D10 | Arrange A–B–C so A and C have no direct link. Confirm the topology before sending. | B forwards ciphertext; C receives the text and A receives a verified receipt through B. A direct route must not be mistaken for a relay test. | UNVERIFIED |
| D11 | A sends for C while only B is nearby. Move A away before bringing C near B. Later bring A back within a route to B. | B's held packet reaches C. A can receive the returned held receipt or recover through retry. Record each link transition and latency. | UNVERIFIED |
| D12 | Interrupt the return route after C receives a message, then reconnect later. | A stays unconfirmed until a valid receipt arrives. Retry does not produce a second visible copy at C. | UNVERIFIED |
| D13 | Restart C after receiving but before A receives a receipt, then allow A to retry. | C's durable duplicate record prevents a second display and permits an authenticated receipt to be regenerated. | UNVERIFIED |
| D14 | Restart B while it is holding a packet, then reconnect A. | B's in-memory relay cache is lost as documented; A's persistent outbox permits another attempt. Do not claim durable relay storage. | UNVERIFIED |
| D15 | Send over the same local Wi-Fi network with internet disconnected; record whether Bluetooth is enabled. | Delivery works if Nearby Connections and the router permit the link. Record actual behavior; the app cannot identify which radio carried the connection. | UNVERIFIED |
| D16 | Inspect the test relay's wire/carry representation for a known harmless text marker. | Only an encrypted envelope and visible routing metadata are present for secure text; the plaintext marker is absent. Pair this with the automated serialization tests. | UNVERIFIED |

Retry scheduling is best effort. It depends on connections, the retry interval
and the 24-hour delivery window. Do not promise a fixed arrival time based on
this checklist. Record delayed or failed cases with the observed topology.

## Storage, upgrade and existing features

| ID | Procedure | Expected behavior | Result / evidence |
| --- | --- | --- | --- |
| D17 | Inspect the app's secure-state file using an authorized debug test build. Search for the known harmless test phrase. | Saved secure packets contain ciphertext; decrypted display text is not serialized. Metadata and delivery state remain visible. | UNVERIFIED |
| D18 | Exercise an injected secure-storage read/write failure in a test build. | Encrypted sending fails clearly, typed drafts are kept, and no successful recipient receipt is issued for an unsaved message. No keys are silently regenerated. | UNVERIFIED |
| D19 | Upgrade a test installation containing queued legacy direct text. | Legacy history remains labeled unencrypted. Pending legacy direct text is not automatically sent; compose it again after verification. | UNVERIFIED |
| D20 | Use an old-version relay in an otherwise upgraded setup. | Record expected incompatibility; secure text must not downgrade to plaintext. Restore the upgraded relay for further tests. | UNVERIFIED |
| D21 | Send open-frequency text, direct/open voice and SOS. | Existing functions work and remain clearly labeled outside E2EE. Their results do not count as secure-text verification. | UNVERIFIED |
| D22 | On an APK containing the speech model, transcribe one English and one Urdu voice sample. | Record exact input, output and errors; report language quality separately. A PR APK without the model cannot verify transcription quality. | UNVERIFIED |
| D23 | Exercise Android backup/restore or phone transfer on disposable test installs if supported by the test environment. | Confirm actual key/marker behavior and that missing keys never become an implicitly trusted replacement. Android configuration alone is not evidence. | UNVERIFIED |

Injection, packet inspection and backup testing require a suitable debug
test environment. If that environment is unavailable, mark the corresponding
case **NOT TESTED**, explain why and keep the claim limited to the automated
test evidence already collected.

## Reporting a result

Use one record per test:

```text
Test ID:
Commit SHA / APK checksum:
Device IDs and Android versions:
Date, time and timezone:
Initial state / topology:
Steps actually performed:
Expected result:
Observed result:
PASS / FAIL / NOT TESTED:
Screenshot or log evidence:
Follow-up issue (if needed):
```

Mark a device scenario passed only when its expected outcome was observed on
the recorded build. Keep failed and untested rows in the report. A successful
two-phone test does not establish three-phone relaying, restart recovery,
secure-storage behavior or transcription quality.
