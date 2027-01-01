# Phase 5 — Swift Frontend, Device Core & Clinical Workflows

*Updated 2026-12-06: Phase 5's goal is now a **shift-ready product for Dr. Joey's first real ED shift** (see [Phase 5 goal](#phase-5-goal-shift-ready-for-dr-joey)). Earlier update 2026-11-17 covered the Step 2 source implementation; Apple/device acceptance remains open. See the [implementation record](../../ops/phase5-step2-implementation.md) and the [Mac gaps plan](phase5-mac-gaps-steps1-4.md).*

**Start Phase 5 now.** Zach will complete the remaining manual AWS setup and live Phase 4 acceptance in parallel. Apple setup, UniFFI, the offline device core, and SwiftUI workflow development do not wait for staging. Use the existing **M1 MacBook Air** for Apple work and Linux for Rust/backend work.

Companions: [Part 0 / Steps 1–2 implementation plan](phase5-part0-step1-step2-implementation-steps.md), [current server handoff](phase5-handoff.md), [API contract](../api-contract.md), [Phase 4 live acceptance](phase4-step10-implementation.md), and [remaining-phases roadmap](roadmap-remaining-phases-072026.md).

This revision supersedes the July backend-status assumptions, buffer-by-default recording, remote-control-only watch scope, and the instruction to wait until Step 5 to begin workflow design. Phase numbers remain stable. EMR discovery starts during Phase 5; the older roadmap's instruction to defer all FHIR work until after the real-shift pilot no longer governs discovery or a sandbox read prototype.

## Phase 5 goal: shift-ready for Dr. Joey

**Decision (Zach, 2026-12-06).** Phase 5 exists to produce a working product that Dr. Joey can use during a real ED shift on real patients. Phase 5 ends when the product is **shift-ready**: nothing on the engineering, infrastructure or device side stands between it and that shift except Phase 6 polish.

The order stays as the [2026-07-20 roadmap decision](../roadmap-remaining-phases-072026.md) set it:

1. **Phase 5** — shift-ready product (this plan).
2. **Phase 6** — design polish, still before the shift.
3. **Real-Shift Gate** ([roadmap §3](../roadmap-remaining-phases-072026.md)) — the first real shift with Dr. Joey.

**Dr. Joey will use the app on actual patients during that shift**, capturing **ambient (with patient consent) and solo dictation from day one**. Everything before the shift uses synthetic data only: development, CI, device drills and the pre-shift shadow-shift rehearsal. No real patient data may enter any environment until the approvals track below has closed at the gate.

### What "shift-ready" means

| Area | Shift-ready requirement |
|---|---|
| Clinical loop | Shift and roster; consent per visit and solo fallback; ambient and solo recording with pause/wait/resume and patient switch; server transcription → merged HPI; one-button MDM; review/sign; clipboard/share export; offline queue and sync. |
| Dr. Joey's requested features (all required) | **Watch controls (Step 6A)**; **templates and saved prompts** with separate admission/discharge/custom documents (Step 7B); **new results offered for a reviewed MDM refresh** (Step 7B); **wrong-patient reassignment before signing** (Step 8). Chart context is manual/pasted; live EMR reads are not required (Phase 7). The watch microphone (6B) stays an optional spike. |
| Environment | Runs against the **production** environment with real Cognito sign-in and real providers (Bedrock, Deepgram) under executed BAAs. Staging is synthetic-only by design (`er-onboard` requires `Synthetic` names there), so it can't host a real shift. Production is currently disabled; enabling it follows the [production promotion contract](../../ops/production-promotion.md). |
| Device protection | Step 9 complete: file protection and backup exclusion verified on Dr. Joey's actual device, app lock/privacy shield, PHI-free logs, retention and deletion, and the lost-device story (Cognito revoke and local data handling). |
| Reliability | On Dr. Joey's own iPhone and Apple Watch models and OS versions: a synthetic soak for his full scheduled shift length, kill/relaunch recovery, offline periods, and his hospital's actual network (Wi-Fi, TLS inspection, captive portal, cellular fallback). |
| Distribution | A TestFlight build installed on Dr. Joey's devices, signed under the organization team, with the shift build's privacy manifest complete. |
| Safe use on actual patients | Dr. Joey reviews and signs every note before export. His EMR stays the record of care: the app drafts, and he pastes or exports into Epic. If the app fails mid-shift he falls back to his normal documentation workflow with nothing clinical depending on the app. A named on-call contact (Zach) is reachable during the shift. Written stop criteria pause use immediately: wrong-patient attribution, PHI exposure, or lost or corrupted notes. |
| Proof | A synthetic **shadow-shift rehearsal** with Dr. Joey on the production build that exercises every feature above, then a shift-readiness review that signs off this table. |

### Approvals track (runs in parallel; the real shift's long pole)

Engineering can't close these, but the real shift can't happen without them. They start now, have named owners, and are tracked to closure before the Real-Shift Gate. They mirror the pre-PHI gates in the [deployment contract](../../ops/deployment-contract.md) and the roadmap's pilot gate:

- Recording consent and notice protocol approved by counsel. California is an all-party-consent state; cover scripting, signage and the decline → solo path.
- Hospital agreements: BAA/DUA and pilot agreement. Also hospital IT/compliance approval for a clinician's device holding PHI (BYOD or MDM) and network access.
- Vendor agreements:
  - Deepgram BAA tier, with its no-retention configuration verified;
  - AWS BAA, already active: store the signature evidence;
  - confirmation that Bedrock is in scope of the AWS BAA.
- Organizational risk analysis; retention and legal-hold policy, including the transcript-compaction decision (Q5); audit-access design.
- Named approvers: privacy, security, legal, clinical and production deployment.
- Incident runbook covering the device (lost or stolen phone) as well as the server.

Implementing consent controls in the app does not certify any of these.

## 0. Current Baseline

| Area | Evidence at this revision | Planning consequence |
|---|---|---|
| Phase 4 application contracts | `er-api` contains shared DTOs and feature-gated `ServerApi`/`RemoteRepository`; server has auth, event sync, shifts/patients, audio, worker summaries, and asynchronous MDM jobs | Use the existing contract. Do not create duplicate `er-api-types`/`er-client` crates. |
| Hardening, deployment, documentation | Phase 4 Steps 8–10 have infrastructure/CI code, hardening, OpenAPI, load tooling, and runbooks; live acceptance remains open | Repository readiness is distinct from accepted AWS staging. Keep the live checklist open. |
| Apple/device implementation | Apple shell, owned `ErDevice`, `er-device`, production bindings, packaging and CI sources now exist | Steps 1/2 Linux evidence is recorded in the [Step 1](../../ops/phase5-step1-implementation.md) and [Step 2](../../ops/phase5-step2-implementation.md) records; Apple and physical-device acceptance remain open. |
| Remote generation | Explicit generation policy/ownership and independent server transcription ownership exist; CLI per-encounter handoff remains | Device tests cover offline-before-upload stops with no local content generation. |
| Dependencies | `er-ai` is behind `er-app/local-generation`; CLI/server opt in, device does not | Preserve isolated feature/dependency checks when adding Step 3 transport. |
| Capture model | `CaptureMode::{Ambient, Dictation}` and multiple encounter snippets per patient already exist | Reuse them for ambient/solo recording and pause/resume; add explicit consent and recorder state. |
| Chart data | Results support labs, imaging and vitals; medications, diagnoses, disposition and data-reviewed inputs exist | Manual inputs work today; richer history/provenance, chart refresh, templates and derived-document jobs require new work. |
| Persistence | SQLite migrations and scope-bound device metadata now exist; CLI still uses `shift.json`; no device sync queue | Step 3 adds an outbox/acks/cursors beside local persistence. `RemoteRepository` is not an offline device store. |
| CI/toolchain | Rust is pinned to `1.97.1`; UniFFI is pinned to `0.32.2`; required Linux/Apple bridge jobs are configured. The M1 now builds and runs the phone app with **Xcode 27.2** (26.6 doesn't run on macOS 27). Bridge Apple, Release included, passed in CI on 26.6 (run `48172796337`, after the G15 fix). On 2026-12-08 CI moved to 27.2 on the `xcode-27` image, and its first run there passed on 2026-12-09 (`48429198390`). Clean-tree Simulator evidence (2026-12-08) and the signed iPhone 13 Pro smoke and Step 2 drill (2026-12-09) passed. The Step 3 Simulator drill passed on 2026-12-09 | Continue the [Mac gaps plan](phase5-mac-gaps-steps1-4.md): the Step 3 phone drill (T15, G8), then Step 4 (G10–G13). |

Sources: [ShiftManager](../../crates/er-app/src/shift_manager.rs), [capture modes](../../crates/er-domain/src/encounter.rs), [results](../../crates/er-domain/src/result.rs), [API types](../../crates/er-api/src/types.rs), [SQLite](../../crates/er-store/src/db.rs).

## 1. Product Priorities From Joey's Feedback

Joey's Epic/Abridge observations are user research, not independently verified competitive claims. Pause/resume and customization are expected capabilities; multi-encounter capture alone is no longer a sufficient differentiation claim. The opportunity is a low-friction ED workflow that uses chart context without requiring the clinician to repeat it aloud.

| Feedback | Phase 5 commitment | Later dependency / boundary |
|---|---|---|
| **1. EMR integration is the biggest opportunity** | Make chart context a first-class phone surface: history, medications, vitals, labs, imaging reports, treatments and diagnoses. Support manual/pasted synthetic context and a fixture-backed chart adapter. Preserve source, freshness and patient/visit identity. Begin Epic/site discovery and a sandbox read spike during this phase. | Live chart reads need site authorization, identity mapping, scopes and validated endpoint coverage. Production FHIR READ remains Phase 7; integrated launch/write-back follows Phases 8–9. Clipboard/share remains the working export path. |
| **2. Watch patient list, controls and watch microphone** | Step 6A delivers patient list, switch, start/pause/resume/stop controls and acknowledged recorder state. Step 6B explicitly evaluates recording on the watch and transferring durable audio to the phone. | Watch-mic delivery is gated on hardware, background behavior, quality, battery, file protection and reliable transfer. Independent watch cloud sync and room sensors are later work. |
| **3. Customizable templates and saved prompts** | Versioned per-section writing preferences and a saved-prompt library. Admission message and discharge instructions are initial derived-document use cases, reviewed/exported separately without changing the original note. Step 2 persists preferences; Steps 5/7 add the UI and server execution. | Learning style from example notes and team template sharing follow after the basic editor. No model/provider prompt execution on the phone. |
| **4. Pause and resume across the visit** | Explicit pause/wait/resume, including work on another patient between segments. Resume creates a new capture segment on the same patient visit/note; server summaries merge the segments. | Real microphone/chunk behavior lands in Step 4; Step 2 tests lifecycle semantics using capture adapters. |
| **5. New results offered for MDM** | Chart/results inbox shows new or corrected data, provenance and freshness. Offer review and MDM refresh; retain existing text until the clinician accepts a new draft. Exercise arrival with fixtures/manual entry and local server tests. | Automatic live discovery needs the EMR adapter. No silent MDM replacement, automatic signing or changes to signed notes. |
| **6. Consent declined → solo recording** | Ambient consent is explicit per patient visit. Unknown/declined/revoked blocks ambient capture; offer **Solo dictation** using existing `Dictation`. Microphone permission and patient consent are separate. | Institution-approved consent procedure and real-patient pilot requirements remain external gates. Solo means clinician-only narration, not ambient recording under another name. |

### First useful Swift milestone

Part 0 starts the SwiftUI shell and workflow design with synthetic fixtures. Step 1 proves the bridge. Step 2 replaces the shell's local shift/patient/preferences state with the real SQLite-backed device core. By that gate, the phone can create a shift, list/select two persistent patients, record consent choices, show ambient/solo and paused/recovery states, enter objective context, edit preferences, and relaunch without losing data. Recording remains explicitly unavailable until Step 4; generation and chart-arrival previews are labeled fixtures until their implementations land.

The development fixture adapter is excluded from distribution builds. It is not a production event-injection API or the polished Demo Mode planned for Phase 6.

## 2. Dependencies and Execution Order

| Work | Start condition | Requires accepted AWS staging? |
|---|---|---|
| Approvals track (goal section) | Now; owners named | No. It is the long pole to the real shift, so it starts first. |
| Production environment | Phase 4 live staging acceptance, then the production promotion contract | Yes, and production approval as well. Required for shift-ready. |
| Part 0 + Step 1 | Existing workspace and M1 setup | No; enrollment/signing may separately delay physical installation. |
| Step 2 + early Step 5 screens | Local SQLite and bridge | No; synthetic fixture views can start during Part 0. |
| Step 3 sync | Existing local API/auth contracts plus device queue | No; use local services and dev tokens. |
| Step 4 audio | Device core + physical iPhone; local upload stack | No for capture/local integration. |
| Step 5 full UI | Steps 2–4 progressively replace fixtures | No for local workflow acceptance. Cognito integration needs actual pool configuration. |
| Step 6A watch / 6B mic spike | Working phone controls + paired devices | No. |
| Step 7 generation/customization/results | Local worker + scoped backend extensions below | No for deterministic integration; real-provider staging acceptance remains a later gate. |
| Step 8 reassignment | Audio and replay + new domain/server support | No for local proof. |
| Step 9 protection/resilience | Working capture and device builds | Mostly device-local; retention must coordinate with server policy. |
| Step 10 shift readiness | Signed organization-team build, production environment with real Cognito and providers, Phase 4 live evidence | Yes: staging for the connected run, production for the shift-ready build and shadow shift. |

**Execution order:** Part 0 and fixture-backed Swift workflows → Step 1 bridge → Step 2 durable local slice → Steps 3/4 with Step 5 screens → Step 7 phone generation loop → Step 6A watch controls → Step 8/9 → Step 10. Keep step numbers for cross-references, not as a demand to finish all Rust/audio work before writing Swift. Steps 6A, 7B and 8 are **required** for the shift build. Step 6B is a bounded feasibility milestone and must not delay the phone slice.

**Parallel tracks:**
- Zach owns the manual AWS/live acceptance track, using [the server handoff](phase5-handoff.md) and [Step 10 checklist](phase4-step10-implementation.md). Because the shift runs on production, that track now continues through the production promotion contract.
- The approvals track (goal section) runs alongside.
- Apple organization enrollment and hardware run in parallel too; Dr. Joey's own iPhone and watch models are the support floor.
- EMR access discovery also runs in parallel.

No infrastructure apply, account provisioning or deployment is implied by this planning update.

**Local development modes:** (1) synthetic Swift fixtures, no server; (2) real local device core, no network; (3) local API/worker with dev auth and mock providers; (4) accepted staging with real Cognito and providers. Show the mode in development builds. Use `scripts/ci-services.sh` and documented local-service setup for integration tests. `127.0.0.1` means the machine running the app/simulator; a physical iPhone or a Mac simulator using the Linux backend needs an explicit reachable development origin. Never invent a staging hostname or weaken release transport settings for the development loop.

## 3. Architecture Decisions

### D1 — UniFFI boundary and reproducible packaging

Create `er-ffi` and a repository-owned generator, pin the same UniFFI version for both, and use proc-macro/library-mode generation. Start with a minimal throwing `ping` and config record, then attach `er-device`. Export flat DTOs; domain state and raw events remain Rust internals. Keep watch/widget targets free of Rust.

Use a workspace-root `ios-release` profile with unwind enabled, sanitized typed errors, a PHI-safe panic hook and explicit fault/close/reopen behavior after stateful panics. Validate the optimized simulator artifact, not only Rust tests. Commit generated production sources; build matching device/simulator libraries into an ignored XCFramework. See the companion plan for the exact guard, thread and package contract.

### D2 — Swift owns hardware/UI; Rust owns clinical behavior

Swift owns SwiftUI, AVAudioSession/capture, platform auth, WatchConnectivity, widgets and lifecycle integration. `er-device` owns validation, recording eligibility, local state, replay, preferences, sync and export. A Swift `DeviceService` abstraction allows development fixtures and the real UniFFI adapter to drive the same screens. Production business rules stay in Rust; fixtures do not become a second implementation of those rules.

### D3 — Extend the existing `er-api`; Rust owns API I/O

Use existing DTOs and `ServerApi` behind its client feature. Swift supplies access tokens through a token-provider interface when Step 3 adds networking. Never require tokens/server configuration merely to open the Step 2 local core. Configure transport features for Apple builds and verify them; do not assume the current default TLS graph is suitable.

Keep queue/retry/ack state beside SQLite in Rust. Add explicit client methods needed by sync instead of replacing local storage with `RemoteRepository`. Swift owns Cognito sign-in/refresh; no AI credentials or EMR credentials are bundled in the app.

### D4 — Durable device storage from the first usable build

Use versioned SQLite migrations for metadata and events. Bind the database to an opaque account/org scope; reject mismatched opens and a second live core for the same path. Store shifts, ordering, patients, selection, consent history, recording/recovery state and versioned preferences. Keep clinical files in the protected Application Support directory with `.completeUntilFirstUserAuthentication` and backup exclusion, including WAL/SHM/audio siblings. Verify these controls on hardware in Step 9. Keep the clinical DB outside the App Group; extensions receive minimal display state.

Do not assume `shift.json` or a rebuilt empty DB is adequate recovery. Add outbox/cursors/chunk queue with their consuming steps. SQLCipher remains deferred pending an additional platform or a security requirement.

### D5 — Capture/project on device; transcription and generation on server

Replace the generation boolean with an explicit dependency-free remote policy; feature-gate the local adapter and `er-ai`. Model transcription ownership independently, including before the first upload. All stop paths—pause, switch, clear, interruption, end and close—must avoid local `TranscriptReady`, `EncounterSummarized`, `MdmGenerated` and `TriggerMDM` authoring.

The server returns content through event sync; job receipts only drive progress. Prompt assembly, templates applied to generation, de-identification and provider calls stay server-side. Existing CLI local-generation behavior remains supported.

### D6 — Reconcile durable identities and order, not just HTTP responses

Keep local event IDs stable; persist acks, server sequence mappings, downloaded pages and cursor movement atomically. Replay acknowledged events in server order followed by the pending local tail in local order. Rebuild/invalidate snapshots when reconciliation changes projection order; local-sequence snapshots cannot simply be reused. Validate conflicting pending commands explicitly rather than relying on replay no-ops.

The current API **generates shift IDs on the server**. Step 3 must map a stable local shift identity to the recovered server shift, or deliberately extend the contract; it cannot POST an invented client-shift field. Recover uncertain starts via the active-shift endpoint. Register patients before uploading their events and preserve patient/encounter/event/chunk/job IDs on retries.

Respect current quotas: 60 general requests/minute/clinician, 5 MDM/minute and 30 audio intents/minute. Eighteen patients polled every ten seconds exceeds the general quota. Use a budgeted scheduler with active-patient/job priority and backoff; a multiplexed endpoint or quota change requires explicit server work.

### D7 — Watch controls first; microphone capture gets a separate gate

**6A:** phone is the record owner. Watch shows the patient list, recorder mode/state and acknowledged control results. Commands carry stable command IDs, patient/visit identity, timestamp and expected recording revision. Duplicate or delayed start/switch commands must not blindly execute. A disconnected watch shows pending/failed state, never success haptics for an unacknowledged operation. Backdating an event cannot reassign bytes already recorded/uploaded; reject stale commands or require an explicit reconciliation flow.

**6B:** evaluate native watch audio capture with a durable file/manifest queue and transfer to the phone. Phone imports validated files into the same encounter/upload pipeline. Use stable segment identities and checksums, receipt acknowledgments, retry/deduplication and deletion only after durable receipt under the retention policy. Persist source device, patient/visit, mode, consent revision and capture times. Permit one recording source per visit at a time; stale/offline authorization and source handoff need explicit behavior. No Rust, direct provider calls or independent cloud sync on the watch.

A spike report must measure short ambient/solo recordings, wrist-down/background behavior, interruptions, disconnected transfer, quality and battery on supported hardware. Delivery is an opt-in Phase 5 extension only if those gates pass; otherwise record the blocker and follow-on work. Always-on watch recording and room/location sensors are not promised.

### D8 — Real audio with truthful segment boundaries

**Implemented 2026-12-10 (T16, G10): Swift records and encodes; Rust owns each chunk once it is handed over.** Zach chose 30-second chunks and asked for both a synthetic and a real pipeline ready for Deepgram. The codec below is the proposal as implemented and awaits his explicit confirmation.

- **Format:** AAC-LC, 16 kHz, mono, in `.m4a` files (`audio/mp4`), 30 seconds per chunk.
- **Swift:** converts the actual input format to 16 kHz mono, encodes it, and cuts the chunks.
  It hands each finished chunk to Rust by renaming it into the core's audio folder, following
  [the five recorder rules](../../ops/phase5-step4-implementation.md#the-hand-off-a-folder-a-name-a-rename).
- **Rust:** validates, hashes, orders, seals, uploads and deletes.
- **No VAD in Phase 5.** Every second of a segment is kept, so no speech edge can be clipped.
  Silence costs upload and transcription time instead. If cost requires it, VAD can be added
  later in Swift.
- **Why not Opus in Ogg:** the encoder and muxer would have to be statically linked, and Phase 5
  gains nothing from it. The API accepts `audio/ogg`, `audio/wav`, `audio/mp4` and `audio/mpeg`,
  not bare `audio/opus`.
- **Still to verify:** a phone-encoded chunk transcribed by Deepgram (T19) is the decoding check
  before the format is final. Measure energy and battery on the phone; compression estimates
  are not acceptance evidence.

Chunks use stable IDs, contiguous indices per segment from zero and one final chunk. Flush on pause/stop/switch; resume starts a new encounter ID with indices reset. Persist actual capture timing and distinguish interruption, paused and pending-stop states. Never extend an encounter's audio window to relaunch time without evidence.

### D9 — Authentication and development isolation

Use Amplify Swift against the existing Cognito pool when the authenticated loop is ready. Use Cognito **access** tokens, resolve membership through `/v1/me`, and scope local storage from authenticated identity. Development tokens and synthetic fixtures belong only to development/test configurations. Sign-out/account switching must close the old core and handle unsynced data explicitly.

### D10 — Consent, solo mode and safe patient switching

Store consent per patient visit as unknown/granted/declined/revoked with timestamp and policy revision. Ambient capture requires granted consent plus OS microphone permission. Solo dictation requires an explicit clinician-only mode choice and mic permission; it does not relabel ambient audio or infer consent. On revocation, stop active ambient capture immediately and persist the boundary/recovery state; storage failure must not keep the microphone running.

No selected patient or missing consent defaults to **paused**, not unassigned ambient capture. A quick switch may continue capture only when the destination is eligible and the user has enabled that behavior. Never carry one patient's consent to another. An explicit unassigned recovery buffer may be introduced in Step 8 only for a recording context with known permission; it is not a way to record unknown bystanders.

### D11 — Pause/resume is a visit workflow

A patient visit/note contains multiple `Encounter` recording snippets. Pause ends the active snippet, flushes its final audio chunk and keeps the visit open. Resume creates a new snippet on that same visit, after rechecking mode/consent/phase. Waiting for results, dictating later reasoning and switching to another patient do not sign or end the original note. The UI's paused/waiting state is separate from `NotePhase`; no new clinical phase is needed merely to display it.

Re-evaluation can return a Finalizing note to capture under existing rules. PendingSignOff does not currently allow that transition; require an explicit future reopen transition or show the action unavailable. Signed notes remain immutable. Restart never automatically restarts a microphone.

### D12 — Chart context and new results are explicit generation inputs

Represent history, medications, vitals, labs, imaging reports, treatments and diagnoses as context with patient/visit binding, source, source identity/version when available, clinical time, retrieval time and review status. Unknown/missing must not be rendered as normal/negative. Show disconnected, stale and partially available sources. Map existing clinical fields where appropriate; new history/provenance structures need domain/API migrations, not mislabeled `DataReviewed` text.

Phase 5 manual/pasted context is explicitly clinician-supplied; synthetic adapters are labeled. Later server EMR adapters normalize into the same model. Detect duplicates, corrected results and wrong-visit data before offering an update. New input marks the draft's input revision stale and prompts review; it does not silently alter MDM. A refresh snapshots the selected inputs and template version, produces a candidate, and requires acceptance. A later result arriving during generation leaves that candidate visibly stale. Signed-note late results remain in a separate inbox; they do not mutate the signed note.

The current MDM endpoint only takes `job_id` and directly emits generated content. Candidate generation/acceptance, input revisions and richer chart context are **planned Step 7 backend extensions**, not existing API features. Include server-side validation, persistence, replay, OpenAPI and concurrency tests before enabling the production UI.

### D13 — Templates customize style; saved prompts create separate artifacts

Persist versioned section preferences (HPI/ROS/exam/MDM structure, verbosity and style instructions) and a selected default. Templates must not invent findings or claim data was reviewed. Allow save/edit/duplicate/reset; snapshot the chosen version for each generation request so later edits do not change history.

Saved prompts are reusable definitions. Running one creates a separately stored `DerivedDocument` with patient/visit, source-note revision, prompt version, generation status and reviewed/exported state. Start with admission messages and discharge instructions; allow a custom saved prompt. Never write these outputs into the original note or sign/export them automatically. Manual preference editing lands first; inferring style from example notes is deferred. The server owns all generation and receives instructions as bounded preferences beneath system constraints.

## 4. Device Model and FFI Contract

The [detailed plan](phase5-part0-step1-step2-implementation-steps.md) owns the implementation contract. Avoid a speculative all-features FFI API on day one.

| Step 2 surface | Required contents / behavior |
|---|---|
| `DeviceConfig`, device handle | Protected path, opaque scope, explicit open/close; bounded serialized commands and typed errors. |
| Shift/patient views | Stable IDs/order, selected patient, room, open/ended visit state and note phase. |
| `RecordingStateDto`, `ConsentDto` | Patient/visit, ambient/solo mode, unavailable/ready/recording/paused/interrupted/pending-stop state, consent status/revision and recovery reason. Report recording only from a real adapter. |
| Note/context view | Flat sections/objective inputs, revision, provenance where implemented, pending/review status; never raw domain JSON. |
| Template / saved-prompt views | Stable IDs, immutable versions, editable preferences, selected default, persistence across relaunch. These are definitions, not generated artifacts. |
| Commands | Explicit patient/visit targets, expected revision where needed; validated consent, selection, objective data and preferences. Test capture adapters exercise pause/resume. |
| Notifications | IDs/revisions and invalidations, emitted after persistence, outside command/DB locks; Swift reloads state on its UI actor. |

Add real audio in Step 4 and network/generation/derived-document operations when their implementations exist. Future chart/result and derived-document fixture views may drive Swift previews; do not expose production event injection or success-returning placeholders.

## 5. Implementation Milestones

### Part 0 — Apple setup and Swift workflow shell

Use the M1 MacBook Air, pin/record Xcode/macOS/Rust/SDK/deployment versions, establish Apple team ownership and confirm physical iPhone/watch access. Keep proposed iOS 17/watchOS 10 minimums subject to device/toolchain validation. At this revision Apple requires Xcode 26+ and version-26 SDKs for App Store Connect uploads; recheck before distribution. [Apple requirements](https://developer.apple.com/news/upcoming-requirements/).

Create checked-in shared Xcode schemes for phone, watch/widget shells and app-hosted tests, `ios/ErNoteKit`, storage bootstrap and non-secret identifiers. Begin Swift navigation now: shift → patient workspace with Record, Note and Chart context; Settings for templates/prompts. Preview consent declined → solo, paused/waiting, result arrival, unavailable EMR, offline and failed generation states using synthetic fixtures. Provide OS permission text and verify privacy-manifest declarations against actual APIs.

**Gate:** simulator shells build; toolchain/account dependencies are recorded in `docs/ops/ios-development.md`; signed phone installs when provisioning is ready. Pending provisioning does not block Linux work or Swift fixture screens, and remains an open gate.

### Step 1 — Minimal UniFFI bridge and XCFramework

Create `er-ffi` + pinned generator, sanitized throwing exports, production/test artifact separation and `scripts/build-xcframework.sh`. Build device and arm64 simulator slices separately. Add device-dependency checks and a macOS CI/check lane now, not at distribution time. The initial bridge has no application dependencies; attach `er-device` in Step 2.

**Gate:** clean-checkout package regeneration, optimized simulator typed panic test, production linking, dependency isolation and physical phone smoke. Linux-only success is partial evidence. See companion Step 1 work packages 1.1–1.4.

### Step 2 — Durable core and first real Swift slice

Source implementation and Linux evidence: [Step 2 implementation](../../ops/phase5-step2-implementation.md). The real Swift adapter is wired; Apple builds, simulator tests, and physical-phone acceptance remain open.

Isolate generation/transcription policies; create `er-device`; migrate SQLite for scope-bound metadata, consent, recording/recovery state and template/prompt definitions. Validate commands before append, preserve pending command IDs and expose explicit-patient operations. Use one owned Rust command thread and safe notification lifecycle. Add pause/resume semantics through test adapters and no automatic restart after interruption.

Connect the Swift shell to the real core for shifts, patients, consent, objective input and preferences; retain labeled fixtures only for later capabilities. No real microphone or server generation is claimed at this milestone.

**Gate:** persistent two-patient Swift workflow, consent/mode/paused/recovery DTOs, saved preferences across relaunch, and full recovery/dependency/compatibility evidence from companion work package 2.6. This is the immediate frontend delivery target.

### Step 3 — Offline sync using `er-api`

Source implementation and local test evidence are recorded in the [Step 3 explanation](../../ops/phase5-step3-implementation.md). Device delivery, shift/patient sequencing, server ordering, pacing, and versioned capture-audit transport are implemented. Apple/authenticated physical-device execution remains open; context/preferences still stay local.

Add a durable outbox, shift identity mapping, patient registration sequencing, acknowledgments, cursors and snapshot invalidation. Extend the client for batching/refresh without duplicating wire DTOs. Budget polling under actual quotas and distinguish 401/404/429/5xx. A timed-out write stays uncertain until reconciled.

Persist consent/capture audit metadata and shared chart/preference references through an explicitly versioned domain/API addition where needed; do not send unrecognized fields to existing endpoints. Local-only preferences remain labeled local until supported sync lands. Preserve clinical-input provenance through retries.

**Gate:** local-stack two-device convergence (sequential ownership), offline capture/metadata replay, partial batch recovery, server-event interleaving, scope isolation and quota-budget tests. Never report synchronized state on upload success alone.

### Step 4 — iPhone recording, pause/resume and upload

The [Step 4 implementation](../../ops/phase5-step4-implementation.md) records both halves.

- **The Rust half and its Linux evidence (2026-11-18):** the file hand-off contract, the chunk
  ledger, segment boundaries, sealing, evidence-based interruption recovery, upload and complete
  through sync, and deletion after the server transcript.
- **The Apple half and its Simulator evidence (2026-12-10):**
  - interface version 4 with the recorder callback and the recording commands;
  - the AVFoundation recorder (AAC-LC, 16 kHz mono, 30-second chunks, per D8);
  - the record controls;
  - a Debug-only synthetic-speech source;
  - hosted tests that drive the real recorder through the core.
- **Still open:** the device-only checks and the T19 evidence.

Implement permission/consent checks before mic activation, ambient and solo controls, converter/encoder/container validation, durable chunk files and upload queue. Release the mic on pause; resume creates a new segment. Recheck consent on switch/resume and stop on revocation. Handle calls, route changes, lock/background and process termination with truthful recording state; the microphone is never restarted by itself.

Follow [the audio handoff](phase5-handoff.md#audio-and-generation): accepted container, stable indices/final marker, exact presigned headers, retryable completion and version/ETag binding. Queue offline; delete only after durable processing acknowledgment under Step 9 policy.

**Gate (split per T18/G12; status in the [Step 4 record](../../ops/phase5-step4-implementation.md#the-step-4-gate-simulator-and-device)):**

- **Simulator:**
  - chunks are ordered, contiguous, playable 16 kHz mono AAC;
  - no chunk crosses a pause, resume, patient switch or consent revocation;
  - missing or declined consent cannot start ambient capture, and solo works;
  - a system stop pauses with its reason and never restarts the microphone;
  - a slow recorder start is bounded and released;
  - a kill mid-chunk is recoverable (hosted copy test and `xcrun simctl terminate`);
  - the microphone permission paths work, using the Mac's microphone;
  - local object storage (RustFS) and worker integration pass;
  - a phone-encoded chunk decodes in Deepgram (T19).
- **Device only:**
  - an hour-long synthetic on-device trail is ordered and playable;
  - locking and backgrounding while recording;
  - an incoming call;
  - AirPods and other route changes;
  - a media-services reset;
  - kills on the phone;
  - the protection class on the chunk files;
  - thermal state;
  - an untethered battery baseline.

### Step 5 — Complete the clinician-facing SwiftUI workflows

Functional design began in Part 0. Finish the shared screens while replacing adapters as Steps 2–4/7 land:

- Shift/patient workspace: stable roster, explicit active patient, recording mode and pause/wait/resume, sync/recovery status.
- Consent and permissions: distinguish OS denial from patient decline; offer solo dictation and manual input; show revoked/unknown state.
- Chart context/results: history, meds, vitals, labs, imaging, treatments and diagnoses; source/freshness/review badges; manual/paste fallback and explicit disconnected EMR state.
- Note review: draft sections, pending segments/jobs, new-results badge, reviewed MDM refresh candidate, review/sign and clipboard/share export.
- Preferences: section template editor, saved prompts and separate derived-document review/export. A generated admission message or discharge instruction never replaces the note.
- Auth: development mode first, then actual Cognito; bind store scope after sign-in. Keep FFI calls off the MainActor through the dedicated adapter.

**Gate:** simulator lifecycle without CLI intervention; XCUITest covers consent decline → solo, pause/switch/return, result review, template persistence and separate artifact export. Confirm workflow comprehension with Joey using synthetic cases. Accessibility and empty/loading/offline/error states are part of this step. Brand/design sourcing starts now; full visual polish remains Phase 6.

### Step 6 — Watch and lock-screen interactions

Use the [Step 6 implementation guide](../phase5-step6-implementation-steps.md) for agent tasks, test commands and separate 6A and 6B acceptance records.
Complete the [Step 7 phone generation loop](../phase5-step7-implementation-steps.md) before integrating the watch controls.

**6A required, and part of the shift build:** patient list and explicit phone-recorder controls, visible mode/consent eligibility, pending vs acknowledged state, command deduplication/stale-command handling, Live Activity and limited lock-screen patient information. Honor consent and app-lock boundaries on every surface.

**6A gate:** physical paired-device tests show reachable control p95 tap→acknowledged haptic <1s over at least 30 trials; disconnected/duplicate/delayed commands cannot silently change attribution or start recording. Live Activity works while the phone records locked, and stale liveness is visibly indicated.

**6B feasibility required; shipping conditional:** implement the bounded watch-mic spike described in D7. Record device/OS, battery, quality, wrist-down/interruption and transfer evidence plus a ship/defer decision. If shipped, require durable deduplicated phone import, source handoff, consent enforcement and full retention tests. Phone/watch remote-control acceptance does not imply watch-mic acceptance.

### Step 7 — Generation, customization and reviewed result updates

Start with the [Step 7 implementation guide](../phase5-step7-implementation-steps.md).
It splits the existing MDM hookup from the new generation contracts and defines the local phone gate before Step 6.

**7A existing contract:** wire asynchronous MDM and event down-sync. Test two ambient/solo segments separated by pause/wait, objective data and disposition → merged HPI → MDM → review/sign/export. Require generated content to be durable before phase advancement; job completion alone is insufficient.

**7B new contracts:** add versioned template inputs, selected chart context/provenance, generation input revisions, candidate-MDM storage/acceptance, and saved-prompt derived-document jobs/storage. Define migrations/DTOs/author checks and update OpenAPI before enabling each UI feature. Preserve existing CLI/legacy endpoint behavior through a deliberate compatible path. Refresh from Finalizing/PendingSignOff requires a validated transition back to reviewable draft state; do not use synthetic audio events to work around phase guards. Accepting a candidate must revalidate note/input versions and signed immutability atomically.

**7B also owns manual section edits (decision UI-5, Zach, 2026-12-12).** A clinician can edit any note section by hand before signing, and the edit reaches the export. Each manual edit is its own event. The contract covers the event, sync, replay and export, plus a rule for what regeneration does to a section that was edited by hand. Signed notes stay immutable. Step 5 builds the section editor behind a capability; until this contract is live, the scratch editor stays and is labelled "Scratch note — not part of the exported note" ([Step 5 plan](phase5-step5-implementation-steps.md#decisions-to-settle-substep-50)). Joey's confirmation is collected at the Step 5 workflow review.

Test result arrival before/during/after a job, corrected/duplicate data, cross-patient rejection, failed/uncertain retry, template edits during a job, original-note preservation and late results after signing. The result inbox/derived-document store is separate from the immutable signed aggregate.

**Gate:** deterministic local server tests for 7A/7B pass. A full synthetic real-provider run measures stop→HPI p95 <90s and MDM→reviewable draft p95 <30s, first on staging, then on production as part of Step 10. Track local, staging and production evidence separately; new contract work is not hidden in a Swift-only estimate. 7A and 7B (templates, saved prompts and derived documents, results → MDM refresh) are all part of the shift build.

### Step 8 — Recovery and pre-sign reassignment

Implement explicit unassigned/incorrectly assigned segment recovery without reintroducing always-on recording for unknown patients. Define a domain/server reassignment operation with stable operation ID, source/target validation, replay-safe linked import/discard and re-summarization. It must handle retry/partial failure across both aggregates and prevent duplicating or losing the segment. Recheck destination consent/context and reject signed-target edits; do not silently rewrite signed source history.

Provide segment timeline, reviewed assign/discard actions and a pre-sign unresolved-audio warning/block policy. No AI attribution or room sensors.

**Gate:** synthetic wrong-patient/unassigned drill, offline retry and partial failure converge to one correct target segment; re-summarization returns in <90s in the measured staging drill. Clearing selection without an authorized recovery context remains paused. Reassignment is part of the shift build: with real patients, a mis-attributed segment must be fixable before signing.

### Step 9 — Device protection, retention and resilience

Verify file protection/backup exclusion, app lock and privacy shield, PHI-free errors/logs and storage-pressure behavior. Cover preferences containing pasted text, chart context and derived documents as well as notes/audio; include watch files if 6B ships. Do not log patient labels, transcripts, prompts or tokens.

Coordinate audio deletion with server completion and downloaded transcript; keep failed/unacknowledged work recoverable. Design `TranscriptCompacted` with server/domain policy and explicitly handle physical payload removal from events, snapshots, WAL and backups; dropping a field from projection is not deletion. Record retention-policy decisions separately from implementation evidence.

**Gate:**
- Protection/backup/retention drills on Dr. Joey's own device models.
- App lock and lost-device revoke verified.
- Five kill/relaunch recoveries without false recording state.
- A synthetic soak covering Dr. Joey's longest scheduled shift (confirm 8, 10 or 12 hours) on his iPhone and watch, with stable memory and no thermal failure. Phone battery drain must stay at or under 50% per 8 hours, so a 12-hour shift ends with at least 25% left.

If the soak misses, reduce duty cycle/processing based on measurements before distribution. With real patients coming, this step is a hard shift-ready requirement, not a hardening extra.

### Step 10 — Shift readiness: production, TestFlight and shadow shift

This step turns the finished features into the build Dr. Joey will carry.

1. **Distribution.** Extend the Step 1 macOS lane to signing, archive and TestFlight under the organization team. Record the actual signing assets and App Store Connect setup. Add Dr. Joey as an internal tester; that needs an App Store Connect user and avoids beta review. Otherwise, take one build through external beta review.
2. **Connected run on staging.** Use the accepted staging/Cognito values from the operator record. It waits for the Phase 4 live gate.
3. **Production.** Enable and accept the production environment under the [production promotion contract](../../ops/production-promotion.md), with real Cognito and BAA-covered providers. Promote the accepted staging digest. Enroll Dr. Joey's real (non-synthetic) account through the reviewed production onboarding path. No patient data enters production before the Real-Shift Gate.
4. **Field conditions.** On Dr. Joey's own devices:
   - install the TestFlight build;
   - pair his watch;
   - sign in;
   - confirm sync works on his hospital's Wi-Fi and on cellular, including TLS inspection and captive portals. See the G7 platform-trust decision in the [Mac gaps plan](phase5-mac-gaps-steps1-4.md).
5. **Shadow shift on the production build.** Use synthetic cases only. Cover:
   - six patients, with repeated encounters;
   - ambient with consent and one decline using solo;
   - a pause while waiting;
   - quick switches from the watch;
   - new and corrected results offered for an MDM refresh;
   - a custom template and an admission/discharge document;
   - one wrong-patient reassignment.

   Record battery, control and generation latency, attribution/recovery incidents, edits per note and unprompted workflow feedback. Include watch-mic scenarios only if 6B ships.
6. **Shift-readiness review.** Walk the [shift-ready table](#what-shift-ready-means) item by item with evidence, and record the approvals-track status. Agree the stop criteria, the fallback workflow and the on-call contact with Dr. Joey in writing.

Phase 5 itself uses synthetic data only. Dr. Joey's use on actual patients starts at the Real-Shift Gate after Phase 6.

**Gate:** the shift-readiness review passes:
- every shift-ready requirement has recorded evidence;
- Dr. Joey's devices run the production TestFlight build;
- the shadow-shift evidence is complete;
- architecture/context docs are updated;
- local, staging and production acceptance are reported separately;
- every approvals-track item is closed, or scheduled with an owner, to close before the Real-Shift Gate.

Widening TestFlight to the rest of the pilot group (target ten) follows Dr. Joey's first real shifts.

## 6. Phase 5 Acceptance (shift-ready)

Phase 5 is accepted when the product is shift-ready ([goal](#phase-5-goal-shift-ready-for-dr-joey)). Items 1–11 and 13–14 are required for that. Item 12 is the parallel EMR track and does not block the shift.

1. Clean Linux tests and macOS CI/package/device builds; optimized typed panic handling and no server/AI/cloud-STT implementation in the device graph.
2. Real Swift → FFI → SQLite shift/patient/consent/preferences slice survives relaunch; fixture capabilities cannot appear as connected production features.
3. Offline events, patient registration, shift mapping, chunks and job intents reconcile without duplicate identities or incorrect snapshot reuse; polling fits the reviewed request budget.
4. Ambient cannot start without applicable consent; decline offers solo; revoke stops capture; switch/resume cannot inherit another visit's consent.
5. Pause/wait/resume produces distinct ordered snippets on one visit/note, including solo, without recording the wait. Multi-encounter merge preserves prior MDM until an explicit refresh.
6. Chart-context UI supports all feedback categories with source/missing/stale states; synthetic result arrival/correction/deduplication and manual fallback work. Live EMR connectivity is separately gated.
7. Template changes affect a later server-generated draft using a pinned version. Saved admission/discharge/custom prompts produce independently reviewed artifacts; the source note remains unchanged.
8. Results offer reviewed MDM updates; stale candidates cannot silently overwrite newer work, and signed notes stay immutable.
9. Watch controls meet 6A; watch-mic feasibility has a recorded outcome, and shipped 6B meets its extra gates. Delayed taps alone never prove attribution.
10. Reassignment/recovery, data protection, retention and soak gates pass; latency/battery targets are recorded from actual trials.
11. Accepted AWS/Cognito staging, then an **enabled and accepted production environment**, real-provider synthetic round trips on both, signed TestFlight distribution to Dr. Joey's devices and shadow-shift evidence on the production build close final acceptance. Local progress never marks Phase 4 live checks complete.
12. EMR discovery records target site/contact, access path, patient/visit mapping, scopes/resource coverage, update strategy and a sandbox read result or concrete blocker with next action.
13. The shift build works under field conditions on Dr. Joey's own iPhone and watch: his hospital's network, his OS versions, and his full shift length (Step 9 soak, Step 10 field checks).
14. The shift-readiness review passes. Every approvals-track item is closed, or has a named owner and a date to close before the Real-Shift Gate. The real shift itself happens after Phase 6, at that gate.

## 7. Deferred Scope

- Production FHIR reads, Epic embedded workflows and write-back require integration-specific acceptance. Begin discovery/sandbox work now; do not block the Swift frontend on it.
- Watch microphone shipping is conditional on 6B; independent watch cloud connectivity and room sensors/automatic patient detection are deferred.
- No on-device STT/AI, live word-by-word transcript streaming, Android, concurrent multi-device editing or AI attribution in this phase.
- Style learning from example notes, team template administration and broader workflow automation follow the basic versioned preference/prompt editor.
- Public App Store release, full visual design system, dark-mode polish and iPad refinement remain Phase 6. Functional accessibility and clear states are Phase 5 work.
- All Phase 5 recordings/data are synthetic. Dr. Joey's use on actual patients starts at the Real-Shift Gate after Phase 6. The institution/privacy/consent approvals that gate needs are tracked in Phase 5's approvals track; implementing consent controls does not certify them.
- Widening TestFlight beyond Dr. Joey follows his first real shifts.

## 8. Risks and Open Decisions

- **R1 — Apple setup:** keep the M1 build reproducible and use fixture UI/Linux tests while signing is pending. Record simulator and physical evidence separately.
- **R2 — Battery/thermal:** foreground success does not prove locked/background or watch recording. Measure duty cycle, quality and battery on support-floor devices before promising a full shift.
- **R3 — Recorder liveness:** interruption, termination and storage failure must show stopped/recovery state rather than a running timer. Never auto-resume the microphone on launch.
- **R4 — Watch transport:** delayed/duplicate controls need acknowledgment, revision checks and explicit recovery. Tap timestamps alone cannot repair audio attribution.
- **R5 — Uploads after recording stops:** suspension can strand the queue. Provide visible pending work and retry on launch; evaluate background transfer support if dry runs show sustained stranded uploads. Background execution is not a delivery guarantee.
- **R6 — Consent and real-pilot readiness:** implement ambient eligibility and solo fallback now. Institution-approved consent/privacy procedures remain separate real-patient gates; synthetic testing does not close them. Because the first real shift uses ambient from day one, the consent protocol is on the critical path, not just solo.
- **R7 — Authentication:** validate Amplify against actual Cognito configuration and access tokens, including expiry/revocation and scope changes; use isolated dev auth for the local loop.
- **R8 — Toolchain drift:** pin/check Rust, UniFFI and Apple tooling; regenerate bindings deliberately and test the shipped profile, not only debug builds.
- **R9 — Scope growth:** the first real Swift slice is Steps 1–2. Step 7B is explicit backend work; EMR production and watch-mic delivery cannot become hidden prerequisites for it.
- **R10 — EMR coverage:** SMART/FHIR access does not establish a site's ED roster or all chart-resource availability. Validate each target site's capabilities and freshness; keep manual input usable.
- **R11 — Contract compatibility:** consent/provenance, template execution, result candidates and derived documents are new interfaces. Version/test their migrations and clients; no arbitrary event injection from Swift.
- **R12 — Approvals, not engineering, set the shift date:** BAAs, the consent protocol, hospital approval and the risk analysis run on other people's clocks. Start them now, name owners, and review their status at every step gate. A shift-ready build that waits on paperwork is expected, not a failure.
- **R13 — Production doesn't exist yet:** the shift needs the production environment, which is still disabled behind the promotion contract. Its approvals and live acceptance must be planned as Phase 5 work, not discovered at Step 10.
- **R14 — Hospital networks:** device TLS trusts only bundled public roots (Mac gaps G7). A hospital Wi-Fi that inspects TLS, or a captive portal, would silently stop sync on shift. Test on Dr. Joey's actual network early and decide the platform-trust option before Step 10.
- **R15 — Scope is now fixed and large:** all four of Dr. Joey's requested features are shift requirements. Step 7B and Step 8 are new server contracts, and 6A watch controls must be proven on paired hardware. Keep 6B (watch microphone) and EMR work off the critical path.

**Open choices:** Q1's no-patient default is now resolved as paused; Q2's primary quick-switch
surface is chosen from dry-run usage; Q3 live streaming remains deferred; Q4 device/OS floor
is Dr. Joey's own iPhone/watch models and OS versions, verified on them; Q5 transcript/derived-document retention policy needs the pilot
owner's privacy/legal review. Validate section defaults and saved prompts with Joey and choose
EMR refresh cadence from site capabilities. None blocks fixture UI or the local bridge.

## 9. EMR Track and Later-Phase Handoff

**EMR is the highest-priority integration track.** During Phase 5 identify the target Epic organization, integration owner, app registration/sandbox path, launch mode, patient/visit mapping and requested resources. Evaluate history, medications, vitals, labs, imaging, treatments and diagnoses separately. Epic publishes FHIR interfaces and sandbox guidance, but site-specific coverage and authorization must be demonstrated. [Epic FHIR catalog](https://open.epic.com/Interface/FHIR).

Produce a short capability matrix and a synthetic sandbox read spike or a documented access blocker. Compare polling with supported subscriptions/feed options; do not assume push updates or a clinician roster endpoint exists. Keep app authentication separate from EMR authorization. Backend adapters own normalization, provenance, deduplication and delivery into the reviewed result/context workflow.

**Phase 6** inherits working phone/watch workflows and Joey's dry-run feedback for design/polish. **Phase 7 READ** inherits the chart adapter boundary, provenance/inbox contract, fixture tests and site discovery, with manual entry retained for downtime. Production integration still needs backend and UI capability validation; it is not promised as zero frontend changes. Sandbox work can overlap Phase 5/6 instead of waiting for the real-pilot milestone.

**Phases 8–9 WRITE/deep Epic** replace the final delivery hop and add embedded workflows only after site validation. Preserve clinician review/sign and separate derived documents; clipboard export remains usable until that integration is accepted.

*Next implementation slice (2026-12-06):*
1. *Finish the Steps 1–2 Apple gates from the [Mac gaps plan](phase5-mac-gaps-steps1-4.md): G15 (Release Simulator link), G2 (Xcode 27.2 in CI) and G4 (signed phone smoke and the Step 2 drill).* **Done 2026-12-09.** The phone gates passed on an iPhone 13 Pro, iOS 27.2.1, and Bridge Apple passed on the `xcode-27` image (run `48429198390`).
2. *Step 3 from the app (G6–G9).* **Simulator done 2026-12-09.** Device TLS uses iOS trust (G7 option B), chosen after planning every hospital-network combination in [hospital-network-paths.md](../../ops/hospital-network-paths.md). There's a Debug-only Development connection screen and the G9 token bridge, and the drill passed against a local HTTPS stack. The phone drill (T15) remains.
3. *Then the Swift half of Step 4: real iPhone audio and durable chunk delivery.* **Simulator done 2026-12-10.**
   - The recorder (AAC-LC, 16 kHz mono, 30 s chunks) is driven by the core through interface version 4.
   - Hosted tests drive the real recorder.
   - The recording drill passes on the local stack.
   - Open: Deepgram with a key, the `simctl terminate` repeats and the device-only checks (T19).

*In parallel, start the approvals track and plan the production environment. Both gate the real shift. AWS manual acceptance continues alongside.*
