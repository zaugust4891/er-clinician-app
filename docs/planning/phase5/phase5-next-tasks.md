# Phase 5 — next tasks (2026-12-07)

Task list drawn from [phase5.md](phase5.md) and the [Mac gaps plan](phase5-mac-gaps-steps1-4.md),
checked against the repository, CI run `47747025736` and this Mac on 2026-12-07. Judge every
item by whether it moves the product toward **shift-ready for Dr. Joey**.

**Owners:** *Claude* = can be done in the repository now. *Zach* = needs hardware, accounts,
sudo, a decision or a sign-off. *Both* = Zach decides or runs it on hardware; Claude drafts or
implements.

**State at writing:**
- Required CI is red for two reasons: Bridge Apple fails at the Release link (G15), and Security
  fails on an expired `RUSTSEC-2023-0071` exception (expired 2026-11-20).
- `xcode-select` and `~/.ernote-apple-env` still point at Xcode 26.6 (17F113).
- No phone is paired, and `ER_NOTE_BUNDLE_ID` is still the placeholder.
- The tree is dirty: `phase5.md` is modified, and `PRODUCT.md`, the setup PDF and
  `.github/hooks/` are untracked.

## A. Get Required CI green

- [x] **T1 — G15 Release Simulator link** (Claude). Add `EXCLUDED_ARCHS=x86_64` to the Simulator
  `xcodebuild` command lines in `scripts/check-bridge-apple.sh` and `scripts/check-apple-shell.sh`.
  Verify locally with Xcode 27.2 selected for the command only (`DEVELOPER_DIR`,
  `EXPECTED_XCODE_VERSION`, `EXPECTED_XCODE_BUILD`).
  *Done when:* both Release passes (production smoke and optimized panic test) pass locally and
  in CI.
  - *Local, 2026-12-07 (Xcode 27.2 / 27B52, iPhone 17 Pro Simulator, iOS 26.5): passed.*
    - production Debug: 11 tests, 1 device-only skip;
    - production Release: 3 `BridgeSmokeTests` (the `#if DEBUG` fixture tests are excluded by
      design);
    - optimized panic test: 5 tests.
    - No undefined symbols and no Thread Performance Checker output. The XCFramework was built
      from a dirty tree, so this isn't T8 evidence.
  - *Committed and pushed by Zach as `2d8a482`.*
  - *CI, 2026-12-08:* Bridge Apple passed on Xcode 26.6 in run `48172796337` (`df301f3`),
    including the first build of the bundled SQLite 3.54.1 with that toolchain.
  - `check-apple-shell.sh` was also run locally on 2026-12-08 with 27.2: all 6 phone, watch
    and widget Debug/Release builds succeeded, and the smoke test ran 11 tests (1 skip).
    The script is committed without its executable bit, so run it with `bash`.
- [x] **T2 — Security: investigate `rsa`** (Claude). `rsa` 0.9.10 is a direct `er-server`
  dependency and is not in the device graph. Check whether a release that fixes
  RUSTSEC-2023-0071 now exists. Draft either the upgrade or a renewal with fresh impact and
  mitigation text.
  - *Findings, 2026-12-07:*
    - The advisory now lists `patched = [">= 0.10.0"]` (last modified 2026-11-08), and
      `rsa` 0.10.0 is published.
    - The exception's mitigation text is stale. It says private RSA operations are confined to
      `mint_dev_token` and tests, but since S8 (`3d0ec90`) `er-server/src/tls.rs` uses `rsa` in
      the production binary. There it generates a key and signs the self-signed certificate
      once at startup. Handshake signatures use rustls's `ring` provider, so the timing leak
      still isn't network-observable.
    - Upgrade scope is about four files (`tls.rs`, `auth/keys.rs`, `bin/mint_dev_token.rs`,
      `tests/cognito_token_gate.rs`).
      - `BigUint` becomes `BoxedUint`.
      - `rand_core` goes from 0.6 to 0.10, which changes the `OsRng` source.
      - `pkcs1`, `pkcs8` and `spki` move to new major versions.
      - The `RsaPrivateKey::new`, `Pkcs1v15Sign::new_unprefixed` and `RsaPublicKey::new`
        call shapes stay the same.
  - *Recommendation:* upgrade and delete the exception, rather than renew it.
  - *Upgrade done, 2026-12-07 (uncommitted):*
    - `er-server` now uses `rsa` 0.10 with the `pkcs1v15` feature, plus `getrandom` 0.4
      `sys_rng`. `tls.rs`, `auth/keys.rs`, `mint_dev_token.rs` and `cognito_token_gate.rs`
      are migrated. JWKS validation keeps the 0.9 limits: 2048–4096-bit modulus, exponent in
      2..2^33.
    - Verification:
      - `clippy -D warnings` and `fmt` are clean;
      - TLS and JWKS unit tests pass (14);
      - `edge_gate` passes, including the real TLS handshake, as does `cognito_token_gate`
        (11 tests in total);
      - `mint_dev_token jwks` output is identical to `dev/keys/jwks.json`;
      - `check-device-deps.sh` passes.
  - *Deleting the exception isn't possible yet.*
    - `rsa` 0.9.10 stays in `Cargo.lock` through `sqlx-mysql`, which this workspace never
      compiles (`cargo tree -i rsa@0.9.10 --target all -e all` prints nothing).
    - `ci-audit.py` matches on advisory ID and package name only, so the exception must be
      renewed with corrected text.
  - *Full `cargo audit` (0.22.2, run locally) also blocks on four more findings.* CI hasn't
    shown them since 2026-11-20, because the expired exception stops `ci-audit.py` before
    `cargo audit` runs.
    - **RUSTSEC-2026-0459** `libsqlite3-sys` 0.30.1 (SQLite CVE-2026-119375). It is bundled
      into the iPhone app through `rusqlite` 0.32.1 → `er-store` → `er-device` → `er-ffi`.
      The fix needs ≥ 0.39, which `sqlx` blocks through the lockfile. A decision is needed.
    - **RUSTSEC-2026-0649 / 0650** `serde_json` 1.0.149, published 2026-12-06. The fix is
      ≥ 1.0.157. It's a semver-compatible bump and is in both the server and device graphs.
    - **RUSTSEC-2026-0592** `url` 2.5.8. The fix is ≥ 2.5.9, via `cargo update -p url
      --precise 2.5.9`, which also moves `form_urlencoded` to 1.2.3.
- [x] **T3 — Security: sign-off** (Zach). Approve the upgrade, or renew the exception in
  `ci/security-exceptions.json` and `docs/ops/ci-verification.md` with a new expiry.
  *Done when:* the Security job passes.
  - *Done 2026-12-08:* committed as `df301f3`; Security passed in CI run `48172796337`.
  - *Decided 2026-12-07:* upgrade, with no exceptions. Implemented in three lockfile stages:
    1. `serde_json` 1.0.157, `url` 2.5.9 and `form_urlencoded` 1.2.3.
    2. SQLx 0.9.1, explicitly `tls-rustls-ring-webpki`. This drops `rsa` 0.9.10 from
       `Cargo.lock`.
       - Dynamic SQL in `bootstrap.rs`, `privileges.rs` and `hardening_gate.rs` is wrapped
         in `AssertSqlSafe`. It interpolates only constant role names, the static
         `GRANTS` table, or SQL that Postgres built with `format()` and `%I`/`%L`.
       - The `.sqlx` cache was regenerated with `sqlx-cli` 0.9.1. It only adds column
         `origin` metadata; no nullability changed.
       - CI's `sqlx-cli` pin moves to 0.9.1.
    3. `rusqlite` 0.43 with `fallible_uint`, which keeps 0.32's `u64`/`usize`
       conversions. `libsqlite3-sys` 0.40 bundles SQLite 3.54.1.
  - `ci/security-exceptions.json` is now `[]`, and `ci-audit.py` passes locally.
  - `ci-verification.md`, `macbook-setup.md` and `step9-security-checklist.md` are
    updated.
  - Zach's global `sqlx-cli` is 0.8.6 and needs `--force` reinstalling at 0.9.1.
- [x] **T3a — Candidate image job** (Claude fixes; Zach decides the scan policy). Found
  2026-12-08, in CI run `48172796337`: every other job passed, but Candidate image failed, so
  Required CI is still red. The job had been skipped in every run since at least 2026-11-01,
  because Security or Application failed first. Neither problem below comes from `df301f3`.
  1. *`cargo chef cook` can't parse `crates/er-app/Cargo.toml`* (since `f280e41`). Its
     explicit `[[test]] generation_integration` had no `path`, and `.dockerignore` keeps
     `tests/` out of the build context, so Cargo can't find the file.
     - *Fixed, uncommitted:* add `path = "tests/generation_integration.rs"`. An explicit
       path isn't checked until that target is built.
     - Verified on the exported Docker context with cargo-chef 0.1.78: `prepare` records the
       target, `cook` writes its placeholder, and the manifest parses with and without the
       placeholder.
     - `cargo test -p er-app` gives the same results: 41 tests, and still skipped with
       `--no-default-features`.
  2. *Trivy will block next.* The runtime layer has seven HIGH/CRITICAL CVEs with no Debian
     fix: `debian:bookworm-slim` at the pinned digest plus `apt-get upgrade`, Debian 12.15.
     The scan used Trivy 0.69.3, the CI version, locally on 2026-12-08.
     - CVE-2023-45853 `zlib1g` (CRITICAL, will_not_fix)
     - CVE-2025-69720 `ncurses`
     - CVE-2026-16742 `libsystemd0`/`libudev1`
     - CVE-2026-41992 `gzip`
     - CVE-2026-53613 `util-linux` family
     - CVE-2026-54369 `libacl1`
     - CVE-2026-9538 `perl-base`
     - `ci-verification.md` allows no container exceptions and no `ignore-unfixed`, so this
       needs a policy decision.
     - *For comparison:* `distroless/cc-debian12:nonroot` has one finding, `libssl3`, which
       Debian has fixed but the distroless image hasn't picked up yet. `debian:trixie-slim`
       has 14.
     - *Decided 2026-12-08 (Zach): reviewed exceptions.* Implemented, uncommitted:
       - `ci/container-exceptions.json` has seven entries expiring 2027-01-31. Each mitigation
         was checked in the pinned base image: `/etc/fstab` has no entries, there's no
         `Tar.pm`, no `systemd-homed`, and `zlib1g` ships only `libz`.
       - New `scripts/ci-image-scan.py` runs Trivy as JSON and blocks anything not listed,
         any listed finding that now has a fixed version, an expired or incomplete entry, and
         any report without an OS-package result.
       - `ci-image.sh` and `deploy.py`'s registry-digest scan both call it.
       - `test_ci_policy.py` gained 9 cases, 16 in total, including a check that the
         committed file is complete and unexpired.
       - `ci-verification.md` is updated.
       - Against a real Trivy scan of the runtime layer, all 17 package findings matched an
         exception and the policy passed. `test_deploy.py` still passes.
  - *Done when:* Candidate image and Required CI pass. The rest of the job (runtime checks
    and the migration/checksum checks) has never run in CI, so the next push is its first
    end-to-end run.
  - *Done 2026-12-08:* committed and pushed as `1bbf3a9`, so the "uncommitted" notes above
    are history. CI run `48203389874` passed every job: Candidate image end to end, and
    Required CI.
  - *Renew or prune by 2027-01-24* (Zach reviews, Claude drafts). From 2027-01-31 an
    expired entry fails Candidate image and also the Security job's policy tests, so every
    push and PR goes red until the list is renewed or pruned. Re-scan, drop entries Debian
    has fixed, and re-review the rest.
  - *Follow-up before production (T23):* reconsider distroless once its `libssl3` is
    current. That would shrink this exception list.

## B. Xcode 27.2 everywhere (G2) and a clean tree

- [ ] **T4 — Local Xcode switch** (Zach).
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`. In `~/.ernote-apple-env`,
  set `DEVELOPER_DIR` to that path, `EXPECTED_XCODE_VERSION=27.2` and `EXPECTED_XCODE_BUILD=27B52`.
  - *2026-12-08:* `~/.ernote-apple-env` is done.
    - It now selects 27.2 / 27B52 and, by Zach's choice, the iPhone 17 Simulator on iOS 27.2,
      replacing the iPhone 17 Pro on 26.5.
    - `xcodebuild -version` through the file prints 27.2 / 27B52.
    - *Left for Zach:* the `sudo xcode-select` switch. `xcode-select -p` still prints 26.6.
      The scripts don't depend on it, because they export `DEVELOPER_DIR`.
- [x] **T5 — Move CI to 27.2** (Both). Check GitHub's published runner-image inventory for an
  image that includes Xcode 27.2. Then change `runs-on`, `DEVELOPER_DIR` and `EXPECTED_XCODE_*`
  in `.github/workflows/ci.yml` together. If no image has it yet, record that CI and local differ.
  - *Done 2026-12-08 (Zach approved; committed, not pushed).*
    - The `xcode-27` image went GA on 2026-11-23 (runner-images issue 15397). Image
      `20261123.0387.2` has Xcode 27.2 (27B52) at `/Applications/Xcode_27.2.app`. Its
      default `Xcode.app` is 27.1, so CI names the 27.2 path.
    - Bridge Apple now uses `runs-on: xcode-27`, that `DEVELOPER_DIR`, and
      `EXPECTED_XCODE_VERSION`/`BUILD` of 27.2 / 27B52.
    - `.github/actionlint.yaml` swaps `macos-26` for `xcode-27`. The pinned actionlint 1.7.7
      doesn't know that label; it passes locally.
    - *Simulator pick changed too.* The old `phones[-1]` would pick **iPhone Duo**, which runs
      on a device-specific runtime (`iOS-27-2-iPhone19-4`). That was reproduced locally, and
      the image lists the same runtime. The step now skips device-specific runtimes and
      prefers the iPhone 17. Locally it picks the iPhone 17 on iOS 27.2.
    - *Confirmed 2026-12-09:* CI run `48429198390` at `56f4264` passed every job. Bridge
      Apple ran Xcode 27.2 from `/Applications/Xcode_27.2.app` and picked `Simulator:
      iPhone 17`.
- [x] **T6 — Update the remaining 26.6 references** (Claude; the PDF is Zach's).
  - Update the Step 1 record's CI note and `ios-development.md`'s toolchain table.
  - Record the Mac gaps §4 values in `ios-development.md`.
  - Replace its stale "not yet built with Xcode" status line.
  - The setup PDF's Parts 3 and 14 are Zach's to update.
  - *Done 2026-12-08:*
    - The Step 1 record's CI note now has a history line.
    - `ios-development.md` has the toolchain table (fresh `sw_vers`/`-showsdks` values), the
      status line, the stale "external setup gate" paragraph and a new Simulator evidence
      table.
    - `docs/macbook-setup.md` is updated. The PDF is a Google Docs export of it, and Parts 1,
      3 and 14 plus a troubleshooting row now say 27.2. The macOS floor is 26.6, from
      Xcode 27.2's `LSMinimumSystemVersion`.
    - The Mac gaps plan's G2 status is updated.
    - The dated 2026-11-18 rows and the `nm` explanation still name 26.6, deliberately, as
      history. The PDF is now ignored (T7); re-export it from the markdown when you want one.
- [x] **T7 — Repository hygiene** (Zach decides, Claude executes).
  - Commit `phase5.md` and this file.
  - Decide whether `PRODUCT.md`, `E-mDm-macbook-setup.pdf` (move into `docs/` or ignore) and
    `.github/hooks/impeccable.json` are committed or ignored.
  - *Done 2026-12-08 (Zach decided):*
    - `phase5.md` and `.github/hooks/impeccable.json` were already committed in `1bbf3a9`.
    - `PRODUCT.md` is ignored, because the repo is public and it holds positioning and user
      research.
    - `E-mDm-macbook-setup.pdf` is ignored, because it's an export of
      `docs/macbook-setup.md`.
    - This file is committed with the Section B changes.
- [x] **T8 — Clean-tree Apple evidence** (Claude; after T1, T4 and T7). Rebuild the XCFramework
  from a clean tree and re-run `check-bridge-apple.sh` and `check-apple-shell.sh`. Record the
  results in `ios-development.md`.
  *Done when:* the manifest says `source_dirty: false`.
  - *Done 2026-12-08*, at `493e4da`, with Xcode 27.2 (27B52) through `~/.ernote-apple-env`, on
    the iPhone 17 Simulator, iOS 27.2. `xcode-select` wasn't needed.
    - `check-apple-shell.sh`: all 6 Debug/Release shell builds succeeded; ErNoteSmoke ran
      11 tests, 1 device-only skip.
    - `check-bridge-apple.sh`:
      - production Debug: 11 tests, 1 skip;
      - production Release: 3 `BridgeSmokeTests`;
      - optimized panic test: 5 tests.
    - Neither script produced undefined symbols, Thread Performance Checker output or the
      sentinel.
    - The final manifest records `source_dirty: false`, commit `493e4da`, Xcode 27.2 / SDK
      27.2 and `features: []`.
    - The tree stayed clean, so Xcode rewrote no schemes.
    - Recorded in `ios-development.md`'s Simulator evidence table.

## C. Physical iPhone (G4): Step 1 and Step 2 device gates

- [x] **T9 — Signing and pairing** (Zach).
  - Choose a reverse-DNS bundle ID the team owns and set `ER_NOTE_BUNDLE_ID` in the ignored
    `ios/Config/Local.xcconfig`.
  - Pair the phone in Xcode → Devices, trust the Mac and enable Developer Mode.
  - If using the personal team, check its App ID and capability limits first.
  - *Done 2026-12-09:* iPhone 13 Pro (iPhone14,2), iOS 27.2.1, paired with Developer Mode
    on. A development-only (`.dev`) bundle ID is set in `Local.xcconfig`; automatic signing
    registered it and created the signing certificate on the first run from Xcode. Production
    identifiers wait for the organization team.
- [x] **T10 — Run the device smoke and the Step 2 drill** (Zach runs; Claude records).
  - Run `scripts/check-device-apple.sh`. That covers the Step 1 smoke and the G1
    protection-class test on every storage sibling.
  - Then run the Step 2 drill in `ios-development.md`.
  - Record the device model and iOS version separately from Simulator evidence.
  - *Done 2026-12-09, recorded under* Device evidence *in `ios-development.md`:*
    - Device smoke from a clean tree at `5435910` (manifest `source_dirty: false`):
      - Debug 11/11. The protection-class test **passed**, not skipped.
      - Release 3/3.
      - No Thread Performance Checker output and no sentinel in the logs.
    - The Step 2 drill passed every check after a force-quit and after a minute locked.
    - *Usability, found during the drill:*
      - The Patients section's "Add a patient to begin." looks like a button but is a hint.
      - Before a shift starts, nothing says **Start shift** comes first.
      - **Add patient** is disabled until **Patient label** has text, with no hint why.
      - *Fixed 2026-12-09 in `WorkspaceView.swift`:*
        - The hint is now grey (secondary) and depends on state. Before a shift it reads
          "Start a shift above to add patients."; once the shift is open, "Enter a patient
          label above, then tap Add patient."
        - The label field reads "Patient label (required), e.g. Room 4".
        - The Simulator hosted tests pass. Check the wording on the phone the next time the
          app is installed.

## D. Step 3 — sync from the app (G7, G6, G9, G8)

- [ ] **T11 — Hospital network facts** (Zach). Ask Dr. Joey or hospital IT: does the hospital
  Wi-Fi inspect TLS? Is there a captive portal? Is the phone managed by MDM? The answers decide
  T12, and they are R14.
  - *2026-12-09: no longer blocks T12.* All eight answer combinations are planned in
    [hospital-network-paths.md](../../ops/hospital-network-paths.md). One build covers every
    row; the answers only pick the on-site setup and checks. Still to do: ask the three
    questions, then run that page's site check on the hospital Wi-Fi.
- [x] **T12 — G7 transport decision** (Zach decides, Claude implements).
  - **Option A:** an isolated `development-http` Debug artifact.
  - **Option B:** platform trust with a local TLS proxy. B is what survives TLS inspection.
  - Document the choice in `ios-development.md` and enforce it in the packaging checks.
  - *Decided 2026-12-09: B.* Implemented:
    - The device client checks certificates with iOS trust (`ServerApi::with_platform_trust`).
      The workspace `reqwest` has no bundled roots; server, AI, STT and CLI crates add them.
    - A certificate the phone doesn't trust, a redirect, HTTP 511 or a non-JSON success body
      becomes the `network_blocked` sync status, not "offline" (`device_network_gate.rs`).
    - `check-device-deps.sh` fails if `webpki-roots`, `webpki-root-certs` or
      `rustls-native-certs` reach either iOS graph, or if the platform verifier is missing.
    - Local HTTPS: `scripts/dev-tls.sh` (a name-constrained development root), a Caddy proxy
      under `docker compose --profile tls`, and the dev-only `S3_PRESIGN_ENDPOINT_URL`.
- [x] **T13 — G6 + G9: development connection and token bridge** (Claude; after T12).
  - Add a Debug-only "Development connection" screen: server URL plus a pasted dev token held
    in memory or the Keychain, never in a plist, `UserDefaults` or a scheme.
  - Give the token source the G9 shape: a bounded wait off the main actor, a typed timeout
    failure and no re-entry into the device service.
  - *Done 2026-12-09:* `DevelopmentConnectionView.swift` (`#if DEBUG`; token in memory only;
    shows the `/v1/me` account binding before connecting) and `BoundedTokenSource` in
    ErNoteKit (bounded wait, refuses the main thread, typed outcome; Step 5's Amplify source
    reuses it). `BoundedTokenSourceTests` cover the main-actor hop, the timeout, failures
    and the main-thread refusal.
- [x] **T14 — Step 3 Simulator drill** (Claude).
  *Done when:* a lab reaches "confirmed" through the real adapter, and a forced-refresh (401)
  test passes without hanging.
  - *Done 2026-12-09* on the iPhone 17 Simulator (iOS 27.2, Xcode 27.2), against the local
    HTTPS stack with the development root in the Simulator's trust store:
    - `SyncDrillTests` passed. The lab arrived on the server as one `ResultReceived` event,
      and both drill shifts ended.
    - The refresh test refused the first token every round (401 on `/v1/me`) and refreshed
      through an async main-actor fetch.
    - The full hosted suite passed: 17 tests, with the usual device-only skip. That
      included `BoundedTokenSourceTests` (4 tests).
  - Re-run from a clean tree at `b3edf1a` (manifest `source_dirty: false`): the drill passed
    2 of 2, `check-bridge-apple.sh` and `check-apple-shell.sh` passed, and the tree stayed
    clean. Recorded under *Simulator evidence* in `ios-development.md`.
- [ ] **T15 — G8 physical-device network profile** (Both; after T10 and T12). Bind to the LAN
  address, use a phone-resolvable `S3_ENDPOINT_URL`, allow the firewall prompt and check
  local-network privacy. Use a private hotspot; data stays synthetic.
  *Done when:* the phone completes a sync round and one chunk upload against the Mac.
  - *Ready 2026-12-09.* The procedure is under "The phone (T15)" in `ios-development.md`:
    - Only the TLS proxy is exposed (`DEV_TLS_BIND=0.0.0.0`); the API stays on loopback.
    - Presigned uploads name `<mac>.local:9443`.
    - Installing the development root with full trust rehearses hospital row 5.
  - The chunk upload needs a phone-recorded chunk, which is Step 4 work (T17). Until then,
    the sync round is the phone check.

## E. Step 4 — Swift recorder (G10–G13)

- [ ] **T16 — G10 encoder/VAD decision** (Claude drafts, Zach approves).
  - Proposal: AAC-LC, 16 kHz mono, `.m4a`, with no VAD in Phase 5.
  - Update D8 and the Step 4 milestone in `phase5.md` to match the implemented Swift-encodes
    hand-off.
  - *2026-12-09/10:* Zach chose 30-second chunks and asked for both a synthetic and a real
    microphone pipeline, ready for Deepgram by the end of Phase 5. The proposal is
    implemented, and D8 and the Step 4 milestone are updated.
  - **Open:** Zach's explicit confirmation of AAC-LC with no VAD. The Deepgram run in T19 is
    the evidence for it.
- [x] **T17 — G11 bridge exports and Swift recorder** (Claude; after T16).
  - Bridge: the `CaptureAdapter` callback interface; `start_capture`, `pause`, `collect_audio`,
    `audio_status` and `recover_interrupted`; interface version 4; regenerated bindings;
    production symbol checks.
  - Recorder: AVFoundation on its own serial queue, with bounded waits and nothing on the main
    actor. It owns the audio session, maps interruption, route-change and media-reset
    notifications, converts from the real input format and runs at G3 QoS.
  - Hosted Simulator tests drive the real adapter.
  - Recording does not need T12; upload to the local stack does.
  - *Done 2026-12-10* (Simulator). The pieces are described in the
    [Step 4 record](../../ops/phase5-step4-implementation.md#the-apple-half-2026-12-10):
    - bridge interface version 4, with a typed `PauseReason`; unexpected callback errors
      become `Internal`;
    - `ChunkRecorder` with microphone and synthetic inputs;
    - the record controls;
    - a Debug recording-source picker.
  - Test results:
    - `RecorderTests`: 12 tests, all on synthetic input.
    - `testRecordedSpeechIsUploadedTranscribedAndReleased` passed against the local HTTPS
      stack.
    - Both Apple scripts pass with no Thread Performance Checker output.
  - Clean-tree evidence, recorded 2026-12-10 at `96cb24b` (manifest
    `source_dirty: false`):
    - both Apple scripts pass;
    - all three drills pass on the local stack;
    - the tree stayed clean.
  - **Not yet run: the real microphone (`MicrophoneInput`).** With only the iOS permission
    granted, CoreAudio aborted the Simulator test host, because Simulator has no macOS
    microphone access. Zach needs to grant that in System Settings, then run the
    microphone test (`TEST_RUNNER_ER_MIC_TEST=1`) and record by hand in the app.
- [x] **T18 — G12 split the Step 4 gate** (Claude). List the Simulator checks and the
  device-only checks separately in the plan and the Step 4 record. Grant Simulator microphone
  access in macOS Settings before the first run.
  - *Done 2026-12-10.* The split is in the `phase5.md` Step 4 gate and in the Step 4 record's
    gate table, which shows each check's status. The microphone grant (macOS and
    `simctl privacy`) is under "Step 4: recording" in `ios-development.md`.
- [ ] **T19 — G13 kill-safety, decoding and battery** (Both).
  - Kill-safety: terminate mid-chunk repeatedly in the Simulator and on the phone. Check
    `.partial` handling and `recover_interrupted`. Record the worst-case audio lost.
  - Decoding: send one phone-encoded synthetic chunk through Deepgram with a dev key.
  - Battery: an untethered, screen-locked one-hour baseline.
  - *Partly done 2026-12-10.*
    - The hosted kill test passes. It copies the store and folder mid-chunk, then
      relaunches and recovers, and only the `.partial` is lost.
    - The recording drill is automated, and the procedures are in `ios-development.md`.
  - *Simulator kills done 2026-12-11* (`5f53221`; repeated from that clean tree, worst
    30.7 s with 30 s chunks).
    - `scripts/sim-kill-drill.py` made five real `xcrun simctl terminate` kills of the
      recording app: at 0.5, 2.5 and 4.8 s into a 5 s chunk, as a chunk was renamed, and
      29.5 s into a shipped 30 s chunk.
    - Every relaunch checked the files and recovered. No renamed chunk lacked its index,
      each kill left one `.partial`, and recovery accepted every finished chunk.
    - Worst loss: 30.5 s with 30 s chunks, and 5.4 s with 5 s chunks. Results are in the
      Step 4 record.
    - The device-only protection test now records first, so the phone run also rechecks
      chunk files (G1).
  - Still open:
    - Deepgram: add `DEEPGRAM_API_KEY` to `.env`, then run the drill with
      `TEST_RUNNER_ER_DEV_EXPECT_SPEECH=1` (Zach);
    - the phone kills, the chunk-file protection recheck (`check-device-apple.sh`) and the
      battery baseline (Zach).

## F. Later, not on the near-term path

- [ ] **T20 — G5 privacy manifest symbol audit** (Claude). Add an undefined-symbol → required-reason
  audit to `apple_bridge.py` and declare the matching manifest entries. Use Apple's current
  list. Repeat after T17. This blocks TestFlight (Step 10), not the Simulator.
  - *Implemented 2026-12-11 in `5f53221`, after T17.* Both audits pass from that clean
    tree, along with both Apple scripts, the kill drill and the three local-stack drills
    (`ios-development.md` → Simulator evidence).
    - The device library imports file-timestamp (`stat` family) and disk-space (`fstatfs`,
      `statfs`) APIs. The disk-space calls come from the bundled SQLite, which reads the
      file system type.
    - ErNoteKit now ships a privacy manifest as a package resource, declaring `C617.1` and
      `E174.1`.
    - **Decided 2026-12-11 (Zach):** `E174.1`, backed by a low-storage guard. Recording
      doesn't start on a nearly full phone, and the app says why. The 500 MB floor is
      Claude's default.
    - The audit runs in the XCFramework build and, in `check-bridge-apple.sh` (which
      Bridge Apple CI runs), on the built Release app. Call sites are in
      `ios-development.md` → Privacy manifests.
  - **Open:**
    - Zach's review, before commit, of the two declarations and the 500 MB floor.
    - Step 10: the collected-data declaration (both manifests leave it empty) and Xcode's
      privacy report on the first archive.
- [ ] **T21 — G14 build-machine capacity** (Zach). After T5, delete the 26.5 Simulator runtimes
  and `Xcode_26.6.app`. Prune `target/apple-smoke` and old DerivedData between gate runs. Keep
  Docker at 2–3 GB.

## G. Critical path in parallel: sets the real-shift date

- [ ] **T22 — Approvals tracker with owners and dates** (Zach; Claude can draft the tracker).
  No tracker exists in `docs/ops` yet. Cover every item in `phase5.md`'s approvals track:
  - the consent and notice protocol, approved by counsel (California all-party consent;
    decline → solo);
  - the hospital BAA/DUA, pilot agreement, and IT/compliance approval for the device and network;
  - Deepgram BAA tier, with its no-retention configuration verified;
  - AWS BAA signature evidence, and confirmation that Bedrock is in scope;
  - the risk analysis and the retention/legal-hold policy (Q5);
  - named approvers;
  - the device incident runbook.
- [ ] **T23 — Production environment plan** (Zach). Plan enablement under
  `docs/ops/production-promotion.md`. It follows Phase 4 live staging acceptance, which
  continues alongside.

## Order

T1 → T2/T3 → T4 → T5–T8 → T9/T10 → T11/T12 → T13–T15, with T16–T19 starting once T16 is decided.
T22 and T23 start now and run throughout. T20 and T21 come before Step 10 or when convenient.
