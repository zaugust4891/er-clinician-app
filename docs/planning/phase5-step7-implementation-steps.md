# Phase 5 Step 7 — Phone generation, customization and reviewed results

Implementation guide for [Phase 5 Step 7](phase5/phase5.md#step-7--generation-customization-and-reviewed-result-updates).
Baseline `6c3dee4`, 2026-12-31. **Planned.**

**Implement Step 7 before integrating [Step 6](phase5-step6-implementation-steps.md).**
Start with **7A**, the first phone-driven MDM through the existing API. Its local drill also
unblocks the Step 5 lifecycle test. Then deliver **7B**, the contracts for versioned templates,
chart inputs, reviewed MDM refreshes, manual section edits and separate documents. Complete the
local phone gate before watch integration. Track live provider acceptance separately on staging
and on production in Step 10. Use synthetic cases throughout.

## Working in a Claude or Codex thread

Read the [shared contract](#shared-contract), the chosen task and its prerequisite records.
Keep changes scoped to that task. Leave existing work in the tree intact. Use the named source
files as entry points and check current HEAD before editing.

| Task | Depends on | Deliverable |
|---|---|---|
| [S0](#s0--pin-the-contract-and-test-scenarios) | Step 3–5 phone routes | Contract decisions, rollout order and evidence sheet |
| [S1](#s1--correlate-the-legacy-mdm-receipt-with-its-result) | S0 | Job-specific durable result and safe legacy retry |
| [S2](#s2--queue-and-reconcile-mdm-on-the-device) | S1 | SQLite intent, budgeted dispatch and event reconciliation |
| [S3](#s3--connect-the-phone-mdm-action-and-run-the-7a-drill) | S2 | Real phone request, review, sign and export |
| [S4](#s4--sync-chart-context-and-track-generation-inputs) | S0 | Versioned inputs, corrections and changes since the draft |
| [S5](#s5--pin-template-versions-in-server-generation) | S1, S4 | Template-aware summary and MDM inputs |
| [S6](#s6--persist-manual-section-edits-and-revalidate-signing) | S4 | Authoritative edits, replay, review and export |
| [S7](#s7--generate-and-resolve-an-mdm-candidate) | S5, S6 | Candidate job and conditional acceptance |
| [S8](#s8--generate-and-review-separate-documents) | S5, S6 | Versioned saved-prompt outputs and independent review/export |
| [S9](#s9--replace-the-7b-fixture-paths-in-the-phone) | S3, S4–S8 | Real device projection and commands behind existing capabilities |
| [S10](#s10--pass-the-local-step-7-gate) | S9 | Replay, compatibility and phone-to-worker evidence |
| [S11](#s11--measure-the-real-provider-gates) | S10, accepted staging, then Step 10 production | Measured latency and provider evidence per environment |

From the repository, paste this prompt into a Claude or Codex thread. Replace S0 with
the task you want to run or resume.

> Implement S0 in `docs/planning/phase5-step7-implementation-steps.md`. Read the shared
> contract and prerequisite records first. Inspect the current working tree and build on
> any work already there. Use synthetic data. Run the relevant verification commands.
> Record what passed, what is still open and the next task ID.

At the end of the task, update the [implementation records](#implementation-records)
and link to the operations evidence. Include exact commands, source commit, environment,
results and skips. If some work is incomplete, name the blocker and the next test so another
thread can resume. Keep S11 pending when live access or hardware is missing.

## Shared contract

### Source map

| Start here | Current behavior and gap |
|---|---|
| [Step 5 review flow](phase5/phase5-step5-implementation-steps.md#substep-57--note-mdm-review-sign-and-export), [saved prompts](phase5/phase5-step5-implementation-steps.md#substep-58--templates-saved-prompts-and-derived-documents) | Step 5 already presents job state, compare drafts, section edits and separate documents. Reuse its established flow. Read the latest accessibility and test notes before running the gate. |
| [API types](../../crates/er-api/src/types.rs), [client](../../crates/er-api/src/client.rs), [routes](../../crates/er-server/src/routes.rs) | Legacy POST `/v1/patients/{id}/mdm` takes `job_id`. GET `/v1/jobs/{id}` returns status without identifying the specific resulting draft. Prose arrives by event down-sync. |
| [Worker](../../crates/er-server/src/worker.rs), [server tests](../../crates/er-server/tests/ai_gate.rs), [repository](../../crates/er-server/src/repository.rs) | Worker emits `MdmGenerated` before `TriggerMDM`. Retry logic can treat any existing MDM as recovery. The MDM lock serializes jobs. Clinical appends use their own per-patient lock. |
| [Device scheduler](../../crates/er-device/src/sync_core.rs), [HTTP actions](../../crates/er-device/src/sync.rs), [SQLite sync ledger](../../crates/er-store/src/sync.rs) | Scope binding, acknowledgments, replay and request budgets exist. Add generation intents to that path. Chart context is currently local only. |
| [Domain events](../../crates/er-domain/src/events.rs), [replay](../../crates/er-domain/src/replay.rs), [note phases](../../crates/er-domain/src/state.rs) | Encounter summaries affect HPI/ROS/Exam and preserve MDM. Adding editable sections and a return to review needs explicit transitions and deterministic replay. |
| [DeviceService](../../ios/ErNoteKit/Sources/ErNoteKit/DeviceService.swift), [Rust adapter](../../ios/ErNoteKit/Sources/ErNoteKit/RustDeviceService.swift), [hosted sync drill](../../ios/ErNoteTests/SyncDrillTests.swift) | Fixtures implement advanced UI paths. The hosted drill uses a direct HTTP helper to request MDM. Replace that helper in the acceptance path with the real device action. |

### Invariants for all tasks

- The iPhone saves intent and presents state. Rust on the device owns sync and local projection.
  The server owns provider calls and canonical generation output. Keep the device graph free
  of AI and cloud STT. Audio closure, transcription and summary remain separate stages.
- Use stable operation, job, patient and encounter IDs. Bind every request and artifact to
  the authorized org and exact visit. Use the existing local/remote shift mapping. Never
  address a command by the selected patient or room label. A job for B leaves A recording.
- Keep **server event cursor**, **note revision**, **input revision**, **section revision**
  and **definition version** distinct. Server sequence IDs can have gaps. Use arrival order
  and source versions for new/corrected data. The specimen time is display and provenance.
  The only basis for a ready draft is the requested result in the acknowledged projection.
- Persist result and review state before publishing success. Protect every authoring decision
  with current versions and phase checks at the write boundary. Serialize against competing
  writers through the patient append transaction or an equivalent shared transaction.
  Avoid holding a DB transaction across a provider call.
- SQS carries opaque identifiers only. Preserve RLS, dispatch recovery, worker limits,
  metering and sanitized failures. Reuse the server provider restrictions and approved
  scrubbing path for every input, including prior sections, chart text, template instructions
  and saved prompts. Keep all clinical prose and tokens out of logs and metrics.
- Roll out schema, readers, workers and API compatibility before enabling new event writers
  or UI capabilities. Existing CLI requests remain compatible. Capability off keeps the
  established disabled state or scratch editor. Never substitute synthetic content in Release.

## S0 — Pin the contract and test scenarios

**Input** — [D12 and D13](phase5/phase5.md#d12--chart-context-and-new-results-are-explicit-generation-inputs)
and the source map. Create `docs/ops/phase5-step7-implementation.md` with pending rows for
7A, 7B, local, staging and production evidence.

1. Define one synthetic visit with two segments separated by pause, objective data and
   disposition, reviewed MDM, signature and export. Include another visit recording during
   a command, and rehearse offline/relaunch and reconnect. Define the cases for corrected
   and duplicate results, late data after signing, and concurrent edit/sign/refresh.
2. Specify durable request identity, input snapshot identity, job-to-result linkage, safe
   retry and state transitions. Record compatibility for old CLI and app builds, existing
   queued jobs, legacy receipts and snapshots. List migration and rollback order.
3. Reuse Step 5 choices. Manual edits cover all six displayed sections. Suggested default
   preserves clinician edits through background regeneration. The clinician may explicitly
   accept a replacement MDM. Saved prompts run on the specific signed revision and produce
   an independently reviewed document. Keep product questions visible in the record.
4. Identify which preexisting note phases and result paths can change or be replayed late.
   The generic event append route currently validates patient identity and batch bounds.
   Document how new author/phase/version checks will be enforced without breaking current
   clients, including writes through alternate ingress and snapshots.

**Done when** every feature has a clear owner, authoritative version, retry contract and
testable outcome. Record which feature can be enabled at each rollout point.

## S1 — Correlate the legacy MDM receipt with its result

**Requires S0.** Own the existing MDM route, job ledger, worker and targeted server tests.
Preserve the existing POST, `job_id` and HTTP 202.

1. Add an additive way for the phone to identify the durable outcome of **that job**,
   for example the exact committed MDM event ID and transition sequence when applicable.
   Preserve legacy clients and decide how old receipts without linkage are displayed.
   A known current draft may be reported as an explicit reuse only when it satisfies the
   request's rules. A previous draft alone cannot prove recovery or that a fresh job ran.
2. Give generated content a stable identity tied to the job. Persist content and validated
   phase advancement before `done`. Commit all pieces atomically or recover safely from
   each intermediate state. Dedupe dispatch, redelivery and clinical writes. Record usage
   once for each recorded provider invocation. Document unavoidable ambiguity if the
   provider succeeds and the worker dies before saving its result.
3. Revalidate current note phase and relevant inputs before applying a result. Bind result
   metadata to the job's actual patient and authorization. Verify signed notes and newly
   started segments cannot receive an obsolete result. Keep receipt status free of prose.
4. Update the schema snapshot with any additive field. Test legacy JSON decoding, lost
   POST reply, crash after content before phase, older MDM already present, duplicate
   messages, quota and missing or wrong-patient receipt.

**Done when** a deterministic worker job can be followed from stable request ID to
its exact stored draft and reviewable phase, with no duplicate effect on retry.

## S2 — Queue and reconcile MDM on the device

**Requires S1.** Own `er-store` intent persistence and `er-device` sync and projection.
Reuse the existing scheduler and `ServerApi::request_mdm` / `job`.

1. Validate per visit at intent creation. Require Idle, usable HPI, objective data or
   disposition, and no open request or unsettled capture for that visit. Preserve the
   other visit's ability to record. Use explicit readiness for inputs pending transcription
   or sync. Save one active intent with a stable job ID before returning success.
2. Register the visit and order request dispatch after required input events, sealed audio
   and summaries have reached the server and the intended input set is confirmed.
   Preserve the structured-data-only path. If new local work changes the queued request's
   meaning, require revalidation or an explicit replacement. Keep conflicts actionable.
3. Treat a lost reply as uncertain. Reconcile or repost with the same ID, back off for
   retryable errors and obey scope change and token refresh rules. Surface refusal and
   terminal failure separately. A clinician's retry of a terminal failure creates a new
   ID. Reopen the store at every boundary in tests.
4. Prioritize active jobs within the existing budget. Default limits are 60 general,
   5 MDM requests and 30 audio intents per minute per clinician. Avoid extra timers in
   Swift. When a receipt completes, fetch the visit's delta and wait for that result.
   An older visible MDM stays visible with a waiting indication and cannot be signed as
   the requested result. Test the receipt-before-events and events-before-receipt orders.

**Done when** restart, offline retry, account change, lost requests and event reordering
converge to one intent, one result and the right projection. Several active jobs must fit
the request budget alongside normal roster and audio sync.

## S3 — Connect the phone MDM action and run the 7A drill

**Requires S2.** Own `er-ffi`, `RustDeviceService`, Note job presentation and hosted tests.

1. Export typed request/status fields through UniFFI. Regenerate bindings and bump the
   interface version for contract changes. Keep FFI off MainActor via the existing session.
   Enable `mdmRequest` only with the real adapter and supported command path.
2. Map waiting, queued, running, failed and done-awaiting-draft. Use the authoritative
   readiness check for Review and Sign. Keep previous draft text while awaiting the
   requested result and show a fixed recovery message when confirmation is unavailable.
3. Run the Step 5 path A with the phone action. Record two segments on one visit with
   pause and resume, wait for both summaries, add objective data and disposition, request
   MDM, review, sign and export. Verify the second summary preserves the first encounter's
   facts. Check the export, reopened store and downloaded signature against the server.
   Include a data-only visit and switching away while the job runs.

**Done when** the real adapter and local mock stack complete the phone lifecycle through
the worker without a CLI or direct HTTP MDM helper. Link evidence from Step 5's gate.

## S4 — Sync chart context and track generation inputs

**Requires S0.** Own provenance and input revision contracts in `er-domain`, `er-api`,
storage and device sync. Follow the chart fields and states in [D12](phase5/phase5.md#d12--chart-context-and-new-results-are-explicit-generation-inputs).

1. Give each item an explicit visit, category, origin, stable source ID, version,
   clinical and retrieval times and review state. Support clinician manual/paste and a
   deterministic synthetic adapter. Reuse structured result, medication, diagnosis,
   treatment and disposition data where it fits. Support history, vitals, labs and
   imaging without treating missing or stale fields as normal.
2. Authorize every read and write in the server. Deduplicate identical item versions,
   reject conflicting reuse and wrong visits, and represent corrections as newer
   versions of the same item. Import through the scoped device sync path. Migrate
   existing local context with stable identities and no fabricated clinical provenance.
3. Advance the generation input revision for material changes. Capture exact inputs and
   their reviewed/selected state at generation. Derive `changesSinceDraft` by durable
   arrival and revision, including late-arriving encounter summaries. Put results after
   signature into a separate inbox. Preserve signed text, versions and export bytes.

**Done when** tests cover all supported categories, late arrivals with old clinical
times, corrections, review/reset of superseded inputs, cross-visit rejection, replay,
local migration and a readable late-result inbox on a signed visit.

## S5 — Pin template versions in server generation

**Requires S1 and S4.** Own generation inputs and preference version snapshots in
`er-api`, worker and `er-ai`. Keep the local versioned editor and its per-section
defaults. Use a server-side snapshot of the chosen immutable definition or a validated
copy associated with the request. Bind it to the correct author and org.

1. Define which deployed sections each generation operation writes. In the existing
   pipeline, summaries write HPI/ROS/Exam and MDM jobs write MDM. Keep structured
   disposition authoritative. If a disposition preference applies to generated prose,
   document exactly where that prose is produced and how the preference affects it.
2. Pin resolved template versions and the selected chart inputs before work is released.
   For automatic encounter summaries, bind the preference snapshot to the segment
   before the worker can summarize its upload. Use the same stable binding after an
   offline stop, retry or relaunch. Keep the existing no-template path for CLI and legacy
   jobs. Preserve prior encounter provenance and multiple captured segments in the merge.
3. Apply section style within system constraints. Scrub all free text before transport,
   bound lengths, and treat instructions and chart content as untrusted inputs. Keep
   different kinds of preferences out of each other's prompts. Persist provenance without
   leaking text in job receipts, logs or metering.
4. Extend deterministic provider tests to capture inputs. Save v1, request work, edit
   or restore the default as v2, then run and retry the first job. It uses v1 and a
   later request uses v2. Test missing versions, wrong author and stale input when the
   worker returns. Stale output must never silently replace a clinician's draft.

**Done when** a template changes a later draft observably, history identifies the version
used, and the existing generation path still works with no template.

## S6 — Persist manual section edits and revalidate signing

**Requires S4.** Own `er-domain` event/state/replay, server authoring and
`er-app/src/export.rs`. Use the [Step 5 editor contract](../../ios/ErNoteKit/Sources/ErNoteKit/NoteSectionRevision.swift).

1. Define a typed edit targeting visit and canonical section with stable edit ID,
   expected section and note revisions, validated nonblank text, author and time.
   Cover HPI, ROS, Exam, Results reviewed, MDM and Disposition. Define the version of a
   section whose displayed text comes from structured input. A prose edit preserves the
   underlying results and structured disposition. Preserve source references and mark
   the new version as clinician-authored.
2. Validate and append each edit once under the patient write boundary. Define an
   explicit return to Finalizing for an edit in PendingSignOff and require review again.
   Reject stale, Signed and unauthorized edits. Bind ReviewReady and Sign to the
   reviewed result and version on both sides. Resolve server rejection of an offline
   operation via the existing conflict path without implying a confirmed signature.
3. Project the edited text into every canonical note surface and signed export. Keep
   replay and snapshots compatible. Preserve edited sections during automatic summaries
   and initial generation, including late or reordered events. Enforce signed immutability
   on replay and the authoring path for new edits and worker output. Check legacy notes
   with pending or already signed data.
4. Add typed server validation for new mutations or restrict new event variants to their
   authorized command paths. Check that legacy snapshot PUTs and older checkpoints
   cannot supersede the validated projection. Test both lock orderings for edit/sign
   and worker/sign races. The winning change must make any now-stale command fail
   without a clinical effect.

**Done when** each real edit replays on another store, survives restart, appears in the
signed export and survives background regeneration. Structured data remains intact and
signed edits are refused atomically.

## S7 — Generate and resolve an MDM candidate

**Requires S5 and S6.** Own candidate job DTOs, storage, server worker and resolution
transaction. Keep the legacy initial-MDM contract intact.

1. Add typed request/read/resolve operations for a candidate bound to visit, author,
   base MDM section version, note revision and selected input and template versions.
   Generate from that pinned snapshot. Store candidate text separately. Job completion
   does not mutate the current MDM. Provide changed-input IDs and versions for comparison.
2. Re-evaluate freshness after generation and on every read and acceptance. A result
   arriving during or after the job, a new encounter, an intervening edit or a changed
   input selection cannot quietly overwrite the draft. Show stale candidates with the
   reason. Reuse the pinned template even if the clinician edits the default mid-job.
3. For **Use the new draft**, atomically check candidate ownership, phase, note/section
   and relevant current input versions, then append an auditable adoption and set
   Finalizing (or remain Finalizing). PendingSignOff must require review again.
   Reject after signing. Use a stable resolution ID so a lost response is recoverable.
   For **Keep the current one**, dismiss that offer while preserving the older text and
   unincorporated input list. Neither path opens or fakes a recording.
4. Test accept and keep, late responses, duplicate accept, manual-edit protection,
   stale versions, lost reply, offline behavior and concurrent sign. Require an
   authoritative acceptance before showing a different MDM. If an offline action is
   queued, present it as pending until reconciled.

**Done when** candidates can complete without changing an MDM, and only an explicit
successful acceptance changes its text and sends the note back through review.

## S8 — Generate and review separate documents

**Requires S5 and S6.** Own saved-prompt job, document DTOs/storage and worker dispatch.
Reuse existing prompt kinds and Step 5's separate document view.

1. Request against the exact signed note revision and immutable prompt version.
   Support admission, discharge and custom prompts. Bind job and artifact to visit and
   author. Refuse stale or unauthorized inputs. Verify a pending local signature before
   dispatch. Keep request IDs stable and suppress duplicate active work for the same
   visit/prompt. A new intentional request after a terminal failure has its own ID.
2. Add separately stored document text and provenance, queued/running/failed/done
   status, review and export evidence. Scope the read endpoint appropriately. As in 7A,
   `done` is distinct from the text reaching the phone. Extend jobs, dispatch and usage
   constraints deliberately. Maintain quota, retry, ownership and metering behavior for
   the new job kind without placing clinical text in queue metadata.
3. Require independent review of the specific current artifact before Copy or Share.
   Record actual local copy or completed share with a stable operation ID. Treat
   cancellation as no export. Use the existing local clipboard limits. If the source
   revision is no longer current or eligible, allow historical reading as authorized
   and disable review/export. A derived artifact never signs or changes its source.
4. Test three prompt kinds, retry, version pinning, cross-visit and cross-org denial,
   review-before-export and unchanged input note and export before and after the job.

**Done when** one request produces one durable retrievable document under retries.
Every review and export belongs to its own artifact, and the source note is byte-identical.

## S9 — Replace the 7B fixture paths in the phone

**Requires S3 and S4–S8.** Own device persistence/action wiring, FFI and Swift
presentation. Reuse `WorkspaceModel`, existing sheets, Note cards and capabilities.

1. Bring scoped context, input and section revisions, jobs, candidates and derived
   documents to the real SQLite-backed projection. Reuse the intent scheduler from
   7A. Apply server responses and relevant version metadata durably. Handle older
   server responses with a disabled capability or the documented legacy behavior.
2. Wire the existing section editor, compare-and-resolve flow, template/saved-prompt
   editor and separate document reader. Use the core's change feed. Show pending and
   refused operations honestly, including edits that conflict on reconnect, jobs that
   finish before text arrives and documents that still need review.
3. Enable `mdmRefresh`, `sectionEditing` and `derivedDocuments` independently when
   their contracts are available. Keep the labeled scratch path as applicable. Ensure
   saved definitions persist and lock state is respected without a fixture override.
4. Regenerate bindings and run hosted checks. Exercise the real core through Step 5
   paths E, F and G. Use a correction before or during generation, a manual edit
   that reaches export and a copied/shared artifact whose source note is unchanged.

**Done when** local integration proves each capability from the phone to durable state
and back. Verify Release uses real adapters and fails visibly if a contract is unavailable.

## S10 — Pass the local Step 7 gate

**Requires S9.** Run the [verification commands](#verification-commands). Record the
baseline commit, migrations, provider mode and proof for each row.

| Scenario | Required result |
|---|---|
| Two true segments with pause and return, manual chart inputs and disposition | Merged HPI keeps evidence from both. The phone requests MDM, waits for its draft, reviews, signs and exports. Reopen and compare a second device projection. |
| Offline edits and job intents, duplicate dispatch, lost ack and worker restart | Each operation converges by stable ID. Exact result reaches the correct visit. Errors and retry are visible. No unrelated patient or microphone change. |
| Result before/during/after generation, corrected result, and a duplicate | Changes are versioned and attributed. No silent rewrite. Accepting a stale candidate fails. Keep preserves the draft and changes. |
| Template edit while a job runs, manual section edit, concurrent signature | Pinned inputs stay pinned. Reviewed and exported text contains clinician edits. Phase and version guards enforce the expected winner. |
| Admission, discharge and custom requests, late input to a signed visit | Documents and inbox stay separate. Review precedes document export. Signed note and its export remain unchanged. |
| Old CLI, old DB, mixed readers/workers and runtime roles | Documented compatibility and activation sequence pass. New endpoints and files obey tenancy and authorization. OpenAPI and SQLx cache match the shipped contract. |
| Busy roster with jobs, audio and background sync | Existing request budget and fairness hold with actionable backoff. Record measured pressure and any quota limit. |

**Done when** deterministic server, Rust/device and phone tests pass and the record
links evidence for every row. If a row fails, name the specific failure, its owner and
the next test, and leave this task open. Link the outcome from the Phase 5 plan and
Step 5 lifecycle gate. Keep real-provider acceptance pending until S11.

## S11 — Measure the real-provider gates

**Requires S10 and an accepted staging environment** for the first run. Production evidence
uses the enabled, accepted build as part of Step 10. The operator supplies approved
configuration and device access. See the [server handoff](phase5/phase5-handoff.md)
and [Phase 4 live checks](phase4/phase4-step10-implementation.md).

1. Agree and record the trial count, workload and environment before beginning. Use
   synthetic ambient and solo speech on supported devices. Cover repeated encounters,
   active sync with multiple visits and the actual approved providers. Separate deliberate
   fault injections from the baseline. Record the phone build, server digest, provider
   model, network and whether sync was already caught up.
2. Measure with one monotonic clock on the phone. **Stop → HPI** runs from the stop
   action to the durable summary for that segment reflected in the phone's merged HPI.
   **MDM → reviewable draft** runs from tapping Generate to the correlated draft being
   on the phone with Review available. Include upload, queue, provider and sync delay.
   Job completion timestamps alone do not close either measurement.
3. Report counts, failures/timeouts, p50, p95 and max for each metric and environment.
   Use nearest-rank p95 and retain each trial, including misses. Treat a timeout in the
   p95 rank as a gate miss. The thresholds are **p95 <90 s for stop → HPI** and
   **p95 <30 s for MDM → reviewable draft**. Report which stage dominated misses.
4. Exercise a reviewed candidate plus separate artifact and export in the real-provider
   walkthrough. Verify no clinical text escapes into logs. Attach synthetic evidence
   and leave staging and production results separate. Never copy staging timing into the
   production record.

**Done when** the two thresholds are measured and met on staging and then on production
as part of Step 10, with the rest of the Step 7 workflow verified. Record failures and
rerun after fixes. Missing environment or access keeps that row open without blocking
local Step 6 work.

## Verification commands

Run from the repository root. Follow the [Mac setup](../ops/ios-development.md#project-wiring-and-mac-checks)
for exact Xcode version/build and Simulator UUID. Follow the [local HTTPS drill](../ops/ios-development.md#step-3-sync-against-the-local-https-stack)
for the hosted phone tests against running services. A skipped drill leaves its gate open.

```bash
# Focused Rust checks during implementation
cargo test --locked -p er-domain -p er-device -p er-ffi
bash scripts/check-bridge-linux.sh

# Isolated Postgres, RustFS and ElasticMQ with mock providers
bash scripts/ci-services.sh

# Apple Silicon Mac
bash scripts/check-apple-shell.sh
bash scripts/check-bridge-apple.sh
```

When changing the public API, regenerate the checked-in snapshot using the existing
schema exporter. If SQLx queries change, regenerate the offline cache against a freshly
migrated disposable database as used by `ci-services.sh`. When the FFI changes,
regenerate checked-in production bindings and review the generated diff.

```bash
cargo run --quiet --locked -p er-api --example openapi --features schema > docs/api/openapi.json
bash scripts/generate-swift-bindings.sh --write
```

## Implementation records

For each task, record its ID and status here. Link the operations evidence and name
the next task or pending check. Keep Step 5 accessibility issues and live Step 7
gates open until separately verified.
