# Phase 4 — Step 7 Implementation Steps (Server-Side AI: Transports, Routing, Cached Prompts, Metering)

*Written 2026-09-10 against the working tree at Step 6 S7. Implements
`phase4-implementation-guide.md` §7 and `phase4.md` §5/§9's Step 7 paragraph. Prerequisite:
Step 6 complete through S9 — this guide's worker handlers hang off the socket S7 left in
`try_assemble`, and its gate replays the Step 6 audio path end to end.*

Eight sub-steps rather than the ten Step 6 needed. Step 6 had to invent four new nouns (a bucket,
a queue, a chunk ledger, a vendor client); Step 7 mostly **relocates** machinery that already
works — Phase 3's summarizer, de-identifier and objective-data assembly — from a CLI process into
the worker that Step 6 built. The volume is smaller. The subtlety is not: moving code across a
trust boundary changes what it means, and three of this step's findings are about exactly that.

---

## Table of contents

- [0. Where Step 7 sits in the app's flow](#0-where-step-7-sits-in-the-apps-flow)
- [Implementation record (2026-09-10)](#implementation-record-2026-09-10)
- [Current state audit (what this repo actually has today)](#current-state-audit-what-this-repo-actually-has-today)
- [Target file layout after Step 7](#target-file-layout-after-step-7)
- [Concepts](#concepts)
  - [§C1 — Prompt caching in plain words](#c1--prompt-caching-in-plain-words)
  - [§C2 — Two transports, one Messages API](#c2--two-transports-one-messages-api)
  - [§C3 — De-identification means something different server-side](#c3--de-identification-means-something-different-server-side)
  - [§C4 — Jobs, `202`, and polling: why MDM stops being synchronous](#c4--jobs-202-and-polling-why-mdm-stops-being-synchronous)
  - [§C5 — Metering: micro-dollars computed at call time](#c5--metering-micro-dollars-computed-at-call-time)
  - [§C6 — Who generates? The double-generation problem](#c6--who-generates-the-double-generation-problem)
- [S0 — Migrations: `usage_log` and `jobs`](#s0--migrations-usage_log-and-jobs)
- [S1 — `ClaudeTransport` and capturing `usage`](#s1--claudetransport-and-capturing-usage)
- [S2 — Prompts as files, expanded past the cache minimum](#s2--prompts-as-files-expanded-past-the-cache-minimum)
- [S3 — Model routing and the metering write](#s3--model-routing-and-the-metering-write)
- [S4 — The worker's summarize path](#s4--the-workers-summarize-path)
- [S5 — The MDM job: `202`, the `jobs` table, the worker handler](#s5--the-mdm-job-202-the-jobs-table-the-worker-handler)
- [S6 — Reconciling the CLI: who generates now](#s6--reconciling-the-cli-who-generates-now)
- [S7 — Tests and the Step 7 gate](#s7--tests-and-the-step-7-gate)
- [Scope fence: what Step 7 deliberately does NOT do](#scope-fence-what-step-7-deliberately-does-not-do)
- [Decisions & deviations recap](#decisions--deviations-recap)
- [External tool setup & manual walkthrough](#external-tool-setup--manual-walkthrough)

---

## 0. Where Step 7 sits in the app's flow

Step 6 ended with a server-authored `TranscriptReady` event and a marked socket. Today the note's
*prose* — the HPI, the exam, the MDM — is still written by Claude calls made **inside the CLI
process**, `block_on`'d by `ShiftManager` at exactly two points. That worked when the CLI was the
whole application. It does not survive contact with Phase 5: an iPhone is not going to hold an
`ANTHROPIC_KEY`, and it is not going to stay awake for a 20-second MDM generation.

Step 7 moves generation to where the transcript already lives:

```
BEFORE (Phase 3 + Step 6)                      AFTER (Step 7)
─────────────────────────                      ──────────────
er-cli process                                 er-cli / iPhone
  stop  ──▶ block_on(summarize) ──▶ Claude       stop  ──▶ AudioStopped  (that's all)
        ──▶ EncounterSummarized  ──▶ upsync            │
  mdm   ──▶ block_on(generate)  ──▶ Claude       mdm   ──▶ POST /v1/patients/{id}/mdm ──▶ 202 {job_id}
        ──▶ MdmGenerated + TriggerMDM                  │      GET /v1/jobs/{job_id} … polling
                                                       ▼
                                               er-worker
                                                 TranscriptReady  ──▶ de-identify ──▶ summarize (Haiku)
                                                                  ──▶ EncounterSummarized
                                                 GenerateMdm job  ──▶ load note ──▶ assemble objective data
                                                                  ──▶ de-identify ──▶ generate_mdm (Sonnet)
                                                                  ──▶ MdmGenerated ──▶ TriggerMDM
                                                 every call       ──▶ usage_log row
```

Four things change, and only the first is obvious:

1. **The API key leaves the device.** In production it is not a key at all — Bedrock authenticates
   with the worker's IAM task role, so there is no secret to distribute (§C2).
2. **MDM becomes asynchronous.** A 20-second generation cannot be an HTTP response, so the route
   returns `202 {job_id}` and the client polls (§C4).
3. **Every call becomes a metered call.** `usage_log` is the COGS dashboard and, later, the
   billing meter (§C5).
4. **Prompts get bigger on purpose.** Below Sonnet's 2,048-token minimum, `cache_control` silently
   does nothing — the caching lever `phase4.md` D4 is counting on is currently *inert* (§C1).

Everything downstream is unchanged, again: `apply_event` already knows `EncounterSummarized` and
`MdmGenerated`, and the Step 5 cursor delivers them to the device regardless of who authored them.
Step 6 proved that pattern with a second author; Step 7 just adds two more event types to the same
author's repertoire.

---

## Implementation record (2026-09-10)

This section records the implementation now present in the working tree. The later S0-S7 sections
remain the design guide and rationale; where an outline differs from the shipped code, this record
is authoritative.

### What was implemented and where it fits

| Sub-step | Implemented components | Architectural role |
|---|---|---|
| S0 | `20260910160000_usage_and_jobs.sql` creates `usage_log`, `jobs`, status/kind checks, and operational indexes | Keeps model cost and asynchronous work receipts out of the clinical event stream while retaining organization, patient, clinician, and job attribution |
| S1 | `er-ai/src/transport.rs`, `error.rs`, and `summarizer.rs` add `ClaudeTransport`, provider-neutral Messages wire types, `Usage`, retry classification, and `Generated<T>` | Separates clinical request construction from direct Anthropic/Bedrock authentication and returns the counters the server needs to meter a call |
| S2 | `er-ai/prompts/summarize_system.md` and `mdm_system.md`, included by `claude.rs` | Makes the stable instruction prefix reviewable data. The MDM prompt is 2,663 whitespace-delimited words and is sent as an ephemeral cache-controlled system block; encounter-specific data remains in the user message |
| S3 | `er-ai/src/model.rs`, `er-server/src/config.rs`, and `PostgresRepository::record_usage` | Resolves logical Sonnet/Haiku choices per transport, defaults both jobs to Sonnet for the pilot, freezes token cost in integer micro-dollars at call time, and writes usage after each successful model result |
| S4 | `worker::try_assemble` and `summarize_encounter_for` | Extends Step 6's transcript assembly workflow. The worker first persists `TranscriptReady`, scrubs structured identifiers, replays prior note sections, generates a summary, then persists `EncounterSummarized` |
| S5 | `MdmRequest`, `MdmAccepted`, `JobView`; the MDM/job routes; `Job::GenerateMdm`; job repository helpers; `handle_generate_mdm`; and `er-app/src/objective_data.rs` | Implements the asynchronous MDM control plane. An authenticated request creates a durable receipt, SQS carries opaque ids, and the worker replays the clinical event stream to build the model input |
| S6 | `ShiftManager::generation_is_remote`, CLI MDM polling, and post-completion reload | Gives generation one owner. Local mode retains the Phase 3 synchronous path; remote mode delegates to the worker and obtains generated facts through normal event replay |
| S7 | `er-server/tests/ai_gate.rs`, extensions to `worker_gate.rs`, AI unit tests, the remote-mode panic mock, and CLI paused-clock polling tests | Pins tenancy, idempotency, source-before-derived ordering, content-before-state ordering, scrubbing, metering, replay, local compatibility, and bounded client observation |

The upstream input for encounter summarization is Step 6's ordered chunk ledger. Its downstream
consumer is the existing event replay projection: neither `PatientNote` nor `apply_event` needed
a second delivery mechanism. The upstream input for MDM is the complete replayed note plus the
shared `assemble_objective_data` rendering and disposition phrase. Its downstream consumers are
the same note projection, export path, review/sign state machine, and remote client reload used by
all other clinical facts.

The server is deliberately the only cloud generation boundary. Queue messages contain
`chunk_id`, or `patient_id + job_id`; the organization is discovered from the authenticated
database row. Provider responses and prompts are not logged. Direct provider rejections and invalid
structured output are terminal. Rate limits and transport failures remain retryable through the
existing three-delivery SQS policy. On the last transient failure an MDM receipt becomes
`failed` and its message proceeds to the DLQ. A successful clinical event is never rolled back
because the later best-effort `usage_log` insert failed.

Two transaction-scoped PostgreSQL advisory locks close retry races that the original outline did
not fully address. The encounter lock surrounds the summary existence check, provider call, and
event append; duplicate terminal chunk deliveries therefore observe the existing
`EncounterSummarized`. The patient MDM lock serializes jobs and duplicate deliveries. The MDM
handler also repairs a crash after `MdmGenerated` but before `TriggerMDM`, and recognizes a
crash after both events but before the job becomes `done`, without making another model call.

### Concrete example data flow

Assume organization `org-0a`, patient `patient-17`, encounter `encounter-2`, and MDM job
`job-44`. The worker receives final audio chunk metadata and Step 6 assembles this synthetic
transcript:

```text
Mrs. Alvarez reports chest pressure. MRN 12345678. Call 510-555-1234.
```

1. `try_assemble` appends `TranscriptReady(patient-17, encounter-2, raw_text)`. This source
   artifact remains part of the clinical event stream.
2. `Deidentifier::scrub` produces
   `"Mrs. Alvarez reports chest pressure. MRN [MRN]. Call [PHONE]."`. The worker has no patient
   name column, so the spoken surname remains; that residual is explicit and covered by the
   provider BAA during the pilot.
3. `load_patient_note` replays prior encounter sections. The summarizer receives the scrubbed
   transcript, the prior `NoteSections`, and encounter number 2. It returns, for example,
   `Generated { value.hpi = "Chest pressure on reassessment.", model = "claude-sonnet-4-6", usage
   = { input_tokens: 2000, output_tokens: 500, ... } }`.
4. The worker appends `EncounterSummarized`, then inserts a `usage_log(kind='summarize')` row.
   At the documented Sonnet prices, 2,000 input and 500 output tokens cost 13,500 micro-dollars.
5. The clinician invokes remote `mdm`. The CLI stamps `job-44` and POSTs it. The route inserts
   `jobs(job-44, status='queued')`, sends `GenerateMdm { patient_id: patient-17, job_id: job-44 }`,
   marks `enqueued_at`, and returns HTTP 202.
6. The worker changes the receipt to `running`, replays the note, renders results, medication,
   diagnoses, other reviewed data, and disposition, scrubs those free-text inputs, and calls
   `generate_mdm`.
7. It appends `MdmGenerated` before `TriggerMDM`, writes the linked
   `usage_log(kind='mdm', job_id='job-44')` row, and changes the receipt to `done`.
8. The CLI observes `queued → running → done`, reloads the event stream, and displays a
   `Finalizing` note whose MDM is durable and available to export/review/sign.

```mermaid
sequenceDiagram
    participant Device as CLI / device
    participant API as Axum API
    participant DB as PostgreSQL event + job ledgers
    participant Q as SQS
    participant W as er-worker
    participant AI as Claude transport

    W->>DB: append TranscriptReady(raw assembled text)
    W->>W: scrub identifiers + replay prior sections
    W->>AI: summarize(scrubbed transcript, prior sections)
    AI-->>W: NoteSections + Usage
    W->>DB: append EncounterSummarized
    W->>DB: insert summarize usage_log

    Device->>API: POST /v1/patients/patient-17/mdm {job_id: job-44}
    API->>DB: insert queued job receipt
    API->>Q: GenerateMdm {patient_id, job_id}
    API-->>Device: 202 {job_id, status: queued}
    Q->>W: deliver opaque MDM job
    W->>DB: status=running + replay note
    W->>AI: generate_mdm(scrubbed sections/objective/disposition)
    AI-->>W: MDM text + Usage
    W->>DB: append MdmGenerated
    W->>DB: append TriggerMDM
    W->>DB: insert MDM usage + status=done
    Device->>API: GET /v1/jobs/job-44
    API-->>Device: {status: done}
    Device->>API: reload events
    API-->>Device: MdmGenerated + TriggerMDM
```

### Important failure paths

- Missing chunk indexes still stall assembly visibly for the later janitor; failed chunks become
  explicit gap markers. An empty assembled transcript produces no model call.
- Duplicate chunk or MDM queue deliveries are normal and do not create another generated event or
  usage row.
- An MDM request for a missing/foreign patient, and a job status read from another organization,
  return the same 404 shape as other tenant-scoped resources.
- A registered note with no HPI, objective data, or disposition fails as
  `nothing_to_generate_from` without calling or metering the model. A non-Idle note fails as
  `note_not_idle`.
- Provider 4xx refusal and unusable model output set a safe terminal code without returning clinical
  content. Rate-limit/transport errors retry; the final delivery records
  `generation_failed_after_retries`.
- A retryable encounter-summary failure on its final delivery leaves the successfully transcribed
  audio row intact and allows the queue message to move to the DLQ. It does not route through audio
  failure salvage, re-enter assembly, or make another provider call.
- CLI observation has a 30-second overall budget and a five-second per-request timeout. Work
  continues server-side after observation ends; the clinician can run `reload` later.

### Necessary deviations and corrections

The `jobs` table adds nullable `enqueued_at` beyond the original S0 outline. A row-first queue
write can otherwise strand a queued receipt if the process dies or the first send fails. A retry
sends only when `status='queued'` and `enqueued_at IS NULL`; worker idempotency absorbs the
narrow send-succeeded/mark-failed duplicate window.

D7.5's conclusion is retained—`EncounterSummarized` uses UUIDv7—but its original claim that
assembly alone prevents duplicate summaries was insufficient. Assembly deduplicates
`TranscriptReady`; a redelivered terminal chunk still re-enters the Step 7 socket. The advisory
lock plus event lookup supplies the missing exactly-once model-call guard while allowing separate
encounters to produce separate re-evaluation summaries.

The S3 example's expected cost was corrected. At $3 per million input tokens and $15 per million
output tokens, 2,000 input plus 500 output is $0.0135, or **13,500** micro-dollars, not 12,000.
`cost_micros_matches_the_price_table` pins the corrected arithmetic using integer hundredths of a
micro-dollar.

`bin/worker.rs::build_summarizer` activates the selected provider at boot. In direct mode a
configured `ANTHROPIC_KEY` constructs `ClaudeTransport::DirectApi`; an absent key selects the
explicit offline mock and emits a warning. In Bedrock mode it constructs
`ClaudeTransport::Bedrock` from the AWS credential chain and does not distribute an application
API key. The repository owner explicitly authorized this provider wiring after review of the
residual spoken-name risk described above.

### Verification performed

- `cargo test -p er-ai`: 15 passed without cloud features; the Bedrock-enabled run passed 16.
  These cover usage/default parsing, redacted transport debug,
  400/429/5xx classification, cache-control serialization, prompt size, model mapping, price math,
  de-identification, both mock operations, and Bedrock validation-versus-throttling classification.
- `cargo test -p er-app -p er-cli`: all 65 tests passed across unit/integration/binary targets.
  This includes unchanged local Phase 3 generation, a panic-on-call remote ownership test, and
  paused-clock MDM polling through `queued → running → done`.
- `cargo test --workspace`: 273 tests passed across every crate, binary, integration target, and
  doc-test target, including both worker provider-selection tests.
- Focused new gates:
  `cargo test -p er-server --test ai_gate --test worker_gate`: 12 passed. They cover receipt
  idempotency, queue depth, cross-org 404, empty-input refusal, transcript-before-summary,
  MDM-before-phase, structured-identifier scrubbing, duplicate delivery, replay, and zero-cost mock
  usage rows.
- `cargo check --workspace --all-targets`: passed.
- `cargo clippy -p er-ai --all-targets --features bedrock --no-deps -- -D warnings` and the
  equivalent `er-server` command passed for the changed cloud-generation targets.
- `cargo tree -p er-ai -e normal`: no `aws-sdk-bedrockruntime`, proving the device-side feature
  fence. The server target compiled the Bedrock feature.
- Every `#[sqlx::test(migrations = "./migrations")]` created a fresh database successfully, which
  applies and exercises both new tables and their constraints.
- `git diff --check`: passed.

The authorized synthetic direct-Claude smoke test completed two encounter summaries and one MDM.
An opt-in repeated MDM call then observed `cache_read_input_tokens = 3,765` on both MDM responses
(`input_tokens = 349`; repeated output was 429 tokens), proving the stable system block clears the
provider threshold and is reused. The measured count is recorded at the top of
`mdm_system.md`.

The Bedrock IAM/model-access call and the worker-backed live `usage_log` cost sanity query remain
unperformed because this environment has no Bedrock profile. The full workspace Clippy command
also remains non-green because of pre-existing warnings in `er-domain/src/events.rs` and
`er-domain/src/note.rs`. `cargo fmt --all -- --check` likewise reports the repository's existing
formatting backlog; applying it would rewrite thousands of unrelated lines, so changed source files
were formatted selectively and `git diff --check` is used as the scoped whitespace gate.
Compilation and tests are green. Certified name de-identification, STT usage writes, usage
reporting endpoints, push delivery, and queue splitting remain future work exactly as listed in the
scope fence.

---


## Current state audit (what this repo actually has today)

Facts checked against the working tree on **2026-09-10** (master at Step 6 S7). Where the plan
documents and the code disagree, this list is the referee, and the sub-steps below implement the
resolution. Three of these are not paperwork — they change the design.

**Already in place (don't rebuild):**

1. `er-ai` has `Summarizer` (RPITIT, same style as `SpeechToText`), `MockSummarizer`,
   `AppSummarizer`, `ClaudeSummarizer`, and `Deidentifier`. The trait signatures
   (`summarize_encounter(transcript, prior_sections, encounter_number)` and
   `generate_mdm(sections, results_summary, disposition)`) are good and Step 7 does **not** change
   what they mean — only what they return (S1).
2. `er-app::load_patient_note(repo: &dyn Repository, patient_id)` takes a **trait object**, and
   `PostgresRepository` implements `Repository` via `#[async_trait]` — so it is dyn-compatible and
   the worker can replay a note server-side today, with no new code.
3. Step 6's `worker.rs` already owns the shape Step 7 needs: `WorkerCtx`, a `Job` enum decoded from
   the queue, three-strike retry, org resumption from the row, and the marked Step 7 socket in
   `try_assemble`.
4. `er-server` already depends on `er-app` (and therefore transitively on `er-ai`).
5. `usage_log`'s columns are already designed in `phase4.md` §4 — Step 7 only has to write the
   migration.

**Where the plan and the code disagree — the resolutions are the sub-steps:**

6. **`assemble_objective_data` is a private `fn` in `er-app/src/shift_manager.rs`.**
   `phase4-implementation-guide.md` §7.2 says the worker reuses this "Phase 3 Step 6 logic,
   unchanged" — but it is not reachable from another crate. S5 makes it `pub` in its own module,
   because a function two callers use is not a `ShiftManager` internal.

7. **`Deidentifier::deidentify` takes `&mut self` and carries per-process state** — a
   `patient_map` and a `counter`, so the same patient keeps the alias `Patient_A` across calls.
   That is exactly right for one CLI process holding one clinician's shift, and exactly wrong for
   a worker: workers are stateless, restart freely, and interleave patients from many orgs. §C3
   and S4 resolve this.

8. **The server has no patient names to strip.** `patients` (the `care_model` migration) has
   `chief_complaint` and `display_label` — and a comment reading `-- "Room 4" — NEVER a name
   (HIPAA)`. There is no `first_name`, no `last_name`. But `Deidentifier::deidentify` takes a
   `PatientRecord`, whose name-substitution branch is the *first* thing it does. Server-side that
   branch is a structural no-op, which means **the Phase 3 criterion #10 test passes trivially**
   once moved. §C3 explains why the test must be re-aimed rather than relocated, or it becomes a
   test that cannot fail.

9. **`MessagesRequest.system` is a plain `String`** in `claude.rs`, and **`MessagesResponse`
   discards `usage` entirely** (it deserializes `content` only). Caching needs the first to become
   a block array; metering needs the second to stop throwing the numbers away. S1.

10. **`ClaudeSummarizer` hardcodes one model** (`model: "claude-sonnet-4-6"`, set in `new()`) and
    uses it for both call types. Routing needs per-call-type selection. S3.

11. **The two system prompts are ~22 and ~15 lines of `r#"…"#` literal** — roughly 350–600 tokens,
    as `phase4.md` D4 predicted. Both are *below* Sonnet 4.6's 2,048-token minimum cacheable
    prefix, so adding `cache_control` today would silently do nothing. S2.

12. **`queue::Job` has one variant**, `TranscribeChunk`. The implementation guide §6.2 sketched
    `GenerateMdm { org_id, patient_id, job_id }`. Step 6's `Job` is internally tagged precisely so
    a new variant joins without a protocol change — S5 adds it, and drops the `org_id` from that
    sketch (D7.6).

13. **`phase4.md` §9 says the worker publishes "through the server `EventBus`."** Step 6 S7 settled
    this the other way (D6.8): the worker appends through `PostgresRepository::for_org` directly,
    because the bus's other jobs — in-memory projection and client snapshots — are meaningless in a
    headless process. Step 7 follows the Step 6 precedent, not the older plan.

14. **`AiError` has two variants**, `Api(reqwest::Error)` and `Summarization(String)`. A Bedrock
    transport produces neither, and a rate-limited call needs to be distinguishable from a bad
    prompt so the worker knows whether retrying can help. S1 widens it.

15. **Nothing in the repo writes `usage_log`, and no `jobs` table exists.** Both are Step 7's.

16. **The CLI still generates.** `ShiftManager::stop_encounter` summarizes and `trigger_mdm`
    generates, both via `block_on`. After Step 7 the server does this too — and if both run, every
    encounter is summarized twice, billed twice, and written as two conflicting
    `EncounterSummarized` events. §C6 and S6 resolve this; it is the least glamorous sub-step and
    the one most likely to produce a confusing bug if skipped.

17. **`ShiftManager` does not know whether it is in remote mode.** `remote_config()` in
    `er-cli/src/main.rs` reads `ER_SERVER_URL` + `ER_TOKEN` and swaps the `Repository`
    implementation, but the flag itself never reaches `ShiftManager` — so the §C6 guard has nothing
    to branch on today. S6 adds one field and threads it through the constructor.

18. **Field names to get right when writing the worker:** the note's sections live on
    `PatientNote::note_sections` (not `sections`), `encounter_count` is a **field** and not a
    method, and `NoteEvent::mdm_generated(patient_id, mdm_text, source_encounter_ids)` takes three
    arguments. Small things, but they are the difference between a code outline that compiles and
    one that reads plausibly and does not.

---

## Target file layout after Step 7

```
crates/
├── er-ai/
│   ├── Cargo.toml            # + aws-sdk-bedrockruntime, aws-config behind `bedrock` (S1)
│   ├── prompts/              # NEW (S2) — prompts as data, not string literals
│   │   ├── summarize_system.md
│   │   └── mdm_system.md     #   ≥ 2,300 tokens: E/M tables + exemplars (§C1)
│   └── src/
│       ├── transport.rs      # NEW (S1): ClaudeTransport, MessagesRequest/Response, Usage
│       ├── model.rs          # NEW (S3): ModelId, SummarizerConfig, price_table, cost_micros
│       ├── claude.rs         # REWORKED: builds requests, delegates the wire to transport.rs
│       ├── summarizer.rs     # + Generated<T> so callers receive Usage alongside the output (S1)
│       ├── deidentify.rs     # + `scrub`, the stateless entry point the worker uses (S4, §C3)
│       └── error.rs          # + Transport / RateLimited / Refused variants (S1)
├── er-app/src/
│   ├── objective_data.rs     # NEW (S5): assemble_objective_data, moved out of shift_manager.rs
│   └── shift_manager.rs      # - the two block_on AI call sites when remote (S6, §C6)
├── er-api/src/types.rs       # + MdmAccepted, JobView, job_status constants (S5)
├── er-server/
│   ├── migrations/2026xxxxxxxxxx_usage_and_jobs.sql   # NEW (S0)
│   └── src/
│       ├── config.rs         # + transport mode, model ids, ANTHROPIC_KEY (S1/S3)
│       ├── queue.rs          # + Job::GenerateMdm { patient_id, job_id } (S5)
│       ├── routes.rs         # + POST /v1/patients/{id}/mdm, GET /v1/jobs/{id} (S5)
│       ├── repository.rs     # + jobs row helpers, usage_log insert (S0/S3/S5)
│       ├── worker.rs         # + summarize-after-assemble (S4), handle_generate_mdm (S5)
│       └── bin/worker.rs     # + transport + summarizer construction at boot (S1)
└── er-cli/src/interface/cli.rs  # `mdm` becomes enqueue-and-poll in remote mode (S6)
```

---

## Concepts

### §C1 — Prompt caching in plain words

Every Claude call re-reads its entire prompt. If 90% of that prompt is the *same bytes* every
time — the system instructions, the E/M tables, the exemplars — you are paying full input price,
every call, to re-send text the model has already processed.

Prompt caching lets you mark a **prefix** of the request as cacheable. The provider stores the
model's internal state after that prefix; the next request whose prefix is **byte-identical**
resumes from there. You pay:

```
cache WRITE  (first call, or after expiry)   1.25 ×  normal input price
cache READ   (subsequent calls, prefix hit)  0.10 ×  normal input price
```

Four rules decide whether this works at all:

1. **There is a minimum.** Sonnet 4.6 will not cache a prefix shorter than **2,048 tokens**; Haiku
   4.5's minimum is **4,096**. Below it, `cache_control` is accepted and silently ignored — no
   error, no warning, and `cache_read_input_tokens` stays `0` forever. This repo's prompts are
   ~350–600 tokens today (audit item 11), which is why D4's caching lever is currently inert and
   why S2 *expands* the prompt rather than merely annotating it.
2. **Byte-identical means byte-identical.** A trailing newline, a reordered sentence, a date
   interpolated into the system prompt — any of these is a different prefix and a cache miss that
   costs 1.25×. This is the argument for `include_str!` over `format!`: a file cannot accidentally
   interpolate today's date.
3. **Order matters.** The cached prefix must come first. Everything volatile — the transcript, the
   objective data, the prior sections — goes in the *user* message, after the system block.
4. **It expires.** The ephemeral cache TTL is ~5 minutes, refreshed on each hit. A busy shift keeps
   it warm; the first MDM of the morning pays a write. That is fine — the write is 1.25×, not 10×.

Mechanically, `system` stops being a string and becomes an array of blocks so one can carry the
marker:

```json
"system": [
  { "type": "text",
    "text": "You are an emergency medicine documentation assistant… <2,300 tokens>",
    "cache_control": { "type": "ephemeral" } }
]
```

And the response's `usage` object — which `claude.rs` currently throws away — is the only way to
know whether any of it worked:

```json
"usage": { "input_tokens": 412, "output_tokens": 380,
           "cache_creation_input_tokens": 0, "cache_read_input_tokens": 2317 }
```

`cache_read_input_tokens > 0` on the second call is the gate. If it is `0`, the prefix is either
under the minimum or not byte-identical, and no amount of believing otherwise changes the bill.

### §C2 — Two transports, one Messages API

The same Claude models are reachable two ways, and the pilot needs both for different reasons:

| | **Direct API** (`api.anthropic.com`) | **Bedrock** (`bedrock-runtime`) |
|---|---|---|
| Auth | `x-api-key` header — a long-lived secret | IAM: the ECS task role. **No key exists** |
| Where used | Local dev, the `spike_summarizer` precedent | Staging and production |
| BAA | A separate Anthropic BAA | Covered by the **AWS BAA you already signed** (Part 0.3) |
| Model naming | `claude-sonnet-4-6` | `anthropic.claude-sonnet-4-6` (sometimes a `us.`-prefixed inference profile) |
| Body | `{"model": …, "system": …, "messages": …}` | The same **minus `model`**, plus `"anthropic_version": "bedrock-2023-05-31"` |
| Failure shape | HTTP status + JSON error body | SDK error types |

The important row is the BAA one. Bedrock is not merely an alternative endpoint — it is the option
where PHI reaching the model is already covered by paperwork that exists, with a credential that
cannot leak because it is never written down.

**Why an enum and not a trait.** `ClaudeTransport` has exactly two implementations, both known at
compile time; a trait would buy dyn-dispatch nobody needs and force a `Box`. This repo has settled
the question twice already — `AppSummarizer` and `AppSpeechToText` are enums-over-implementations
for the same reason (D6.2). A third one is a pattern; a third *different* answer is a mess.

**Why the transport is separate from `ClaudeSummarizer`.** The summarizer's job is *what to ask*:
which prompt, which model, how to parse the JSON that comes back. The transport's job is *how to
ask*: auth, endpoint, body shape. Keeping them apart means S1's Bedrock work touches one file and
no prompt logic, and S2's prompt expansion cannot break the wire format.

### §C3 — De-identification means something different server-side

The audit's most consequential finding, and it deserves its own concept, because a mechanical port
of `Deidentifier` into the worker would produce something that *looks* like de-identification and
is not.

**What `Deidentifier` does today.** Two halves:

```
half 1 — name substitution   patient.first_name / last_name  →  "Patient_A"
                             stateful: a patient_map + counter keep the alias stable
half 2 — regex scrubbing     MRN (7–10 digits), phone, m/d/y date, SSN  →  placeholders
```

**Half 1 does nothing on the server.** The server never learned the patient's name. Step 5's DTOs
are PHI-minimal *by construction* — `RegisterPatientRequest` has no name field — and the `patients`
table stores `chief_complaint` and a `display_label` whose column comment reads `NEVER a name
(HIPAA)`. A worker reconstructing a `PatientRecord` would fill `first_name: None, last_name: None`,
and the substitution loop would iterate over nothing.

That is a *good* property — the name never reached the server — with a sharp consequence:
**Phase 3's criterion #10 test ("the patient's name never appears in the string handed to the
model") becomes unfalsifiable if it is simply relocated.** It would pass against an empty
implementation, against a deleted implementation, against anything. A test that cannot fail is
worse than no test, because it is mistaken for coverage.

The real risk server-side is the *other* name: the one **spoken aloud in the audio** and now
sitting in the transcript. "Hi Mrs. Alvarez, what brings you in today?" is PHI that arrived through
Deepgram, not through a DTO, and no regex in `deidentify.rs` catches it. S4's test must therefore
assert on a transcript containing a spoken name, and the honest answer for the pilot is documented
rather than pretended: regex de-identification does not catch conversational names; the mitigation
is the BAA plus clinician consent (`deidentify.rs`'s own doc comment already says "for production,
use a certified NLP de-identification service"); and Step 9 owns the decision about whether to buy
one. Writing that down is the point — an unstated limitation is the one that surprises a security
reviewer.

**Half 2 must become stateless.** The alias map is a device-shaped assumption. One CLI process =
one clinician = one shift, so "Patient_A stays Patient_A" is coherent. A worker is none of those
things: it restarts, it scales to N tasks, and it interleaves patients from many orgs. Stable
aliasing there is wrong in both directions — the same patient getting different aliases across two
workers, and two different patients getting `Patient_A` within one worker's lifetime. Worse, a
long-lived `patient_map` in a worker is an in-memory PHI accumulator that outlives the request that
created it.

S4's resolution: add a stateless entry point (`Deidentifier::scrub(text) -> String` — an associated
function, no `&mut self`, no map) for the worker, and leave the stateful `deidentify` for the
device path where its assumptions hold.

### §C4 — Jobs, `202`, and polling: why MDM stops being synchronous

Summarization is triggered by an event that already happened — a transcript became ready — so it
needs no request/response at all. **MDM is different: a human presses a button and waits.**

Doing that synchronously means an HTTP request held open for 10–30 seconds while Sonnet writes
several paragraphs. That collides with the ALB idle timeout, with the 30-second `TimeoutLayer`
already in `main.rs`, and with a phone that locks its screen. It also puts a slow, retryable,
third-party call inside the latency-sensitive API service that `phase4.md` D8 split the worker out
of specifically to protect.

So the route accepts the work and hands back a receipt:

```
POST /v1/patients/{id}/mdm    →  202 Accepted  {"job_id": "018f…", "status": "queued"}
GET  /v1/jobs/018f…           →  200           {"status": "running"}
      …
GET  /v1/jobs/018f…           →  200           {"status": "done"}
                                 → the client reloads events and sees MdmGenerated
```

`202 Accepted` is the status code for "I have taken responsibility for this; it is not finished."
Not `200` (which implies a result) and not `201` (which implies a created resource the client
asked for by name).

**The `jobs` table is the receipt book**, and it exists for one reason the queue cannot serve: SQS
is a delivery mechanism, not a lookup. There is no "SELECT the state of message X." A row keyed by
`job_id` gives the client something to poll and an operator something to query.

**Idempotency, the same way as everywhere else in this codebase.** The client stamps `job_id`
(UUIDv7), the insert is `ON CONFLICT DO NOTHING`, and a repeated `POST` returns the *original*
`job_id` and enqueues nothing. Double-tapping the MDM button must not bill twice. This is Step 5's
D5.3 doctrine and Step 6's `event_id`/`chunk_id` doctrine applied a third time — by now it should
feel automatic.

### §C5 — Metering: micro-dollars computed at call time

`usage_log` turns "the AI bill was $412 last month" into "clinician 7 costs $1.90 a shift, 60% of
it MDM." It is the COGS dashboard, the input to `pricing-strategy.md`'s per-seat true-up, and the
evidence for the model-routing A/B in D3.

Three design points, stated once:

**Compute the cost at call time, not at read time.** Prices change. If the table stored only token
counts and a dashboard multiplied by today's prices, last quarter's cost would silently change when
Anthropic repriced, and your historical COGS would be fiction. Storing `cost_micros` freezes what
the call actually cost, and the price table becomes something you *version* rather than something
you query.

**Micro-dollars, because floats lie.** `cost_micros BIGINT` = USD × 1,000,000. One summarize call
is on the order of 3,000 micro-dollars. Summing a million `f64` fractions of a cent accumulates
error; summing integers does not. The same reason money is never a float anywhere else.

**Four token counters, not two.** `input_tokens`, `output_tokens`, `cache_read_input_tokens`,
`cache_creation_input_tokens` — priced at 1×, output-rate, 0.1× and 1.25×. Collapsing them loses
the one number that proves caching works (§C1's gate), so the schema keeps all four.

The price table lives in code (`er-ai/src/model.rs`), hardcoded, with a comment saying re-verify
quarterly. Deliberate: a price in a config file is a price nobody reviews, and a price in a
database is a price with no history. In code, it moves through a pull request.

### §C6 — Who generates? The double-generation problem

The least glamorous part of Step 7, and the one that produces a baffling bug if skipped.

Today `ShiftManager::stop_encounter` summarizes and `trigger_mdm` generates, both by `block_on`-ing
the async summarizer from a synchronous REPL. Step 7 makes the *worker* do both. If neither side
changes, then in remote mode every encounter is:

- summarized twice (once by the CLI, once by the worker),
- **billed** twice,
- and written twice as two `EncounterSummarized` events with different `event_id`s — so the
  deterministic-id trick that saves the worker from itself does not help, because these are two
  genuinely different events. `merge_sections` then applies both, last-write-wins, and the note
  keeps whichever arrived second with no indication the other existed.

Three ways out, and the choice is not close:

| Option | Verdict |
|---|---|
| Delete the CLI's AI path outright | **No.** Local mode (no `ER_SERVER_URL`) is the offline development story, and the Phase 2/3 suites depend on it |
| Have the server detect and ignore device-authored summaries | **No.** A coordination protocol invented to paper over a decision nobody made |
| **Make it a property of the mode** — local generates locally, remote delegates | **Yes** |

That third option is the shape Step 5 S10 already established: `ER_SERVER_URL` + `ER_TOKEN` flip
the CLI from local app to cloud client, and remote mode already means "the server is the
authority." Generation is one more thing that moves server-side when a server exists. S6 implements
it, and the guard belongs in `ShiftManager` — which knows whether it is remote — rather than
scattered through `cli.rs`.

---

## S0 — Migrations: `usage_log` and `jobs`

**Where:** new `crates/er-server/migrations/2026xxxxxxxxxx_usage_and_jobs.sql` (let
`sqlx migrate add usage_and_jobs` stamp the timestamp).

**What it accomplishes:** the two tables everything else in Step 7 writes to — the meter and the
receipt book.

**Why it's needed:** both are read by things outside the request that created them. `usage_log`
feeds a dashboard and a future invoice; `jobs` feeds a client polling loop. Neither can live in
memory, and neither belongs in `events` — they are operational records, not clinical facts, and
mixing them into the event stream would put billing rows in a medical record.

**Code outline:**

```sql
-- The meter. One row per model call, written by the worker immediately after the call
-- returns (§C5). Never updated: a usage row is a historical fact.
CREATE TABLE usage_log (
    id                UUID PRIMARY KEY,          -- server-stamped UUIDv7
    org_id            UUID NOT NULL REFERENCES orgs(id),
    clinician_id      UUID REFERENCES clinicians(id),  -- NULL: worker calls have no caller (§C4)
    patient_id        UUID,                      -- no FK, same reasoning as events.patient_id
    job_id            UUID,                      -- links an MDM call to its receipt; NULL for summaries
    kind              TEXT NOT NULL,             -- 'summarize' | 'mdm' | 'stt'
    model             TEXT,                      -- 'claude-haiku-4-5' | 'claude-sonnet-4-6' | 'nova-3-medical'
    input_tokens      BIGINT,
    output_tokens     BIGINT,
    cache_read_tokens BIGINT,                    -- the §C1 gate lives in this column
    cache_write_tokens BIGINT,
    stt_seconds       INT,                       -- Step 6's duration_ms, retro-filled later (D7.8)
    cost_micros       BIGINT NOT NULL,           -- USD × 1e6, computed at call time
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Every dashboard question is "this org, this month, grouped by kind".
CREATE INDEX idx_usage_org_time ON usage_log (org_id, created_at DESC);

-- The receipt book (§C4). Unlike usage_log, a job row MOVES: queued → running → done | failed.
CREATE TABLE jobs (
    id            UUID PRIMARY KEY,              -- CLIENT-stamped UUIDv7 — the idempotency key
    org_id        UUID NOT NULL REFERENCES orgs(id),
    clinician_id  UUID NOT NULL REFERENCES clinicians(id),  -- who pressed the button
    patient_id    UUID NOT NULL,
    kind          TEXT NOT NULL,                 -- 'mdm' today; 'export'/'fhir' later
    status        TEXT NOT NULL DEFAULT 'queued',-- queued | running | done | failed
    error         TEXT,                          -- PHI-free failure summary, for the autopsy
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- The Step 9 sweep and the "is anything stuck?" query both walk this.
CREATE INDEX idx_jobs_status ON jobs (status, created_at);
```

**Why `clinician_id` is nullable on `usage_log` but not on `jobs`.** A job is always something a
human asked for, so it has a clinician. A *usage* row may not: the summarize path is triggered by
`TranscriptReady`, an event the worker itself authored, with no request and no caller behind it.
Forcing a clinician there would mean inventing one, and an invented attribution in a billing table
is worse than an honest `NULL`. (The org is never null — the chunk row always carries it, §C4 of
the Step 6 guide.)

**Why `job_id` is on `usage_log`.** Without it, "what did this MDM cost?" is a join on timestamps
and hope. With it, the receipt and the meter are linked by construction.

**The `.sqlx` ritual.** New `sqlx::query!` macros need the offline cache refreshed from the
workspace root (`cargo sqlx prepare --workspace`) and the `.sqlx` delta committed with the code —
the same ritual Step 3 established and Step 6 §E1 documents. If you write these helpers with
`query_as` instead (as Step 6's chunk helpers do), no refresh is needed.

**Done when:** `sqlx migrate run` applies cleanly against a fresh database; `cargo test -p
er-server` still passes (no existing test touches these tables yet); `\d usage_log` and `\d jobs`
in `psql` show the columns and indexes above.

---

## S1 — `ClaudeTransport` and capturing `usage`

**Where:** new `crates/er-ai/src/transport.rs`, reworked `crates/er-ai/src/claude.rs`,
`crates/er-ai/src/error.rs`, `crates/er-ai/src/summarizer.rs`, `crates/er-ai/Cargo.toml`.

**What it accomplishes:** one place that knows how to make a Messages API call, over either
transport, returning both the text **and** the token counts.

**Why it's needed:** three separate reasons that happen to share a file.

1. **Bedrock is the production path** and it authenticates completely differently (§C2). Today
   `call_claude` bakes `api.anthropic.com` and an `x-api-key` header into the summarizer.
2. **`usage` is currently discarded.** `MessagesResponse` deserializes `content` and nothing else,
   so there is no number to meter and no way to prove caching works. Everything in S3 and §C1
   depends on fixing this one struct.
3. **`system` must become a block array** to carry `cache_control`. That is a wire-format change,
   and wire-format changes belong next to the wire.

**Code outline:**

```rust
// er-ai/src/transport.rs

/// What both transports send. Shared so a request built once is valid on either.
#[derive(Serialize)]
pub struct MessagesRequest {
    /// Omitted on Bedrock: there the model is a request *parameter*, not a body
    /// field, and sending it is an error (§C2).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub anthropic_version: Option<&'static str>,   // Bedrock only: "bedrock-2023-05-31"
    pub max_tokens: u32,
    /// A BLOCK ARRAY, not a string — this is what lets one block carry
    /// cache_control (§C1). The change that makes caching possible at all.
    pub system: Vec<SystemBlock>,
    pub messages: Vec<Message>,
}

#[derive(Serialize)]
pub struct SystemBlock {
    #[serde(rename = "type")]
    pub kind: &'static str,                        // "text"
    pub text: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cache_control: Option<CacheControl>,       // {"type":"ephemeral"}
}

/// The four numbers §C5 keeps and §C1's gate reads. Defaulted, not required:
/// a provider that omits a field must not fail the whole call.
#[derive(Deserialize, Debug, Default, Clone, Copy)]
pub struct Usage {
    #[serde(default)] pub input_tokens: u64,
    #[serde(default)] pub output_tokens: u64,
    #[serde(default)] pub cache_read_input_tokens: u64,
    #[serde(default)] pub cache_creation_input_tokens: u64,
}

#[derive(Deserialize)]
pub struct MessagesResponse {
    pub content: Vec<ContentBlock>,
    #[serde(default)]
    pub usage: Usage,                              // NO LONGER DISCARDED
}

pub enum ClaudeTransport {
    DirectApi { client: reqwest::Client, api_key: String },
    #[cfg(feature = "bedrock")]
    Bedrock { client: aws_sdk_bedrockruntime::Client },
}

impl ClaudeTransport {
    /// `model` is the *transport-resolved* id: "claude-sonnet-4-6" on the direct
    /// path, "anthropic.claude-sonnet-4-6" on Bedrock (S3 owns the mapping).
    pub async fn messages(&self, model: &str, req: MessagesRequest)
        -> AiResult<MessagesResponse>
    {
        match self {
            Self::DirectApi { client, api_key } => {
                // today's call_claude body, plus: model in the body, usage parsed
                // out of the response, and status mapped through classify_status.
            }
            #[cfg(feature = "bedrock")]
            Self::Bedrock { client } => {
                // invoke_model(model_id = model, body = serde_json::to_vec(&req)?)
                // where req.model is None and req.anthropic_version is Some(...)
                // The response Blob is the same JSON shape — parse it identically.
            }
        }
    }
}

/// Whether trying again could plausibly help. Same shape as S6's Deepgram policy,
/// same reasoning: a 400 is a statement about the request, a 429 is a statement
/// about the moment.
fn classify_status(status: u16, body: &str) -> AiError {
    match status {
        429                    => AiError::RateLimited(…),   // retryable
        500..=599              => AiError::Transport(…),     // retryable
        _                      => AiError::Refused { status, message: … }, // not
    }
}
```

```rust
// er-ai/src/error.rs — widened (audit item 14)
pub enum AiError {
    Api(#[from] reqwest::Error),               // kept: direct-path transport failure
    Transport(String),                         // NEW: Bedrock/SDK failure, or 5xx
    RateLimited(String),                       // NEW: 429 — the worker may retry
    Refused { status: u16, message: String },  // NEW: 4xx — retrying cannot help
    Summarization(String),                     // kept: the model answered, we can't use it
}
```

**The `Generated<T>` change to `Summarizer`.** The trait's *arguments* stay exactly as they are —
they are good. What changes is the return type, because a caller that must write a `usage_log` row
needs the token counts and currently has no way to receive them:

```rust
/// Output plus what it cost to produce. The one addition to the Phase 3 trait.
pub struct Generated<T> { pub value: T, pub usage: Usage, pub model: String }

pub trait Summarizer: Send + Sync {
    fn summarize_encounter(&self, …) -> impl Future<Output = AiResult<Generated<NoteSections>>> + Send;
    fn generate_mdm(&self, …)        -> impl Future<Output = AiResult<Generated<String>>> + Send;
}
```

`MockSummarizer` returns `Usage::default()` — all zeros, which is honest (a mock costs nothing) and
keeps every existing test compiling with a `.value` added at the call site.

**Why a `bedrock` cargo feature.** Same fence as `cloud-stt` (D6.21): `er-ai` is compiled by
`er-app` and `er-cli` too, and a device build has no business linking the AWS SDK. `er-server`
turns it on; nothing else does.

**Done when:** `cargo test -p er-ai` passes with the mock returning zero usage; a direct-path call
via `spike_summarizer` returns non-zero `input_tokens`/`output_tokens` (manual, needs a key);
`cargo tree -p er-ai -e normal` shows **no** `aws-sdk-bedrockruntime` without the feature.

---

## S2 — Prompts as files, expanded past the cache minimum

**Where:** new `crates/er-ai/prompts/summarize_system.md` and `crates/er-ai/prompts/mdm_system.md`;
`claude.rs` loads them with `include_str!`.

**What it accomplishes:** a system prompt that is (a) big enough to cache, (b) byte-stable, and
(c) reviewable by a physician without reading Rust.

**Why it's needed:** three reasons that all point the same way.

1. **Caching is inert below the minimum** (§C1). Today's prompts are ~350–600 tokens against a
   2,048-token floor, so D4's entire cost lever does nothing. The prompt has to *grow* to work.
2. **A `format!`'d prompt cannot cache reliably.** Any interpolated value changes the bytes and
   costs a 1.25× write every call. `include_str!` makes byte-stability a property of the build.
3. **The MDM prompt is a clinical artifact.** It encodes 2021 E/M leveling rules that a physician
   should review and a coder may argue with. That belongs in a Markdown file in the repo, not in a
   raw string literal wedged between two `impl` blocks.

**What goes into `mdm_system.md` (this is the sub-step's real work, ~2–3 hours):**

- The **2021 E/M MDM level table** — the three elements (number/complexity of problems, amount and
  complexity of data reviewed, risk of complications) crossed with the four levels (straightforward,
  low, moderate, high), stated as the criteria a note must *evidence* rather than as a level to
  claim.
- The explicit instruction from Phase 3 Step 6: **cite administered medications and assigned
  diagnoses** by name, because an MDM that reasons about data it does not mention is not defensible
  documentation.
- **Two or three de-identified exemplar MDMs** — chest pain discharged, abdominal pain admitted,
  and ideally one ambiguous case — showing the register and length wanted. Exemplars are the
  highest-leverage tokens in the file: they teach shape far more efficiently than instructions do.
- A short "never" list: never invent a result that is not in the data; never state a level
  explicitly; never include a patient identifier.

Target **≥ 2,300 tokens** — past Sonnet's 2,048 floor with margin, so a later edit that trims a
paragraph does not silently drop below it.

**Measure it, do not estimate it.** "About 3,000 words" is not a token count. Either call the API's
token-counting endpoint once, or use the first real call's `usage.input_tokens` (with an empty user
message) as the measurement. Write the number in a comment at the top of the file with the date.

**Haiku's floor is 4,096** — double Sonnet's. If summaries move to Haiku (D3), `summarize_system.md`
must clear that higher bar or accept being uncached. Uncached Haiku is acceptable: it is the cheap
model, and the summary prompt has less fixed content to legitimately say. Do not pad a prompt with
filler to reach a cache threshold; padding costs quality to buy pennies.

**Done when:** both files exist and are loaded via `include_str!`; a measured token count for
`mdm_system.md` is recorded in a comment and is ≥ 2,300; `cargo test -p er-ai` passes; the prompt
files contain no PHI (the exemplars are synthetic).

---

## S3 — Model routing and the metering write

**Where:** new `crates/er-ai/src/model.rs`; `claude.rs` gains a `SummarizerConfig`;
`er-server/src/repository.rs` gains a `usage_log` insert; `er-server/src/config.rs` gains the model
and transport settings.

**What it accomplishes:** the ability to say "summaries on Haiku, MDM on Sonnet" as configuration
rather than as an edit, and a row in `usage_log` after every call.

**Why it's needed:** `phase4.md` §7.1 puts the routed configuration at **~$16/clinician/month**
against ~$35 unrouted — roughly half the AI bill, from a config flag. But D3 is explicit that the
pilot **ships all-Sonnet** and flips to Haiku only after an A/B against captured outputs. Both
facts are only expressible if the model is configuration; today it is a hardcoded string in
`ClaudeSummarizer::new` (audit item 10).

Metering is in the same sub-step because it is the *same call site*: the moment a transport call
returns is the moment you know the model, the token counts, and the cost. Splitting them across two
sub-steps would mean touching that call site twice.

**Code outline:**

```rust
// er-ai/src/model.rs

/// One logical model, resolved per transport (§C2).
pub struct ModelId { pub direct: &'static str, pub bedrock: &'static str }

pub const SONNET_4_6: ModelId = ModelId {
    direct: "claude-sonnet-4-6", bedrock: "anthropic.claude-sonnet-4-6",
};
pub const HAIKU_4_5: ModelId = ModelId {
    direct: "claude-haiku-4-5", bedrock: "anthropic.claude-haiku-4-5",
};

/// Which model does which job. Pilot default: BOTH Sonnet (D3).
pub struct SummarizerConfig { pub summary_model: ModelId, pub mdm_model: ModelId }

/// USD per million tokens. VERIFY QUARTERLY — last checked 2026-09-10.
/// Cache read is 0.1× input; cache write is 1.25× input (§C1).
struct Price { input_per_mtok: f64, output_per_mtok: f64 }

fn price_for(model: &str) -> Price { … }

/// USD × 1e6, computed at call time and frozen (§C5).
pub fn cost_micros(model: &str, usage: &Usage) -> i64 {
    let p = price_for(model);
    let dollars =
          usage.input_tokens               as f64 / 1e6 * p.input_per_mtok
        + usage.output_tokens              as f64 / 1e6 * p.output_per_mtok
        + usage.cache_read_input_tokens    as f64 / 1e6 * p.input_per_mtok * 0.10
        + usage.cache_creation_input_tokens as f64 / 1e6 * p.input_per_mtok * 1.25;
    (dollars * 1e6).round() as i64
}
```

```rust
// er-server/src/repository.rs — org-scoped like everything else
impl PostgresRepository {
    pub async fn record_usage(&self, entry: NewUsage<'_>) -> StoreResult<()> { … }
}
```

**Metering must never fail the work.** A `usage_log` insert that errors should be logged loudly and
swallowed — the note is the product, the meter is bookkeeping, and losing a billing row is
strictly better than losing a generated MDM to a database hiccup after the model was already paid
for. This mirrors Phase 3's "best-effort summarization" rule and is the same instinct as D6.14's
"the note outranks the chunk."

**Done when:** `SummarizerConfig` is threaded from `Config` into the summarizer; the pilot default
is Sonnet for both; a mock-backed test asserts a `usage_log` row is written with the right `kind`
and a `cost_micros` of `0` for the mock; a unit test pins `cost_micros` for a known token vector
(e.g. 2,000 in / 500 out on Sonnet → 12,000 micro-dollars) so a price-table typo fails a test
rather than a budget.

---

## S4 — The worker's summarize path

**Where:** `crates/er-server/src/worker.rs` (the marked Step 7 socket in `try_assemble`),
`crates/er-ai/src/deidentify.rs`, `crates/er-server/src/bin/worker.rs`.

**What it accomplishes:** an assembled transcript becomes note prose, automatically, with no
device involved.

**Why it's needed:** it is the first half of the step's product, and it is the half with **no user
waiting** — which makes it the right one to build first. A summary that takes 40 seconds is fine;
nobody is watching.

**Where exactly it goes.** Step 6 S7 left this comment in `try_assemble`, immediately after
`append_event` succeeds:

```rust
// ── Step 7 socket ────────────────────────────────────────────────────────
// Server-side summarization bolts on exactly here: de-identify `text` and
// enqueue summarize → EncounterSummarized (Haiku), per phase4.md §5.
```

**Summarize inline, do not enqueue a second job** (D7.4). The plan's phrasing allows either. Inline
wins because the worker is already holding everything needed — the text, the org, the patient, the
encounter — and because a second queue hop would need its own idempotency key to avoid double
billing, which is machinery bought for no benefit. The cost of inline is that a summarization
failure retries the whole chunk job; that is acceptable because the transcript is already durably
stored and `TranscriptReady` is already appended, so a retry re-summarizes rather than re-transcribes.

**Order matters, and it is the Phase 3 rule.** `TranscriptReady` is appended **first**, then the
summary is attempted. A crash between them leaves a note with a transcript and no prose — recoverable,
and visibly incomplete. The reverse would leave prose whose source transcript was never recorded.

**Code outline:**

```rust
// worker.rs, replacing the socket comment
async fn summarize_encounter_for(
    ctx: &WorkerCtx, row: &ChunkRow, transcript: &str,
) -> anyhow::Result<()> {
    let repo = ctx.repo_for_chunk(row);

    // Prior sections, so a re-eval merges instead of overwriting (Phase 3's
    // field-wise merge rule). load_patient_note takes &dyn Repository, so this
    // is a replay of the note the device would see.
    let note = er_app::load_patient_note(&repo, row.patient_id).await?;
    let prior = note.as_ref().map(|n| n.note_sections.clone()).unwrap_or_default();
    let encounter_number = note.as_ref().map(|n| n.encounter_count).unwrap_or(0) + 1;

    // STATELESS scrub (§C3). Not Deidentifier::deidentify — no alias map in a
    // worker, and there is no name on the server to substitute anyway.
    let safe = Deidentifier::scrub(transcript);

    let generated = ctx.summarizer
        .summarize_encounter(&safe, &prior, encounter_number)
        .await?;

    repo.append_event(
        row.patient_id,
        Uuid::now_v7(),   // NOT a v5: see D7.5 — a re-eval legitimately produces another one
        NoteEvent::encounter_summarized(
            row.patient_id, row.encounter_id, generated.value, vec![row.encounter_id]),
    ).await?;

    // Best-effort (S3): a failed meter must not lose a good summary.
    let _ = repo.record_usage(NewUsage {
        kind: "summarize", model: &generated.model, patient_id: Some(row.patient_id),
        clinician_id: None, job_id: None, usage: &generated.usage,
    }).await.inspect_err(|e| tracing::error!(error = %e, "usage row lost"));
    Ok(())
}
```

**Why `Uuid::now_v7()` here and not the v5 trick.** Step 6 used a deterministic id because an
encounter has exactly one transcript, so a second assembly *must* collapse. Summaries are not like
that: the non-negotiable multi-encounter re-eval flow means one encounter can legitimately be
summarized again later, and forcing a deterministic id would silently discard the re-eval. The
duplicate-billing risk is handled instead by the fact that this runs once per assembly, and
assembly is itself idempotent (D7.5).

**`Deidentifier::scrub`** — the stateless entry point (§C3):

```rust
impl Deidentifier {
    /// Regex-only scrubbing with no alias state. The worker's entry point.
    ///
    /// Does NOT catch names spoken aloud in a transcript — see §C3. The pilot's
    /// mitigation is the BAA plus clinician consent; Step 9 decides whether to
    /// buy a certified de-identification service.
    pub fn scrub(text: &str) -> String { … }
}
```

**Boot changes** (`bin/worker.rs`): construct the transport and summarizer the same way
`build_transcriber` already chooses Deepgram vs mock — real when configured, mock when not, warning
loudly on mock for the same reason (a worker writing `[mock HPI…]` into charts is the expensive
misconfiguration).

**Done when:** the Step 6 worker gate still passes unchanged; a new test uploads one encounter's
audio with `MockSpeechToText` + `MockSummarizer` and asserts the event stream contains
`TranscriptReady` **then** `EncounterSummarized`; a second test asserts that a transcript
containing `"Mrs. Alvarez"` reaches the summarizer **with the MRN/phone/SSN patterns stripped**,
and documents (in the test's own comment) that the spoken surname survives — the honest §C3
assertion, not the trivially-passing one.

---

## S5 — The MDM job: `202`, the `jobs` table, the worker handler

**Where:** `er-api/src/types.rs`, `er-server/src/routes.rs`, `er-server/src/queue.rs`,
`er-server/src/repository.rs`, `er-server/src/worker.rs`, and new
`crates/er-app/src/objective_data.rs`.

**What it accomplishes:** the one-button MDM — Phase 3's headline feature — working over HTTP, with
the generation happening server-side and the client polling for completion.

**Why it's needed:** this is the half a human waits for, and the half where Phase 3's crash-ordering
rule has to survive relocation.

**The wire contract** (`er-api`, so both sides fail to compile if they disagree — Step 5's rule):

```rust
/// The client stamps job_id, exactly as it stamps event_id and chunk_id (§C4).
#[derive(Serialize, Deserialize)]
pub struct MdmRequest { pub job_id: Uuid }

#[derive(Serialize, Deserialize)]
pub struct MdmAccepted { pub job_id: Uuid, pub status: String }

#[derive(Serialize, Deserialize)]
pub struct JobView {
    pub job_id: Uuid, pub kind: String, pub status: String,
    pub error: Option<String>,          // PHI-free
    pub created_at: DateTime<Utc>, pub updated_at: DateTime<Utc>,
}

/// A wire String with named constants — the D6.16 pattern, for the same reason:
/// an enum here makes an old client fail to parse a status the server added.
pub mod job_status {
    pub const QUEUED: &str = "queued";
    pub const RUNNING: &str = "running";
    pub const DONE: &str = "done";
    pub const FAILED: &str = "failed";
    pub fn is_terminal(s: &str) -> bool { s == DONE || s == FAILED }
}
```

**The route** — deliberately thin, and **row-first, then enqueue**, the exact ordering S4 of Step 6
argued for:

```rust
async fn request_mdm(State(state), authed: AuthedClinician, Path(patient_id), Json(req))
    -> Result<(StatusCode, Json<MdmAccepted>), ApiError>
{
    let repo = state.repo_for(&authed);
    // Ownership: the patient must be in the caller's org. Missing and other-org
    // are the same 404 — no existence oracle (Step 5 §C6).
    if !repo.patient_registered(patient_id).await? { return Err(ApiError::NotFound); }

    // ON CONFLICT DO NOTHING: a double-tap returns the ORIGINAL row (§C4).
    let job = repo.insert_job(req.job_id, patient_id, authed.clinician_id, "mdm").await?;
    if !er_api::job_status::is_terminal(&job.status) {
        queue::send_job(&state.sqs, &state.audio.stt_queue_url,
                        &Job::GenerateMdm { patient_id, job_id: job.id }).await?;
    }
    Ok((StatusCode::ACCEPTED, Json(MdmAccepted { job_id: job.id, status: job.status })))
}
```

**`Job::GenerateMdm { patient_id, job_id }` — no `org_id`** (D7.6), against the implementation
guide's §6.2 sketch. The org is discoverable from the `jobs` row, exactly as Step 6 discovers it
from the chunk row, and a tenancy identifier travelling in a queue message is a tenancy identifier
that can be *forged* by anything that can write to the queue. Deriving it from a row the API wrote
under an authenticated request is strictly safer and needs no extra field.

**Same queue, not a new one** (D7.7). One consumer loop, one DLQ, one alarm. The `Job` enum is
internally tagged precisely so this works, and MDM volume at pilot scale (a few per patient) does
not justify a second queue's operational surface. Revisit if MDM latency starts suffering behind
long transcription jobs — the split is a Step 9/10 scaling lever, not a Step 7 concern.

**The worker handler** — where Phase 3's ordering rule must be preserved verbatim:

```rust
async fn handle_generate_mdm(ctx: &WorkerCtx, patient_id: Uuid, job_id: Uuid)
    -> anyhow::Result<()>
{
    let job = job_row_any_org(&ctx.pool, job_id).await?.ok_or(…)?;   // discovers org
    if er_api::job_status::is_terminal(&job.status) { return Ok(()); }  // duplicate: shrug
    let repo = PostgresRepository::for_org(ctx.pool.clone(), job.org_id);
    repo.mark_job_running(job_id).await?;

    let note = er_app::load_patient_note(&repo, patient_id).await?.ok_or(…)?;
    let objective = er_app::objective_data::assemble_objective_data(&note);   // moved, S5
    let disposition = note.disposition.as_ref().map(render).unwrap_or_default();

    // Phase 3's guard, relocated: refuse to call the model with nothing to reason about.
    if note.note_sections.hpi.is_none() && objective.trim().is_empty() && note.disposition.is_none() {
        repo.mark_job_failed(job_id, "nothing to generate an MDM from").await?;
        return Ok(());                      // NOT an error: retrying cannot help
    }

    let generated = ctx.summarizer.generate_mdm(
        &note.note_sections, &Deidentifier::scrub(&objective), &Deidentifier::scrub(&disposition),
    ).await?;

    // ── THE ORDERING RULE (Phase 3, non-negotiable) ──────────────────────────
    // Persist the CONTENT before advancing the STATE. A crash between these two
    // leaves a note that has its MDM but is still Idle — recoverable, and the
    // client just re-presses. The reverse leaves a Finalizing note with no MDM,
    // which is a dead end the state machine cannot exit.
    repo.append_event(patient_id, Uuid::now_v7(),
        NoteEvent::mdm_generated(patient_id, generated.value.clone(), source_ids)).await?;
    repo.append_event(patient_id, Uuid::now_v7(),
        NoteEvent::trigger_mdm(patient_id)).await?;

    let _ = repo.record_usage(NewUsage { kind: "mdm", job_id: Some(job_id), … }).await;
    repo.mark_job_done(job_id).await?;
    Ok(())
}
```

**`assemble_objective_data` moves** from `shift_manager.rs` to `er-app/src/objective_data.rs` and
becomes `pub` (audit item 6). Its Phase 3 unit tests move with it. `ShiftManager` keeps calling it —
now through the module path — so local mode is unaffected.

**Failure handling.** A `Refused` (4xx) marks the job `failed` and returns `Ok(())`: retrying a bad
prompt three times just delays the bad news. A `RateLimited` or `Transport` error returns `Err`, so
Step 6's three-strike machinery retries it and, on the last delivery, marks the job failed and
sends the message to the DLQ. The classification from S1 is what makes this distinction possible.

**Done when:** `POST /v1/patients/{id}/mdm` returns `202` with a job id; a repeat with the same
`job_id` returns the same id and enqueues **nothing** (assert queue depth); `GET /v1/jobs/{id}`
walks `queued → running → done`; another org's job id is `404`; after completion the event stream
contains `MdmGenerated` then `TriggerMDM` and the note phase is `Finalizing`.

---

## S6 — Reconciling the CLI: who generates now

**Where:** `crates/er-app/src/shift_manager.rs`, `crates/er-cli/src/interface/cli.rs`.

**What it accomplishes:** exactly one generator per encounter, decided by mode.

**Why it's needed:** §C6. Without it, remote mode double-summarizes, double-bills, and produces two
conflicting `EncounterSummarized` events whose merge order is arbitrary. This is the sub-step that
turns Step 7 from "the server can generate" into "the server generates."

**Code outline:**

**`ShiftManager` has no `remote` flag today** — remoteness is decided in `er-cli/src/main.rs`
(`remote_config()` reads `ER_SERVER_URL` + `ER_TOKEN`) and never reaches the manager. So S6 adds
one field and threads it through the constructor; the alternative, re-reading environment variables
inside `er-app`, would put process configuration in a library that is also compiled for a phone.

```rust
// shift_manager.rs — the guard lives here because this is what knows the mode
pub struct ShiftManager<A, T, S> {
    …
    /// Set from main.rs's `remote_config()`. NEW in S7 S6 — today the manager
    /// does not know whether a server exists.
    generation_is_remote: bool,
}

impl<A, T, S> ShiftManager<A, T, S> {
    /// In remote mode the server owns generation (§C6): the worker summarizes
    /// the transcript it assembled, and doing it here as well would produce a
    /// second, competing EncounterSummarized for the same encounter.
    fn generates_locally(&self) -> bool { !self.generation_is_remote }
}

// stop_encounter: the summarize call becomes conditional.
if self.generates_locally() {
    let _ = self.summarize_encounter_deidentify_persist(encounter_id);
}
```

```rust
// cli.rs — `mdm` in remote mode: enqueue, then poll
let job_id = Uuid::now_v7();
let accepted = api.request_mdm(patient_id, job_id).await?;
println!("MDM queued ({}). Generating…", accepted.job_id);
loop {
    let job = api.job(accepted.job_id).await?;
    if er_api::job_status::is_terminal(&job.status) { break; }
    sleep(Duration::from_secs(2));      // 2s: fast enough to feel live, slow
}                                       // enough not to hammer the API
shift.reload_active_patient()?;         // downsync brings MdmGenerated + TriggerMDM
```

**Why polling and not waiting on the HTTP call.** §C4. And why `reload` afterwards rather than the
job response carrying the MDM text: because the event stream is the single delivery mechanism for
server-authored facts (Step 5's rule, Step 6's precedent). A job response carrying clinical content
would be a second, competing channel — and a channel that bypasses the event log is a channel whose
content is not in the medical record.

**Tell the clinician what is happening.** In remote mode `stop` no longer produces prose
immediately; the note fills in seconds later. Without a line of output saying so, that reads as a
bug. `stop` should print something like `Encounter stopped. Transcribing and summarizing on the
server — run 'reload' in a few seconds.`

**Done when:** with `ER_SERVER_URL` set, `stop` makes **zero** Claude calls from the CLI process
(assert with a mock summarizer that panics if invoked); without it, Phase 3's local behavior is
byte-identical and the existing `generation_integration.rs` suite passes unchanged; `mdm` in remote
mode polls to completion and `note` then shows the MDM.

---

## S7 — Tests and the Step 7 gate

**Where:** new `crates/er-server/tests/ai_gate.rs`; extensions to `worker_gate.rs`; unit tests in
`er-ai`.

**What it accomplishes:** the Phase 4 flagship test — a whole visit, server-side, end to end.

**The flagship lifecycle test** (`phase4-implementation-guide.md` §7.4), runnable in CI because
every external call is mocked:

```
register patient
  → upload 2 encounters' audio        (MockSpeechToText, echo mode)
  → worker: TranscriptReady ×2  →  EncounterSummarized ×2   (MockSummarizer)
  → lab / med / dx / dispo via the event-sync endpoint
  → POST /v1/patients/{id}/mdm  →  202 {job_id}
  → poll GET /v1/jobs/{id}      →  done
  → MdmGenerated + TriggerMDM present; note phase == Finalizing
  → sign
  → GET /v1/patients/{id}/note/export  →  a complete note containing HPI, exam,
                                          objective data, and the MDM
```

That single test is the Phase 4 acceptance criterion made executable: it exercises Steps 3–7
together and would catch a regression in any of them.

**The unit and integration tests that matter individually:**

| Test | What it pins |
|---|---|
| `cost_micros_matches_the_price_table` | A known token vector → an exact micro-dollar figure. A price typo fails here, not in a monthly bill |
| `usage_is_parsed_not_discarded` | Canned response JSON → all four counters populated. The regression that would silently disable metering |
| `a_400_is_refused_and_a_429_is_retryable` | S1's classification — the difference between one bad prompt and three |
| `system_is_serialized_as_a_block_array` | The `cache_control` carrier survives serde. A `String` here means caching is off and nothing says so |
| `mdm_prompt_clears_the_cache_minimum` | The measured token count of `mdm_system.md` ≥ 2,300 — an edit that trims it fails a test |
| `a_repeated_mdm_request_enqueues_nothing` | §C4 idempotency, asserted on queue depth |
| `an_mdm_job_for_another_org_is_404` | Tenancy, same shape as every other resource |
| `mdm_content_is_persisted_before_the_phase_advances` | The Phase 3 crash-ordering rule survived the move |
| `the_transcript_is_scrubbed_before_the_model_sees_it` | §C3's *honest* assertion: MRN/phone/SSN gone, and a comment recording that a spoken surname is not |
| `remote_mode_makes_no_local_model_calls` | §C6 — a mock that panics if invoked |

**Manual gates (network required, not in CI):**

- [x] **Cache proof.** Two consecutive real MDM calls on 2026-09-10 reported
      `cache_read_input_tokens = 3,765` (the repeated call also reported 349 uncached input and
      429 output tokens). The direct smoke tool is not worker-backed, so this proof comes from the
      captured provider `Usage` rather than a `usage_log` row. If a future call reports `0`:
      the prefix is under the minimum or not byte-identical.
      **Fix before proceeding** — this is D4's entire point, and it is the one gate that cannot be
      faked with a mock.
- [ ] **Bedrock proven once.** `TRANSPORT=bedrock cargo run -p er-server --bin er-worker` with SSO
      credentials → one summarize call succeeds. Needs Part 0.4 model access granted.
- [ ] **Cost sanity.** After one full manual visit, `SELECT kind, sum(cost_micros) FROM usage_log
      GROUP BY kind` should land near `phase4.md` §7.1's ~$0.05–0.11 per patient. An order of
      magnitude off means the price table or the token counts are wrong.

**Done when:** `cargo test --workspace` is green including the flagship lifecycle test; the cache
proof has been performed and the observed `cache_read_tokens` recorded in this document; the
Bedrock path has succeeded at least once.

---

## Scope fence: what Step 7 deliberately does NOT do

| Not in Step 7 | Where it goes | Why |
|---|---|---|
| Flipping summaries to Haiku | After D3's A/B | The pilot ships all-Sonnet; the config flag exists so the flip is a deploy, not an edit |
| `GET /v1/usage/summary` (the org-admin dashboard) | Step 9/10 | The *rows* are what Step 7 owes; a reporting endpoint over them is a separate, easy addition |
| Retro-filling `usage_log` with STT cost | Step 9 | Step 6 stores `duration_ms` on the chunk row already, so the data exists; wiring Deepgram's per-minute rate into the same table is bookkeeping, not pipeline work (D7.8) |
| Push notification instead of polling | Phase 5 | `phase4.md` §5 says so explicitly: polling now, push when there is an app to push to |
| Streaming responses | Not planned for the pilot | Nobody is watching the MDM render; §C4's whole premise |
| A separate MDM queue | Step 9/10 if latency demands it | D7.7 — one queue, one DLQ, one alarm until there is evidence otherwise |
| Certified NLP de-identification | Step 9 decision | §C3 states the limitation plainly; buying a service is a procurement question, not a code question |
| Prompt versioning / A-B infrastructure | Post-pilot | `include_str!` plus git history is version control enough for one prompt author |

---

## Decisions & deviations recap

| # | Decision | Rationale |
|---|---|---|
| D7.1 | `Summarizer` returns `Generated<T> { value, usage, model }` rather than the bare output | Metering needs the token counts, and the *call site* is the only place that has them. Widening the return type keeps the trait's arguments — which are good — untouched, and `MockSummarizer` returning `Usage::default()` keeps every Phase 3 test compiling with one `.value` added |
| D7.2 | `ClaudeTransport` is an enum behind a `bedrock` cargo feature, not a trait | Two implementations, both known at compile time; the third instance of the `AppSummarizer`/`AppSpeechToText` pattern (D6.2). The feature is the `cloud-stt` fence again (D6.21) — `er-app` and `er-cli` compile `er-ai` without the AWS SDK |
| D7.3 | `AiError` grows `Transport` / `RateLimited` / `Refused { status }` | The worker must distinguish "try again" from "this will never work", exactly as S6's Deepgram policy does. Without the split, a bad prompt burns three deliveries and a rate limit is treated as fatal |
| D7.4 | The summarize path runs **inline** in the worker after assembly, not as a second queued job | The worker already holds the text, org, patient and encounter. A second hop would need its own idempotency key to avoid double billing — machinery bought for no benefit. The retry cost is bounded because `TranscriptReady` is already durable |
| D7.5 | `EncounterSummarized` uses `Uuid::now_v7()`, **not** the UUIDv5 trick Step 6 used for `TranscriptReady` | An encounter has exactly one transcript, so collapsing duplicates is right there. A summary is not like that: the multi-encounter re-eval flow means an encounter can legitimately be summarized again, and a deterministic id would silently discard the re-eval — breaking the product's headline differentiator to solve a problem assembly idempotency already solves |
| D7.6 | `Job::GenerateMdm { patient_id, job_id }` — **no `org_id`**, against the implementation guide's §6.2 sketch | The org is discoverable from the `jobs` row the API wrote under an authenticated request. A tenancy id travelling in a queue message is one that anything able to write to the queue can forge; deriving it from a row is strictly safer and needs no field. Same reasoning as Step 6's chunk row (D6.8) |
| D7.7 | MDM jobs ride the **existing** `stt-jobs` queue | One consumer loop, one DLQ, one alarm. The `Job` enum was made internally tagged in Step 6 precisely so a variant could join without a protocol change. A second queue is a Step 9/10 scaling lever, taken when MDM latency behind long transcriptions is measured rather than imagined |
| D7.8 | `usage_log.stt_seconds` ships in the schema but is **not written** in Step 7 | Step 6 already stores `duration_ms` per chunk, so no data is lost by deferring. Writing the column means picking up Deepgram's per-minute rate and back-filling, which is bookkeeping unrelated to this step's risk. The column exists now so the later fill is an `UPDATE`, not a migration |
| D7.9 | Metering failures are logged and swallowed, never propagated | The note is the product; the meter is bookkeeping. Losing a billing row beats losing an MDM that was already paid for. Same instinct as Phase 3's best-effort summarization and D6.14's "the note outranks the chunk" |
| D7.10 | `Deidentifier` gains a stateless `scrub`; the stateful `deidentify` stays for the device | §C3. The alias map is a device-shaped assumption that is wrong in a worker in both directions, and a long-lived `patient_map` in a server process is an in-memory PHI accumulator |
| D7.11 | Generation is a property of **mode**: local generates locally, remote delegates | §C6. The alternatives were deleting the local path (breaks offline development and two test suites) or having the server ignore device-authored events (a coordination protocol invented to avoid making a decision) |

---

## External tool setup & manual walkthrough

### E1 — Before you start

```bash
# Part 0.4 must be done: Bedrock model access granted for Anthropic models in
# us-east-1, and the exact model IDs recorded from the console's "API request"
# example. If the console shows a `us.`-prefixed inference profile, that string
# is the modelId — put THAT in ModelId::bedrock, not the bare name.

# .env additions:
#   ANTHROPIC_KEY=sk-ant-…        (already present — the direct path)
#   TRANSPORT=direct              (direct | bedrock)
#   SUMMARY_MODEL=sonnet          (sonnet | haiku — pilot default sonnet, D3)
#   MDM_MODEL=sonnet
```

### E2 — The cache proof, step by step

The one gate that cannot be faked. Run a full visit twice within five minutes (the ephemeral TTL),
then:

```sql
SELECT created_at, model, input_tokens, cache_write_tokens, cache_read_tokens, cost_micros
  FROM usage_log WHERE kind = 'mdm' ORDER BY created_at DESC LIMIT 2;
```

Expect the **older** row to show `cache_write_tokens ≈ 2,300` and `cache_read_tokens = 0`, and the
**newer** row to show `cache_write_tokens = 0` and `cache_read_tokens ≈ 2,300`. If the newer row
also reads zero:

1. Measure the prompt. Under 2,048 tokens for Sonnet → S2 is not finished.
2. Diff the two request bodies byte-for-byte. Anything interpolated into the system block — a
   date, a patient count, a trailing newline difference — is a different prefix (§C1 rule 2).
3. Check the block order: the cached block must come first, and volatile content must be in the
   *user* message.

### E3 — Bedrock, once, by hand

```bash
aws sso login --profile er-dev
TRANSPORT=bedrock AWS_PROFILE=er-dev cargo run -p er-server --bin er-worker
# then drive one encounter through the Step 6 audio path and watch for
# "speech-to-text provider configured" followed by a summarize call that succeeds.
```

A `AccessDeniedException` here almost always means Part 0.4's model access is still pending, or the
model id is the bare name where the console wanted the `us.`-prefixed inference profile.

### E4 — What to record when you are done

Write the observed numbers back into this document: the measured token count of `mdm_system.md`,
the `cache_read_tokens` from E2, and the per-patient `cost_micros` from the S7 cost-sanity gate.
A guide that carries the real numbers is worth more on the second read than one that carries the
predicted ones.
