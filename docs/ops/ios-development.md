# Phase 5 Apple development setup and implementation

## Current status

**Step 5.2 (2026-12-13) · App shell and bridge version 5**

Use Xcode 16 or later for the synchronized `ErNote`, `ErNoteTests` and
`ErNoteUITests` folders. The app plist is excluded from folder membership.
Add Swift files directly under `App`, `State`, `Screens/<area>` or `Debug`.
A Debug folder alone does not exclude source from Release. Guard development
features with `#if DEBUG`.

Run `bash scripts/check-apple-shell.sh` with the environment below. The final
`ErNoteUITests` scheme exercises the app on the selected iPhone Simulator.
To test on the phone, follow the [Step 5 iPhone checklist](#step-5-iphone-checklist).
For a manual Debug launch, add one of these options in the ErNote
scheme or pass the arguments to `xcrun simctl launch` after the bundle ID.

| Arguments | What opens |
|---|---|
| None | The protected local store. The microphone is requested on Record. |
| `-ErNoteFixture fivePatients` | A deterministic in-memory roster with RM 7 recording. Open RM 4 to verify the microphone stays with RM 7. |
| `-ErNoteFixture interrupted` | RM 7's recording was interrupted. **Switch patient** blocks both actions until RM 7 is recovered. |
| `-ErNoteFixture storageLow` | Selecting works, then every recording fails to start. Use **Switch and record** to see the alert. |
| `-ErNoteFixture processing` | Five patients in roster order. RM 7 awaits a transcript, RM 4 awaits upload and RM 12 awaits a merge. |
| `-ErNoteFixture offlineQueue` | The board's offline banner under the recording strip: 11 changes queued and the last sync time. `networkBlocked`, `signInNeeded` and `syncConflict` show the other three sync banners. |
| `-ErNoteTestCore` | A new temporary SQLite database per launch and a synthetic tone through the real recorder. |
| `-ErNoteDesignGallery index` | The shared component gallery. |

The other fixture names are `emptyShift`, `mdmRunning`, `staleDraft`,
`pendingSignOff`, `signed`, `stopping` and `derivedDocumentReady`. Unknown fixture names
fail closed. All test launch arguments
are ignored in Release. The Debug mode label distinguishes synthetic previews
from a local core and a configured local server. Only the latter has a real
sync connection configured. These builds are for synthetic data only.

Interface 5 adds patient times, encounter audio and transcript state, section
versions and provenance, result flags and measurements, disposition kind and
the last successful sync time. Only a drained, verified sync advances the
timestamp. An older ledger has no timestamp until that happens. Missing flags
stay absent for vitals and noncritical imaging. The device exposes the current
version of each section. The server event contract is unchanged.
The patient workspace still uses the existing forms while screens 5.3–5.8
are built. Start a recording from the Record pane. Opening a chart never
selects its patient.

### Earlier steps

Phase 5 Step 3 source now adds platform-token callbacks, manual and scheduled
synchronization, separate background network execution, and interface version 3.
See the [plain-language Step 3 explanation](phase5-step3-implementation.md).
The local app still opens without networking. Actual authentication must supply
`SyncConfigDto` and `AccessTokenSource` to `RustDeviceService.configureSync`;
no staging address, credentials, or completed Cognito setup are bundled here.
Rebuild matching interface-version-5 artifacts before Mac simulator/device tests.
Production packaging requires HTTPS; `er-device/development-http` is limited to
explicit local Rust test/development builds and rejected by production checks.

**G7 decision (T12, 2026-12-09): option B, platform trust.** The phone's Rust client
checks certificates with iOS trust (`rustls-platform-verifier`), not a bundled root
list, so a hospital root that iOS trusts works. A certificate the phone doesn't trust,
a redirect, or a web page where the API should answer shows as its own status
(`network_blocked`) instead of "Waiting for a connection". The Apple deps check fails
if bundled or native-file roots reach the device graph. Development uses the same
single HTTPS artifact through a local TLS proxy; see
[Step 3: sync against the local HTTPS stack](#step-3-sync-against-the-local-https-stack).
Why, for each possible hospital network: [hospital-network-paths.md](hospital-network-paths.md).

**Step 4 (2026-12-10): recording.**
- Interface version 4 adds the recorder callback and the recording commands.
- The app records through `ChunkRecorder`: AAC-LC, 16 kHz mono, 30-second `.m4a` chunks.
- Debug builds can switch the source to synthetic speech.
- Hosted Simulator tests drive the real recorder through the core.
- How to test it, including with Deepgram: [Step 4: recording](#step-4-recording).


Step 1/2 bridge sources, the durable local core, real Swift adapter, generated bindings, packaging, and CI wiring are implemented. See the [Step 2 implementation record](phase5-step2-implementation.md) for durable commands, decisions, Linux evidence, and the Step 3 handoff. See the [Step 1 implementation record](phase5-step1-implementation.md)
for the API, build commands, verified Linux results, and outstanding Apple gates.
Build the ignored XCFramework before opening the phone project from a clean checkout.

The Xcode project and shared schemes wire the source files into phone, watch,
widget, and app-hosted test targets. On the M1 with Xcode 27.2, all three
shells build in Debug and Release for the Simulator and the app-hosted tests
run there; see [Simulator evidence](#simulator-evidence-xcode-272). Signed
installation on a physical iPhone, the device smoke and the Step 2 drill passed
on 2026-12-09; see [Device evidence](#device-evidence).

The existing M1 MacBook Air is the Apple development machine. Linux
remains the Rust/backend development host. AWS staging is not required
for the synthetic workflow or the minimal Step 1 bridge.

| Item | Recorded status |
| --- | --- |
| Rust | Repository pin: 1.97.1 |
| Swift package manifest | Tools version 5.9; not an installed Xcode version |
| Swift language mode | Project configuration: Swift 5 |
| Deployment floors | Proposed iOS 17 / watchOS 10; device validation pending |
| macOS / Xcode version and build | M1: macOS 27.2.1 (26B131); Xcode **27.2 (27B52)** at `/Applications/Xcode.app`, selected with `DEVELOPER_DIR` in `~/.ernote-apple-env`. CI: the `xcode-27` image, Xcode 27.2 (27B52) at `/Applications/Xcode_27.2.app`. Xcode 26.6 doesn't run on macOS 27 |
| iOS / watchOS SDK versions | iOS 27.2 and watchOS 27.2, with their Simulator SDKs (Xcode 27.2) |
| Simulator used | iPhone 17, iOS 27.2, from 2026-12-08. Earlier local results used the iPhone 17 Pro on iOS 26.5 |
| Apple Developer organization / Account Holder | Business ownership confirmation pending |
| Team and registered bundle identifiers | Development team and a development-only bundle ID are set in the ignored `Local.xcconfig` and registered by automatic signing (2026-12-09). The checked-in `org.example.ernote` placeholder stays. Production identifiers aren't reserved yet; they wait for the organization team |
| Signing keys and profiles | Ownership and secure storage location pending |
| Physical iPhone and Apple Watch | iPhone 13 Pro (iPhone14,2), iOS 27.2.1; paired, Developer Mode on (2026-12-09). Apple Watch not yet recorded |

Zach owns the Mac, enrollment, and hardware follow-up. Do not record
private keys, credentials, or portal-only device identifiers here.
Reserve the intended bundle identifiers and future App Group under the
confirmed business team before provisioning.

## Implemented source files

| Files | Responsibility |
| --- | --- |
| `ios/ErNoteKit/Sources/ErNoteKit/DeviceService.swift` | Presentation records and explicit-patient commands. |
| `ios/ErNoteKit/Sources/ErNoteKit/RustDeviceService.swift` | Dedicated background FFI queue, durable commands, weak listener, and MainActor view delivery. |
| `ios/ErNoteKit/Sources/ErNoteKit/FixtureDeviceService.swift` | Debug-only, in-memory synthetic data and preview states. |
| `ios/ErNoteKit/Sources/ErNoteKit/UnavailableDeviceService.swift` | Storage-bootstrap failure service; commands throw unavailable instead of simulating persistence. |
| `ios/ErNote/App/ErNoteApp.swift` | Selects the service and prepares the protected storage directory. |
| `ios/ErNote/State/WorkspaceModel.swift` | Publishes snapshots, handles commands, and retains failed note edits per patient. |
| `ios/ErNote/App/WorkspaceView.swift` | Launch gate, live strip, destinations, sheets and privacy cover slot. |
| `ios/ErNote/State/Router.swift`, `Presenters.swift` | Viewed patient and navigation state, roster, recorder, sync and closeout projections. |
| `ios/ErNote/Screens/Board`, `Screens/Patient` | Scaffolded board and existing patient tools. |
| `ios/ErNoteTests/ShellTests.swift`, `ios/ErNoteUITests/ShellTests.swift` | Hosted presenter tests, fixture navigation, scratch core and accessibility audits. |
| `ios/ErNote/Screens/Patient/NoteEditor.swift` | Editable note binding and failed-save retry. |
| `ios/ErNote/Screens/Preferences/PreferencesView.swift` | Creates and edits preference/prompt definitions without executing them. |
| `ios/ErNote/App/ProtectedStorage.swift` | Prepares a private database directory before returning its path. |
| `ios/ErNoteWatch/ErNoteWatchApp.swift` | Watch availability shell; no patient data or recorder controls. |
| `ios/ErNoteWidget/ErNoteWidget.swift` | Static widget shell; no clinical storage or patient information. |
| `ios/ErNoteTests/WorkspaceModelTests.swift` | App-hosted model failure/retry, preview, and storage-attribute tests. |
| `ios/Config/Shared.xcconfig` | Deployment, version, and placeholder signing configuration. |
| `ios/ErNote.xcodeproj/` | Five targets, shared schemes, local package linkage, and embedded watch/widget products. |
| `ios/ToolchainProbe/lib.rs` | Application-independent Rust static-library cross-compilation probe. |
| `scripts/check-apple-shell.sh` | Explicit toolchain checks, two Rust probe builds, Swift package checks, the `ErNoteDesign` package tests and watchOS build, simulator shell builds, hosted tests and UI tests. |
| `scripts/check-design-literals.sh` | Phase 5 Step 5.1 gate, runs anywhere: no literal color or font size in the app, watch or widget sources outside `ios/ErNoteDesign`. Called by `check-apple-shell.sh`. |
| Target `Info.plist` files | Phone permission/background declarations, watch companion identity, and widget extension type. |
| `ios/Config/PrivacyInfo.xcprivacy` | Current shell privacy declarations; must be bundled into each application/extension target. |
| `.gitignore` | Excludes Apple build output, user settings, and local signing overrides. |

## Data flow and manual editing

A screen sends an explicit patient UUID to WorkspaceModel. The model
calls DeviceService and publishes its resulting snapshot. SwiftUI reads
that snapshot; it does not implement the Rust note state machine.

Note editing first retains the text in a patient-keyed draft dictionary,
then attempts the service command. Success refreshes the snapshot and
clears the retained draft. Failure leaves the text and an error available
for retry. Refreshing or selecting another patient does not discard the
draft. Empty text is an intentional edit, not a missing draft.

Consent, recording, generation previews, and stale results never disable
the note editor. Separate discharge previews do not replace note text.
Fixture data still disappears when the process ends. The real adapter persists acknowledged scratch drafts separately from generated sections/export; failed unsaved edits remain in memory until retry.

Preferences retain expected versions and explicit template/prompt kinds. Rust persists immutable versions and default/archive choices. Generation execution remains unavailable.

## Storage boundary

The phone prepares `Application Support/ClinicalData` with
`completeUntilFirstUserAuthentication` protection and backup exclusion
before returning `device.sqlite`. Directory setup errors propagate to the
app, which displays a generic failure without exposing paths.

The helper itself creates no database; Step 2 opens/migrates SQLite on the service queue. SQLite WAL/SHM siblings must
remain in the same directory. The clinical database is not in an App
Group; neither extension opens it. Step 9 must verify actual files, backup behavior, and locked
device behavior on hardware.

The background-audio declaration and microphone purpose text do not
activate recording or request microphone permission.

## Project wiring and Mac checks

The phone links the local ErNoteKit product and embeds the watch app and
widget. The app-hosted test target links ErNoteKit and loads the phone
executable. Watch and widget targets link neither ErNoteKit nor Rust.
The privacy manifest is copied into all three shipping bundles.

Shared schemes are ErNote, ErNoteWatch, ErNoteWidget, ErNoteSmoke and ErNoteUITests.
ErNoteSmoke runs hosted tests inside the phone app. ErNoteUITests launches the
Debug app from a separate test runner. ErNoteWidget builds the extension.
Both Debug and Release open the real local core with a synthetic development scope. Debug fixture code remains separate and fixture previews cannot mutate the real store.

On the M1, explicitly set DEVELOPER_DIR to the selected Xcode Developer
directory. Read its version/build using xcodebuild -version and record
them in the setup table. Set EXPECTED_XCODE_VERSION and
EXPECTED_XCODE_BUILD to those exact values. Select an available iPhone
simulator from xcrun simctl list devices available and set its UUID in
IOS_SIMULATOR_UDID. Then run:

    bash scripts/check-apple-shell.sh

The script rejects unsupported hosts, mismatched Xcode versions, and
missing Rust targets. It reads the existing Rust pin and iOS deployment
floor, builds separate device and arm64 simulator static-library probes,
builds the version 5 XCFramework with bundled SQLite, builds Debug and Release simulator shells,
and runs hosted tests (including the fixture package tests) and UI tests. ErNoteKit now
contains iOS-only binary slices, so host macOS `swift test` is unsupported.
Output goes to ignored target/apple-probe, target/apple-bridge,
ios/ErNoteKit/Artifacts, SwiftPM build directories, and ios/DerivedData.

The Rust probe is not linked into the phone and proves no application
dependency compatibility. The Step 1 bridge is linked into the phone;
run `scripts/check-bridge-apple.sh` to additionally check production Release
linking and the isolated optimized panic artifact. The expanded Step 2 Apple build and the hosted persistence/stateful panic tests have run with the full device graph and bundled SQLite; see [Simulator evidence](#simulator-evidence-xcode-272).

The toolchain values are recorded in the table above. The scripts still
require them as explicit inputs, so a silent Xcode update fails the check
instead of changing the results. Local.xcconfig is for team/bundle identifier
overrides. Keep deployment floors in Shared.xcconfig so the probe and
project use the same values. No signed-device check runs in this script.

## Simulator evidence (Xcode 27.2)

Results from the M1. A run counts as gate evidence only if the XCFramework's
`ios/ErNoteKit/Artifacts/build-manifest.json` records `source_dirty: false`.

| Date | Simulator | Script and result | Gate evidence? |
| --- | --- | --- | --- |
| 2026-12-07 | iPhone 17 Pro, iOS 26.5 | `check-bridge-apple.sh`: production Debug 11 tests (1 device-only skip); production Release 3 `BridgeSmokeTests`; optimized panic test 5 tests. No undefined symbols, no Thread Performance Checker output | No: dirty tree |
| 2026-12-08 | iPhone 17 Pro, iOS 26.5 | `check-apple-shell.sh`: all 6 phone, watch and widget Debug/Release builds; smoke 11 tests (1 skip) | No: dirty tree |
| 2026-12-08 | iPhone 17, iOS 27.2 (24B8117) | Clean tree at `493e4da`, Xcode 27.2 (27B52), SDK 27.2. `check-apple-shell.sh` (14 min): all 6 phone, watch and widget Debug/Release builds succeeded; ErNoteSmoke Debug ran 11 tests, 1 device-only skip. `check-bridge-apple.sh` (18 min): production Debug ran 11 tests, 1 device-only skip; production Release ran 3 `BridgeSmokeTests`; the optimized panic test ran 5, including the typed-panic and stateful-panic reopen tests. No undefined symbols, Thread Performance Checker output or private sentinel. The tree was still clean afterwards | **Yes:** the manifest records `source_dirty: false`, `commit` `493e4da`, `features: []` |
| 2026-12-09 | iPhone 17, iOS 27.2 | Clean tree at `b3edf1a` (Step 3: platform trust, Development connection, token bridge). `check-bridge-apple.sh`: production Debug 14 passed, 3 skipped (the two drill tests without a server, the device-only test); Release 7 passed, 2 skipped (the drill tests); optimized panic 5 passed. `check-apple-shell.sh`: all 6 Debug/Release builds, so Release compiles the Connection screen out; ErNoteSmoke 14 passed, 3 skipped. **Step 3 drill** against the local HTTPS stack, with the development root in the Simulator: `SyncDrillTests` 2 of 2 passed. The server held the lab as one `ResultReceived` event, both drill shifts ended, and no shift stayed open. No Thread Performance Checker output; tree clean afterwards | **Yes:** `source_dirty: false`, `commit` `b3edf1a`, `features: []` |
| 2026-12-10 | iPhone 17, iOS 27.2 | Step 4 Apple half, uncommitted on `44f58c1`. Skips are the microphone test, the drills without a server and the device-only test. `check-bridge-apple.sh`: production Debug 30 passed, 5 skipped; Release 21 passed, 4 skipped; optimized panic 5 passed. `check-apple-shell.sh`: all 6 Debug/Release builds; ErNoteSmoke 30 passed, 5 skipped. `check-bridge-linux.sh` and workspace clippy pass. Against the local HTTPS stack (canned transcript, no Deepgram key), `SyncDrillTests` passed 3 of 3, including the recording drill. After the last test edits, `RecorderTests` were re-run: Debug 11 passed, 1 skipped; Release 10 passed, 1 skipped. No Thread Performance Checker output. **The real microphone did not run:** CoreAudio aborted without macOS microphone access for Simulator | No: dirty tree (`source_dirty: true`) |
| 2026-12-10 | iPhone 17, iOS 27.2 | Clean tree at `96cb24b` (Step 4 Apple half), XCFramework rebuilt from it. Skips are the microphone test, the drills without a server and the device-only test. `check-bridge-apple.sh`: production Debug 30 passed, 5 skipped; Release 21 passed, 4 skipped; optimized panic 5 passed. `check-apple-shell.sh`: all 6 Debug/Release builds; ErNoteSmoke 30 passed, 5 skipped. Against the local HTTPS stack (canned transcript), `SyncDrillTests` passed 3 of 3, including `testRecordedSpeechIsUploadedTranscribedAndReleased` (14 s). No Thread Performance Checker output or private sentinel; tree clean afterwards. The real microphone and Deepgram remain open | **Yes:** `source_dirty: false`, `commit` `96cb24b`, `features: []` |
| 2026-12-11 | iPhone 17, iOS 27.2 | Kill drill, low-storage guard and privacy manifests (G5), uncommitted on `a4d6b08`. **`sim-kill-drill.py`** (XCFramework from `96cb24b`): 5 real `simctl terminate` kills, each relaunch checked and recovered. Worst loss 30.5 s with 30 s chunks, 5.4 s with 5 s chunks ([Step 4 record](phase5-step4-implementation.md#the-kill-drill-2026-12-11)). **`check-bridge-apple.sh`:** production Debug 32 passed, 6 skipped (the new `testKillDrill` skips without the script); Release 22 passed, 4 skipped; optimized panic 5 passed. The required-reason audit passed on the Rust device library and on the built Release app: file timestamp `C617.1`, disk space `E174.1`. **`check-apple-shell.sh`:** all 6 Debug/Release builds; ErNoteSmoke 32 passed, 6 skipped. **`check-bridge-linux.sh`** passes. An unsigned device `build-for-testing` (generic iOS) compiled the device-only protection test, which now records first; it hasn't run on the phone. No Thread Performance Checker output or private sentinel | No: dirty tree (`source_dirty: true`) |
| 2026-12-11 | iPhone 17, iOS 27.2 | Clean tree at `5f53221` (kill drill, low-storage guard, privacy manifests), XCFramework rebuilt from it. `check-bridge-apple.sh`: production Debug 32 passed, 6 skipped; Release 22 passed, 4 skipped; optimized panic 5 passed; both required-reason audits passed (`C617.1`, `E174.1`). `check-apple-shell.sh`: all 6 Debug/Release builds; ErNoteSmoke 32 passed, 6 skipped. `sim-kill-drill.py`: 5 kills, each relaunch checked and recovered; worst loss 30.7 s with 30 s chunks, 3.1 s with 5 s chunks. Against the local HTTPS stack (canned transcript, no provider keys), `SyncDrillTests` passed 3 of 3, including the recording drill (17 s). No Thread Performance Checker output or private sentinel; tree clean afterwards. Zach's untracked `docs/planning/phase5/phase5-step5-implementation-steps.md`, a planning doc outside the build, was hidden from `git status` (`.git/info/exclude`) for this run only | **Yes:** `source_dirty: false`, `commit` `5f53221`, `features: []` |
| 2026-12-13 | iPhone 17, iOS 27.2 (24B8117) | Step 5.2, interface 5, Xcode 27.2 (27B52). `check-bridge-apple.sh` at `27d5dd0` passed 31 Debug tests (6 skipped), 18 Release tests (4 skipped), all 5 optimized panic tests and both privacy checks. `check-apple-shell.sh` at `74abd45` passed all six app, watch and widget builds, the watchOS package build, 28 design tests (2 skipped), 31 hosted tests (6 skipped) and all 3 UI tests. | Yes, clean isolated checkouts |

### Substep 5.2 verification

The Apple runs used an isolated Git checkout based on `f9e8237`. Its build
inputs matched the working copy byte for byte across the Rust workspace,
Apple sources, scripts, lockfile and toolchain pin. The production XCFramework
manifests at `27d5dd0` and `74abd45` record `source_dirty: false` and `features: []`.
The artifact hashes were checked before and after copying the XCFramework to
the development tree. The local verification commits are separate from `master`.
Only the UI test file changed between these two runs. XCTest timed out on a
combined audit, so the test now runs Dynamic Type in one call and all remaining
checks in a second call. Both calls fail the test on any finding.

The audits passed on the five-patient board and the gallery index. The UI
tests also opened RM 4 while RM 7 continued recording and confirmed that a
fresh temporary store opens on relaunch. The two optional gallery rendering
tests were skipped. The hosted suites skipped the authorized microphone test
and three live sync drills. Debug also skipped the kill drill and physical
device file protection check.

`check-bridge-linux.sh` passed on the development Mac. This included the
32 device tests, both FFI configurations, the app suite, Clippy, both Apple
dependency graphs, generated bindings and the optimized FFI smoke test.
The sync regression test covers a first sync with an empty patient history.
The timestamp advances once the audit is confirmed and the queue is clear.

## Device evidence

Physical-device results, recorded separately from the Simulator. No UDID, team ID or
bundle ID is recorded here.

**2026-12-09: iPhone 13 Pro (iPhone14,2), iOS 27.2.1, Xcode 27.2 (27B52). Run by Zach.**

- **Step 1 device smoke** (`scripts/check-device-apple.sh`):
  - built at `5435910` from a clean tree; the XCFramework manifest records
    `source_dirty: false` and `features: []`;
  - Debug: 11 of 11 passed. `testEveryStorageSiblingHasProtectionClassOnDevice`
    **passed**, not skipped. That confirms `completeUntilFirstUserAuthentication` on
    the storage directory and everything in it (`device.sqlite`, `-wal`, `-shm`,
    `.lock` and the `.audio` directory), plus backup exclusion (G1). The test writes
    no audio chunk, because recording isn't wired yet. Recheck chunk files once
    Step 4 records;
  - Release: 3 of 3 `BridgeSmokeTests` passed;
  - the test logs contain no Thread Performance Checker output and no private
    sentinel.
- **Step 2 persistent-data drill:** passed every check below. It ran from Xcode
  (scheme ErNote) with synthetic values: patients Room 4 and Hall 3, a Troponin lab,
  a History context item, an MDM template, an admission-message prompt and a
  `DRILL draft 1` note.
  - After a force-quit and relaunch: the same shift; Room 4 then Hall 3, with Room 4
    still selected; Declined consent and Solo dictation; the lab and the context item;
    both preferences, with MDM preferred; the exact draft text. Nothing was
    duplicated, and the recorder wasn't recording.
  - After a minute locked: the app reopened its data unchanged.

## Physical iPhone: signing, smoke and the Step 2 drill

This closes gap G4 in [the Mac gaps plan](../planning/phase5/phase5-mac-gaps-steps1-4.md).
Simulator results don't count toward the device gates; record the two separately.

### One-time setup

1. **Signing identity.** In Xcode → Settings → Accounts, add the Apple ID for the
   development team. In the gitignored `ios/Config/Local.xcconfig`, set:

       DEVELOPMENT_TEAM = <team ID>
       ER_NOTE_BUNDLE_ID = <reverse-DNS ID your team owns, e.g. com.yourdomain.ernote>

   Every target derives its ID from `ER_NOTE_BUNDLE_ID` (`.watchkitapp`, `.widget`,
   `.tests`), and so does the watch app's companion ID. The checked-in
   `org.example.ernote` placeholder can't be registered for device signing. Keep the
   team ID and bundle ID out of checked-in files until the organization team is
   confirmed.
2. **Personal team caveat.** If you use a free personal team before organization
   enrollment, check its current limits first: provisioning-profile lifetime, App ID
   count and supported capabilities. The App Group and Live Activity work in later
   steps depends on them.
3. **Pair the phone.** Connect it by USB and unlock it. Accept **Trust This
   Computer**, then open Window → Devices and Simulators and wait until the phone
   finishes preparing. On the phone, turn on Settings → Privacy & Security →
   **Developer Mode** and restart when asked.
4. **Find the UDID** with `xcrun xctrace list devices`; it's the identifier after the
   phone's name under `== Devices ==`. The identifier `devicectl` shows is a different
   value and won't work as an `xcodebuild` destination.

### Step 1 smoke on the device

    source ~/.ernote-apple-env        # DEVELOPER_DIR / EXPECTED_XCODE_* for the selected Xcode
    IOS_DEVICE_UDID=<udid> scripts/check-device-apple.sh

The script:

- refuses to run with a missing team, the placeholder bundle ID, or an unpaired phone;
- rebuilds the XCFramework;
- runs ErNoteSmoke on the phone in Debug and Release with `-allowProvisioningUpdates`.
  That flag lets Xcode register the phone and App IDs with the team.

Debug includes `testEveryStorageSiblingHasProtectionClassOnDevice`, the only automated
file-protection check. On the phone it must **pass**, not skip. The script fails on
the private sentinel or on Thread Performance Checker output, like the Simulator
script. It prints the device name/OS, Xcode version and commit as evidence. Copy that
and the result into the table at the top of this file. Leave the UDID and team ID out.

The optimized panic test stays Simulator-only (`scripts/check-bridge-apple.sh`). Its
purpose is the unwind-to-typed-error contract of the Release artifact, which doesn't
depend on the hardware. Revisit if device behaviour ever differs.

### Step 2 persistent-data drill (manual)

Run the app (scheme **ErNote**, the phone as destination) and use only synthetic data:

1. Tap **Start shift**, then **Add patient**. Enter a synthetic chief complaint
   and type `Room 4` in **Room label (optional)**. Tap **Create only**, which returns
   to the board. Repeat with `Hall 3`. Only the chief complaint is required.
2. Tap **Switch patient**, choose **Room 4** and tap **Select only**. This makes Room 4
   the active patient and opens its chart. On **Record**, set consent to **Declined** and
   the mode to **Solo dictation**.
3. On **Chart**, save a manual lab (the value must be a plain number) and add a
   manual context item. Return to the board and open **Shift options → Preferences**.
   Add a section template and a saved prompt (an admission message).
4. Reopen **Room 4**. On **Note**, write a manual draft.
5. Force-quit: swipe the app away in the app switcher, or press Stop in Xcode. Then
   relaunch from the home screen.
6. Check that you see the same shift, both visits in order with Room 4 still active,
   the declined consent and solo mode, the lab, context, template, prompt and draft.
   Each item should appear once. The microphone should stay off.
7. Lock the phone for a minute, unlock it, and confirm the app still opens its data.

Record the device model, iOS version, date and outcome of each check. A failure in
step 6 or 7 is a Step 2 defect, not a signing problem.

## Step 3: sync against the local HTTPS stack

The app accepts only HTTPS and checks certificates with iOS trust (G7 option B). The
local stack therefore runs behind a TLS proxy (Caddy in Docker) whose certificate
chains to a development root that you install into the Simulator, or into the phone
for T15. Installing that root is the same procedure a TLS-inspecting hospital network
needs for its own root ([rows 5–8](hospital-network-paths.md#the-eight-paths)), so the
development loop rehearses it.

| Port | Behind the proxy | Who uses it |
| --- | --- | --- |
| `https://localhost:8443` | The API on `127.0.0.1:8080` (`cargo run -p er-server`) | The app's sync, and the Development connection screen's account check |
| `https://localhost:9443` | RustFS on `:9000` | Presigned audio uploads. The server signs them for this host when `S3_PRESIGN_ENDPOINT_URL` is set; its own S3 calls stay on `S3_ENDPOINT_URL` |

### One-time setup

    scripts/dev-tls.sh                                    # root + server certificate in dev/tls/ (ignored)
    xcrun simctl keychain "$IOS_SIMULATOR_UDID" add-root-cert dev/tls/dev-root.pem

- The root is name-constrained to `localhost`, `*.local` and `127.0.0.1`, so a device
  that trusts it still can't be fooled about any real site.
- Erasing the Simulator removes the root; run the `simctl` line again afterwards.
- Re-running `dev-tls.sh` keeps the root and issues a fresh server certificate. To
  remove the root from a phone, delete its profile in Settings → General → VPN &
  Device Management.

### Each session

    docker compose --profile tls up -d                    # Postgres, RustFS, ElasticMQ and the TLS proxy
    set -a && . ./.env && set +a
    cargo run -q -p er-server --bin er-migrate
    S3_PRESIGN_ENDPOINT_URL=https://localhost:9443 cargo run -p er-server
    scripts/dev-token.sh <cognito_sub>                    # a 24-hour development token

The proxy listens on loopback only unless `DEV_TLS_BIND=0.0.0.0` is set (T15).

### The drill in the Simulator (T14)

Automated, through the real Rust adapter. Both tests skip unless the two variables
are set; `xcodebuild` passes `TEST_RUNNER_`-prefixed variables to the test process and
nothing writes them to disk:

    TEST_RUNNER_ER_DEV_SERVER=https://localhost:8443 \
    TEST_RUNNER_ER_DEV_TOKEN="$(scripts/dev-token.sh <cognito_sub>)" \
    xcodebuild -project ios/ErNote.xcodeproj -scheme ErNoteSmoke -configuration Debug \
      -destination "platform=iOS Simulator,id=$IOS_SIMULATOR_UDID" \
      -derivedDataPath ios/DerivedData EXCLUDED_ARCHS=x86_64 CODE_SIGNING_ALLOWED=NO \
      -only-testing:ErNoteTests/SyncDrillTests test

- `testALabReachesConfirmedThroughTheRealAdapter`: a lab saved offline reaches
  "Clinical records are up to date" with nothing queued or awaiting confirmation.
- `testAnExpiredTokenIsRefreshedOnceWithoutHanging`: every round starts with a token
  the server refuses (401). The forced refresh is async and hops to the main actor,
  as Amplify's will, and the round completes (G9).
- Both end their shift so the development server keeps no open shift.

For a manual Debug run, open **Shift options → Connection** on the board, keep
`https://localhost:8443`, paste the token, tap **Check account**, compare the
organization and clinician, then **Connect with this account**. Add a patient and a
lab. The board should show **Up to date**. Leave the root
out of a fresh Simulator to see the network-blocked status instead.

The token stays in memory, so relaunching the app means connecting again. The app's
store is bound to the first account that syncs into it; to switch development
accounts, delete the app or erase the Simulator. Release builds compile none of the
Connection screen.

### The phone (T15)

The same stack, reachable from the phone over a private hotspot or another trusted
network (the development JWT key is public, so anyone on the network could mint
tokens):

1. `DEV_TLS_BIND=0.0.0.0 docker compose --profile tls up -d`, and run the API with
   `S3_PRESIGN_ENDPOINT_URL=https://<mac>.local:9443`. `scutil --get LocalHostName`
   gives the name; `dev-tls.sh` already put it in the certificate. Allow the macOS
   firewall prompt for Docker if it appears.
2. AirDrop `dev/tls/dev-root.cer` to the phone, install the profile, then turn on
   full trust under Settings → General → About → Certificate Trust Settings. This is
   the hospital-root procedure for a personal phone (row 5).
3. In the app's Connection screen use `https://<mac>.local:8443`.
4. Check whether iOS asks for local-network access. If it does and the Rust sockets
   are refused, add `NSLocalNetworkUsageDescription` to the Debug Info.plist.
5. *Done when:* the phone completes a sync round and one chunk upload against the Mac.

## Step 4: recording

The app records with `ChunkRecorder`, which the Rust core drives through the
`CaptureAdapter` callback (interface version 4). The format is AAC-LC, 16 kHz mono
`.m4a`, in 30-second chunks with no VAD. Design, gate and known limits are in the
[Step 4 record](phase5-step4-implementation.md#the-apple-half-2026-12-10).

### Hosted tests (any Simulator)

    xcodebuild -project ios/ErNote.xcodeproj -scheme ErNoteSmoke -configuration Debug \
      -destination "platform=iOS Simulator,id=$IOS_SIMULATOR_UDID" \
      -derivedDataPath target/apple-smoke/production-Debug EXCLUDED_ARCHS=x86_64 \
      CODE_SIGNING_ALLOWED=NO -only-testing:ErNoteTests/RecorderTests test

- The tests use a synthetic 48 kHz stereo tone and on-device synthetic speech, so they
  need no microphone and no network. `check-bridge-apple.sh` runs them with everything
  else.
- `testMicrophoneRecordsWhenPermissionIsGranted` skips unless the app already has
  microphone permission. In the Simulator it also needs `TEST_RUNNER_ER_MIC_TEST=1`
  (see below).
- `testKillMidChunkIsRecoveredFromTheFiles` is Debug-only, because it copies the store
  from the service's queue.
- `testKillDrill` is also Debug-only, and skips unless `scripts/sim-kill-drill.py` runs it
  (see [Kill drill](#kill-drill-t19)).
- `testRecordingDoesNotStartOnANearlyFullPhone` covers the low-storage refusal behind the
  privacy manifest's disk-space reason (see [Privacy manifests](#privacy-manifests-g5)).

### Microphone in the Simulator

The Simulator records from the Mac's microphone, so two permissions apply:

1. **macOS:** System Settings → Privacy & Security → Microphone → turn on
   **Simulator**. macOS asks the first time the Simulator opens the microphone.
2. **iOS, inside the Simulator:** the app asks on the first Record tap. To grant or
   reset it ahead of a run (`<bundle-id>` is the development ID from `Local.xcconfig`;
   don't write it here):

       xcrun simctl privacy "$IOS_SIMULATOR_UDID" grant microphone <bundle-id>
       xcrun simctl privacy "$IOS_SIMULATOR_UDID" reset microphone <bundle-id>   # see the prompt again

   Denying it shows the recorder as unavailable. Solo dictation still needs the
   microphone; the clinician can type instead.

**Grant the macOS permission first.** If Simulator has no macOS microphone access, or
the macOS prompt is waiting for an answer, the app hangs for 10 seconds on Record and
then aborts. The log shows `Initialize: RPC timeout. Apparently deadlocked. Aborting
now.`, raised inside `AVAudioEngine.inputNode`. CoreAudio calls `abort()`, so the app
can't catch it. This happened on 2026-12-10 with the iOS permission granted by `simctl`
and no macOS grant. The fix is the macOS setting, not the code.

With both permissions granted, run the microphone test explicitly:

    TEST_RUNNER_ER_MIC_TEST=1 xcodebuild ... \
      -only-testing:ErNoteTests/RecorderTests/testMicrophoneRecordsWhenPermissionIsGranted test

Afterwards, reset the iOS permission (`simctl privacy … reset microphone`) if this
Simulator also runs the unattended scripts.

### Synthetic speech or the microphone (Debug builds)

Open **Shift options → Connection → Recording source**. The choices are **Microphone** (the
default) and **Synthetic speech**:

- Synthetic speech renders a fixed, synthetic chest-pain dictation on the device with
  `AVSpeechSynthesizer`. It plays through the real recorder at real-time pace, followed
  by silence.
- Change the source only while nothing is recording.
- Release builds have no picker and always record from the microphone. Only the picker
  and the source setting are Debug-only. `SyntheticAudioInput` itself is in ErNoteKit
  in every configuration, because the Release hosted tests use it.

### The recording drill: upload, transcript, release

Use the [Step 3 stack](#each-session) plus the worker. Both pipelines go through the
same server path.

1. Optionally put `DEEPGRAM_API_KEY=<key>` in `.env`. It is ignored by git; never
   commit or paste it. In dev, the worker uses Deepgram when the key is set. Without
   it, the worker logs a loud warning and writes a canned transcript, which still
   proves upload, assembly and release. `ANTHROPIC_KEY` works the same way for
   summaries.
2. Start the worker alongside the API: `cargo run -p er-server --bin er-worker`.
3. Sign in as a synthetic clinician. The dev database needs a membership for the
   token's subject, which must be a lowercase UUID:

       SUB=$(uuidgen | tr A-Z a-z)
       ONBOARDING_ACTION=apply \
       ONBOARDING_REQUEST="[{\"org_id\":\"$(uuidgen | tr A-Z a-z)\",\"org_name\":\"Synthetic Org A\",\"cognito_sub\":\"$SUB\",\"display_name\":\"Synthetic Clinician A\"}]" \
       cargo run -q -p er-server --bin er-onboard
       scripts/dev-token.sh "$SUB"

4. **Automated (synthetic speech):** run `SyncDrillTests` as in the Step 3 drill.
   `testRecordedSpeechIsUploadedTranscribedAndReleased` does the following:
   - records about 8 seconds of synthetic speech in 5-second chunks;
   - pauses and connects;
   - waits until every chunk is processed;
   - checks that the phone deleted its audio;
   - attaches the server's transcript to the test result.

   With a Deepgram key, add `TEST_RUNNER_ER_DEV_EXPECT_SPEECH=1` to require the
   words "chest pain" in the transcript. That is the T19 decoding check.
5. **By hand (either source):**
   - Choose the recording source and connect.
   - Add a patient, open their chart and go to **Record**.
     Choose Solo dictation (or grant consent for ambient), tap
     **Record**, speak or let the synthetic speech play, then tap **Pause**.
   - Return to the board to see chunks waiting to upload, then waiting for a transcript.
     Nothing is shown once they're processed.
   - Uploads start after the pause, because sync waits while recording.

### Kill drill (T19)

**In the Simulator, scripted:**

    set -a; . ~/.ernote-apple-env; set +a
    python3 scripts/sim-kill-drill.py [--repeat N]

The script needs the XCFramework built, and takes about five minutes. It works like this:

- It runs `RecorderTests/testKillDrill` inside the app's own process, recording a
  synthetic tone into `Application Support/KillDrill`.
- It watches that audio folder from the Mac, and ends the app with `xcrun simctl
  terminate` at a chosen point in a chunk. The points are just after a chunk opens,
  mid-chunk, just before the boundary, and as a chunk is renamed, all with 5-second
  chunks. A last kill uses a shipped 30-second chunk, just before its boundary.
- xcodebuild reports each recording run as crashed. That is the kill, not a failure.
- After each kill it checks:
  - the finished chunks are positions 0…n-1;
  - each has its index (`moov`);
  - at most one `.partial` file is left, and it is the next position.
- The next launch checks it again from the app side, then recovers before recording
  again. It checks that:
  - the patient is **Interrupted**;
  - every finished chunk opens as AAC-LC, 16 kHz mono, as long as its name says;
  - recovery accepts every finished chunk;
  - each `.partial` is counted as needing attention.
- A last launch only recovers.
- Results go to `target/apple-run/kill-drill/<time>/results.json`. The loss is measured
  from the end of the last finished chunk to the moment `simctl terminate` returned,
  so it is an upper bound. The bundle ID is read from the build and never printed.

**By hand (the Simulator or the phone):** while recording, end the app the way a crash
would (`xcrun simctl terminate "$IOS_SIMULATOR_UDID" <bundle-id>`, or swipe the app away
on the phone). Relaunch. The patient shows **Interrupted**, and the header counts one
item needing attention: the `.partial` chunk being written. **Recover** closes the
segment at the end of the last finished chunk. At most one 30-second chunk is lost.

On the phone, `scripts/check-device-apple.sh` also rechecks the protection class with
chunk files present. `testEveryStorageSiblingHasProtectionClassOnDevice` now records a
synthetic tone first, so it checks a finished `.m4a` and a `.partial` as well (G1).

## Step 5: iPhone checklist

Use this to test the Step 5 screens on the phone. It covers what is built so far: the
board, its filters and sync status, Add patient and Switch patient (5.1–5.3.7). The
end-shift closeout (5.3.8) isn't built, so **End shift** is only a confirmation. Add to
this list as each substep lands.

Use synthetic data only. Leave the boxes blank here, and record each run under
[Device evidence](#device-evidence).

**What each launch opens:**

| Launch | Data | Use it for |
|---|---|---|
| No arguments, or the home-screen icon | The real store on the phone | Part 1. Only this one can show that data survives a relaunch |
| `-ErNoteFixture <name>` | Sample data in memory, reset at every launch | Part 2. Every capability is on, including ones the real core doesn't have yet |
| `-ErNoteTestCore` | A new temporary database at every launch | UI tests. A relaunch always looks empty |

### Before you start

- [ ] The [one-time setup](#physical-iphone-signing-smoke-and-the-step-2-drill) is done:
  signing, pairing and Developer Mode.
- [ ] If anything in `crates/` changed since the last build, rebuild the Rust library:
  `source ~/.ernote-apple-env && scripts/build-xcframework.sh`.
- [ ] Connect and unlock the phone. Open `ios/ErNote.xcodeproj`, choose the **ErNote**
  scheme and the phone, and press Run. Xcode builds uncommitted changes too.
- [ ] If the board shows a shift from an earlier test, end it with **Shift options → End
  shift**. Deleting the app also works, but it erases all of the app's data on the phone.
  If the app shows an error instead of the board, record that before deleting anything.

### Part 1: the real store

Run with no launch arguments. The board should say **Local core**, and **Local only** if
the app has never been connected to a server.

- [ ] **Use synthetic speech.** Open **Shift options → Connection** and set **Recording
  source** to **Synthetic speech**. It goes back to **Microphone** every time the app
  launches, so set it again before recording after a relaunch.
- [ ] **Start a shift.** Tap **Start shift**. The board says "No patients yet".
- [ ] **Create only.** Tap **Add patient**. Both buttons stay off until there is a chief
  complaint. Enter one, set the room to `RM 9`, and tap **Create only**. The board shows
  RM 9, and nobody is marked Active.
- [ ] **Create and record.** Add a second patient in `RM 2` with **Create and record**.
  Its **Record** tab opens and nothing is recording yet.
- [ ] **Record.** On RM 2, set the mode to **Solo dictation** and tap **Record**. The strip
  at the top says "Recording RM 2".
- [ ] **Opening a chart doesn't switch.** Go back and open RM 9. The strip still says
  "Recording RM 2".
- [ ] **Consent comes first.** On RM 9, tap **Switch**. RM 9 is already chosen, and the
  sheet warns that switching stops the RM 2 recording. Tap **Switch and record**. RM 9's
  **Record** tab opens, and RM 2 is still recording.
- [ ] **Switch and record.** Set RM 9's consent to **Declined** and the mode to **Solo
  dictation**. RM 2 is still recording. Tap **Switch and record**. The strip changes to
  "Recording RM 9", and RM 2's **Record** tab says "Stopped when you switched patients".
- [ ] **Select only.** Tap **Switch**, choose RM 2 and tap **Select only**. RM 2's chart
  opens and the strip disappears. On the board, RM 2 is Active and both rows say "Waiting
  to upload".
- [ ] **Filters.** The counts are All 2, Needs review 0 and Signed 0. The two empty filters
  say so, and **All** brings the patients back.
- [ ] **Relaunch.** Swipe the app away and open it from the home screen. The shift, the
  patient order and the Active patient are the same, and nothing is recording.
- [ ] **End the shift.** Tap **Shift options → End shift**. The message says "Unsigned
  notes: 2." Confirm, and the board says "No open shift". It still does after a relaunch.

### Part 2: sample-data screens

Set the argument in Xcode under **Product → Scheme → Edit Scheme → Run → Arguments**, then
run again. The ErNote scheme is tracked by git, so don't commit the argument. To avoid the
problem, duplicate the scheme under **Manage Schemes** and turn off **Shared** for the copy.

The board should say **Synthetic preview**.

| Done | `-ErNoteFixture` | Do this | Expect |
|---|---|---|---|
| [ ] | `emptyShift` | Look at the board | "No patients yet" and **Add patient** |
| [ ] | `fivePatients` | Try each filter, then open RM 4 | All 5, Needs review 2, Signed 1. The strip says "Recording RM 7" throughout |
| [ ] | `fivePatients` | **Switch patient**, choose RM 3 | "Recording is locked for RM 3." Only **Select only** is available |
| [ ] | `interrupted` | **Switch patient**, choose anyone | Both actions are off. **Open RM 7** leads to **Recover recording** |
| [ ] | `stopping` | **Switch patient**, choose RM 4 | "The recording for RM 7 has not finished stopping." Only **Select only** is available |
| [ ] | `storageLow` | **Switch patient**, choose RM 4, **Switch and record** | An alert says RM 4 is not recording, RM 7 stopped, and storage is almost full |
| [ ] | `processing` | Look at the board | "5 patients · 3 processing", with progress bars on RM 7, RM 4 and RM 12 |
| [ ] | `offlineQueue` | Look at the board, then open **Add patient** | "Server unreachable" and 11 changes queued, under the recording strip. The sheet says the visit will be saved on this phone |
| [ ] | `networkBlocked` | Look at the board | "Network blocking the server" |
| [ ] | `signInNeeded` | Look at the board | "Sign in to resume syncing" |
| [ ] | `syncConflict` | Look at the board | "1 change needs review" |

The sync banners have no **Try again** button here, because sample data has no server.

### Part 3: accessibility

Repeat with `fivePatients` and `offlineQueue`, on the board, Add patient and Switch patient:

- [ ] Light and dark appearance. If the app doesn't follow the phone, set **Shift options →
  Components → Appearance** back to **Match iPhone**; that choice is saved.
- [ ] The largest text size (Settings → Accessibility → Display & Text Size → Larger Text).
  Nothing is clipped or overlapping, and every button can be reached.
- [ ] VoiceOver. Each control has a name, and the recording patient and sync notice are read.

### Optional

- [ ] [Automated smoke test on the phone](#step-1-smoke-on-the-device). It doesn't run the
  UI tests, which are Simulator-only for now.
- [ ] [Step 2 drill](#step-2-persistent-data-drill-manual): labs, context, preferences and
  drafts survive a relaunch.
- [ ] [Kill drill](#kill-drill-t19), by hand: recover a recording after the app is closed.
- [ ] [Sync from the phone](#the-phone-t15), then the
  [recording drill](#the-recording-drill-upload-transcript-release). Both need the local
  server stack.

### Record the result

Add a dated entry under [Device evidence](#device-evidence) with the phone model, iOS and
Xcode versions, the commit, whether there were uncommitted changes, and what passed or
failed in each part. Leave out the UDID, team ID and bundle ID.

## Privacy and validation

The app does no tracking. It does send clinical data to the service: since Step 3
it syncs events, and since Step 4 it uploads recorded audio. Both manifests still
declare no collected data types (`NSPrivacyCollectedDataTypes` is empty). Declaring
what is collected (audio, health data and so on) is open for Step 10, and is Zach's
to decide; it is separate from the required-reason APIs below. Re-audit the
manifests when Rust dependencies, storage, capture, authentication or telemetry
change. The final Apple build and Xcode's privacy report remain verification gates.

### Privacy manifests (G5)

Two manifests ship:

| Manifest | Covers | Required-reason declarations |
| --- | --- | --- |
| `ios/Config/PrivacyInfo.xcprivacy` (the app's) | The app target's own code | None: the app executable imports no listed API |
| `ios/ErNoteKit/Sources/ErNoteKit/PrivacyInfo.xcprivacy`, a package resource | ErNoteKit and the Rust core it links, however Xcode links the package | File timestamp `C617.1`; disk space `E174.1` |

The call sites behind each declaration (checked 2026-12-11):

- **File timestamp, `C617.1`** (metadata of files inside the app container):
  - the bundled SQLite calls `stat`, `fstat` and `lstat` on the store, its WAL and journal;
  - Rust `std` (`fstat`, `fstatat`, `lstat`, `stat`) reads metadata as the core scans the
    audio folder and the chunk files;
  - tokio uses `fstat`.
- **Disk space, `E174.1`** (check for enough space to write files, with behavior the user
  can observe):
  - `StorageCheck` reads `volumeAvailableCapacityForImportantUsage` before every start.
    On a phone with less than 500 MB free, recording doesn't start, and the app says
    "iPhone storage is almost full…". The 500 MB floor is a default awaiting Zach's
    review;
  - the bundled SQLite calls `fstatfs` and `statfs` on every open, to read the file
    system type. No compile option removes those calls on Apple platforms. None of Apple's
    disk-space reasons describes them exactly, so Zach chose `E174.1` together with the
    low-storage check (2026-12-11). Realm's manifest declares the same reason.
- **Not used:**
  - system boot time (`mach_absolute_time` isn't imported; Rust's clock is
    `clock_gettime`, which isn't listed);
  - user defaults;
  - active keyboards.

The audit (`scripts/apple_bridge.py`) maps the symbols a binary imports to Apple's
categories. The map and the approved reasons were copied from Apple's
`NSPrivacyAccessedAPIType` and `NSPrivacyAccessedAPITypeReasons` pages on 2026-12-11.
It fails when:

- a category is used but no manifest declares it;
- a manifest names an unknown category or a reason that isn't approved for it.

It runs in two places:

- `build-xcframework.sh` checks the Rust device library against ErNoteKit's manifest;
- `check-bridge-apple.sh` checks every binary in the built Release app (test bundles
  excluded) against the manifests inside that app. That also proves Xcode packaged
  ErNoteKit's manifest. In the 2026-12-11 build, Xcode put it in
  `ErNoteKit_ErNoteKit.bundle`, at the app's root and again inside the ErNoteKit
  framework.

`test_apple_bridge.py` pins the committed declarations, so changing one means changing
the test as part of its review.

APIs reached only through an Objective-C selector import no symbol, so the audit can't
see them. They are `ProcessInfo.systemUptime`, `UITextInputMode.activeInputModes` and
`UIDocument`'s `fileModificationDate`. None is used today, and Xcode's privacy report on
the first archive is the check for them. Update the tables from Apple's pages, never from
memory, when Apple revises the list.

Linux checks do not establish Swift compilation or test success.
On the Mac, run the app-hosted simulator checks; these include the package
fixture tests. A host-only Swift package test cannot validate an iOS XCFramework.

Before selecting Xcode, verify compatibility with the installed macOS.
Record the exact Xcode build and SDKs rather than silently selecting
whichever installation happens to be active. Preserve the Rust pin.
Install `aarch64-apple-ios` and `aarch64-apple-ios-sim` on the Mac.
No Rust watchOS target is required.

The Apple probe and Simulator checks have run from a clean tree, and the
toolchain is recorded (2026-12-08). Step 1 has added the pinned UniFFI runtime
and generator, sanitized errors, panic tests, generated bindings, XCFramework
packaging, dependency checks, and Apple CI source configuration. Signed
installation on the iPhone 13 Pro passed with its evidence on 2026-12-09 (G4).
Remaining Part 0 items: the organization team and Account Holder, production
bundle identifiers, and an Apple Watch.

References:
- [Apple backup exclusion](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup)
- [Apple privacy manifests](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)
- [Single-target watch apps](https://developer.apple.com/documentation/watchos-apps/migrating-to-a-single-target-watchos-app)
