# Phase 5 Steps 1–4: Mac-specific gaps

*Written 2026-12-06, the first day the repository was built on the M1 MacBook Air. It is a
companion to [phase5.md](phase5.md), the [Part 0 / Steps 1–2 plan](phase5-part0-step1-step2-implementation-steps.md),
the [Step 1](../../ops/phase5-step1-implementation.md), [Step 2](../../ops/phase5-step2-implementation.md),
[Step 3](../../ops/phase5-step3-implementation.md) and [Step 4](../../ops/phase5-step4-implementation.md)
records, [ios-development.md](../../ops/ios-development.md), and the untracked
`E-mDm-macbook-setup.pdf` guide.*

> **Toolchain decision (2026-12-06, later the same day): Xcode 27.2 (27B52) is the selected
> Xcode for this Mac.** Xcode 26.6 doesn't run on macOS 27, so the earlier advice to stay on the
> 26.6 pin is withdrawn. Sections 2 and 5 keep the first-day observations made under 26.6 as a
> historical record. G2, G14 and §4 below reflect the decision. CI moved to 27.2 on 2026-12-08
> (G2).

The Phase 5 plans were written on Linux. They correctly leave every Apple gate open, but several
things only show up once a real Mac, Xcode and Simulator are involved. This document lists those
things. It changes no code, scheme, test or configuration.

Every item below either has no plan entry or has a plan entry with no procedure that can be run.
Section 4 separately lists planned items that can now be measured and recorded.

**Sources.** The four Phase 5 planning documents, the four implementation records, the setup
PDF, the Xcode project/plists/xcconfigs/scripts, read-only probes on this Mac, and GitHub Actions
run `47708464366` (the last completed CI run on `master`, 2026-12-06).

## Progress — 2026-12-06

All four commits below are pushed to `master`.

| Gap | Status | Commits | What's left |
|---|---|---|---|
| G1 | **Done.** Simulator assertion guarded; new device-only test covers every storage sibling. It passed on the iPhone 13 Pro on 2026-12-09. *2026-12-11:* the test now records a synthetic tone first, so it also checks a finished `.m4a` and a `.partial` | `cb66a5f`, `5f53221` | Run `check-device-apple.sh` on the phone for the chunk-file recheck |
| G2 | **Done (2026-12-09).** Xcode 27.2 selected; schemes and workspace file normalized once; `~/.ernote-apple-env` on 27.2; CI moved to the `xcode-27` image and passed there (run `48429198390`, iPhone 17); checked-in 26.6 claims updated; clean-tree Simulator evidence recorded (`source_dirty: false` at `493e4da`) | `59c3057`, `493e4da` | `sudo xcode-select` to 27.2 |
| G3 | **Done in CI.** Rust command and notification threads run at user-initiated QoS; `check-bridge-apple.sh` fails on Thread Performance Checker output; new Apple-only Rust test | `48c9aa8` | Nothing |
| G4 | **Done (2026-12-09).** iPhone 13 Pro, iOS 27.2.1: device smoke passed (Debug 11/11, Release 3/3) from a clean tree at `5435910`; Step 2 drill passed every check | `630eb63` | Nothing for Steps 1–2. Production bundle IDs wait for the organization team |
| G15 | **Done.** `EXCLUDED_ARCHS=x86_64` on the Simulator command lines | `2d8a482` | Nothing; Bridge Apple passed in run `48172796337` |
| G7 | **Done (2026-12-09): option B, platform trust.** Device TLS uses iOS trust; `network_blocked` status for untrusted certificates, redirects, 511 and non-JSON bodies; deps check bans bundled/native-file roots; HTTPS local stack (dev root, Caddy proxy, `S3_PRESIGN_ENDPOINT_URL`). Planned against every hospital-network combination in `hospital-network-paths.md` | `f737026`, `2ca6f19` | The on-site check (T11) |
| G6 | **Done (2026-12-09).** Debug-only Development connection screen; token in memory; `/v1/me` binding shown before connecting. Simulator drill: a lab reached "up to date" through the real adapter against the local HTTPS stack | `33eccea`; clean-tree drill at `b3edf1a` | Nothing for the Simulator |
| G9 | **Done (2026-12-09).** `BoundedTokenSource`: bounded wait, refuses the main thread, typed outcome. Simulator: a 401 on every round, refreshed by an async main-actor fetch, completes | `33eccea` | Keychain accessibility class when Step 5 stores real tokens |
| G8 | **Documented (2026-12-09).** Phone profile in `ios-development.md`: proxy on `DEV_TLS_BIND=0.0.0.0` (the API stays on loopback), presign host `<mac>.local:9443`, root profile plus full trust | `2ca6f19`, `b3edf1a` | T15: the phone drill |
| G10 | **Implemented (2026-12-10).** AAC-LC, 16 kHz mono `.m4a`, 30 s chunks (Zach's choice), no VAD; D8 and the Step 4 milestone updated | `96cb24b` | Zach's confirmation of the codec; Deepgram decoding (G13) |
| G11 | **Implemented; synthetic path passes in the Simulator (2026-12-10).** Interface version 4, `ChunkRecorder` (own queue, bounded waits, main thread refused, G3 QoS), microphone and synthetic inputs, typed system-stop pauses, hosted `RecorderTests`; both Apple scripts pass from a clean tree at `96cb24b` with no Thread Performance Checker output | `96cb24b` | The real microphone hasn't run: it needs macOS microphone access for Simulator (Zach), then the opt-in test. Device checks |
| G12 | **Done (2026-12-10).** The Step 4 gate is split into Simulator and device checks in `phase5.md` and the Step 4 record; Simulator microphone grant documented | `96cb24b` | — |
| G13 | **Partly done (2026-12-10).** Hosted kill-and-recover test passes; recording drill (upload → transcript → release) passes on the local stack with the canned transcript, from a clean tree at `96cb24b`; procedures documented. *2026-12-11:* `scripts/sim-kill-drill.py` made five real `simctl terminate` kills, each recovered, and again from a clean tree at `5f53221`. Worst loss 30.7 s with 30 s chunks; only the `.partial` is lost | `96cb24b`, `5f53221` | Deepgram with a key, phone kills, battery baseline |
| G5 | **Implemented (2026-12-11); audits pass from a clean tree at `5f53221`.** The Rust core imports file-timestamp (`stat` family) and disk-space (`fstatfs`, `statfs`, from the bundled SQLite) APIs. ErNoteKit ships a manifest declaring `C617.1` and `E174.1`; Zach chose `E174.1` with a low-storage guard (`StorageCheck`; its 500 MB floor is Claude's default). The symbol audit runs in the XCFramework build and against the built Release app (Bridge Apple runs `check-bridge-apple.sh`) | `5f53221` | Zach's review of the two declarations and the 500 MB floor; the collected-data declaration and Xcode's privacy report on the first archive (Step 10) |
| G14 | Not started | — | — |

**Local evidence (Xcode 27.2):**
- `cargo test -p er-device`: 31 pass, including the new QoS test.
- ErNoteSmoke Debug on the iPhone 17 Pro Simulator (iOS 26.5): 10 pass, 1 device-only skip, no
  Thread Performance Checker output.
- XCFramework rebuilt with Xcode 27.2 / SDK 27.2.

**CI evidence (run `47743838487`, commit `630eb63`, still Xcode 26.6):**
- Bridge Linux passes.
- Bridge Apple **Debug now passes**: 11 tests, 1 skip, `TEST SUCCEEDED`, no Thread Performance
  Checker output. That confirms G1 and G3.
- The job then fails in the **Release** pass (G15).
- Security also fails, but it isn't Mac-specific.

#### G15 — Release Simulator build links for x86_64, but the XCFramework is arm64-only

- **Evidence.** In `check-bridge-apple.sh`'s Release pass, the link step fails with
  `Undefined symbols for architecture x86_64` for every UniFFI symbol (`_ffi_er_ffi_rustbuffer_free`,
  `_uniffi_er_ffi_checksum_*`, …). The error comes from the `ErNoteKit` package product. This
  was already broken: Debug used to fail first (G1), so Release never ran.
- **Why.** `Shared.xcconfig` excludes x86_64 for Simulator builds, but the local Swift package
  target doesn't read the project's xcconfig. Release builds every architecture, so the package
  is built for x86_64 as well, and the XCFramework has no x86_64 Simulator slice. That slice was
  left out on purpose in Step 1.
- **Action (choose one).**
  - **Recommended:** pass `EXCLUDED_ARCHS=x86_64` (or `ONLY_ACTIVE_ARCH=YES`) on the
    Simulator `xcodebuild` command lines in `check-bridge-apple.sh` and `check-apple-shell.sh`.
    Command-line settings apply to package targets too.
  - **Alternative:** add an `x86_64-apple-ios` slice to the XCFramework, only if Intel Simulator
    support becomes a real requirement.

  Either way, confirm the Release pass locally with Xcode 27.2 as well.
- **Done when.** Both Release passes in `check-bridge-apple.sh` link and pass, in CI and locally:
  the production smoke and the optimized panic test.

## 1. Summary

Ordered by what to do first. "Blocks" names the gate that cannot close until the item is
handled.

| # | Gap | Step | Blocks |
|---|---|---|---|
| G1 | The hosted test asserts a file-protection class that the Simulator never reports, so Bridge Apple CI is red | 1, 2 | Step 1/2 hosted-CI gate, Required CI |
| G2 | The Mac must use Xcode 27.2 (26.6 doesn't run on macOS 27), but CI, the scripts' expected values and docs still pin 26.6 | 1 | Matching local and CI Apple evidence |
| G3 | Swift↔Rust priority inversion that only Apple's Thread Performance Checker can see | 1, 2 | Clean hosted tests; device responsiveness |
| G4 | No procedure or script for the signed physical-iPhone run; the placeholder bundle ID can't be registered | 1, 2 | Step 1 physical smoke, Step 2 physical drill |
| G5 | The privacy manifest declares no required-reason APIs, but the linked Rust core imports some | 1, 2 | App Store upload (Step 10); makes the Part 0 "declarations match the implementation" item false today |
| G6 | The app has no way to configure sync: nothing calls `configureSync` | 3 | Step 3 Apple drill |
| G7 | No usable transport from the app to the local stack: the artifact is HTTPS-only, the dev server is HTTP-only, and Rust TLS trusts only bundled roots | 3, 4 | Step 3 Apple drill, Step 4 local integration |
| G8 | A physical iPhone can't reach the local stack (`localhost` in presigned URLs, loopback bind, firewall, local-network permission) | 3, 4 | Step 3/4 physical-device drills |
| G9 | The token callback is synchronous on a Rust thread; Amplify is async | 3 (5) | Authenticated sync |
| G10 | The plan and the Step 4 record disagree on who encodes audio and where voice-activity detection (VAD) runs | 4 | Scoping the Swift recorder |
| G11 | The Step 4 bridge exports and the Swift recorder have no work package; there are callback-threading hazards | 4 | Step 4 Apple half |
| G12 | Simulator audio limits; no list of which checks are device-only | 4 | Step 4 gate planning |
| G13 | No method for recorder kill-safety, AAC decoding, or the battery baseline | 4 | Step 4 gate |
| G14 | 8 GB RAM and 54 GiB free disk on the build Mac | all | Build/test reliability |
| G15 | Release Simulator build links the package for x86_64; the XCFramework is arm64-only (found 2026-12-06, see Progress) | 1, 2 | Bridge Apple CI, Release smoke and panic test |

## 2. What the Mac shows today

| Fact | Value | Source |
|---|---|---|
| Hardware | M1 MacBook Air, **8 GB RAM**, **54 GiB free** (88% of disk used) | `sysctl`, `df` |
| macOS | 27.2.1 (26B131) | `sw_vers` |
| Selected Xcode (decision) | `/Applications/Xcode.app`, **27.2 (27B52)**. `xcode-select -p` still pointed at 26.6 when this was written | app `version.plist`, `xcode-select -p` |
| Other Xcode | `/Applications/Xcode_26.6.app`, **26.6 (17F113)**. Doesn't run on macOS 27; its `xcodebuild` partly works (built the XCFramework; its Simulator test run hung) | `xcodebuild -version` |
| SDKs (Xcode 27.2) | iOS, iOS Simulator, watchOS, watchOS Simulator: **27.2** (Xcode 26.6 reports 26.5) | `xcodebuild -showsdks` |
| Simulator runtimes | iOS 26.5; iOS 27.2 (two builds); watchOS 26.5; watchOS 27.2 | `simctl list runtimes` |
| Rust | 1.97.1 (LLVM 22.1.6) with `aarch64-apple-ios` and `aarch64-apple-ios-sim` | `rustup` |
| Script prerequisites | Homebrew Python 3.15.2, bash 5.3, Docker (linux/arm64), `gh`, `tfenv`, `sqlx` | `which` |
| Missing (only needed for local CI parity) | `gitleaks`, `actionlint`, `cargo-audit` | `which` |
| Shell helpers | `~/.ernote-env` (points at `~/E-mDm/er-clinician-app`, `CARGO_BUILD_JOBS=4`) and `~/.ernote-apple-env` | files |
| Signing | `DEVELOPMENT_TEAM` set in the ignored `Local.xcconfig`; `ER_NOTE_BUNDLE_ID` still `org.example.ernote` | xcconfigs |
| XCFramework | First built 18:22 at `dcba01f` and rebuilt 20:25 at `3080954` with Xcode 26.6; later rebuilt with **Xcode 27.2 / SDK 27.2** at `59c3057` for G3. Every build so far records **`source_dirty: true`** | `Artifacts/build-manifest.json` |
| GUI build | Debug Simulator build at 18:30 **by Xcode 27.2**; phone, watch and widget products present | DerivedData build log |
| Simulator run | App launched on iPhone 17 Pro (iOS 26.5). `ClinicalData/` holds `device.sqlite`, `-wal`, `-shm`, `.lock`, `.audio/`; the backup-exclusion attribute is set on the directory | app container |
| Physical devices | **None paired**: `devicectl` lists simulators only | `xcrun devicectl list devices` |
| Hosted CI | Bridge Linux passes. **Bridge Apple fails** on `testStorageDirectoryHasRequiredAttributes` and logs priority-inversion warnings | run `47708464366` |
| Local Apple gate | First `check-apple-shell.sh` run with 26.6 (20:27–20:34): the probes, XCFramework and shell builds got through, but the **ErNoteSmoke test failed with 0 tests run**: "The test runner hung before establishing connection" (`XCTHTestOperationCoordinatorErrorDomain` code 14) on the already-booted iPhone 17 Pro Simulator; no crash report. See §5 | `ios/DerivedData/Logs/Test/*.xcresult` |
| Working tree | Xcode-modified `ErNoteWatch.xcscheme`; untracked `project.xcworkspace/` and the setup PDF | `git status` |

## 3. Gaps

### Steps 1–2: building, testing and installing on Apple platforms

#### G1 — The protection-class assertion can't pass on the Simulator

- **Evidence.** CI run `47708464366`, Bridge Apple:
  `WorkspaceModelTests.swift:82: XCTAssertEqual failed: ("nil") is not equal to
  ("Optional("NSFileProtectionCompleteUntilFirstUserAuthentication")")`. The other nine hosted
  tests pass. The Simulator stores files on the Mac's file system, which has no iOS Data
  Protection, so `.protectionKey` reads back as `nil` even though `ProtectedStorage` set it.
- **Why it matters.** Every hosted Step 1/2 run fails, so Required CI stays red. The plans
  assume the protection class can be checked in a Simulator-hosted test. It can only be checked
  on hardware.
- **Action.**
  1. Keep the directory/name and backup-exclusion assertions on the Simulator.
  2. Guard the protection-class assertion with `#if !targetEnvironment(simulator)`.
  3. Add a device-only test that checks the protection class of every sibling: `device.sqlite`,
     `-wal`, `-shm`, `device.sqlite.lock` and `device.sqlite.audio/` plus a chunk file inside it.
     D4 names WAL/SHM/audio but not the `.lock` file added in `80e37c4`.
  4. Run that test through G4's device procedure; Step 9 then reuses it.
  5. Don't remove the protection call from `ProtectedStorage`.
- **Status (2026-12-06).** Implemented in `cb66a5f`. CI Debug now passes with the device test
  skipped (run `47743838487`). The device run waits on G4. Bridge Apple as a whole is still red
  because of G15.
- **Done when.** Bridge Apple is green, and a recorded device run shows the expected protection
  class on every file.

#### G2 — Xcode 27.2 is the selected toolchain; CI and pins still say 26.6

- **Decision.** This Mac uses **Xcode 27.2 (27B52)**, with iOS/watchOS 27.2 SDKs. Xcode 26.6
  doesn't run on macOS 27.2.1. Its command-line `xcodebuild` partly works: it built the
  XCFramework, but its Simulator test run hung on a Simulator 27.2 had booted (§5).
- **Evidence.**
  - The first GUI build already used 27.2, mixed with a 26.6-built XCFramework.
  - Opening the project in 27.2 rewrites the shared schemes it uses into Xcode 27's format.
    Those rewrites were reviewed (formatting, renamed launcher IDs, default Profile settings,
    an empty watch Test action) and committed once with `project.xcworkspace/contents.xcworkspacedata`.
  - Since then, ErNoteSmoke runs cleanly in 27.2: 10 tests pass and the device-only test is
    skipped. The XCFramework was rebuilt with 27.2.
- **Why it matters.** Local evidence now comes from 27.2, while CI's Bridge Apple job still
  selects `/Applications/Xcode_26.6.app` (17F113) on `macos-26`. A local pass and a CI result can
  disagree for toolchain reasons alone. Several files still name 26.6 as the expected Xcode.
- **Action.**
  1. Point the command line at 27.2:
     `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`. Set `DEVELOPER_DIR`,
     `EXPECTED_XCODE_VERSION=27.2` and `EXPECTED_XCODE_BUILD=27B52` in `~/.ernote-apple-env`.
  2. Move CI's Bridge Apple job to Xcode 27.2. That needs a hosted macOS runner image that
     includes it. Check the published runner inventory, then update `runs-on`, `DEVELOPER_DIR`
     and the `EXPECTED_XCODE_*` values in `.github/workflows/ci.yml` together. Until then,
     record that CI and local Xcodes differ.
  3. Update the remaining 26.6 references:
     - the Step 1 record's CI note;
     - `ios-development.md`'s toolchain table (§4);
     - the setup PDF's Part 3/14.
  4. Commit any further scheme rewrites (ErNoteSmoke, ErNoteWidget) the same way, in their own
     commit, when Xcode first touches them.
  5. Before recording Simulator evidence, check that the build log names
     `Xcode.app/Contents/Developer`.
  6. Apple's upload SDK requirement favours this move; recheck it before Step 10 as `phase5.md`
     already says.
- **Status (2026-12-06).** 27.2 selected. Scheme and workspace rewrite committed in `59c3057`.
  Actions 1–3 are open.
- **Status (2026-12-08).**
  - Action 1: `~/.ernote-apple-env` now selects 27.2 and the iPhone 17 Simulator on iOS 27.2.
    The `sudo xcode-select` switch is still Zach's.
  - Action 2: CI's Bridge Apple job now runs on the `xcode-27` image, with
    `/Applications/Xcode_27.2.app` (27B52). That image's default `Xcode.app` is 27.1. It skips
    device-specific Simulator runtimes; iPhone Duo's would otherwise be picked. Its first run
    waits on the next push.
  - Action 3: the Step 1 record, `ios-development.md` (§4 values and the stale status line) and
    `docs/macbook-setup.md` (the PDF's source; Parts 1, 3 and 14) are updated. The PDF is now
    ignored; re-export it from the markdown when needed.
  - Clean-tree evidence: both Apple scripts passed at `493e4da` on the iPhone 17, iOS 27.2.
    The manifest records `source_dirty: false`. Results are in `ios-development.md`.
  - The done-when still needs the first green Bridge Apple run on `xcode-27`.
- **Done when.** Local scripts and CI both run Xcode 27.2 (or the difference is recorded as
  accepted), no checked-in file still claims 26.6 as the selected Xcode, and a clean-tree
  XCFramework build records `source_dirty: false`.

#### G3 — Priority inversion between the Swift FFI queue and Rust threads

- **Evidence.** The same Bridge Apple log contains four warnings during
  `BridgeSmokeTests` (for example `testPersistentRustServiceSurvivesReopen`):
  `Thread Performance Checker: Thread running at User-initiated quality-of-service class waiting
  on a lower QoS thread running at Default quality-of-service class`. The backtraces show the
  Swift caller parked in Rust `mpmc::Channel::recv`, waiting for `er_device` replies:
  `sync::Action`, and the `DefinitionDto` vectors read through `RustSession.perform`.
- **Why it matters.**
  - D1/§2.5 deliberately block a serial Swift queue on the single Rust owner thread. On Apple
    platforms, that waiting queue runs at user-initiated QoS. The Rust owner, notification and
    network threads are plain `std::thread`s, and the log shows the waited-on threads at
    default QoS. Whether that comes from how they're spawned hasn't been checked; the fix below
    works either way.
  - Under load, a tap can wait behind lower-priority work.
  - Linux can't detect this. The plans only require keeping FFI calls off the MainActor.
- **Action.**
  1. Choose one fix:
     - set the QoS class of the Rust owner thread, and of the threads the UI waits on, at spawn
       time on Apple targets (pthread QoS API, behind `cfg(target_vendor = "apple")`); or
     - run the Swift FFI queue at the same QoS as the Rust threads, and measure tap latency.
  2. Make `check-bridge-apple.sh` fail when xcodebuild output contains `Thread Performance
     Checker`, so the problem can't come back silently.
  3. Watch for the same issue in G11: the recorder callbacks run on the owner thread.
- **Status (2026-12-06): done.** Implemented in `48c9aa8` with the first fix:
  - Both Rust threads call `pthread_set_qos_class_self_np(USER_INITIATED)` on Apple targets.
  - A new Rust test checks their QoS.
  - `check-bridge-apple.sh` fails on checker output.

  No checker output locally (Xcode 27.2) or in CI Debug (run `47743838487`).
- **Done when.** Hosted tests produce no Thread Performance Checker output.

#### G4 — No procedure for the signed physical iPhone

- **Evidence.** Every Apple script builds with `CODE_SIGNING_ALLOWED=NO` against Simulator
  destinations. `devicectl` shows no paired device. Shared.xcconfig still uses the placeholder
  `org.example.ernote` with `.watchkitapp`, `.widget` and `.tests` suffixes. The Step 1 gate
  ("phone smoke app runs on the physical device") and the Step 2 gate (the physical two-visit
  relaunch drill) have no written steps.
- **Why it matters.** Automatic signing registers an App ID for each of the four bundle IDs under
  the team. `org.example.*` is unlikely to be registrable. A phone build also signs the embedded
  watch app and widget, so all of them need valid identifiers before the phone smoke can run.
- **Action.** Write the procedure into `ios-development.md`, or add a
  `scripts/check-device-apple.sh` that takes a device UDID and a recorded team:
  1. Override `ER_NOTE_BUNDLE_ID` in the ignored `Local.xcconfig` with a unique reverse-DNS ID
     owned by the team. Keep the team ID out of checked-in files.
  2. Pair the phone in Xcode → Devices, trust the Mac, and turn on **Developer Mode** on the phone.
  3. If the personal team is used before organization enrollment, check what it can do first:
     profile lifetime, number of App IDs, and capability support. The App Group and Live Activity
     work in later steps depend on that.
  4. Run `xcodebuild test -scheme ErNoteSmoke -destination 'platform=iOS,id=<udid>'
     -allowProvisioningUpdates` for the production bridge (Step 1 smoke).
  5. For the Step 2 drill, run the two-visit/consent/context/preferences sequence, terminate the
     app from Xcode or `xcrun devicectl`, relaunch, and confirm nothing was duplicated or lost.
  6. Record the device model and iOS version, separately from Simulator evidence.
  7. Decide whether the isolated panic-test artifact must also run on hardware or stays
     Simulator-only. The plans require the optimized panic test, but only name the Simulator.
- **Status (2026-12-06).** Script and procedure committed in `630eb63`:
  - `scripts/check-device-apple.sh` runs Debug and Release on a phone. It refuses to run with the
    placeholder bundle ID or an unpaired phone, and fails on the private sentinel or checker
    output.
  - `ios-development.md` documents setup and the Step 2 drill.
  - The panic test stays Simulator-only, which settles action 7.
- **Status (2026-12-09). Done.**
  - The phone is an iPhone 13 Pro (iPhone14,2) on iOS 27.2.1, with Xcode 27.2. It uses a
    development-only bundle ID in the ignored `Local.xcconfig`, registered by automatic
    signing.
  - `check-device-apple.sh` passed from a clean tree at `5435910`:
    - Debug 11/11, including the protection-class test (G1);
    - Release 3/3;
    - no checker output or sentinel.
  - Zach ran the Step 2 drill from Xcode, and every check passed after a force-quit and after
    a minute locked.
  - The drill's step 1 wording now matches the screen. "Add a patient to begin." reads like a
    button, and **Add patient** gives no hint that it needs a label; both were found during
    the drill.
  - Evidence is in `ios-development.md` under *Device evidence*.

  Not run yet: no phone is paired and `ER_NOTE_BUNDLE_ID` isn't set. G15 doesn't affect it,
  because device builds are arm64-only.
- **Done when.** Step 1 smoke and Step 2 drill evidence from a named physical device is recorded.

#### G5 — The privacy manifest doesn't describe the linked binary

- **Evidence.** `ios/Config/PrivacyInfo.xcprivacy` has an empty `NSPrivacyAccessedAPITypes`.
  Undefined-symbol imports of the production device slice
  (`xcrun nm -u --no-llvm-bc …/ios-arm64/liber_ffi.a`) include:
  - `stat`, `fstat`, `fstatat`, `lstat`;
  - `statfs`, `fstatfs`;
  - `clock_gettime`;
  - `sysctlbyname`.

  These come from bundled SQLite, Rust `std` file metadata (used by Step 4's chunk scanning),
  and timekeeping. The static library is linked into the app executable that Apple scans.
- **Why it matters.** Part 0 says declarations must describe the implementation, including
  dependencies, and verified before they are declared. No step or script does that, and the
  manifest is now known to be incomplete. This blocks App Store upload, not the Simulator.
- **Action.**
  1. Add a symbol audit to `apple_bridge.py`: list the device slice's undefined symbols, compare
     them with a checked-in map from symbol to Apple required-reason category, and fail on any
     category the manifest doesn't declare.
  2. Map each symbol against **Apple's current required-reason API list**; don't decide from
     memory which of these are listed or which reason codes apply.
  3. Declare the matching categories and reasons in the manifest.
  4. Repeat after G11 adds the Swift audio code, and generate Xcode's privacy report once an
     archive can be built.
- **Done when.** The audit runs in Bridge Apple, and the manifest matches its output.
- **Status (2026-12-11).** Implemented after G11 in `5f53221`; both audits passed from that
  clean tree.
  - Apple's lists were read from the `NSPrivacyAccessedAPIType` and
    `NSPrivacyAccessedAPITypeReasons` documentation that day.
  - The device library imports `stat`, `fstat`, `fstatat` and `lstat` (file timestamps)
    and `fstatfs` and `statfs` (disk space).
  - `clock_gettime` and `sysctlbyname` aren't on Apple's list, and `mach_absolute_time`
    isn't imported.
  - The disk-space calls come from the bundled SQLite, which reads the file system type
    on every open; no compile option removes them on Apple platforms.
  - **Placement.** In the hosted-test build, Xcode links ErNoteKit as a dynamic framework
    inside the app. So the declarations live in ErNoteKit's own manifest, a package
    resource, which Apple documents for Swift packages. The app's manifest stays empty.
  - **Disk-space reason.** Zach chose `E174.1` with a real low-storage guard: recording
    doesn't start on a nearly full phone, and the app says why. The 500 MB floor is
    Claude's default, for Zach to review.
  - **The audit.** `apple_bridge.py` runs it in the XCFramework build and, via
    `check-bridge-apple.sh`, on the built Release app. It found the same two undeclared
    categories in the Release app built at `96cb24b`.
  - Details are in [ios-development.md](../../ops/ios-development.md#privacy-manifests-g5).
  - Action 4's privacy report waits for the first archive.

### Step 3: sync from the app

#### G6 — The app can't configure sync

- **Evidence.** `RustDeviceService.configureSync(_:tokens:)` exists. Nothing in `ios/ErNote/`
  calls it, and `ErNoteApp` opens the core with the fixed scope `"synthetic-development"`. Step 3
  says that "actual authentication must supply `SyncConfigDto` and `AccessTokenSource`". Real
  sign-in is Step 5 work.
- **Why it matters.** The Step 3 Apple gate (Simulator networking, then a signed-device sync
  drill) can't run without a Debug-only path for a server URL and a development token. Dev
  tokens expire after 24 hours.
- **Action.**
  1. Add a Debug-only "Development connection" screen, compiled out of Release with `#if DEBUG`.
     It takes a server URL and a pasted dev token, and provides a static `AccessTokenSource`.
  2. Hold the token in memory or the Keychain only; never `UserDefaults`, a plist, or a shared
     scheme's environment variables (shared schemes are committed).
  3. Show the server's account binding before the first sync. The store scope is already bound
     to `synthetic-development`, so decide how a dev server account maps onto it.
  4. XCUITest can pass the URL as a launch argument, but the token never goes in a checked-in
     scheme.
- **Done when.** The Simulator sends a lab to the local API, and the status screen reaches
  "confirmed" through the real adapter.

#### G7 — No transport the production artifact will accept for the local stack

- **Evidence.**
  - Production packaging rejects the `er-device/development-http` feature (`apple_bridge.py`),
    and `sync.rs` allows `http` only under `test` or that feature. The current artifact was
    built with `features: []`.
  - In dev, the server listens on plain HTTP. RustFS presigned URLs are
    `http://localhost:9000/...`.
  - Device TLS is `reqwest` + `rustls` with **webpki-roots**:
    `cargo tree -p er-ffi --target aarch64-apple-ios -i webpki-roots` shows it via `er-api`.
    The device graph has no platform verifier, so a development CA added to the Simulator
    keychain (`simctl keychain add-root-cert`) or installed on the phone is not trusted.
- **Why it matters.** There is currently no way for the app to reach the local stack. That
  blocks the Step 3 Apple drill and Step 4's "local object-storage (RustFS)/worker integration"
  run from a phone build. Bundled roots also mean the phone would not trust an enterprise
  TLS-inspection root installed by a hospital's device management (MDM). This affects the
  production network path, not only development.
- **Decision required.**
  - **Option A — isolated development artifact.** Build a `development-http` XCFramework into a
    separate output, the way the panic-test package is built. Use it only for a Debug
    configuration, and have the production check and archive path keep rejecting it. This is
    the fastest way to unblock the local loop. It adds a second artifact that must never ship.
  - **Option B — platform trust.** Switch the device TLS to the platform verifier so it uses
    iOS trust. Put a local TLS proxy with an mkcert certificate in front of the API and RustFS
    (so presigned URLs become `https`), and install the root in the Simulator or phone. This
    keeps one HTTPS-only artifact and handles hospital roots. It changes the dependency graph
    (re-run `check-device-deps.sh`) and adds local proxy setup.
  - **Recommendation:** A now for Steps 3–4. Record B as a separate decision before the
    pilot-site network assessment.
  - **Decided 2026-12-09: B.** Four of the eight hospital-network combinations need platform
    trust anyway ([hospital-network-paths.md](../../ops/hospital-network-paths.md)), and A's
    second artifact would have to be swapped per configuration under one fixed SwiftPM
    `binaryTarget`, which the packaging checks exist to prevent.

  Either way: Rust sockets don't go through App Transport Security (ATS), so no ATS exception is
  needed for the core. Anything later built on `URLSession` (Amplify) does go through ATS.
- **Done when.** The chosen path is documented in `ios-development.md` and enforced by the
  packaging checks, and the G6 drill passes.

#### G8 — A physical iPhone can't reach the local stack

- **Evidence.** The setup PDF sets `BIND_ADDR=127.0.0.1:8080`. `S3_ENDPOINT_URL=
  http://localhost:9000` is both the server's own S3 endpoint and the host written into presigned
  URLs. The Simulator shares the Mac's network, so `localhost` works there. On a phone it means
  the phone.
- **Why it matters.** The Step 3 signed-device sync drill and any Step 4 physical-device
  upload-to-local-worker run will fail. Each failure looks different: connection refused, an
  upload timeout, or a presign mismatch.
- **Action.** Document a physical-device profile:
  1. Bind the API to the Mac's LAN address.
  2. Set `S3_ENDPOINT_URL` to a name the phone can resolve, such as `<mac>.local:9000`, and check
     the server can still reach RustFS through it.
  3. Allow the macOS firewall prompt.
  4. Verify whether iOS local-network privacy applies to the Rust sockets. If it does, add
     `NSLocalNetworkUsageDescription` (Debug-only if possible).
  5. Use a private hotspot or another trusted network. The dev JWT signing key is published in
     the repository, so anyone on the same network can mint tokens for an exposed dev API. Data
     must stay synthetic.
- **Done when.** The phone completes a sync round and one chunk upload against the Mac.

#### G9 — The synchronous token callback and async platform auth

- **Evidence.** The generated `AccessTokenSource` is
  `func accessToken(forceRefresh: Bool) throws -> String`, called from the Rust network thread.
  Amplify's `fetchAuthSession` is async. Step 3 assumes the platform supplies a token.
- **Why it matters.** The Swift side must block a Rust thread while an async refresh completes.
  If that refresh needs the main actor, or the queue the FFI call is waiting on, it deadlocks.
  Background sync with a locked phone also needs Keychain items that can be read after first
  unlock.
- **Action.** Specify the bridge before Step 5:
  - block with a bounded wait off the main actor;
  - return a typed failure on timeout;
  - never call back into the device service from the callback;
  - choose a Keychain accessibility class that works while the phone is locked.

  The G6 dev-token source should use the same shape so the Step 3 drill exercises it.
- **Done when.** A forced-refresh test (a 401 from the server) passes in the Simulator without
  hanging.

### Step 4: recording on the phone

#### G10 — The plan and the Rust record disagree on encoding and VAD

- **Evidence.**
  - `phase5.md` D8 and the Step 4 milestone say Swift converts to 16 kHz mono PCM, and Rust
    handles VAD, encoding, chunking and the durable queue.
  - The implemented contract in the Step 4 record is different: **Swift records and encodes**
    each 30–60 s chunk (AAC in `.m4a` likely) and hands it off by rename. Rust validates, hashes,
    orders, seals, uploads and deletes. Nothing implements VAD.
- **Why it matters.** The Mac work is larger than the plan says. Swift owns the encoder, chunk
  rotation, the `.partial` → rename protocol and the five recorder rules. VAD has no owner.
- **Action.**
  1. Update D8 and the Step 4 milestone to match the implemented hand-off.
  2. Decide whether VAD is dropped for Phase 5 or built in Swift (for example, silence-based
     chunk boundaries).
  3. Fix the chunk format: AAC-LC, 16 kHz mono, `.m4a`, unless G13 shows a problem.
- **Done when.** The plan and record agree, and the recorder work package names its encoder and
  VAD decision.

#### G11 — Bridge exports and Swift recorder work package; callback threading

- **Evidence.** The Step 4 record lists the bridge additions still needed:
  - a `CaptureAdapter` callback interface (`available`, `start`, `stop`);
  - `start_capture`, `pause`, `collect_audio`, `audio_status` and `recover_interrupted`.

  `phase5.md` has no work package for them, and the bridge is still at interface version 3.
- **Why it matters.** These are Rust and Mac changes made together:
  - Rust exports and interface version 4;
  - regenerated bindings;
  - an XCFramework rebuild;
  - production-artifact symbol checks that still exclude test capture support;
  - an AVFoundation recorder.

  Rust will call `start()` and `stop()` **on its owner thread** while the Swift FFI queue is
  blocked waiting for that same command. If the recorder dispatches synchronously to the main
  actor or to the FFI queue, it deadlocks. `stop()` must also return only after the last chunk
  is closed and renamed (rule 4). This hazard doesn't appear on Linux, where the test recorder
  is Rust.
- **Action.** Write a Step 4 Apple work package:
  1. The exports and interface version.
  2. A recorder that owns its own serial queue. The callbacks wait on it with a bound; they never
     use the main actor.
  3. Audio-session ownership (category/mode, the permission request with the iOS 17
     `AVAudioApplication` API, and activation before backgrounding).
  4. Notifications for interruption, route change and media-services reset, mapped to Rust's
     pause/interrupted states.
  5. Converting from the actual hardware input format.
  6. QoS that matches G3.
  7. Hosted tests that drive the real adapter in the Simulator.
- **Done when.** The adapter passes the Step 4 Swift tests, and no main-thread or QoS warnings
  appear.

#### G12 — Simulator audio limits

- **Evidence/why.** The Simulator records from the **Mac's** microphone at the Mac's sample rate.
  macOS asks for microphone permission for Simulator separately from the iOS permission. Phone
  calls, Bluetooth route changes, real lock-screen backgrounding, Siri interruptions and battery
  behavior can't be realistically reproduced. The Step 4 gate mixes Simulator-capable and
  device-only checks without separating them.
- **Action.**
  1. Split the Step 4 gate in two:
     - **Simulator:** permission/consent paths (reset with
       `xcrun simctl privacy booted reset microphone <bundle-id>`), pause/resume/switch chunk
       boundaries, `.partial` handling, kill-and-recover (`xcrun simctl terminate`), and upload
       through G7.
     - **Device only:** an hour-long recording, locking and backgrounding while recording, an
       incoming call, AirPods/route changes, a media-services reset, thermal state and battery.
  2. Grant microphone access to Simulator in macOS Settings → Privacy before the first run.
- **Done when.** The Step 4 gate lists Simulator and device evidence separately, as the plans
  already do for Steps 1–2.

#### G13 — No method for kill-safety, decoding and battery evidence

- **Evidence/why.**
  - **Kill-safety.** An M4A's index (`moov`) is written at close. The rename protocol means a kill
    should leave only a `.partial` file, which is counted and never uploaded, losing at most one
    chunk. The Step 4 record asks to confirm this. No procedure exists.
  - **Decoding.** The local worker's echo transcriber decodes the **WAV** payloads the Rust tests
    write. The mock Deepgram path returns canned text. So the local stack can't show that the
    provider decodes iOS-encoded AAC.
  - **Battery.** "Record a battery baseline" has no method. A USB-tethered debug session charges
    the phone and invalidates the measurement.
- **Action.**
  1. Kill-safety: in the Simulator and on the phone, terminate mid-chunk several times. After
     each kill, check that there are no renamed files without an index, that `.partial` files are
     counted, and that `recover_interrupted` closes the segment at the last whole chunk.
     Record the worst-case audio lost.
  2. Decoding: run one synthetic chunk from the phone's actual encoder through Deepgram with a dev
     key (synthetic speech only), or add a server-side decode check, before choosing the format
     for good.
  3. Battery: run the hour-long recording untethered, using Xcode network debugging or no
     debugger at all. Use a fixed screen-locked protocol and Instruments' power/energy tools.
     Record the starting and ending charge, device model and iOS version.
- **Done when.** All three results are recorded in the Step 4 record.

### All steps

#### G14 — Build-machine capacity

- **Evidence.**
  - 8 GB RAM.
  - 54 GiB free disk, below the setup guide's 80 GB.
  - `target/` is about 15 GB: `debug` 12 GB, `apple-bridge` 3.2 GB.
  - Two Xcode installs and five Simulator runtimes.
  - `check-bridge-apple.sh` writes three more DerivedData trees under `target/apple-smoke`.
- **Why it matters.** Running Docker, the worker, Xcode, the Simulator and Cargo together on
  8 GB swaps heavily. Each XCFramework variant (production, panic-test, and G7's dev artifact)
  adds gigabytes.
- **Action.**
  1. With 27.2 selected (G2), remove the iOS/watchOS 26.5 Simulator runtimes
     (`xcrun simctl runtime delete`) once nothing needs them. Remove `Xcode_26.6.app` once CI
     no longer pins 26.6 and local CI parity isn't needed.
  2. Keep Docker at 2–3 GB.
  3. Run the local stack and Xcode test sessions one at a time where possible.
  4. Prune `target/apple-smoke` and old DerivedData between gate runs.
- **Done when.** A full `check-bridge-apple.sh` plus a local-stack drill completes without
  running out of disk or memory.

## 4. Planned items that can now be measured

The plans already contain these; they only needed a Mac. Record the values in
[ios-development.md](../../ops/ios-development.md). *Recorded there on 2026-12-08, with CI on
27.2 and the Simulator moved to the iPhone 17 on iOS 27.2.*

| `ios-development.md` row | Value to record |
|---|---|
| macOS / Xcode version and build | macOS 27.2.1 (26B131); **Xcode 27.2 (27B52)**, selected with `DEVELOPER_DIR`/`xcode-select`. CI still uses 26.6 (17F113) until G2 moves it |
| iOS / watchOS SDK versions | iOS 27.2, watchOS 27.2 (Xcode 27.2) |
| Simulator used | iPhone 17 Pro on iOS 26.5 |
| Team | Set in the ignored `Local.xcconfig`; organization enrollment and Account Holder still pending |
| Registered bundle identifiers | Still placeholders (G4). *2026-12-09: development-only ID set locally and registered; production IDs wait for the organization team* |
| Physical iPhone and Apple Watch | Not paired (G4). *2026-12-09: iPhone 13 Pro, iOS 27.2.1, paired; no Watch yet* |

Also update the stale status lines:

- `ios-development.md` still says the project "has not yet been built with Xcode". The Debug
  Simulator build, launch and hosted tests now exist with Xcode 27.2.
- The setup PDF's Part 14 says the iOS part "hasn't been completed on any Mac". Update it once
  §5's run is recorded, and move the PDF into `docs/` or ignore it so it stops making the build
  tree dirty.
- Rebuild the XCFramework from a clean tree so its manifest records `source_dirty: false` before
  treating it as gate evidence.

## 5. Gate status and suggested order

| Gate | Simulator | Physical device | Hosted CI |
|---|---|---|---|
| Part 0 shells build | Clean tree, Xcode 27.2, 2026-12-08: all 6 phone/watch/widget Debug/Release builds succeed | **Passed 2026-12-09:** signed phone install on the iPhone 13 Pro, iOS 27.2.1 | Passed on 26.6 (run `48172796337`) and on `xcode-27` (run `48429198390`) |
| Step 1 bridge + optimized panic test | Clean tree, Xcode 27.2, iPhone 17 on iOS 27.2, 2026-12-08: production Debug 11 tests (1 device-only skip); Release 3; optimized panic test 5; no Thread Performance Checker output | **Passed 2026-12-09** at `5435910` (clean): Debug 11/11, including protection class; Release 3/3. The panic test stays Simulator-only | Passed on 26.6 (run `48172796337`, after G15) and on `xcode-27`, Xcode 27.2, iPhone 17 (run `48429198390`) |
| Step 2 persistent slice | App launched and created its store; drill not recorded | **Passed 2026-12-09:** every drill check, after a force-quit and after a minute locked | Same as Step 1 |
| Step 3 sync | **Passed 2026-12-09** (iPhone 17, iOS 27.2, local HTTPS stack, clean tree at `b3edf1a`): a lab confirmed through the real adapter; a forced refresh after 401 completes without hanging | Open: T15 (G8 profile documented) | The drill tests skip without a server; the Rust network gate runs in Application |
| Step 4 recording | **Hosted checks pass (clean trees at `96cb24b`, then `5f53221` on 2026-12-11):** `RecorderTests` drive the real recorder through the core, including the low-storage refusal; the recording drill passes on the local HTTPS stack with the canned transcript; the `simctl terminate` drill passed (5 kills, worst loss 30.7 s with 30 s chunks). Open: Mac microphone, Deepgram | Open: every device-only check in the Step 4 record | `RecorderTests` run in Bridge Apple; the drills skip without a server |

*History:* the first local `check-apple-shell.sh` run used Xcode 26.6's `xcodebuild`. The test
runner hung before connecting to a Simulator that Xcode 27.2 had booted, and logged "unable to
connect to `com.apple.instruments.deviceservice`", so no test ran. With 27.2 selected (G2) the
same tests run normally. Run the scripts with the 27.2 settings from G2's first action, and record
their results in `ios-development.md`. If a 27.2-only run ever hangs the same way, treat it as a
separate Simulator/test-host defect.

**Suggested order:**

1. ~~G1 and G3~~ — done 2026-12-06 and confirmed in CI Debug.
2. ~~G15~~ — done (`2d8a482`); Bridge Apple green in run `48172796337`.
3. G2 — Xcode 27.2 everywhere: local settings, then CI. Re-run both Apple scripts from a clean
   tree and record the results (§4). *Done 2026-12-08; the first `xcode-27` CI run passed
   2026-12-09 (`48429198390`).*
4. ~~G4~~ — done 2026-12-09 on the iPhone 13 Pro (Step 1 smoke, Step 2 drill).
5. G5 — symbol audit and manifest, while the API surface is still small. *Implemented
   2026-12-11, after G11.*
6. ~~Decide G7, then G6 and G9 — the Step 3 Simulator drill~~ — done 2026-12-09 (option B);
   then G8 for the phone (T15).
7. G10, then G11–G13 — the Step 4 Apple half.

G14 runs alongside all of these.

Not in scope: the failing Security CI job (dependency advisory) and the Phase 4 live AWS
acceptance are not Mac-specific and are tracked elsewhere.
