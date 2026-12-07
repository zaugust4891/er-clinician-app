# Phase 5 — Part 0, Step 1, and Step 2 Implementation Plan

*Updated 2026-11-07 against repository revision `3f8afd7`, incorporating Dr. Joey's latest feedback.
Companion to [phase5.md](phase5.md), covering Apple setup, the Rust/Swift bridge, and the
device composition root. This work-package plan is accompanied by implementation records; Apple/device acceptance remains open.*

**Confirmed development setup — 2026-10-09:** Zach will use his existing **MacBook Air with
Apple M1** for Xcode, SwiftUI, Apple simulator/device builds, signing, and deployment. Linux
remains the primary Rust/backend environment. Part 0 configures the existing Mac and verifies
its toolchain; acquiring a Mac is already resolved.

**Execution decision:** start Phase 5 now. Zach handles manual AWS setup/live acceptance in
parallel; it does not gate these steps. The [server handoff](phase5-handoff.md) remains the
source for local API integration and later staging requirements. This plan changes no AWS state.

The outcome is an installable iPhone development app backed by a durable, offline Rust core.
Swift can create/resume a shift, manage patients, record consent and mode choices, read notes,
enter objective/chart context, and edit saved templates/prompts. Test adapters exercise
pause/resume and fixture-provided server events exercise review/sign/export. Actual recording
arrives in Step 4 and server generation in Step 7; neither is simulated as a production success.
The device never performs local transcription or AI generation. Existing CLI/server behavior
remains supported.

Part 0 needs three work packages, Step 1 needs four, and Step 2 needs six. The larger Step 2
breakdown reflects work the original outline leaves implicit: removing cloud dependencies,
persisting shift metadata, making failures recoverable, and defining safe command ownership.
These are implementation boundaries, not estimates of equal effort.

**Implementation update — 2026-11-17:** [Step 2 source and Linux verification](../../ops/phase5-step2-implementation.md) are implemented, including the real phone adapter. This document retains the work-package requirements; Apple builds/simulator/signed-device acceptance remain open. Step 3 sync is the next implementation slice.

## 1. Current baseline and corrections to the Phase 5 outline

The parent plan and linked records carry the current implementation status. These source findings guide the remaining acceptance and follow-on work:

| Area | Current evidence | Consequence for this plan |
|---|---|---|
| FFI and Apple app | `er-ffi`, `er-bindgen`, `er-device`, generated sources, and the Apple shell now exist | Source work is implemented; Apple execution remains an open gate. |
| Generation ownership | `GenerationPolicy` and explicit ownership replace the boolean; the remote implementation has no AI dependency | Keep CLI local-generation regressions and isolated remote tests. |
| Transcription ownership | Independent server transcription ownership exists alongside CLI per-encounter handoff; the device core has no transcriber | Preserve offline-before-upload and all-exit-path coverage. |
| Device dependency graph | `er-app/local-generation` gates AI, its adapter and errors; CLI/server opt in and device opts out | Preserve isolated dependency checks; an empty `axum/sqlx/aws-*` grep is insufficient. |
| Existing API contract | `er-api` already contains shared types and a feature-gated `ServerApi`/`RemoteRepository` | Step 3 should build on these rather than start duplicate `er-api-types`/`er-client` crates by default. No extraction is needed for Steps 1–2. |
| Local durability | SQLite migrations and scope-bound versioned device metadata are implemented; `ShiftSnapshot` remains CLI-only | Add Step 3 outbox/acks/cursors without replacing local persistence. |
| Recording modes and visit identity | `CaptureMode::{Ambient, Dictation}` and multiple `Encounter` snippets on one patient note already exist | Label Dictation as Solo dictation; pause closes a snippet and resume starts another on the same visit. Consent history and recorder/recovery metadata are now implemented locally. |
| Context and customization | Results include labs/imaging/vitals; medication/diagnosis/data-reviewed inputs exist. Local context and versioned template/prompt definitions now exist; chart adapters, result-review inbox and derived jobs remain future work | Add explicit sync/generation contracts in Steps 3/7. |
| Server identity/quota contract | Shift IDs are server-generated; patient/event/encounter/chunk/job IDs are client-stamped. General quota is 60 requests/minute/clinician | Retain a stable local shift ID and later map it to the server ID; do not assume client shift creation or unbounded per-patient polling. |
| Command failures | Start failure releases capture; stopped capture retains a stable pending event; empty/already-ended shifts end correctly | Maintain these failure outcomes as real hardware and sync are introduced. |
| Validation | `apply_event()` tolerates some invalid transitions, and some folds can no-op | Replay is not command validation. Device commands must reject invalid changes before persisting them. |
| Build infrastructure | Rust is pinned to `1.97.1`; required Linux/Apple bridge CI and executable check scripts exist | Execute the expanded Apple lane with bundled SQLite and record Mac/device evidence. |

Source files for review: [ShiftManager](../../crates/er-app/src/shift_manager.rs),
[EncounterDriver](../../crates/er-app/src/encounter_driver.rs),
[EventBus](../../crates/er-app/src/event_bus.rs),
[SQLite initialization](../../crates/er-store/src/db.rs),
[repository implementation](../../crates/er-store/src/repository.rs), and
[existing API crate](../../crates/er-api/Cargo.toml).

Three additional corrections affect the build and storage design:

- The original outline's `Xcode 16+` guidance has been replaced in `phase5.md`. Apple currently
  requires Xcode 26 or later and the corresponding version-26 SDKs for uploads. Select and record a supported stable release
  at setup time; distinguish its SDK from the app's deployment target. Recheck the requirement
  before distribution. [Apple upload requirements](https://developer.apple.com/news/upcoming-requirements/).
- `panic = "unwind"` belongs in a workspace-root Cargo profile. It cannot be set through a
  per-package profile override for `er-ffi`. [Cargo profiles](https://doc.rust-lang.org/cargo/reference/profiles.html).
- Do not carry forward the “no prod data, just edit the DDL” shortcut. Device installations
  survive app upgrades, including during development and TestFlight. Begin with migrations and
  preservation tests, without pretending these steps complete Phase 5's later PHI/resilience gate.

## 2. Scope and execution order

Start toolchain setup on the existing M1 MacBook Air, Apple account work and Swift workflow
design immediately.
Linux work on Step 1 and Step 2 can proceed while that setup is underway. Step 1's first exports
deliberately need no application dependencies; attach `er-device` only after Step 2 establishes
its dependency boundary.

The useful delivery order is:

1. Part 0: establish account ownership, configure the M1 MacBook Air, and create the Apple project
   skeleton plus fixture-backed SwiftUI workflow screens. No backend dependency.
2. Step 1: prove Rust → generated Swift → simulator/device linking, including typed panic errors.
3. Step 2.1–2.2: isolate generation and establish durable device storage.
4. Step 2.3–2.5: implement consent/capture policies, commands, context/preferences, views and the
   FFI object; progressively replace fixture state in the Swift shell with the real core.
5. Step 2.6: exercise recovery, compatibility and the persistent Swift workflow together.

No Phase 4 server deployment is required for these steps. The full workspace regression gate
does require the repository's local integration-test services. Local server events used to
exercise projection are test fixtures, not a production sync implementation.

Real audio/encoding, sync/reconciliation, token refresh, MDM submission, template execution,
derived-document generation, automatic chart refresh, WatchConnectivity, watch-mic capture,
Live Activity, reassignment and TestFlight remain in later steps. Local preference definitions
are not a generation engine. Preserve the parent plan's synthetic-data-only boundary.

**UI design timing:** workflow/navigation/screen-layout work begins in **Part 0**, using a
development-only Swift fixture adapter. Step 1 proves linking; Step 2 connects the persistent
local slice; Step 5 completes the workflows as sync/audio/generation become available. Start
with shift/patient workspace, Record/Note/Chart context, consent declined → solo, pause/wait/
resume, new-results review and template/prompt settings. Design loading/empty/offline/error
states alongside the happy path. Step 6 adds physical watch/lock-screen behavior.

Start designer sourcing and the product brand/name decision during Step 5. The full visual
design system, typography/color/component refinement, dark mode, iPad layout, and presentation
polish are **Phase 6**, completed before the real-shift pilot. This follows the
[remaining-phases roadmap](roadmap-remaining-phases-072026.md).

### 2.A Feedback translated into foundation work

| Joey's request | Part 0 / Step 1 / Step 2 deliverable | Follow-through |
|---|---|---|
| EMR/chart context | Fixture-backed chart view; explicit patient/visit binding and bounded manual context with source/time/review metadata. Show disconnected/partial/stale states. | Begin site/sandbox discovery in parallel. Step 7 includes selected context in generation; live reads are separately gated Phase 7 work. |
| Watch recording | Keep phone ownership and capture-source identity extensible; watch target builds as a shell. | Step 6A controls; Step 6B native watch-mic spike with durable transfer. No Rust/watch networking work in Steps 1–2. |
| Templates and saved prompts | Persist versioned per-section preferences and saved prompt definitions; Swift can edit, duplicate/reset and select defaults. | Steps 5/7 generate separate admission/discharge/custom artifacts without mutating the note. Style inference from sample notes is deferred. |
| Pause/resume | Explicit recorder state distinct from note phase; test pause/resume as stop/new snippet on the same visit, including another patient's intervening encounter. | Step 4 adds actual microphone/chunk behavior; Step 7 proves server merge. |
| Result updates | Context/result views distinguish new, reviewed, missing and stale data; synthetic preview of an offered update. | Step 7 adds candidate MDM/input revisions and acceptance; live arrivals need EMR integration. |
| Consent and solo | Durable per-visit consent; ambient/solo choice; Rust eligibility policy tested before hardware capture exists. | Step 4 enforces before mic activation and on revoke/switch/resume; every watch control obeys it. |

**First frontend milestone:** an iPhone can create two patients, select one, record consent,
enter/read manual context, edit a section preference and saved prompt, and relaunch with the
same identities and data. Unavailable recording/generation/EMR features are shown honestly.
Paused/result-arrival/derived-document previews use clearly labeled synthetic fixtures until
those capabilities land. This milestone does not wait for AWS or watch hardware.

## 3. Part 0 — Apple environment and project foundation

### 0.1 Establish hardware and account ownership

**Work**

- Use Zach's existing **M1 MacBook Air** as the Apple development machine. Verify its installed
  macOS, available storage, and compatibility with the selected Xcode release; record the working
  configuration. Keep Linux as the primary Rust/backend development and test environment.
- Confirm access to one physical iPhone representing the intended support floor and a compatible
  Apple Watch. These remain separate hardware requirements from the MacBook Air.
- Record the actual device/OS support matrix. Keep iOS 17/watchOS 10 as the proposed minimums
  from `phase5.md` until the intended devices and selected tools validate them; do not assume
  every intended user's device qualifies.
- Establish the Apple Developer team under the intended business owner. Prefer organization
  enrollment for this production product, with the legal entity, D-U-N-S information, Account
  Holder, and recovery ownership settled. If enrollment requires business action, track that
  dependency explicitly while simulator work proceeds. [Apple enrollment requirements](https://developer.apple.com/programs/enroll/).
- Record owners and access locations for signing certificates/private keys, provisioning
  profiles, and future App Store Connect credentials. Keep credentials outside the repository.
  An App Store Connect API key does not replace signing certificates and their private keys.
- Track physical-device access and enrollment separately. External TestFlight beta review
  cannot begin with an empty skeleton; schedule it after there is a distributable build.

**Output:** a short `docs/ops/ios-development.md` setup record with hardware, account owners,
support targets, and outstanding external dependencies. Do not put secrets or device identifiers
needed only by the developer portal into the document.

**Done when:** the M1 MacBook Air is ready for toolchain setup, the intended team/enrollment
path is documented, and the phone and watch needed for later hardware tests are available or
have a named delivery dependency.

### 0.2 Pin and verify the Apple/Rust toolchain

**Work**

- On the M1 MacBook Air, install the selected stable Xcode and required iOS/watchOS simulators;
  select it explicitly with `xcode-select`/`DEVELOPER_DIR`. Complete first-launch setup and
  license acceptance.
- Install the repository's pinned Rust toolchain and the targets
  `aarch64-apple-ios` and `aarch64-apple-ios-sim`; the latter is the local M1 simulator target.
  Add `x86_64-apple-ios` only if Intel simulator support is an actual team/CI requirement.
  No Rust watchOS target is needed.
- Record Xcode version/build, SDK versions, Rust version, deployment targets, and supported
  host architectures in the setup record. Do not silently upgrade Rust or use a floating Xcode
  selection to resolve failures.
- Build a small Rust static-library probe for device and simulator before introducing the
  full application graph. In Step 2, repeat cross-compilation with bundled SQLite and the
  actual device dependencies; the initial probe does not prove that larger graph works.
- Use a repository-owned UniFFI generator in Step 1, pinned with the runtime. Avoid depending
  on whichever global `uniffi-bindgen` happens to be installed.

**Done when:** the documented commands reproduce both Rust target builds and an unsigned iOS
simulator app build on the M1 MacBook Air. Record failures as platform/toolchain blockers,
separately from whether Linux unit tests pass.

### 0.3 Commit the Apple project, workflow shell and storage bootstrap

**Work**

- Create `ios/ErNote.xcodeproj` with shared schemes for the iPhone app, watch companion, widget
  extension, and app-hosted smoke tests. Reserve team-owned bundle identifiers and the phone/
  extension App Group. Record identifiers in checked-in non-secret configuration.
- Keep Rust linked only into the phone app. Watch and widget targets start as buildable shells;
  they do not open the clinical database or independently instantiate the Rust core.
- Add a small Swift `DeviceService` protocol, development-only fixture implementation and
  SwiftUI view models. Start shift/patient navigation, recording controls, chart context,
  note review and template/prompt settings now. The UniFFI adapter replaces local fixture
  operations in Step 2 without rewriting the screens. Keep domain validation in Rust once
  the real adapter is attached; do not duplicate the state machine in Swift.
- Use synthetic fixtures for ambient consent granted/declined/unknown, solo choice, paused/
  interrupted/waiting states, a new/corrected result, a stale MDM, and a separate admission or
  discharge draft. Include history, medications, vitals, labs, imaging, treatments and diagnoses
  in chart previews. Display source/freshness and unavailable EMR state. Disable real recording
  and generation until implemented; never show a running timer for simulated hardware in the
  real-core mode. Exclude fixture injection and seed controls from distribution builds.
- Set deployment targets consistently across Xcode and the forthcoming Swift package. Commit
  project configuration and shared schemes; ignore user settings, DerivedData, generated binary
  artifacts, and signing secrets.
- Add the microphone purpose string, phone background-audio capability, and privacy-manifest
  resources. Verify actual required-reason API use, including dependencies, before declaring
  reasons; declarations must describe the implementation. A background capability alone is
  not evidence that recording works. [Apple privacy manifests](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files).
- Establish the phone's Application Support directory helper before handing a path to Rust.
  Apply the protection class and backup exclusion selected in Phase 5 D4 before database
  creation. Keep the SQLite database and its WAL/SHM siblings inside that directory. Step 9
  still owns the complete protection/backup/retention verification.
- Keep the clinical database out of the App Group by default. Later extensions receive the
  minimum state needed for their UI, through the phone-owned design in Step 6.

**Touches:** `ios/ErNote.xcodeproj`, `ios/ErNote/`, `ios/ErNoteWatch/`, `ios/ErNoteWidget/`,
test targets, `.gitignore`, `docs/ops/ios-development.md`.

**Part 0 gate:** a clean checkout builds the phone, watch, and widget shells for their configured
simulators; the signed phone app installs and launches on the physical iPhone. The intended
Apple team and enrollment status are recorded. If team provisioning is pending, record the
partial result and keep the signed-device gate open. The synthetic phone workflow is navigable
without AWS or Rust application dependencies. Watch hardware availability gates Step 6 testing,
not the phone's local workflow; a buildable watch shell is not a recording implementation.

## 4. Step 1 — UniFFI boundary and reproducible Apple artifact

Implementation source and Linux verification are recorded in
[Phase 5 Step 1 implementation](../../ops/phase5-step1-implementation.md).
The Apple execution and physical-phone acceptance gates remain open.

### 1.1 Create the minimal bridge and pin its generator

**Work**

- Add `crates/er-ffi` with `lib`, `staticlib`, and `cdylib` outputs, UniFFI proc-macro scaffolding,
  and a small `uniffi.toml` establishing stable Swift/C module names.
- Select a current stable UniFFI release compatible with the pinned Rust toolchain, pin its
  exact version in workspace dependencies, and commit the lockfile change. Use that identical
  version for a separate workspace generator binary, such as `crates/er-bindgen`.
- Keep generator CLI features out of the shipped library's package build. Build Apple artifacts
  with `-p er-ffi --lib`, not `--workspace --all-features`.
- Start with `ping() -> Result<String, FfiError>` and the minimal local `DeviceConfig` record.
  Add test-only exports behind an explicit feature. Do not expose placeholders for the entire
  future API merely to match the sketch in `phase5.md`.
- Do not add unused `er-app`/`er-store` dependencies yet. Step 2 changes the final dependency
  direction to `er-ffi → er-device → er-app/er-store/er-domain`, with no reverse dependency.

Library-mode generation and a workspace-owned generator are supported UniFFI workflows.
[UniFFI binding generation](https://mozilla.github.io/uniffi-rs/latest/tutorial/foreign_language_bindings.html).

**Done when:** Linux builds/tests the small crate, the generator runs from the checkout with
`--locked`, and generated Swift contains the intended throwing API and DTO types.

### 1.2 Make errors and panics an explicit boundary contract

**Work**

- Define a UniFFI error enum with stable cases for invalid input, invalid state, missing
  entities, storage failure, closed/busy device, and internal failure. Add network/auth cases
  when those operations arrive. Map application errors by category, never by string matching.
- Wrap each handwritten export, constructor, and method in the small `ffi_guard` helper.
  Catch unwind and return a typed internal error with a safe diagnostic code. Do not return
  raw panic text, SQL errors, paths, tokens, transcripts, or free-form clinical input.
- Define `[profile.ios-release]` in the root manifest, inheriting from `release` and explicitly
  using `panic = "unwind"`. Ensure the build script rejects or detects conflicting panic-abort
  flags. A normal `cargo test` run does not validate the shipped artifact's panic strategy.
- Audit the panic hook as well as error mapping: catching an unwind does not stop the hook
  from printing its payload. Initialize a PHI-safe hook once at the phone boundary, and keep
  library code from repeatedly replacing process-global hooks. Use synthetic sentinels in
  tests to verify payloads do not enter diagnostics.
- Define the Step 2 response to a panic during a command: fault that device handle, reject
  further mutations, and require explicit close/reopen and replay. Do not recover a poisoned
  lock with `into_inner()` and continue as though the command completed.
- Add a feature-gated, throwing `panic_for_test()` export. Keep separate test artifacts so
  the generated test API cannot accidentally enter a release package.

UniFFI already intercepts unwinds in its generated scaffolding; the application guard provides
the typed, sanitized error and handle-recovery policy. It does not make aborts, allocation
failure, or foreign-language traps recoverable. Validate the behavior in generated Swift,
rather than assuming the generic UniFFI panic path behaves like a declared error.
[UniFFI panic handling](https://mozilla.github.io/uniffi-rs/latest/internals/rust_calls.html).

**Done when:** Rust tests cover normal/error/panic paths and error sanitization; the optimized
simulator artifact throws a typed error on the deliberate panic and a subsequent stateless
`ping()` succeeds. Step 2 adds the stateful fault-and-reopen case.

### 1.3 Build and package both Apple slices from one script

**Work**

Implement `scripts/build-xcframework.sh` as the sole artifact-building entry point:

1. Validate the selected Xcode, Rust targets, deployment target, profile, and allowed features;
   fail clearly on an unsupported host or missing prerequisite.
2. Build the pinned host-side generator and the metadata-bearing library with `--locked`.
   Use library-mode generation. If generating from a host `cdylib`, use the same public API
   features as the Apple builds and check that target-specific configuration does not change
   the exported interface.
3. Build `liber_ffi.a` separately for `aarch64-apple-ios` and `aarch64-apple-ios-sim`, with an
   explicit iOS deployment target. Surface bundled-native-library/linker failures immediately.
4. Stage generated Swift, the C header, and the module map with matching names. Package the
   static libraries and headers using `xcodebuild -create-xcframework`. Device and simulator
   are separate platforms even when both are arm64; do not combine them with `lipo`.
5. Assemble `ios/ErNoteKit`: a binary target for `RustCore.xcframework`, a Swift wrapper target,
   and the library product imported by the phone. Validate module-map imports and link settings
   through the real Xcode smoke target.
6. Produce a build manifest recording commit, lockfile hash, generator version, toolchain,
   profile/features, deployment targets, and artifact hashes. Stage output in a temporary
   build directory and replace the package artifact only after the entire build succeeds.

Commit the package manifest and generated production bindings/header/module-map sources;
ignore the XCFramework and other binary output. Regeneration has a check mode that fails on
source drift. Keep panic-test generation/output in an isolated build directory, with its own
matching bindings and framework. Retain release symbols needed for later diagnostics.

Use Apple's XCFramework packaging model; Rust static libraries do not require turning the
generated Swift wrapper into a separately distributed binary Swift framework.
[Apple XCFramework packaging](https://developer.apple.com/documentation/xcode/creating-a-multi-platform-binary-framework-bundle).

**Done when:** the script builds a valid package from a fresh checkout, a repeat build leaves
the checked-in generated sources unchanged, and a failed build cannot leave mixed-generation
bindings and binaries in the package.

### 1.4 Establish the integration checks before expanding the API

**Work**

- Add `scripts/check-device-deps.sh` that checks the resolved normal dependency graph for the
  actual device features and target. Exclude `er-server`, `axum`, `sqlx`, AWS SDK crates,
  `er-ai`, and enabled cloud STT. Check generator/build dependencies separately so legitimate
  host tools do not produce misleading failures.
- Run the graph check as a package-specific build, isolated from workspace test feature
  unification. Re-run it after `er-device` is attached. In Step 3, a deliberate Rust HTTP
  client is allowed; cloud AI implementations remain excluded.
- Add an iOS app-hosted XCTest smoke suite: import package, call `ping`, round-trip the config
  fixture, and test the deliberate panic. Use `xcodebuild test` on an iOS simulator. Plain
  host `swift test` is not a substitute for an XCFramework containing only iOS slices.
- Keep the fixture-backed Swift screens runnable while the bridge is minimal. Add the real
  adapter's health/config path first; Step 2 introduces consent, recording-state, context and
  preference DTOs with their actual persistence. Do not hold the shell behind token acquisition,
  a reachable server, or placeholder all-features FFI exports.
- Add a production-artifact check that test exports and their generated Swift declarations are
  absent. Also build/link the production package with test features disabled.
- Provide a single macOS check script and a Linux counterpart suitable for CI. Provision a
  macOS runner and wire the simulator/dependency checks into the chosen repository CI; this
  foundation should not wait for Step 10's TestFlight automation. Until the runner is available,
  record manual gate evidence and keep CI enablement visibly outstanding.

**Step 1 gate:** clean-checkout generation, device/simulator packaging, Swift throwing behavior,
production artifact isolation, and dependency checks pass. The phone smoke app runs on the
physical device. Record the exact macOS/toolchain used; Linux success alone does not close this gate.

## 5. Step 2 — Durable device core with server-owned generation

Source implementation, file inventory, decisions, verification evidence and Step 3 handoff are in [the Step 2 record](../../ops/phase5-step2-implementation.md). The Apple/device gate below remains open.

### 2.1 Separate device capture from local transcription and AI implementation

**Work**

- Replace the ambiguous generation boolean with an explicit policy. Preserve the original
  `Local`/`Remote` semantics, but do not implement `GenerationMode<S: er_ai::Summarizer>` in a
  way that still requires `er-ai` to compile for remote-only builds.
- Introduce a small generation-policy interface in `er-app`, with a dependency-free remote
  implementation and a local adapter around the existing `Summarizer`. Gate the local adapter,
  de-identifier, AI-specific errors/imports, and provider dependency behind `local-generation`.
  Have CLI/server consumers explicitly request the features they need; build `er-device`
  against `er-app` without local generation. Keep policy results provider-neutral inside the
  shared orchestration layer.
- Model transcription ownership separately from generation ownership. The device always uses
  a server-owned transcription policy, including before any upload succeeds. Preserve the
  existing CLI's per-encounter upload handoff where it is still needed.
- Route every encounter exit through that policy: explicit stop, patient selection change,
  user pause, consent revocation, clearing selection, interruption, end shift, and orderly close.
  Audit `EncounterDriver::switch_patient`,
  which currently calls the transcribing stop path directly.
- The remote/device path may publish `AudioStopped`; it must never locally author
  `TranscriptReady`, `EncounterSummarized`, `MdmGenerated`, or `TriggerMDM`. Remote local-MDM
  invocation returns a typed unsupported/invalid-state error, not `CliError` text as a contract.
- Preserve local CLI summary/MDM behavior, including failure handling and de-identification.
  Keep existing test assertions as the regression specification while adapting construction
  to the new policy types. Mark local-only integration targets with the appropriate required
  feature; retain remote-policy tests that run with `er-app --no-default-features`.
- Reuse `CaptureMode::Ambient` and `CaptureMode::Dictation` (UI label **Solo dictation**).
  Keep capture mode independent of transcription/generation policy. Both device modes use
  server STT and generation, even when the phone is offline.
- Define capture eligibility in Rust: an open visit, permitted note phase, explicit patient,
  no conflicting active segment, applicable granted consent for ambient, and hardware permission
  when a real adapter exists. Solo is an explicit clinician-only choice; do not infer it when
  consent is declined. Unknown/declined/revoked consent cannot authorize ambient recording.
- Define pause as closing the current recording snippet while retaining the visit and selected
  patient; resume creates a fresh encounter ID on the same visit. Recording state is independent
  of `NotePhase`. Keep mode/source on each snippet and recheck eligibility on every resume or
  switch. No new clinical `Paused` phase is needed. Step 2 tests these rules through a test
  capture adapter; hardware-facing commands are added to the production bridge in Step 4.

**Touches:** `er-app/Cargo.toml`, generation policy module, `shift_manager.rs`,
`encounter_driver.rs`, `error.rs`, and affected CLI/server constructors/manifests.

**Tests:** a policy matrix covering local CLI, remote CLI with upload ownership, and device
capture before any upload. Exercise all stop paths with transcriber/summarizer spies that fail
if invoked unexpectedly, in both ambient and solo modes. Assert the actual persisted event
variants, not just invocation counts. Include consent-blocked starts, pause/resume and revocation.

**Done when:** existing generation regressions pass and the isolated device dependency graph
contains no AI/provider code. A remote flag with an unused Claude implementation still linked
does not satisfy this gate.

### 2.2 Add durable device metadata and a supported migration path

**Work**

- Add `er-device` as the composition root and a typed SQLite metadata interface in `er-store`.
  Reuse `SqliteRepository`; do not expose a raw SQL escape hatch to Swift or use `shift.json`
  as the device's authoritative state.
- Persist shift identity/start/end, patient records including room labels, patient ordering,
  membership, and selected patient. A versioned snapshot payload per shift is sufficient;
  relational tables are unnecessary solely to replace a small JSON structure. Keep prior
  ended shifts instead of overwriting the only metadata row when the next shift begins.
- Treat the current patient-note identity as the app's visit identity. Resuming a recording
  reuses that identity; a later independent ED visit gets a new one even for the same person.
  Keep optional external patient/visit mappings separate, source-qualified and absent until
  verified. A room label is never an EMR identity. Preserve a stable local shift ID plus an
  optional server-shift mapping slot; the current server generates its own shift ID.
- Persist consent history per visit: unknown/granted/declined/revoked, recorded time, opaque
  actor/scope, policy version and monotonically increasing revision. Bind capture metadata to
  the consent revision and mode at start. Missing consent defaults to unknown. This records a
  clinician action, not a substitute for an approved patient-consent process. Keep this metadata
  local until Step 3 defines and tests its sync contract; do not invent existing NoteEvent fields.
- Persist recorder/recovery metadata separately from note phase and selection: last mode/source,
  last confirmed segment boundary, paused reason, pending stop and interrupted state. Never
  persist a flag that automatically claims the microphone is running after reopening.
- Add versioned per-clinician template and saved-prompt definitions in the scoped store. A
  template contains per-section style/structure preferences; a prompt definition contains a
  name, output kind (admission message/discharge instructions/custom) and bounded instructions.
  Edits create immutable versions under stable IDs; save/duplicate/reset/select-default survive
  relaunch. Archive rather than erase versions referenced later by generation. Do not store
  generated outputs inside template definitions or note sections.
- Add bounded manual/pasted chart-context records with explicit visit, category, text/value,
  clinician-supplied source, clinical/entered times and review state. Reuse existing structured
  result/medication/diagnosis events where they fit; keep richer history/context metadata distinct
  until Step 3/7 defines its wire/projection contract. Entering context does not assert that it
  was reviewed, imported from Epic, or included in an MDM. External provenance fields may be
  absent for manual data; never manufacture EMR IDs.
- Define the store's scope in `DeviceConfig` using an opaque account/organization scope key.
  Bind a database to its scope and reject mismatched opens. Use a fixed synthetic scope in
  the smoke app; later authenticated setup supplies the real scope. This is local isolation,
  not a replacement for server authorization. Do not silently reuse one clinician's database
  for another sign-in or destructively migrate the existing CLI database.
- Add ordered schema migrations with a recorded version. Support fresh creation and the current
  events/snapshots-only schema. Apply migrations transactionally, reject unsupported newer
  schemas, and leave existing data intact on failure. Serialization of metadata also needs an
  explicit version and upgrade path.
- Encapsulate metadata reads/writes behind typed methods with transactions for a shift plus its
  patient membership/selection update. Preserve globally unique shift/patient/event IDs for
  Step 3; map the local shift to the server shift without changing local references. Patient/
  encounter/event identities are reused on upload, not reminted. Add context/preference updates
  through similarly typed methods, with expected-version checks for stale editors.
- Enforce one live device core per database path with an ownership guard held for its lifetime.
  Reject a second open deterministically; SQLite's write lock alone does not prevent two cores
  from maintaining conflicting in-memory projections.
- Set deliberate connection behavior for WAL, foreign keys, bounded busy waits, and durability.
  Recommend `synchronous=FULL` initially for acknowledged clinical writes; measure any later
  relaxation. Surface read-only, disk-full, lock, corruption, and migration errors to callers.
  Never recreate an unreadable database as an empty successful launch.
- Reopen by loading metadata and rebuilding notes with the existing snapshot/checksum/replay
  path. A registered patient with no events still exists as an empty note. Validate metadata
  references; treat a corrupt snapshot as rebuildable, but corrupt authoritative events or
  patient metadata as an explicit recovery failure.

**Touches:** `crates/er-device/`, `er-store` device metadata/migration code, and local store tests.
Do not add `server_seq`, sync cursors, or the chunk queue yet; those require their later consumers.

**Tests:** fresh/repeated open, upgrade from the current schema, failed migration rollback,
future-schema rejection, scope mismatch, stable patient order, metadata with no note events,
concurrent-open rejection, and reopen after ending one shift and starting another. Include
consent history/revision, paused/recovery metadata, manual provenance, versioned template/prompt
edits and account isolation; a failed save must preserve the prior acknowledged version.

**Done when:** acknowledged metadata changes survive reopening the database, no device state
depends on a working directory or a separate JSON file, and the existing event/snapshot data
survives upgrades unchanged.

### 2.3 Implement validated local commands and truthful recovery

**Work**

- Expose the local operations: create/resume/end shift; add/list/select/clear patient; consent
  choices; mode preferences; objective/manual context; template/prompt editing; note reads;
  review/sign; export. Keep start/pause/resume/stop methods available to the Rust core and test
  harness even before hardware capture arrives, without exposing fake recording to production UI.
- Stage shift/patient metadata changes, commit them, then update the in-memory manager and
  notify observers. Adapt the current infallible patient-registration helper accordingly;
  a failed database write must not leave a patient visible only in memory.
- Add shared application validation for patient membership, expected lifecycle phase, active
  encounter constraints, objective-data parsing, and signed-note immutability. Reuse the existing
  conversions/domain checks. Invalid commands must fail before the event append, rather than
  rely on a later fold ignoring the event.
- Make UI mutations identify their intended patient explicitly. The user can submit a lab form
  after selection changes; applying it to whichever patient happens to be active would be
  unsafe. Validate the supplied identity inside the serialized command. Preserve CLI convenience
  methods through the same validation path.
- Implement review, sign, note read, and export for an explicit patient without temporarily
  changing the active capture patient. Reuse the current formatter and fallback behavior.
- Keep consent and pause/resume commands patient/visit-specific. A decline/revocation cannot
  be cleared by changing selection; a resume or switch checks the destination's own consent.
  Revocation requests hardware stop first even if persistence fails, retaining pending-stop
  recovery state. Solo still requires an explicit mode choice. Test that no mic start occurs
  on a rejected ambient command and no success notification precedes durable state.
- Pause keeps the visit open and finalizes only the current snippet. Waiting for labs can be
  a pause reason; it must not fabricate new results. Resume appends a new snippet, with a new
  encounter ID and later chunk indices starting at zero, instead of reopening the finalized
  snippet. The test timeline must include A → pause → B → return/resume A and one merged A note.
- Reject capture/resume for Signed and for PendingSignOff under current domain transitions.
  Finalizing may return to capture, preserving prior MDM text while indicating that new inputs
  require review. Do not invent empty audio events to reopen phases. New MDM candidate acceptance
  and explicit reopen transitions are Step 7 work.
- Fix `end_shift()` to stop only when an encounter exists, end an empty/open shift successfully,
  and make ending the already-ended shift idempotent. `start_shift` returns a typed conflict
  when a shift is already open; expose a separate read/resume operation.
- Fix encounter failure ownership: starting capture then failing to persist must release the
  capture resource; stopping capture then failing to persist must retain a recoverable pending
  stop. Distinguish “hardware stopped, event pending” from “recording.” Preserve the pending
  event's ID across retry, and do not project or notify success before it is durable. If needed,
  add a narrow caller-supplied-event-ID publish method with matching duplicate validation.
- Keep switch/end persistence semantics explicit. In this step, stop the old encounter first,
  then commit selection/end metadata. If the second stage fails, retain the prior selection/
  open shift with capture stopped, return an error, and allow retry. On restart, committed
  events and metadata reproduce that state. Do not silently start another encounter after a
  partial failure or describe these two writes as an atomic transaction.
- For now, selecting a patient does not start real audio, and clearing selection stops the
  encounter and clears attribution. `set_active_none` must not claim to record into an
  unassigned buffer before Step 8 implements one. Use test capture adapters only in tests;
  production audio entry points remain absent until Step 4.
- Keep template/prompt updates independent of clinical note mutation. Define length limits,
  allowed output kinds, nonempty names and expected-version validation. Reject stale saves
  visibly. Do not add `run_prompt`/`request_mdm` methods returning fixture text as success.
- For manual context, validate category, patient/visit, timestamps and bounded input; preserve
  source and review state through editing/reopen. Local metadata does not claim a server input
  revision. A new-results fixture may drive the preview banner, but real MDM staleness/candidate
  acceptance requires Step 7's server/domain contract and cannot be guessed from a UI timer.
- Accept checked UTC epoch-millisecond timestamps at the device command boundary and pass
  them through to relevant event constructors. Reject impossible/future/out-of-order switch
  times under a documented policy. Delayed watch taps need Step 6's reconciliation design:
  backdating an event alone cannot relocate already-recorded or uploaded audio.
- On reopen, distinguish a selected patient from an active microphone. An unfinished encounter
  requires an explicit interrupted/recovery state; never claim recording resumed automatically,
  fabricate a transcript, or silently extend the recording window to launch time. Block a new
  encounter until the incomplete one is reconciled. Tests may supply a known stop time; the
  hardware interruption/evidence policy is completed with Step 4.

Normal event writes retain the existing order: validate → append → project → notify. Snapshots
remain an optimization. If an event commits and an unexpected projection failure occurs, fault
the handle and rebuild; do not report the operation as safely retryable with a new event ID.

**Tests:** unknown/wrong patient, writes to signed notes, selection changing before form submit,
stop without active capture, end without capture, same-patient selection, clear selection,
append failures during start/stop, metadata failure after stop, and interrupted reopen. Also
cover pause/resume IDs and modes, independent consent across patients, revocation with store
failure, stale preference saves, and preferences/derived previews leaving note content unchanged.

**Done when:** each operation has a documented success/error result and a deterministic restart
outcome; rejected commands leave no clinical event behind. No local command can accidentally
generate content or redirect another patient's data.

### 2.4 Define device views and the supported Step 2 API

Keep plain read models/configuration in `er-device` and UniFFI `Record`/`Enum` definitions in
`er-ffi`. Use small, explicit conversions. The core must not depend on UniFFI, and no Rust
domain object, trait-object state, raw event payload, or section-history internals cross the bridge.

| Surface | Step 2 contract |
|---|---|
| `DeviceConfig` | Protected data-directory path and opaque store scope; validate before opening. No unused required token provider or live server configuration yet. |
| `ShiftDto` | ID, start/end times, selected patient ID, and explicit open/ended state. |
| `PatientDto` | App patient/visit ID, complaint, optional room, phase, stable position and recording eligibility. No invented Epic identifiers. |
| `NoteDto` | Patient ID, phase, flat note sections, objective data needed for display, encounter/audit counts, projection version, and recovery status where relevant. |
| `ConsentDto` | Visit ID, unknown/granted/declined/revoked, recorded time, policy version and revision. Missing means unknown, never granted. |
| `RecordingStateDto` | Explicit patient/visit, mode, source, segment ID if present, unavailable/ready/recording/paused/interrupted/pending-stop, boundary time and recovery reason. Actual hardware capability is unavailable before Step 4; fixture/test state is separate. |
| `ChartContextDto` | Existing objective data and bounded manual/pasted context; category, source, clinical/entered time and review state. Display unavailable/missing/partial separately from negative findings. Fixture chart arrivals carry fixture labeling and no claim of live connectivity. |
| `TemplateDto`, `SavedPromptDto` | Stable definition ID, version, display name, section preferences/output kind, bounded instructions and selected default/archive state. No generated document or provider code. |
| Objective inputs | Typed medication/disposition variants; validated identifiers, optional fields, and explicit target patient. Keep clinical parsing/validation in Rust. |
| Device object | Open/close, current shift/resume, shift/patient/consent/mode commands, objective/context commands, template/prompt editing, note/review/sign/export. All failure-capable calls return declared errors. |
| Listener | Note/shift/selection/consent/recording/context/preferences invalidation with IDs/revisions. Fetch state from the core; notifications contain no clinical/prompt text. |
| Deferred methods | No functional `push_audio`, recording start/pause/resume in the production FFI, token refresh, `sync_now`, `request_mdm`, job polling, chart refresh, prompt execution, candidate acceptance, segment listing or reassignment yet. Add these with their implementation steps. |

Document timestamp units, optional-vs-empty fields, integer ranges, string/input limits, ordering,
and error meanings. Generated Swift and Rust artifacts ship together; add an interface version
to build diagnostics rather than supporting arbitrary mismatched binding versions.

**Tests:** map a rich note containing all supported objective data and absent sections, preserve
Unicode and timestamps, cover every exposed phase/enum, and round-trip representative values
through generated Swift. Include consent unknown/declined, ambient/solo, paused/interrupted,
manual context with missing source IDs, template versions and saved-prompt kinds. Test the
recording-capability flag and ensure the real adapter cannot show a fixture as active hardware.
Testing Serde alone does not exercise the FFI representation.

**Done when:** the smoke app can render useful shift/patient/note state without parsing domain
JSON or reproducing business rules in Swift.

### 2.5 Wire one owned core, execution context, and notification lifecycle

**Work**

- Let `DeviceCore` own its local repository, event bus, projections, capture/generation policies,
  and runtime. A production device bus always has a repository; an in-memory-only bus is test
  support, not an offline fallback after a storage failure.
- Use one dedicated Rust command thread to own `DeviceCore` and its Tokio runtime. Make the
  UniFFI `ErDevice` object a `Send + Sync` handle over a bounded command channel. This gives the
  current synchronous `ShiftManager::block_on` calls a known non-Tokio calling context and
  serializes mutations. It is a deliberate refinement of the sketch's `Mutex<DeviceCore>`.
- Create, use, and drop the runtime on its owner thread. Do not call its blocking methods from
  a Tokio worker or let the final runtime drop happen arbitrarily on a Swift executor thread.
  Fail queue admission with a typed busy/closed error. Once admitted, a command must have a
  definite outcome; do not add timeouts that return failure while a queued mutation later commits.
- Catch command-thread panics there as well as at the exported call boundary. Return a safe
  error to the waiting caller, fault the handle, and release resources deterministically.
- Deliver callbacks after durable publication and outside the command execution context and
  all database/projection locks. Use a separate bounded notification dispatcher, coalesce
  invalidations, and recover from lag with a full refresh notification. Callback re-entry for a
  read must not deadlock the core or stall persistence.
- Add explicit, idempotent `close()`: stop admission, resolve accepted work, close resources,
  stop callbacks, and release foreign listeners. Define behavior for close during a command and
  from a callback. Avoid an `ErDevice`/Swift-listener retain cycle; teardown must not depend on
  a callback retaining the object forever.
- Implement a small Swift adapter that runs blocking FFI calls on a dedicated serial background
  queue and delivers UI state on `MainActor`. Merely placing a blocking call inside an async
  Swift method is insufficient. Do not call the FFI synchronously from the main thread.
- Implement the real adapter behind the Part 0 `DeviceService` protocol and switch local
  operations to it incrementally. Keep fixture and real stores separate, show which development
  mode is active, and never fall back to synthetic success after a real persistence failure.
  Keep unavailable audio/generation/EMR controls disabled in the real-core mode.
- Audit reused application/store tracing paths as part of this composition. Safe FFI errors
  do not sanitize logs emitted earlier by snapshot or persistence code; keep clinical content,
  raw error payloads, and database paths out of device diagnostics.

**Tests:** concurrent calls serialize, callback re-entry works, slow/lagged listeners do not lose
durable events, repeated open/close releases the database and threads, close rejects later work,
and a command panic cannot hang the waiting Swift caller. Assert `Send + Sync` for the exported
handle at compile time.

**Done when:** Swift controls one predictable local core; database work and callbacks cannot
deadlock one another; a faulted core can be closed and reopened against durable state.

### 2.6 Prove the device lifecycle, failures, and compatibility

**Work and acceptance scenarios**

| Scenario | Required evidence |
|---|---|
| Local shift | Create shift and two synthetic patients with rooms; ordering and explicit selection survive reopening. A patient with no events survives too. |
| Capture ownership | With test capture adapters, start/pause/resume/stop/switch/revoke/end through every exit path in ambient and solo mode; persist capture events and zero local transcripts/summaries/MDM events. |
| Consent and solo | Unknown/declined/revoked rejects ambient before the adapter starts; explicit solo remains available for clinician-only dictation. One patient's consent cannot authorize another's capture. Revocation stops despite a persistence failure and leaves recoverable state. |
| Return visit segment | A ambient segment → pause/wait → B solo segment → resume A with a new segment ID. Same A visit/note, no audio across the wait, mode retained per segment, signed/PendingSignOff resume rejected. |
| Context | Manual/pasted context survives relaunch with correct visit/category/source/review state; missing data is not normal data. A wrong-patient input fails; fixture result arrival is visibly synthetic. |
| Preferences | Section style and admission/discharge/custom prompt definitions survive save/edit/duplicate/reset/reopen. Old versions remain stable; stale writes fail. Changing preferences or viewing a derived-output fixture leaves the clinical note byte-for-byte unchanged. |
| Server consequences | In a Rust-only fixture, seed server-authored transcript, summary, MDM, and transition events through the repository; reload/project them, review/sign, then compare export with existing formatting behavior. No production event-injection export. |
| Crash recovery | Drop in-memory state and reopen; separately terminate a child process after an acknowledged write, without orderly close. Verify IDs, ordering, metadata, and note projection. Graceful drop alone does not prove crash recovery. |
| Interrupted command | Inject failures before append, after durable append, and between stop and selection/end metadata. Recover without duplicated events, false recording state, or patient reassignment. |
| Storage integrity | Migration/metadata failures preserve the database; a corrupt snapshot rebuilds from events; corrupt authoritative data produces an explicit failure. |
| Boundary failures | Typed invalid-input/store errors reach Swift; panic-test builds fault a stateful handle, reject subsequent mutations, and reopen successfully. Synthetic secret/clinical sentinels are absent from logs/errors. |
| Thread/lifetime behavior | Re-entrant and slow listeners, queue saturation, concurrent close, and repeated construction/destruction behave as documented. |
| Existing behavior | Local generation, persistence/crash recovery, CLI remote ownership, and server regression suites remain green. |

Extend the existing `er-app/tests/{generation_integration,persistence_integration,crash_recovery}`
coverage where it protects shared behavior, and add file-backed `er-device` integration tests
for its new composition root. Add only the fault-injection seams these cases require; avoid a
generic testing framework.

Update the iPhone workflow shell to open the real protected SQLite path, create two synthetic
patients through the public API, select one, record consent/mode preferences, enter/read an
objective item and manual context, edit a section template and saved prompt, and survive app
relaunch without reseeding duplicates. Test unknown/declined consent and unavailable microphone
states through Swift; test actual pause/resume with the Rust capture adapter. Fixture-only
generation/signing stays in the harness until sync exists. A separate synthetic preview can
show result updates/derived artifacts without writing those into the real store.

**Step 2 gate:** Linux device tests, existing workspace regression tests with required services,
isolated device dependency checks, both Apple target builds, and simulator smoke tests pass.
The physical iPhone exercises persistent patients, consent, manual context and preferences
through the real FFI/core/store path without AWS. The test capture policy enforces consent,
solo and pause/resume; stopping any device encounter performs no local STT or AI work. All
failure/recovery cases above have explicit outcomes. Record simulator and signed-device
evidence independently; fixtures never close the real audio or generation gates.

## 6. Files and verification expected at completion

| Area | Expected files/changes |
|---|---|
| Rust workspace | Root dependency/profile changes and lockfile; new `er-ffi`, `er-bindgen`, `er-device` crates. |
| Shared behavior | `er-app` generation/transcription and consent/capture policies, explicit-patient validation, pause/resume and failure handling; consumer construction changes. |
| Persistence | `er-store` migrations and typed shift/consent/recovery/context/preference metadata operations, with preservation/recovery coverage. |
| Device views | Recording/consent/context/template/prompt read models and FFI conversions. Keep these core models free of UniFFI and provider dependencies. |
| Apple shell | Xcode project, shared schemes, phone workflow screens, fixture/real service adapters, watch/widget shells, storage bootstrap and app-hosted tests. |
| Package/build | `ios/ErNoteKit`, generated source artifacts, build manifest output, XCFramework/dependency/check scripts. |
| Operations | `docs/ops/ios-development.md`, CI validation configuration, recorded gate evidence and external blockers. |

The minimum Rust verification includes the following; the implementation should put repeated
commands in the check scripts and document any newly introduced feature names:

```bash
cargo fmt --all -- --check
cargo test --locked -p er-device -p er-ffi
cargo test --locked -p er-app --no-default-features
cargo test --locked --workspace
cargo clippy --locked --workspace --all-targets -- -D warnings
scripts/check-device-deps.sh
```

Use the repository's documented local-service environment for full workspace tests, including
Postgres and the audio worker's local dependencies. The package-specific device build/test
must also run in isolation so workspace feature unification cannot hide an accidental dependency.
Run the Apple check script against both production and isolated panic-test artifacts. Retain
command results, tool versions, and any skips in the gate record; a skipped macOS or service test
is not a pass. This document change itself does not require running these future implementation tests.

## 7. Handoff and decisions to carry into later steps

- **Step 3:** extend `er-api` deliberately; add durable sync without replacing local SQLite with
  `RemoteRepository`. Decide how snapshots are invalidated/rebuilt when `server_seq` changes
  projection order. The current local-sequence snapshot fast path is not automatically valid
  under D6 reconciliation. Map the local shift to the current server-generated shift ID and
  register patients before sending events. Define explicit compatible sync contracts for consent,
  context and preferences; do not send unsupported fields. Budget polling against current quotas
  from [the handoff](phase5-handoff.md#polling-and-remaining-product-decisions).
- **Step 4:** replace the test capture adapter with the real audio pipeline, preserving pending
  stop/recovery semantics. Define how actual chunk boundaries, durable capture evidence, and
  interruption times reconcile with events. Enforce consent before mic activation and on revoke/
  switch/resume; each pause ends a segment and each resume begins another. Confirm accepted
  audio container/provider decoding and keep solo's clinician-only meaning explicit.
- **Step 5:** complete the already-started Swift workflows, connect authenticated store scope
  and token provider, and replace remaining fixtures when their contracts land. Include chart
  source/freshness, new-result review and separate derived-document UI. Start designer sourcing
  and brand/name work for Phase 6. Review/sign fixtures do not replace the server round trip.
- **Step 6A:** resolve delayed, duplicate and out-of-order watch control commands with audio
  attribution and consent revision; timestamps alone do not establish correctness. Keep phone
  ownership of the database. **6B:** run a bounded watch-mic feasibility spike, then ship only
  after durable transfer/import, source handoff, protection, quality and battery gates pass.
- **Step 7:** extend server DTOs/storage/jobs for template execution, selected chart context,
  versioned MDM candidates and separate derived-document outputs. Today `MdmRequest` carries
  only `job_id`; a template picker does not make the worker template-aware. Review/accept must
  revalidate note/input versions, respect signed immutability and reject stale candidates.
  Admission/discharge/custom outputs keep their source-note/prompt versions and never overwrite
  the source note. Test corrected/duplicate/new results and result arrival during generation.
- **Steps 8–9:** introduce unassigned capture/reassignment and complete the privacy, backup,
  retention, interruption, and soak gates. No patient/no consent defaults to paused; recovery
  buffers cannot bypass consent. Include chart context, preferences, derived documents and
  watch audio if shipped. These foundations do not certify those gates complete.
- **Step 10:** extend existing Apple build validation to signed distribution and TestFlight.
- **EMR parallel track:** identify the target site/integration owner, sandbox/access process,
  patient/visit mapping, resources/scopes and update mechanism. Capture a read-spike result or
  concrete blocker. This is the highest-priority integration discovery, but neither live Epic
  nor AWS acceptance is a prerequisite for the local Swift slice. Parent §9 governs the
  updated sequencing; later production READ/WRITE retains integration-specific gates.

When implementation lands, add an implementation record here and update the corresponding
baseline/dependency statements in `phase5.md`. Report Part 0, Step 1, and Step 2 gates separately
so unavailable hardware, pending enrollment, or unrun integration tests stay visible.

**Next execution slice:** Step 3 outbox/reconciliation and the explicit metadata-sync contract. Run the expanded Apple/physical Steps 1–2 acceptance on the M1 in parallel; do not wait for audio, watch, or AWS to begin local sync implementation.
