# Phase 4 — Step 6 Implementation Steps (Audio Upload + the STT Pipeline: S3, SQS, the Worker, Deepgram)

**Sources:** `phase4.md` §4 (audio_chunks), §5 (Audio → STT routes, worker), §6 (infra), §9 Step 6 row + per-step pin; `phase4-implementation-guide.md` §6.1–6.5; the Step 5 guide's concepts it builds on (§C2 idempotency, §C3 cursors, §C6 tenancy, §C9 features).

**Gate (from `phase4.md` §9):** *recorded WAV → transcript on note; DLQ catches poison chunk.*

**What Step 6 is, in one sentence:** the first pipeline that runs *without a device attached* —
audio bytes go straight from the device to S3, a queue hands them to a background worker, the
worker turns them into a `TranscriptReady` event in the same Postgres event stream Step 5 built,
and the device finds the transcript the next time it syncs.

---

## Table of contents

- [0. Where Step 6 sits in the app's flow](#0-where-step-6-sits-in-the-apps-flow)
- [Current state audit (what this repo actually has today)](#current-state-audit-what-this-repo-actually-has-today)
- [Target file layout after Step 6](#target-file-layout-after-step-6)
- [Concepts](#concepts)
  - [§C1 — Presigned URLs: the valet key](#c1--presigned-urls-the-valet-key)
  - [§C2 — Queues in plain words: visibility timeout, retries, and the morgue](#c2--queues-in-plain-words-visibility-timeout-retries-and-the-morgue)
  - [§C3 — The chunk contract: index, finality, and why we concatenate text, not audio](#c3--the-chunk-contract-index-finality-and-why-we-concatenate-text-not-audio)
  - [§C4 — Server-authored events: a second author joins the stream](#c4--server-authored-events-a-second-author-joins-the-stream)
  - [§C5 — Audio is PHI you cannot regex](#c5--audio-is-phi-you-cannot-regex)
  - [§C6 — One SDK, two worlds: MinIO/ElasticMQ locally, AWS in prod](#c6--one-sdk-two-worlds-minioelasticmq-locally-aws-in-prod)
  - [§C7 — Deepgram in plain words](#c7--deepgram-in-plain-words)
  - [§C8 — Why a second trait instead of stretching `Transcriber`](#c8--why-a-second-trait-instead-of-stretching-transcriber)
- [S0 — Migration: the `audio_chunks` table](#s0--migration-the-audio_chunks-table)
- [S1 — Config + AWS clients + dev bootstrap](#s1--config--aws-clients--dev-bootstrap)
- [S2 — `er-api`: the audio wire types](#s2--er-api-the-audio-wire-types)
- [S3 — Upload intent: `POST /v1/patients/{id}/encounters/{eid}/audio`](#s3--upload-intent-post-v1patientsidencounterseidaudio)
- [S4 — Completion + enqueue: `POST /v1/audio/{chunk_id}/complete` (+ status read)](#s4--completion--enqueue-post-v1audiochunk_idcomplete--status-read)
- [S5 — The `SpeechToText` seam in `er-pipeline`](#s5--the-speechtotext-seam-in-er-pipeline)
- [S6 — `DeepgramTranscriber` behind the `cloud-stt` feature](#s6--deepgramtranscriber-behind-the-cloud-stt-feature)
- [S7 — The worker: poll, transcribe, assemble, publish](#s7--the-worker-poll-transcribe-assemble-publish)
- [S8 — CLI: the `audio` command and the honest `stop`](#s8--cli-the-audio-command-and-the-honest-stop)
- [S9 — Tests + the Step 6 gate](#s9--tests--the-step-6-gate)
- [Scope fence: what Step 6 deliberately does NOT do](#scope-fence-what-step-6-deliberately-does-not-do)
- [Decisions & deviations recap](#decisions--deviations-recap)
- [External tool setup & manual walkthrough](#external-tool-setup--manual-walkthrough)

---

## 0. Where Step 6 sits in the app's flow

Step 5 moved *truth* to the server: events, snapshots, shifts, and reads all cross HTTP, and the
CLI proved it by running unchanged as a cloud client. But the pipeline's *first* input — audio —
still never leaves the device. In remote mode today, `stop` runs `MockTranscriber` locally and
upsyncs a fake transcript like any other event. The real product cannot work that way: an iPhone
will not run a medical-grade STT model over a 90-minute shift of audio, and Phase 4's whole
premise is that heavy work happens server-side.

Step 6 builds the road audio actually takes:

```
DEVICE (er-cli today, iPhone in Phase 5)                CLOUD
────────────────────────────────────────                ─────────────────────────────────────────
start  ──▶ AudioStarted ─────────────────── upsync ───▶ events table            (Step 5, built)
           record WAV locally
audio  ──▶ 1. POST …/encounters/{eid}/audio ──────────▶ er-server: presign PUT, insert chunk row
           2. PUT bytes ──────────────────────────────▶ S3 (MinIO in dev)   ← bytes skip the API
           3. POST /v1/audio/{chunk}/complete ────────▶ er-server: verify, enqueue ──▶ SQS stt-jobs
stop   ──▶ AudioStopped ─────────────────── upsync ───▶ events table
                                                            │
                                                            ▼ (async, seconds later)
                                                        er-worker: receive job
                                                          S3 GetObject → Deepgram → transcript
                                                          all chunks done? → assemble in order
                                                          append TranscriptReady  ◀── the payoff:
                                                            (server-authored event)   same stream,
                                                            │                         new author
reload ◀── GET …/events?since=N  ◀── downsync ◀────────────┘
note   ──▶ encounter.transcript is the real speech, transcribed in the cloud
```

Nothing downstream changes. `apply_event` already knows `TranscriptReady` (Phase 2). The Step 5
cursor already delivers events regardless of who authored them. Step 7 will bolt summarization
onto the exact point where the worker publishes `TranscriptReady` — that seam is drawn on
purpose and labeled in S7.

**What Step 6 does *not* change:** local mode. `MockAudioCapture` + `MockTranscriber` keep
working exactly as before for offline development. Step 6 adds a second road; it does not close
the first one.

---

## Current state audit (what this repo actually has today)

Facts checked against the working tree on 2026-08-13 — where the plan documents and the code
disagree, this list is the referee, and the sub-steps below implement the resolution.

**Already in place (don't rebuild):**

1. `docker-compose.yml` already runs MinIO (S3 API on `:9000`, console `:9001`, creds
   `dev`/`devdevdev`) and ElasticMQ (SQS API on `:9324`). Neither has a config volume, so
   **queues and buckets must be created through the API** — there is no config-file path (S1).
2. `.env` already exports `S3_ENDPOINT_URL=http://localhost:9000` and
   `SQS_ENDPOINT_URL=http://localhost:9324`, and `Config::from_env` already *requires* both.
   The comment block in `state.rs` explicitly reserves AppState fields for "AWS clients — S3 and
   SQS clients pointed at config.s3_endpoint_url / config.sqs_endpoint_url". S1 fills that
   reservation.
3. Step 5 delivered everything the transcript needs to travel: idempotent `append_event`
   (`event_id UNIQUE`), the cursor downsync, `RemoteRepository`, and the CLI's remote mode with
   `reload`. **Zero new sync mechanism is needed** — the Step 5 scope fence predicted exactly
   this ("Server-authored events will ride S5's existing cursor").
4. `apply_event`'s `TranscriptReady` arm (`er-domain/src/replay.rs:57`) sets
   `encounter.transcript` **only if the encounter already exists** — i.e. only if `AudioStarted`
   for that `encounter_id` is earlier in the stream. If not, the transcript is *silently
   dropped* on replay. This becomes a hard ordering contract for the worker (§C4).
5. `NoteEvent::transcript_ready(patient_id, encounter_id, text, clinical_occurred_at)` already
   exists; the worker can construct the event without touching `er-domain`.
6. `TranscriptResult { text, confidence, audio_duration_secs, processing_duration_secs }`
   already exists in `er-pipeline/src/stt.rs` and is the right return type for Deepgram too.
7. The dev auth stack (mint_dev_token, JWKS, `require_auth` via `route_layer`) and the tenancy
   pattern (`state.repo_for(&authed)`, `ensure_patient_in_org`) are live; audio routes slot in.

**Where the plans and the repo disagree (resolutions in the decisions table):**

8. **Trait seam conflict.** `phase4.md` §9 says "DeepgramTranscriber behind Transcriber trait";
   `phase4-implementation-guide.md` §6.1 says the sync, PCM-shaped `Transcriber` is
   device-shaped — leave it alone and add an async cloud seam. The repo agrees with §6.1:
   `Transcriber::transcribe(&self, audio_pcm: &[u8])` is **sync**, documented as "16kHz mono
   PCM", and its only caller is `EncounterDriver` (line 92). Async-ifying it would ripple
   through `EncounterDriver`, `ShiftManager`, and every test for zero device-side benefit.
   → **Resolution:** new async `SpeechToText` trait (S5), RPITIT like `Summarizer` — *not*
   `#[async_trait]` as §6.1 sketched, because the repo precedent (`Summarizer`, `AppSummarizer`)
   is RPITIT + an enum for dispatch. The impl keeps the planned name `DeepgramTranscriber`.
9. **The planned `audio_chunks` schema can't express its own contract.** `phase4.md` §4 has no
   `chunk_index`, no finality marker, no per-chunk transcript column, no `content_type`, no
   `error` — yet §9 pins "worker orders by chunk index before concatenation." Its
   `status DEFAULT 'uploaded'` also assumes the row is born at completion time, but presigning
   requires the row to exist *before* any bytes do. → S0 adds the missing columns and a
   `pending` initial status.
10. **`usage_log` timing conflict.** `phase4-implementation-guide.md` §6.4 says log STT cost
    into `usage_log`, but its own §Step-3 note schedules migration `0005 usage_log` **with
    Step 7**, and `phase4.md` §9 puts "usage_log metering" in Step 7. → Deferred: Step 6 records
    `duration_ms` on the chunk row (the raw material), Step 7 adds the ledger.
11. **Dockerfile ships one binary.** The runtime image copies only `er-server`. The worker is a
    second binary in the same crate and the same image (ECS runs it as a separate service with a
    different command) → S7 edits the Dockerfile.
12. **`AppEnv { Dev, Staging, Prod }` is defined in `config.rs` but stored nowhere and read by
    nothing.** Step 6 does not adopt it; the "am I local?" switch is the presence of the
    endpoint-override env vars (§C6). Flagged so nobody thinks it does something.
13. **Workspace `uuid` lacks the `v5` feature.** The worker's deterministic event ids (§C4) use
    `Uuid::new_v5` → one-line workspace bump in S7.
14. **`for_tests` builds an AppState with empty endpoint strings.** Fine until now because no
    test touched S3/SQS. Audio tests need real (lazy) clients → S1 extends the constructor
    without breaking the existing `for_tests(pool, keys)` call sites in six test files.
15. **`phase4-implementation-guide.md` §6.2 sketches `content-type: audio/ogg` and an
    `{index}.ogg` key.** The dev CLI records nothing; its gate input is a WAV file. → The
    contract carries `content_type` explicitly (wav/ogg/m4a all legal); nothing hardcodes ogg.

---

## Target file layout after Step 6

```
crates/
├── er-pipeline/
│   ├── Cargo.toml            # + [features] cloud-stt = ["dep:reqwest", "dep:serde_json"] (S5),
│   │                         #   + tokio dev-dependency for #[tokio::test] (S5),
│   │                         #   + "dep:tokio" on cloud-stt for the retry backoff (S6, D6.27)
│   └── src/
│       ├── stt.rs            # UNTOUCHED: sync Transcriber + MockTranscriber (device seam)
│       ├── speech_to_text.rs # NEW (S5): async SpeechToText trait, MockSpeechToText, AppSpeechToText
│       │                     #   + the AppSpeechToText::Deepgram arm (S6)
│       └── deepgram.rs       # NEW (S6): DeepgramTranscriber, #[cfg(feature = "cloud-stt")]
├── er-api/Cargo.toml         # + serde_json dev-dependency (contract tests only) (S2)
├── er-api/src/types.rs       # + AudioUploadRequest/Response, ChunkView, chunk_status (S2)
├── er-api/src/client.rs      # + request_audio_upload, complete_audio, audio_chunk, put_presigned (S8)
├── er-server/
│   ├── Cargo.toml            # + aws-config, aws-sdk-s3, aws-sdk-sqs (S1); er-pipeline w/
│   │                         #   features=["cloud-stt"] + [[bin]] er-worker (S7) — that
│   │                         #   er-pipeline line is the ONLY place the fence is turned on
│   ├── migrations/2026xxxxxxxxxx_audio_chunks.sql        # NEW (S0)
│   └── src/
│       ├── config.rs         # + audio_bucket, stt_queue, deepgram key (S1)
│       ├── state.rs          # + s3/sqs clients + AudioConfig on AppState (S1)
│       ├── aws.rs            # NEW (S1): client builders + dev ensure_bucket/ensure_queues
│       ├── queue.rs          # NEW (S4): Job enum + send_job — the producer half of the
│       │                     #   contract the S7 worker consumes
│       ├── routes.rs         # + audio_upload_intent (S3), audio_complete + audio_status (S4)
│       ├── repository.rs     # + chunk row insert/lookup/update helpers (S0/S3/S4/S7)
│       ├── worker.rs         # NEW (S7): poll_once, handle_transcribe_chunk, try_assemble
│       └── bin/worker.rs     # NEW (S7): the er-worker binary — boot + loop around worker.rs
│   └── tests/                # + audio_upload_gate.rs (S3), audio_complete_gate.rs (S4),
│                             #   worker_gate.rs (S7, extended in S9); common/mod.rs gains the
│                             #   real-infra fixtures in S4 (ensure_test_audio_infra, tiny_wav, …)
├── er-app/src/shift_manager.rs   # + active_encounter(), mark/stop for server-STT (S8)
├── er-app/src/encounter_driver.rs# + stop_encounter_audio_only(), active_encounter() (S8)
└── er-cli/src/interface/cli.rs   # + `audio <path>`, `transcript` commands (S8)
Dockerfile                        # + copy er-worker binary (S7)
```

---

## Concepts

### §C1 — Presigned URLs: the valet key

The naive upload design sends audio through your API: device → axum handler → S3. Every byte
crosses the server twice, the handler holds multi-megabyte bodies in memory, the ALB needs its
body limit raised, and the API — which §C7 of the Step 5 guide worked hard to keep stateless and
cheap — becomes a file proxy that scales with *audio minutes* instead of *requests*.

A presigned URL removes the middleman. The server uses its own S3 credentials to compute a
signature over a very specific future request — "a `PUT` of `content-type: audio/wav` to bucket
`er-audio-dev`, key `…/0-0198….wav`, valid 15 minutes" — and hands the device a URL with that
signature embedded in its query string:

```
https://s3…/er-audio-dev/{org}/{patient}/{encounter}/0-{chunk}.wav
   ?X-Amz-Algorithm=AWS4-HMAC-SHA256
   &X-Amz-Credential=…            ← whose key signed this
   &X-Amz-Date=20260813T210000Z
   &X-Amz-Expires=900             ← 15 minutes, in seconds
   &X-Amz-SignedHeaders=content-type;host
   &X-Amz-Signature=8d1f…         ← the actual HMAC
```

It is a **valet key**: it opens one door, one way, for a short time. The holder needs no AWS
credentials, no account, no bearer token — *the URL is the authorization*. That is also why the
authenticated part of the flow matters: the device can only obtain the URL through
`POST /v1/patients/{id}/encounters/{eid}/audio`, which sits behind `require_auth` and the
ownership guard. Auth happens at mint time, not at use time.

More precisely, the device does not authenticate by presenting an organization id. It presents
the signed-in clinician's bearer token. The middleware validates that token, takes its `sub` as
the clinician's identity, and resolves that identity through the `clinicians` table. In the
current schema, one unique `cognito_sub` row carries one non-null `org_id`, so the server assigns
the request exactly one tenant context. Handlers then build an org-scoped repository from that
server-derived value; an `org_id` supplied by a client is neither needed nor trusted. Thus it is
more exact to say **the clinician authenticates and the server authorizes the request within one
org**. The physical device is not permanently bound to an org.

Two gotchas the tests in S9 pin, because everyone hits them once:

- **The signature covers the headers listed in `X-Amz-SignedHeaders`.** We presign with a
  `content_type`, so `content-type` is a signed header — the device's `PUT` must send *exactly*
  the same value or S3 answers `403 SignatureDoesNotMatch`. This is a feature: the URL cannot be
  repurposed to upload a different kind of object.
- **`curl -d` corrupts audio.** `-d` is for form data and strips/normalizes bytes; binary bodies
  need `--data-binary @file` or `-T file` (E4 explains the flags where they're used).

Why 15 minutes: long enough for a chunk upload on hospital Wi-Fi with a retry, short enough that
a leaked URL (in a log, a crash report) goes stale before it is interesting. The device asks for
a fresh URL on retry — the intent endpoint is idempotent (S3) precisely so re-asking is free.

### §C2 — Queues in plain words: visibility timeout, retries, and the morgue

Transcription takes seconds to minutes. An HTTP handler that waits on Deepgram would hold a
connection open for the whole time, tie a worker thread to network weather, and lose the job if
either side restarts. The queue converts "do this now, while I wait" into "this must get done" —
the handler's only job is to *record the obligation* durably and answer `200`.

SQS's delivery mechanics, because the worker's whole control flow hangs off them:

```
producer                      queue                        worker
   │ SendMessage ──────────▶ [ M ]
   │                           │   ReceiveMessage ◀──────────│
   │                           │ ──── M ───────────────────▶ │  M becomes INVISIBLE
   │                           │      (visibility timeout,   │  …work…
   │                           │       300s, starts ticking) │
   │                           │   DeleteMessage(M) ◀────────│  success: M is gone forever
   │
   │  …but if the worker crashes, hangs, or errors instead:
   │                           │      timeout expires        │
   │                           │  M becomes VISIBLE again → next ReceiveMessage delivers it AGAIN
```

- **Visibility timeout** is a lease, not a lock. Receiving hides the message for N seconds; only
  an explicit delete removes it. A crashed worker holds nothing — the lease just expires.
- **This is at-least-once delivery.** The same message *will* occasionally arrive twice (worker
  finished but crashed before deleting; two workers race a lease boundary). Step 5's §C2 taught
  the answer for events; the same doctrine now applies to *jobs*: every handler must be a no-op
  the second time. S7 gets this two ways — a `status = 'done'` check, and a deterministic
  event id that makes even a double-publish collapse into one stored event (§C4).
- **The DLQ is the morgue with an autopsy table.** A *redrive policy* on the main queue says
  `maxReceiveCount: 3` — a message received three times without being deleted is, on its next
  delivery attempt, moved to the dead-letter queue instead. A corrupt WAV ("poison chunk") fails
  transcription every single time; without a DLQ it would recirculate forever, burning a worker
  slot on each pass. With one, the third strike files it where an alarm (Step 9) and a human can
  find it, body intact, receive count attached.
- **Long polling** (`WaitTimeSeconds: 20`): the receive call parks server-side until a message
  arrives or 20s passes, instead of hot-looping empty receives. One config value, no busy-wait.

The failure rule Step 6 inherits from Phase 3 — *best-effort, never lose the encounter* —
extends to chunks: a poison chunk costs its own segment, marked in the transcript as a gap; it
never takes the encounter (or the note) down with it.

### §C3 — The chunk contract: index, finality, and why we concatenate text, not audio

Why chunks exist at all: the Phase 5 iPhone records encounters that can run many minutes on ED
Wi-Fi that drops. Uploading one giant file at `stop` means one network hiccup loses everything
and the transcript can't even start until the encounter ends. Chunking (the device cuts audio
every ~60s) uploads as it goes, retries only the piece that failed, and lets transcription run
*while the clinician is still talking*. The dev CLI uses the same contract with one chunk — the
contract doesn't care.

The contract, precisely:

1. The client stamps each chunk's `chunk_id` (UUIDv7) — the same idempotency doctrine as
   `event_id` and `patient_id` (Step 5 D5.3). Retrying an upload intent resends the same id and
   gets the same answer.
2. `chunk_index` starts at 0 and is contiguous per encounter. The *server* never infers order
   from arrival time — chunk 2 may finish uploading before chunk 1 on a flaky network.
3. Exactly one chunk carries `is_final: true` — the one cut when the clinician tapped stop. Its
   index is therefore the highest. Finality is data on a chunk, **not** a separate RPC, so the
   "encounter audio is complete" fact survives retries and reordering like everything else. A
   partial unique index referees "exactly one final" the same way it refereed "one active shift
   per clinician" in Step 5 S8.
4. Assembly runs when *finality is known* **and** every index `0..=final` is terminal
   (`done` or `failed`). Then: transcripts of `done` chunks joined in index order; each `failed`
   chunk contributes a visible gap marker.

**Why concatenate transcript text instead of audio bytes.** A WAV file is not a stream of
sound — it is a 44-byte RIFF header (declaring sample rate, channels, length) followed by
samples. Concatenating two WAV files byte-wise produces one valid header followed by garbage the
decoder reads as noise; merging them properly means parsing containers, resampling mismatches,
rewriting headers — an audio-engineering subproject. Transcribing each chunk separately and
joining *strings* costs none of that. The price is honest: a word straddling a chunk boundary
can be mangled ("hyperten|sion" heard as two fragments). At pilot scale that is acceptable; the
Phase 5 device will cut chunks at silence boundaries, which makes the boundary-word case rare
rather than fixed here.

**The stall case, named.** If a device dies after uploading chunks 0 and 2 of 3, no `is_final`
(or a missing index 1) ever arrives and assembly waits forever. That is correct behavior — the
audio genuinely isn't all there — but it needs an eventual janitor: an ops sweep that expires
stale pending encounters. That janitor is Step 9's (runbook + alarms); Step 6 makes the state
visible (`status`, `created_at` on every chunk row) so the sweep is a query, not archaeology.

### §C4 — Server-authored events: a second author joins the stream

Until now every event was born on a device and the server just stored it. The worker's
`TranscriptReady` is the first event the *cloud* writes into a patient's stream. Three
consequences, all cheap because Step 5 paid for them:

1. **Delivery is already solved.** Devices poll `GET …/events?since=cursor`; the cursor does not
   care who authored a row. The transcript reaches the phone by the same road as everything
   else. No push, no new endpoint, no fan-out machinery.
2. **The author must be idempotent, so the event id must be deterministic.** Two workers can
   race the "all chunks done?" check (finish the last two chunks simultaneously) and both decide
   to publish. With a random id that stores two transcripts. Instead the id is *derived*:

   ```rust
   // UUIDv5 = SHA-1(namespace, name) folded into UUID shape — same inputs, same UUID, forever.
   // Any two workers computing the id for this encounter get the same answer, so the second
   // append hits the events.event_id UNIQUE constraint and S4's dedupe returns the FIRST row's
   // sequence_id. The race is not prevented; it is made harmless. (Same §C2 physics as retries.)
   let event_id = Uuid::new_v5(&TRANSCRIPT_EVENT_NS, encounter_id.as_bytes());
   ```

   No advisory lock, no leader election — the storage layer's existing idempotency *is* the
   coordination.
3. **Ordering is a contract, not luck.** The replay arm attaches a transcript only to an
   encounter that exists — i.e. `AudioStarted` must be earlier in the stream. It always is:
   the CLI publishes `AudioStarted` at `start`, before any upload intent can reference the
   encounter, and the upload endpoints don't need to re-verify it. But the invariant deserves
   its sentence in the code: **a TranscriptReady for an encounter with no AudioStarted is
   silently lost on replay.** The S9 lifecycle test replays from zero precisely to prove the
   ordering holds end-to-end.

One deliberate *non*-use: the worker appends through `PostgresRepository::for_org(pool,
chunk.org_id)` directly, not through an `EventBus`. The bus's other two jobs — projecting into a
device's DashMap and triggering client-side snapshots — have no meaning in a headless worker,
and Step 5 D5.7 already decided snapshots stay client-authored for now. The chunk row carries
the `org_id`, so the worker resumes the tenant context the API captured at upload time; the
event lands with the right org without the worker ever holding a JWT.

### §C5 — Audio is PHI you cannot regex

The `Deidentifier` strips names from *text* before Claude sees it. Audio offers no such move: the
patient's name is in the waveform, spoken aloud, and no regex runs on sound. Step 6 therefore
handles the rawest PHI in the system, and the controls are structural rather than clever:

- **Legal instrument first.** Audio goes to Deepgram — a third party. Before any *real patient*
  audio flows: a signed BAA (Business Associate Agreement) with Deepgram, and their
  data-retention/training controls configured off (their Model Improvement Program has an
  opt-out — `mip_opt_out=true` as a request parameter; verify the current name in their docs
  when signing up, E2). Until then, synthetic vignettes only — the walkthrough uses a scripted
  fake encounter on purpose.
- **Metadata hygiene.** The Deepgram request carries audio bytes and model parameters — nothing
  else. No `display_label`, no chief complaint, no tags. The S3 key and every id in the pipeline
  are opaque UUIDs; the bucket name, key, and queue messages contain zero human-readable PHI.
  (`log identifiers, never content` — the routes.rs house rule already says it; the worker
  obeys it too: chunk ids and durations in logs, never transcript text.)
- **Transport + at rest.** TLS to Deepgram (reqwest default); in prod, SSE-KMS on the bucket and
  encryption on RDS come from Terraform in Step 8 — dev MinIO holds only synthetic audio.
- **Retention is a lifecycle policy, not a cron job** (30d hot → Glacier per `phase4.md` §6) —
  also Step 8; Step 6 keeps objects forever in dev.
- **The transcript column is PHI too.** `audio_chunks.transcript` holds the same class of data
  `events.payload` already does; it inherits the same posture (org-scoped access, encrypted
  RDS in prod, never logged).

### §C6 — One SDK, two worlds: MinIO/ElasticMQ locally, AWS in prod

The AWS SDKs (`aws-sdk-s3`, `aws-sdk-sqs`) speak a wire protocol, and MinIO/ElasticMQ are
protocol clones — same requests, same signatures, different host. One client codebase serves
both worlds; only construction differs:

```rust
// The switch is "is an endpoint override configured?" — .env sets S3_ENDPOINT_URL for MinIO;
// prod simply doesn't set it, and the SDK resolves real AWS endpoints + task-role credentials
// from the ECS environment (that chain probing is also why dev sets credentials EXPLICITLY:
// without them the SDK would go looking for an EC2 metadata service that isn't there).
let creds = aws_sdk_s3::config::Credentials::new(access_key, secret, None, None, "dev-static");
let conf = aws_sdk_s3::Config::builder()
    .behavior_version(aws_config::BehaviorVersion::latest())
    .region(aws_config::Region::new("us-east-1"))   // MinIO ignores it; the signature needs one
    .endpoint_url(&config.s3_endpoint_url)          // http://localhost:9000
    .credentials_provider(creds)
    .force_path_style(true)                         // ← the MinIO gotcha, next paragraph
    .build();
let s3 = aws_sdk_s3::Client::from_conf(conf);
```

**`force_path_style`:** real S3 addresses buckets as subdomains
(`er-audio-dev.s3.amazonaws.com/key`— "virtual-hosted style"). `localhost` has no subdomains, so
MinIO needs the bucket in the path (`localhost:9000/er-audio-dev/key`). Forgetting this yields
DNS errors for hosts like `er-audio-dev.localhost` — memorably confusing the first time.

Two more properties the code leans on:

- **Clients are lazy.** Construction performs no I/O; the first *call* does. That is why
  `AppState::for_tests` can build clients unconditionally without making `auth_gate` tests
  depend on MinIO being up.
- **Everything is create-if-missing.** Dev bootstrap (S1) issues `CreateBucket`/`CreateQueue` at
  boot and treats "already exists" as success, because ElasticMQ and MinIO start empty every
  `docker compose up`. Prod infrastructure is Terraform's (Step 8); the bootstrap runs only when
  endpoint overrides are present.

### §C7 — Deepgram in plain words

Deepgram's *pre-recorded* endpoint is one HTTPS request: raw audio bytes in, JSON out. No SDK
needed — `reqwest` and a query string:

```
POST https://api.deepgram.com/v1/listen
     ?model=nova-3-medical      ← medical vocabulary model ("metoprolol", "STEMI" — see E2 note)
     &smart_format=true         ← punctuation, numerals, "mg" instead of "milligrams"
     &diarize=true              ← label who is speaking (clinician vs patient)
     &utterances=true           ← group words into speaker-turn segments (what we format from)
     &mip_opt_out=true          ← keep this audio out of Deepgram's Model Improvement Program
                                  (§C5). Sent on every call as landed in S6 (D6.25), so the
                                  control is in the code path rather than a console checkbox.
Authorization: Token dg_secret_…  ← a header, never a query parameter: URLs reach error strings,
                                    redirect traces, and proxy logs. Keys must not.
Content-Type: audio/wav         ← matches the bytes; Deepgram sniffs containers but be honest
<body: the WAV bytes, verbatim>
```

The response tree, pruned to what S6 reads:

```json
{
  "metadata": { "duration": 42.68 },                      // seconds of audio — fills duration_ms
  "results": {
    "channels": [ { "alternatives": [ {
        "transcript": "Doctor I have been having chest pain since this morning …",
        "confidence": 0.98
    } ] } ],
    "utterances": [                                        // present because utterances=true
      { "speaker": 0, "transcript": "What brings you in today?" },
      { "speaker": 1, "transcript": "I have been having chest pain since this morning." }
    ]
  }
}
```

Formatting rule: when `utterances` is present, emit speaker-turn lines —

```
Speaker 0: What brings you in today?
Speaker 1: I have been having chest pain since this morning.
```

— because the Phase 3 summarizer prompt already understands dialogue-shaped transcripts (ambient
mode is a conversation; the mock transcript is one). When `utterances` is absent (some
parameter/model combinations), fall back to the flat `transcript` string. Both shapes are pinned
by a unit test against canned JSON — no network in CI.

Operational facts worth knowing before E2: pre-recorded audio up to 2 GB per request; a
transient failure policy of **2 in-client retries with backoff on 429/5xx** (per
`phase4-implementation-guide.md` §6.4) *inside* the 3 SQS-level attempts — inner retries absorb
network blips, outer ones absorb worker deaths; pricing is per audio-minute (fractions of a
cent — `phase4.md` §7 carries the cost model; verify current rates when creating the account,
they move). `DEEPGRAM_API_KEY` is env-only in Step 6, moves to Secrets Manager in Step 8, and is
**optional** at boot: absent key → the worker runs `MockSpeechToText` and says so loudly, which
is exactly what CI and offline development want.

One more operational fact, and it is a constraint rather than a preference: the *whole* inner
retry loop has to finish inside the queue's visibility timeout. Those two loops are not
independent knobs, they are one budget — `3 attempts × ATTEMPT_TIMEOUT + backoff` must stay
comfortably under the 300 s `VisibilityTimeout` set on the queue in S1, or SQS hands the same
message to a second worker while the first is still transcribing (two bills, two writers, one
chunk row). S6 lands a 60 s per-attempt timeout for that reason, with the arithmetic asserted in
a unit test (D6.24).

### §C8 — Why a second trait instead of stretching `Transcriber`

The audit (item 8) found the two plan docs disagreeing. The resolution deserves its reasoning
spelled out, because "just add a trait" is how codebases grow two of everything:

The existing `Transcriber` models **on-device** STT: synchronous, fed raw PCM sample bytes
straight from the capture layer, no I/O in its contract. Its future implementor is whisper-rs on
an iPhone (Phase 5), and its only current caller is `EncounterDriver` — deep inside the
device-side flow, generic over `T: Transcriber`, with tests in four crates.

The worker's need is genuinely different in *call shape*, not just in implementation: async
(it's an HTTP call), fed a **container file** (WAV/OGG/M4A bytes with a MIME type, not bare
PCM), returning the same `TranscriptResult`. Forcing one trait to serve both means either the
device trait goes async and every device-side signature ripples, or the cloud impl fakes
synchrony with `block_on` inside a tokio worker — a deadlock footgun.

Two seams, each honest about its world:

| | `Transcriber` (exists, untouched) | `SpeechToText` (new, S5) |
|---|---|---|
| Runs | on the device | in the worker |
| Sync/async | sync | `async fn` (RPITIT, like `Summarizer`) |
| Input | raw PCM samples | file bytes + MIME |
| Impls | `MockTranscriber`, whisper-rs later | `MockSpeechToText`, `DeepgramTranscriber`, Transcribe Medical later |
| Dispatch | generic `T:` on `EncounterDriver` | `AppSpeechToText` enum (the `AppSummarizer` pattern) |

The swap story `phase4-implementation-guide.md` cares about ("Transcribe Medical if Deepgram
procurement stalls") lives entirely on the `SpeechToText` side — one new enum variant, zero
worker changes. And the `cloud-stt` cargo feature keeps `er-pipeline` dep-free for device
builds, the same §C9 fence `er-api` uses for its `client` half.

---

## S0 — Migration: the `audio_chunks` table

**Where:** `crates/er-server/migrations/2026xxxxxxxxxx_audio_chunks.sql` (let
`sqlx migrate add audio_chunks` stamp the real timestamp), plus row helpers in
`er-server/src/repository.rs`.

**What it accomplishes:** one row per uploaded chunk — the pipeline's *ledger*. Every later
sub-step is a state transition on this table: intent inserts `pending`, complete marks
`uploaded`, the worker walks `transcribing → done|failed`, and assembly reads the whole
encounter's rows in index order.

**Why it's needed:** S3 stores bytes but answers no questions. "Which chunks does encounter X
have, in what order, in what state, owned by which org?" must be answerable with one indexed
query — for assembly (S7), for the status endpoint (S4), for the Step 9 stale-encounter sweep,
and for a human debugging a stuck transcript at 2am (E6).

**Code outline:**

```sql
-- Audio chunk ledger (Step 6). Deviations from phase4.md §4's sketch are deliberate
-- and audited: the sketch had no chunk_index/is_final/transcript/content_type/error,
-- and its status DEFAULT 'uploaded' assumed rows are created after upload — presigning
-- requires the row BEFORE the bytes exist (§C1), hence 'pending'.
CREATE TABLE audio_chunks (
    id            UUID PRIMARY KEY,                  -- client-stamped (D5.3 doctrine): retries are re-sends
    org_id        UUID NOT NULL REFERENCES orgs(id), -- tenancy captured at mint time; the worker resumes it (§C4)
    patient_id    UUID NOT NULL,                     -- no FK — same D5.4 reasoning as events.patient_id;
    encounter_id  UUID NOT NULL,                     --   the API layer enforces registration, not the schema
    chunk_index   INT  NOT NULL,
    is_final      BOOLEAN NOT NULL DEFAULT FALSE,    -- §C3: finality is data on a chunk, not an RPC
    content_type  TEXT NOT NULL,                     -- 'audio/wav' | 'audio/ogg' | 'audio/mp4' — signed into the URL (§C1)
    s3_key        TEXT NOT NULL,
    status        TEXT NOT NULL DEFAULT 'pending',   -- pending → uploaded → transcribing → done | failed
    transcript    TEXT,                              -- per-chunk STT output; assembled in index order (§C3)
    error         TEXT,                              -- terminal failure reason, for the autopsy (§C2)
    duration_ms   INT,                               -- from Deepgram metadata.duration; Step 7's metering raw material
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- One upload slot per position: a retry with the SAME chunk_id lands on the PK and is
-- idempotent (S3 handler); a DIFFERENT chunk_id claiming the same slot is a client bug
-- and must be a loud 409, not a silent second row.
CREATE UNIQUE INDEX idx_chunks_encounter_index ON audio_chunks (encounter_id, chunk_index);

-- Exactly one final chunk per encounter — the same partial-unique-index referee that
-- enforced "one active shift per clinician" in Step 5 S8: the index only contains rows
-- WHERE is_final, so it only ever arbitrates finality claims.
CREATE UNIQUE INDEX idx_chunks_one_final ON audio_chunks (encounter_id) WHERE is_final;

-- Assembly (S7) and the status sweep (Step 9) both walk an encounter's chunks in order.
CREATE INDEX idx_chunks_encounter ON audio_chunks (encounter_id, chunk_index, status);
```

Repository helpers to add alongside (sqlx, org-scoped like everything else in the file):
`insert_chunk(…) -> InsertOutcome` (distinguishes fresh insert / same-id retry / 409-worthy
conflicts by constraint name — S3 explains the branching), `chunk_row(chunk_id) -> Option<ChunkRow>`
(org-scoped: `WHERE id = $1 AND org_id = $2`), `mark_chunk(chunk_id, status, …)`, and
`encounter_chunks(encounter_id) -> Vec<ChunkRow>` (worker-side, org-free by design — the worker
holds no org until it reads the row; §C4).

**Done when:** `cargo sqlx migrate run` applies cleanly on a fresh dev DB; `cargo sqlx prepare`
regenerates `.sqlx` with the new queries (E1 has the exact commands); inserting two rows with the
same `(encounter_id, chunk_index)` fails on the unique index; two `is_final` rows for one
encounter fail on the partial index; `#[sqlx::test]` picks the migration up automatically (it
runs everything in `./migrations`).

---

## S1 — Config + AWS clients + dev bootstrap

**Where:** `er-server/src/config.rs`, `er-server/src/state.rs`, new `er-server/src/aws.rs`,
`er-server/Cargo.toml` (+ workspace `Cargo.toml` for the three AWS crates), `.env`.

**What it accomplishes:** the server (and soon the worker) can *reach* S3 and SQS — clients on
`AppState`, names/URLs in `Config`, and a dev-mode bootstrap that conjures the bucket and queues
into existence on empty local containers.

**Why it's needed:** everything after this sub-step calls `state.s3` or `state.sqs`. Doing the
plumbing first — the same order Step 4 did (state before handlers) — means S3/S4 are pure
handler work. And the bootstrap answers a question every fresh clone hits: *"who creates the
queue?"* In prod, Terraform (Step 8). In dev, nobody — unless the app does it (audit item 1: no
config volume on either container, so the API path is the only path).

**Code outline:**

```toml
# root Cargo.toml [workspace.dependencies] — version-pinned once, like everything else:
aws-config = "1"
aws-sdk-s3 = "1"
aws-sdk-sqs = "1"

# er-server/Cargo.toml [dependencies]:
aws-config.workspace = true
aws-sdk-s3.workspace = true
aws-sdk-sqs.workspace = true
```

```bash
# .env additions (dev values; prod gets real ones from ECS task definitions in Step 8):
AUDIO_BUCKET=er-audio-dev
STT_QUEUE=stt-jobs                  # DLQ name is derived: stt-jobs-dlq
AWS_REGION=us-east-1                # MinIO/ElasticMQ don't care; the SigV4 signature needs one
AWS_ACCESS_KEY_ID=dev               # MinIO's root user from docker-compose.yml
AWS_SECRET_ACCESS_KEY=devdevdev     # MinIO's root password  — ElasticMQ accepts anything
DEEPGRAM_API_KEY=                   # optional; empty/absent → worker uses MockSpeechToText (§C7)
```

```rust
// config.rs additions — same var() style as the rest of the struct:
pub struct Config {
    // …existing fields…
    pub audio_bucket: String,          // var("AUDIO_BUCKET")?
    pub stt_queue: String,             // var("STT_QUEUE")?
    pub deepgram_api_key: Option<String>, // var("DEEPGRAM_API_KEY").ok().filter(|k| !k.trim().is_empty())
}
impl Config {
    pub fn stt_dlq(&self) -> String { format!("{}-dlq", self.stt_queue) }
}
```

```rust
// aws.rs — construction + bootstrap, shared by er-server, er-worker, and the S9 tests.
// §C6 carries the reasoning for every line here (path style, static creds, laziness).

pub fn s3_client(endpoint: &str) -> aws_sdk_s3::Client { /* builder from §C6, force_path_style */ }
pub fn sqs_client(endpoint: &str) -> aws_sdk_sqs::Client { /* same, minus path style */ }

/// Dev-mode bootstrap: create bucket + queue pair if missing, wire the redrive policy,
/// and return the RESOLVED queue URLs (SQS operations address queues by URL, not name).
/// Order matters: the DLQ must exist first, because the main queue's RedrivePolicy
/// embeds the DLQ's ARN — you cannot point at a morgue that hasn't been built.
pub async fn ensure_audio_infra(
    s3: &aws_sdk_s3::Client, sqs: &aws_sdk_sqs::Client,
    bucket: &str, queue: &str, dlq: &str,
) -> anyhow::Result<QueueUrls> {
    match s3.create_bucket().bucket(bucket).send().await {
        Ok(_) => {}
        Err(e) if is_already_owned(&e) => {}   // BucketAlreadyOwnedByYou → fine, idempotent boot
        Err(e) => return Err(e.into()),
    }
    let dlq_url = sqs.create_queue().queue_name(dlq).send().await?…; // CreateQueue is idempotent
    let dlq_arn = /* get_queue_attributes(QueueArn) on dlq_url */;
    let main_url = sqs.create_queue().queue_name(queue)
        .attributes(QueueAttributeName::VisibilityTimeout, "300")   // audio jobs are slow (§C2)
        .attributes(QueueAttributeName::RedrivePolicy,
            // The policy is a JSON STRING inside the API call — stringly-typed AWS at its finest:
            serde_json::json!({ "deadLetterTargetArn": dlq_arn, "maxReceiveCount": "3" }).to_string())
        .send().await?…;
    Ok(QueueUrls { stt: main_url, stt_dlq: dlq_url })
}
```

```rust
// state.rs — filling the reservation the comment block made:
pub struct AppState {
    // …existing fields…
    pub s3: aws_sdk_s3::Client,
    pub sqs: aws_sdk_sqs::Client,
    pub audio: Arc<AudioConfig>,        // bucket + resolved queue URLs; Arc keeps Clone cheap
}
// build(): construct clients from config endpoints; run ensure_audio_infra() —
//   in dev it creates, against real AWS it must NOT run (Terraform owns infra):
//   gate it on the endpoint override being localhost-ish, or simplest honest rule:
//   run it whenever S3_ENDPOINT_URL is set (prod won't set it — §C6's switch).
// for_tests(pool, keys): UNCHANGED SIGNATURE — every gate test reaches it through
//   common::test_state, so changing it would touch all eight test files. Internally it now
//   builds lazy clients against env endpoints (fallback localhost:9000/9324) and a dummy
//   AudioConfig; non-audio tests never issue a call, so nothing new must be running (§C6).
//   Audio tests use a new for_tests_with_audio(pool, keys, s3, sqs, AudioConfig) — they
//   create their OWN uniquely-named bucket/queues per test, the S3/SQS analog of what
//   #[sqlx::test] does with per-test databases (S9).
```

**Done when:** `cargo run -p er-server` on a fresh `docker compose up -d` boots, logs the
resolved queue URLs, and a second boot is a clean no-op; `aws --endpoint-url
http://localhost:9324 sqs list-queues` shows `stt-jobs` and `stt-jobs-dlq`; the MinIO console
(`localhost:9001`) shows `er-audio-dev`; every pre-existing test still passes untouched (the
`for_tests` signature held).

---

## S2 — `er-api`: the audio wire types

**Where:** `crates/er-api/src/types.rs` (+ a `serde_json` dev-dependency in
`crates/er-api/Cargo.toml` for the contract tests).

**What it accomplishes:** the three JSON bodies the audio endpoints speak —
`AudioUploadRequest`, `AudioUploadResponse`, `ChunkView` — plus a small `chunk_status`
module that names the five ledger states in one place. Nothing here does any work: no HTTP,
no database, no AWS. These are *shapes*, and shapes are the whole point.

---

### Why it's needed

**1. The wire contract is a crate, not a document (Step 5 §C1).** Two programs have to agree
on what an audio upload looks like: `er-server`, which writes the JSON, and `er-cli` (an
iPhone in Phase 5), which reads it. There are two ways to keep them in agreement. One is
prose — a README, a Swagger file, a shared Notion page — which is a promise nobody checks
until 3am. The other is to put the types in a crate both sides `use`, so that disagreement
isn't a bug you discover in production, it's a **compile error you discover in the next 30
seconds**. This project chose the second, and S2 extends that choice to audio.

Concretely: if S3's handler later returns `chunk` instead of `chunk_id`, the CLI in S8 does
not compile. Not "silently deserializes to null" — does not compile.

**2. Writing them first makes the compiler the referee for the rest of Step 6.** S3, S4
(server), S7 (worker), and S8 (client) are four sub-steps written on four different days,
possibly weeks apart. Doing S2 first means every one of them starts from the same fixed
vocabulary instead of inventing a field name and hoping. This is the same ordering the whole
project uses — types before behavior, storage before handlers, state before routes.

**3. PHI minimalism is enforced by construction, again (§C5).** This is the security
argument, and it is structural rather than procedural. `AudioUploadRequest` has no field for
a filename, and therefore `Bed4_Martinez_chestpain.wav` **cannot** reach the server through
it — not "should not", not "we reviewed it and it doesn't", but *cannot*, because there is no
slot to put it in. Same for `ChunkView`: no chief complaint, no display label, no transcript.
The one thing in the whole exchange that touches PHI is the audio itself, and the audio never
comes near these types — it goes device → S3 directly (§C1).

A useful way to hold this: a leak requires a *field*. Delete the fields and you have deleted
a category of incident. `RegisterPatientRequest` made this argument in Step 5 ("no field for a
name, so a name cannot leak through it"); the audio types are the same idea applied to the
rawest data in the system.

**4. `status` stays a `String`, and that is a deliberate forward-compatibility choice.** A
Rust `enum ChunkStatus { Pending, Uploaded, … }` looks tidier and is the wrong tool at a
protocol boundary. Serde would make an old client **fail to deserialize** any status it has
never heard of, which means the day the server adds `retrying`, every phone in the field that
hasn't updated starts throwing parse errors on a status read — an additive server change
turning into a client outage. A `String` degrades gracefully: an unknown status is simply a
status you don't recognize yet, and the client keeps polling. This matches the house style
already set by `ShiftView::status` (`"active" | "ended"`) and `NoteView::phase`.

The price of that choice is that the legal values live in prose. S2 pays it down by putting
them in `chunk_status` — the values are still plain strings on the wire, but the *names* are
compiler-checked, in the one crate that both the worker (S7) and the CLI (S8) already import.

---

### Where it fits in the system design

`er-api` is the only crate that both halves of the system depend on. The dependency arrows
still point inward — `er-api` imports `er-domain` and nothing else on the no-features path:

```
        DEVICE SIDE                                     CLOUD SIDE
  ┌───────────────────────┐                       ┌──────────────────────────┐
  │ er-cli   (S8)         │                       │ er-server  (S3/S4)       │
  │  audio <path.wav>     │                       │  routes.rs handlers      │
  │  ServerApi methods    │                       │  PostgresRepository      │
  └───────────┬───────────┘                       └─────────────┬────────────┘
              │  builds AudioUploadRequest                      │  builds AudioUploadResponse
              │  reads   AudioUploadResponse                    │  reads  AudioUploadRequest
              │  reads   ChunkView                              │  builds ChunkView
              ▼                                                 ▼
        ┌─────────────────────────────────────────────────────────────┐
        │  er-api/src/types.rs      ← S2 lives here, and ONLY here    │
        │  AudioUploadRequest · AudioUploadResponse · ChunkView       │
        │  chunk_status::{PENDING…FAILED, is_terminal}                │
        │  (serde only — no HTTP, no sqlx, no aws-sdk, no tokio)      │
        └─────────────────────────────────────────────────────────────┘
                     │                                   │
                     │ available with NO features        │ er-api/src/client.rs is
                     │ (the server gets the DTOs         │ behind feature = "client";
                     │  without pulling in reqwest)      │ the server never enables it
```

Three neighbours worth locating precisely, because "which struct does what" is the easiest
thing to lose track of in this step:

| Struct | Crate | Job | Who may see it |
|---|---|---|---|
| `ChunkRow` (S0) | `er-server/src/repository.rs` | the **storage** shape: every column of `audio_chunks`, including `org_id`, `s3_key`, and the per-chunk `transcript` | server + worker only |
| `ChunkView` (S2) | `er-api/src/types.rs` | the **wire** shape: the seven fields a device is allowed to know | both sides |
| `NewChunk` (S0) | `er-server/src/repository.rs` | the **insert** shape: what S3 hands the repository, deliberately without `org_id` (the repository already holds it) | server only |

`ChunkView` is a projection of `ChunkRow`, not a mirror of it — the same relationship
`NoteView` has to `PatientNote` and `PatientView` has to the `patients` row. Three columns are
dropped on purpose:

- **`org_id`** — the clinician authenticated; the server then resolved the token's `sub` through
  the `clinicians` table and assigned this request one trusted `org_id`. Every chunk lookup is
  already scoped with that server-derived value. The device neither chooses the tenant nor needs
  the chunk response to repeat it. (Other endpoints, such as `/v1/me`, may deliberately identify
  the active org; the point here is that tenancy is authorization context, not chunk state.)
- **`s3_key`** — an S3 key is an object's address, **not a credential**. Knowing a private
  bucket's key is not enough to read or write it: an unsigned request still gets `403`. The
  presigned URL is the credential, and its signature binds the method, bucket, exact key, signed
  headers, and expiry; changing any of those invalidates it. The upload URL necessarily contains
  the key in its path, so omitting `s3_key` is not based on pretending the name is secret. It is
  least privilege and encapsulation: the device already has the one short-lived capability it
  needs, while returning the raw locator separately would make an internal storage layout a
  permanent public contract and increase the damage of a future bucket-policy or credential
  mistake (§C1).
- **`transcript`** — the per-chunk text is an *intermediate*. The device does not read
  transcripts through the audio API at all; it reads them the way it reads everything else,
  as a worker-authored `TranscriptReady` event off the Step 5 cursor, once the **whole encounter**
  has been assembled in index order (§C3, §C4). Exposing per-chunk text here would create a
  second, fragmentary path to the same clinical content — two sources of truth for the one
  thing the entire step exists to produce.

The mapping function `ChunkRow → ChunkView` lives in `er-server/src/routes.rs` (S4), not here,
because `er-api` cannot depend on `er-server` — arrows point inward only. `NoteView::from`
gets away with living in `er-api` because `PatientNote` is an `er-domain` type; `ChunkRow` is
a storage type, so its conversion belongs on the storage side of the fence.

---

### Example data flow: one WAV, one chunk, seven hops

The dev CLI sends a batch of one — one file, one chunk, `is_final: true` — exactly the way
`append_event` has been a batch of one since Step 5. The contract is multi-chunk; the demo
just doesn't need to be. Watch where each S2 type appears and disappears:

```
┌─ 1. CLI: `audio ./chest_pain.wav` (S8) ─────────────────────────────────────────────┐
│  Builds an AudioUploadRequest. chunk_id is stamped HERE, on the client, so a retry   │
│  of this whole request is a re-send rather than a second chunk (D6.9).              │
└─────────────────────────────────────────────────────────────────────────────────────┘
        │  POST /v1/patients/{patient}/encounters/{encounter}/audio
        │  Authorization: Bearer <jwt>                    ← auth happens at MINT time (§C1)
        │  {
        │    "chunk_id":     "0198f1c0-1111-7000-8000-00000000aaaa",
        │    "chunk_index":  0,
        │    "is_final":     true,
        │    "content_type": "audio/wav"
        │  }
        ▼
┌─ 2. er-server: audio_upload_intent (S3) ────────────────────────────────────────────┐
│  content_type ∈ allowlist? → ensure_patient_in_org → insert_chunk(NewChunk{…})       │
│  audio_chunks row is born:  status = 'pending', s3_key = "{org}/{pt}/{enc}/0-{cid}"  │
│  s3.put_object().presigned(...)  ← pure local cryptography, no network call          │
└─────────────────────────────────────────────────────────────────────────────────────┘
        │  200 OK — an AudioUploadResponse
        │  {
        │    "chunk_id":        "0198f1c0-1111-7000-8000-00000000aaaa",
        │    "upload_url":      "http://localhost:9000/er-audio-dev/…?X-Amz-Signature=…",
        │    "expires_in_secs": 900
        │  }
        ▼
┌─ 3. CLI: PUT the bytes ─────────────────────────────────────────────────────────────┐
│  PUT <upload_url>   Content-Type: audio/wav   <the WAV bytes>                        │
│  NO Authorization header — the URL *is* the authorization. The Content-Type must     │
│  match the one declared in step 1 byte-for-byte or S3 rejects the signature.         │
│  The API server is not in this hop at all. Audio never touches axum.                 │
└─────────────────────────────────────────────────────────────────────────────────────┘
        │  bytes land in MinIO / S3
        ▼
┌─ 4. CLI → server: POST /v1/audio/{chunk_id}/complete (S4) ──────────────────────────┐
│  Empty body — the chunk_id in the path is the whole request. The server verifies the │
│  claim with HeadObject (the client's word is not evidence), flips 'pending' →        │
│  'uploaded', and drops Job::TranscribeChunk on the stt-jobs queue.                   │
└─────────────────────────────────────────────────────────────────────────────────────┘
        │  200 OK — a ChunkView
        │  { "chunk_id": "…aaaa", "encounter_id": "…bbbb", "chunk_index": 0,
        │    "is_final": true, "status": "uploaded", "duration_ms": null, "error": null }
        ▼
┌─ 5. CLI polls: GET /v1/audio/{chunk_id} every 2s (S8) ──────────────────────────────┐
│  Same ChunkView shape — one type to render, whatever the answer.                     │
│    t+0s  { "status": "uploaded",     "duration_ms": null,  "error": null }           │
│    t+2s  { "status": "transcribing", "duration_ms": null,  "error": null }           │
│    t+6s  { "status": "done",         "duration_ms": 42680, "error": null }           │
│  The loop's stop condition is chunk_status::is_terminal(&view.status) — the SAME     │
│  function the worker uses to decide the encounter is ready to assemble (§C3), so the │
│  two cannot drift apart on what "finished" means.                                    │
│                                                                                      │
│  The unhappy path is the same shape, which is the point:                             │
│    t+9s  { "status": "failed", "duration_ms": null, "error": "audio unavailable" }   │
└─────────────────────────────────────────────────────────────────────────────────────┘
        ▼
┌─ 6. er-worker, off the queue, no device attached (S7) ──────────────────────────────┐
│  S3 GetObject → Deepgram → per-chunk transcript stored on the ROW (never in a        │
│  ChunkView) → all chunks 0..=final terminal? → join in index order →                 │
│  append TranscriptReady with a deterministic UUIDv5 event_id (§C4)                    │
└─────────────────────────────────────────────────────────────────────────────────────┘
        ▼
┌─ 7. CLI: `stop`, then `reload` ─────────────────────────────────────────────────────┐
│  GET /v1/patients/{id}/events?since=N — the Step 5 cursor, unchanged. No S2 type is  │
│  involved: the transcript arrives as an ORDINARY EVENT. The audio types got the      │
│  bytes into the pipeline and then got out of the way.                                │
└─────────────────────────────────────────────────────────────────────────────────────┘
```

Read hop 7 twice — it is the shape of the whole step. The audio DTOs are a *side channel for
getting bytes uploaded*. The clinical result comes back through the event stream Step 5
already built, which is why Step 6 adds no new sync machinery at all.

---

### Code outline (as implemented)

```rust
// ---------- Audio chunks (Step 6 S2) ----------

/// The five states an `audio_chunks` row moves through, as they appear on the wire.
/// The database remains the referee for TRANSITIONS (S0's `UPDATE … WHERE status =
/// 'pending'` guards); these constants only name the states for code that READS them.
pub mod chunk_status {
    pub const PENDING: &str      = "pending";       // row exists, presigned, no bytes yet (§C1)
    pub const UPLOADED: &str     = "uploaded";      // PUT landed, HeadObject witnessed it (S4)
    pub const TRANSCRIBING: &str = "transcribing";  // a worker holds the SQS lease (S7)
    pub const DONE: &str         = "done";          // terminal, happy
    pub const FAILED: &str       = "failed";        // terminal, sad → a gap marker (§C2)

    /// Assembly (§C3) waits for every index `0..=final` to be terminal; the CLI's poll
    /// loop (S8) stops on the same condition. One definition, so the worker and the
    /// device cannot disagree about when a chunk is finished. An UNKNOWN status is not
    /// terminal — a newer server's status must never cut assembly short.
    pub fn is_terminal(status: &str) -> bool { status == DONE || status == FAILED }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AudioUploadRequest {
    pub chunk_id: Uuid,        // client-stamped (D5.3): a retry is a re-send, not a new chunk
    pub chunk_index: u32,      // 0-based, contiguous per encounter
    pub is_final: bool,        // exactly one per encounter; a partial unique index referees (§C3)
    pub content_type: String,  // audio/wav | audio/ogg | audio/mp4 | audio/mpeg — signed into the URL
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AudioUploadResponse {
    pub chunk_id: Uuid,        // echoed, so pipelined intents can be matched to answers
    pub upload_url: String,    // the valet key (§C1) — log the chunk_id, NEVER the URL
    pub expires_in_secs: u64,  // 900; re-ask rather than hoard — re-issuing an intent is idempotent
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChunkView {
    pub chunk_id: Uuid,
    pub encounter_id: Uuid,
    pub chunk_index: u32,
    pub is_final: bool,
    pub status: String,             // one of chunk_status; unknown ⇒ "still moving"
    pub duration_ms: Option<i32>,   // from the STT provider's metadata; Step 7 meters from it (D6.13)
    pub error: Option<String>,      // terminal failure reason — operator text, never transcript content
}
```

**The four type choices, each with its reason** — these are the questions a reader asks in
order, so they are answered in order:

| Choice | Why not the obvious alternative |
|---|---|
| `chunk_index: u32`, though the column is `INT` (`i32`) | This is the one audio field a client *sends*. `u32` means serde rejects `-1` in the deserializer, before a handler exists to check it — free validation, and one fewer `ApiError::Validation` arm to remember to write. |
| `duration_ms: Option<i32>`, keeping the column's signed type | Different provenance, and it matters. `chunk_index` came *from* a `u32` this server accepted, so widening it back at the boundary is provably safe. `duration_ms` is written by the worker under no such guarantee (there is no `CHECK (duration_ms >= 0)`), so converting it to `u32` would need a fallible cast — real error-handling code, in a hot read path, for a number nobody does arithmetic on. Pass it through instead. |
| `status: String` + a constants module, not an `enum` | Covered above: an enum turns "server added a status" into "old clients can't parse responses". The constants recover the compile-time checking without touching the wire format. |
| `Clone` on all three | The CLI's poll loop holds the previous `ChunkView` to print only *transitions* rather than the same line every 2s. Costs three heap allocations on a 2-second timer; matches `PatientView`/`EventUp`, which already derive it. |

**Contract tests (in-crate, `#[cfg(test)] mod audio_wire_tests`)** — four of them, because the
`cargo check` bar the original outline set proves the types compile, not that they say what we
think they say:

| Test | What breaks it |
|---|---|
| `upload_request_field_names_are_the_wire_names` | Asserts against a hand-written JSON object, not a round-trip — a round-trip passes even when both sides drift together. Adding `#[serde(rename = "id")]` fails it. |
| `negative_chunk_index_is_rejected_at_the_door` | Relaxing `chunk_index` to `i32` fails it. This test *is* the u32 decision, written down. |
| `chunk_view_tolerates_null_and_missing_optionals` | `duration_ms`/`error` must decode as `None` from an explicit `null` **and** from an absent key: the server writes one shape, hand-driven `curl` (E4) writes the other. |
| `only_done_and_failed_are_terminal` | Including `transcribing` fails it; so does treating an unknown future status as terminal, which would let assembly run on an encounter that isn't finished. |

These need a JSON codec, but `serde_json` in `er-api` is optional and gated behind
`feature = "client"`. Rather than widen the shipped dependency graph, it is added as a
**dev-dependency** — a dependency Cargo compiles only for `cargo test`, never for consumers.
`cargo check -p er-api` (no features) stays exactly as dep-light as it was.

**Done when:** `cargo check -p er-api` with **no features** passes (these are plain DTOs — the
server must get them without the `client` fence pulling in reqwest); `cargo test -p er-api`
runs the four contract tests green; the three mutations above each fail exactly one test;
`cargo check --workspace --all-targets` is unaffected, because nothing imports these types
yet. S3/S4/S8 then compile *against* them, and the S9 gate tests deserialize real handler
responses into these exact structs — which is the contract test that matters most, and it is
now backed by tests that pin the field names on the way there.

---

## S3 — Upload intent: `POST /v1/patients/{id}/encounters/{eid}/audio`

**Where:** `er-server/src/routes.rs` (+ the `insert_chunk` helper from S0).

**What it accomplishes:** the authenticated front door of the audio pipeline. Validates the
request, records the chunk in the ledger (`pending`), presigns the PUT, and returns the valet
key. After this call the device talks to S3 directly — the API never sees an audio byte.

**Why it's needed:** this is where *authorization* and *tenancy* attach to an upload (§C1: auth
at mint time). The ownership guard runs here — org A cannot mint upload URLs against org B's
patient, and the answer is the same existence-hiding 404 as every other route. It is also where
the idempotency and conflict semantics of the chunk contract become HTTP.

### Why this boundary is needed

S3 separates the **control plane** from the **data plane**:

- The control plane is small JSON and policy. The device asks the API for permission; axum
  authenticates the clinician, the ownership guard proves the patient belongs to the caller's
  organization, and Postgres records exactly what upload was authorized.
- The data plane is the large, PHI-bearing WAV/OGG/MP4/MPEG body. The device sends it directly
  to S3 with the presigned URL. The API process never buffers, logs, parses, or pays network
  egress for an audio byte.

That split is important for more than performance. A presigned URL is a short-lived bearer
credential, so somebody must decide which tenant may mint it, which object key it may write,
which MIME header it must use, and how long the permission lasts. S3 is that decision point. It
turns the authenticated `AuthedClinician` from Step 4, the patient ownership rule from Step 5,
the `AudioUploadRequest` contract from S2, and the `audio_chunks` ledger from S0 into one
narrowly scoped, auditable grant.

The ledger row is inserted **before** the URL is returned. If signing fails or the response is
lost, the durable `pending` row remains and the device can resend the same client-stamped
`chunk_id`. The handler reads back that row and signs its stored `s3_key` and `content_type`;
the retry cannot quietly change what the first request authorized. This is the audio version of
Step 5's event idempotency rule: retries repeat an identity instead of creating a new fact.

### Where S3 fits in the system design

S3 is the authenticated bridge between the already-built API/sync system and the asynchronous
audio pipeline that S4–S7 complete:

```text
DEVICE / FUTURE iPHONE                       ER SERVER (control plane)
┌─────────────────────────┐                 ┌──────────────────────────────────────┐
│ AudioUploadRequest      │── JWT + JSON ──▶│ auth middleware → AuthedClinician   │
│ (er-api shared DTO)     │                 │        │                             │
└─────────────────────────┘                 │        ▼                             │
                                            │ patient ownership guard (Step 5)     │
                                            │        │                             │
                                            │        ▼                             │
                                            │ audio_upload_intent (S3)             │
                                            │   ├─ insert pending ChunkRow ────────┼──▶ Postgres
                                            │   └─ sign stored key + MIME ─────────┼──▶ AWS SDK
                                            └──────────────────┬───────────────────┘
                                                               │ AudioUploadResponse
                                                               │ (15-minute PUT URL)
                                                               ▼
DEVICE / FUTURE iPHONE ─────── raw audio PUT ────────────────▶ S3 / MinIO (data plane)
                                                               │
                                       S4 complete + SQS ◀─────┘
                                              │
                                              ▼
                                      S7 worker → STT → TranscriptReady
                                              │
                                              ▼
                                 Step 5 event cursor → every device
```

The crate boundaries stay intact:

| Layer | S3 uses | Responsibility |
|---|---|---|
| `er-api` | `AudioUploadRequest`, `AudioUploadResponse` | Compile-checked JSON contract shared with the future device client |
| `er-server::routes` | `audio_upload_intent` | HTTP validation, auth-derived tenancy, outcome-to-status mapping, presigning |
| `er-server::repository` | `NewChunk`, `InsertChunkOutcome`, `ChunkRow` | Durable idempotency and uniqueness arbitration; no HTTP knowledge |
| `AppState` / `aws-sdk-s3` | tenant-neutral S3 client + configured bucket | Sign one PUT against the row's stored key and content type |
| S3/MinIO | not called by the handler | Receives the later raw audio PUT directly from the device |

S3 deliberately stops after returning the grant. It does **not** accept the bytes, verify that a
PUT happened, change `pending` to `uploaded`, enqueue work, or expose a transcript. Those are
S4, S7, and the existing Step 5 event stream respectively. Keeping that stop line sharp makes
the handler easy to retry and prevents two competing paths for clinical content.

### What the implementation does

`crates/er-server/src/routes.rs` now performs these operations in order:

1. Accept only `audio/wav`, `audio/ogg`, `audio/mp4`, or `audio/mpeg`. The exact value is later
   signed, so parameters/case changes are rejected rather than normalized behind the client's
   back.
2. Convert the wire `u32` index to Postgres `INT` with `i32::try_from`. `u32` already rejects a
   negative JSON value; this second check rejects values above `i32::MAX` before any insert.
3. Build the request's `PostgresRepository` from `authed.org_id` and run
   `ensure_patient_in_org`. Missing and cross-org patients both return the same 404, and no
   chunk row is written.
4. Build an opaque key of
   `{org_id}/{patient_id}/{encounter_id}/{chunk_index}-{chunk_id}`. Every segment is an opaque
   identifier or integer: no filename, room, complaint, or other human text can enter S3
   metadata.
5. Call `insert_chunk`. `Created` and an identical `Retry` continue; `ChunkIndexTaken`,
   `FinalChunkAlreadySet`, and `ChunkIdMismatch` become stable 409 error codes. Postgres's
   unique indexes remain the concurrency referee.
6. Presign `PutObject` for 900 seconds using the **stored row's** key and content type, then
   return `AudioUploadResponse`. The content type is a signed header, so the later PUT must send
   it byte-for-byte.

Focused HTTP coverage lives in `crates/er-server/tests/audio_upload_gate.rs`. It pins the pending
row and UUID-only key, the 900-second expiry and signed content-type header, all four allowed
MIME types, the `u32 → i32` overflow guard, retry row count, all three conflict codes, and the
same 404 for a missing patient and another tenant's patient.

### Example data flow: one final WAV chunk

Assume the authenticated JWT resolves to org `00000000-0000-0000-0000-00000000000a` and that
the patient was registered under that org in Step 5.

```text
1. Device → API
   POST /v1/patients/0199aaaa-aaaa-7000-8000-000000000001/encounters/0199bbbb-bbbb-7000-8000-000000000002/audio
   Authorization: Bearer <JWT>
   {
     "chunk_id": "0199cccc-cccc-7000-8000-000000000003",
     "chunk_index": 0,
     "is_final": true,
     "content_type": "audio/wav"
   }

2. The S3 handler writes the authorization fact to Postgres
   audio_chunks {
     id:           0199cccc-cccc-7000-8000-000000000003,
     org_id:       00000000-0000-0000-0000-00000000000a,
     patient_id:   0199aaaa-aaaa-7000-8000-000000000001,
     encounter_id: 0199bbbb-bbbb-7000-8000-000000000002,
     chunk_index:  0,
     is_final:     true,
     content_type: "audio/wav",
     s3_key:       "00000000-...000a/0199aaaa-...0001/0199bbbb-...0002/0-0199cccc-...0003",
     status:       "pending"
   }

3. API → device
   200 {
     "chunk_id": "0199cccc-cccc-7000-8000-000000000003",
     "upload_url": "http://localhost:9000/er-audio-dev/<key>?X-Amz-Expires=900&...",
     "expires_in_secs": 900
   }

4. Device → S3/MinIO (the API is not on this hop)
   PUT <upload_url>
   Content-Type: audio/wav
   <raw WAV bytes>

5. Next sub-step, not S3
   POST /v1/audio/0199cccc-cccc-7000-8000-000000000003/complete
   → S4 verifies the object, marks it uploaded, and enqueues transcription.
```

### Implementation excerpt (as landed)

```rust
const AUDIO_UPLOAD_EXPIRY: Duration = Duration::from_secs(15 * 60);
const ALLOWED_AUDIO_TYPES: &[&str] = &["audio/wav", "audio/ogg", "audio/mp4", "audio/mpeg"];

async fn audio_upload_intent(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path((patient_id, encounter_id)): Path<(Uuid, Uuid)>,   // both captures, one tuple
    Json(body): Json<er_api::AudioUploadRequest>,
) -> Result<Json<er_api::AudioUploadResponse>, ApiError> {
    if !ALLOWED_AUDIO_TYPES.contains(&body.content_type.as_str()) {
        return Err(ApiError::Validation("content_type_unsupported"));
    }

    // The DTO's u32 rejects negatives; this rejects values Postgres INT cannot hold.
    let chunk_index = i32::try_from(body.chunk_index)
        .map_err(|_| ApiError::Validation("chunk_index_too_large"))?;

    let repo = state.repo_for(&authed);
    ensure_patient_in_org(&repo, patient_id).await?;   // §C6 (step 5): the only data-access pattern

    // The key is UUIDs all the way down — org prefix first, so per-org lifecycle rules and
    // audits are prefix queries. No filename, no label, no PHI (§C5).
    let s3_key = format!("{}/{}/{}/{}-{}", authed.org_id, patient_id, encounter_id,
                         chunk_index, body.chunk_id);

    // Insert semantics, precisely (S0's constraints do the arbitration):
    //   fresh insert                          → proceed
    //   same chunk_id again (PK conflict)     → idempotent retry: fall through to a SELECT of
    //                                           the stored row and presign against ITS values —
    //                                           the answer comes from the ledger, not the request
    //   same (encounter, index), different id → 409 "chunk_index_taken"   (client bug, loud)
    //   second is_final for the encounter     → 409 "final_chunk_already_set"
    // sqlx surfaces which UNIQUE constraint fired via the database error's constraint name —
    // branch on idx_chunks_encounter_index vs idx_chunks_one_final vs the primary key.
    let row = match repo.insert_chunk(NewChunk {
        id: body.chunk_id,
        patient_id,
        encounter_id,
        chunk_index,
        is_final: body.is_final,
        content_type: &body.content_type,
        s3_key: &s3_key,
    }).await? {
        InsertChunkOutcome::Created(row) | InsertChunkOutcome::Retry(row) => row,
        InsertChunkOutcome::ChunkIndexTaken => return Err(ApiError::Conflict("chunk_index_taken")),
        InsertChunkOutcome::FinalChunkAlreadySet => return Err(ApiError::Conflict("final_chunk_already_set")),
        InsertChunkOutcome::ChunkIdMismatch => return Err(ApiError::Conflict("chunk_id_mismatch")),
    };

    // Sign the persisted authorization, never the possibly-divergent retry body.
    let config = PresigningConfig::expires_in(AUDIO_UPLOAD_EXPIRY)
        .map_err(|error| ApiError::Internal(anyhow::Error::new(error)))?;
    let presigned = state.s3.put_object()
        .bucket(state.audio.bucket.as_str())
        .key(row.s3_key.as_str())
        .content_type(row.content_type.as_str())
        .presigned(config)
        .await
        .map_err(|error| ApiError::Internal(anyhow::Error::new(error)))?;

    Ok(Json(er_api::AudioUploadResponse {
        chunk_id: row.id, upload_url: presigned.uri().to_string(),
        expires_in_secs: AUDIO_UPLOAD_EXPIRY.as_secs(),
    }))
}
```

Route registration joins the v1 block (inside the `route_layer` fence, like everything private):

```rust
.route("/v1/patients/{id}/encounters/{eid}/audio", post(audio_upload_intent))
```

**Automated gate now implemented:** `audio_upload_gate.rs` proves the URL contains the bucket and
UUID-only key, the signed expiry is 900 seconds, a retry keeps one row, each conflict returns its
specified 409, invalid MIME/index inputs write nothing, and another org gets the same 404 as a
missing patient.

**Manual data-plane check:** a bare `curl -T file.wav "<url>"` (no Authorization header at all)
lands the object in MinIO when it also sends `Content-Type: audio/wav`. E4 gives the full command;
S9's real-MinIO gate keeps this data-plane leg separate from the fast handler suite.

---

## S4 — Completion + enqueue: `POST /v1/audio/{chunk_id}/complete` (+ status read)

**Where:** `er-server/src/routes.rs` (`audio_complete`, `audio_status`, and their two helpers
`verify_chunk_object` / `chunk_view`), new `er-server/src/queue.rs`, one line in
`er-server/src/lib.rs`, new fixtures in `er-server/tests/common/mod.rs`, and the new
`er-server/tests/audio_complete_gate.rs`.

**What it accomplishes:** the moment the pipeline stops being synchronous. The device says "the
bytes are up"; the server **verifies that claim against object storage**, moves the ledger row
`pending → uploaded`, drops a `TranscribeChunk` job on the queue — and answers `200` without
waiting a single second for transcription. Plus the small read the CLI's ticker lives on:
`GET /v1/audio/{chunk_id}` → `ChunkView`.

S3 minted a permission. S4 is where an upload becomes **work the system owes itself**.

---

### Why it's needed

**1. Nothing else tells the API that the upload happened.** The whole point of §C1 is that the
bytes go device → S3 directly; the consequence is that the API is *not on that hop* and learns
nothing from it. Something has to close the loop. S3/MinIO can emit object-created event
notifications, but that path costs a notification configuration, a second delivery topology, and
a local story that doesn't work — ElasticMQ cannot receive MinIO's notifications, so dev and prod
would stop being the same pipeline (§C6's whole premise). An explicit completion call keeps one
protocol style: the device drives, the same way it drives events, snapshots, and shifts (D6.10).

**2. The client's word is not evidence.** A device can call complete without uploading (a bug),
or crash mid-`PUT` and leave a zero-byte object. Accepting either at face value converts a
client mistake into a *pipeline* mistake: a job enters the queue, a worker fetches nothing,
fails, and gets redelivered twice more before the DLQ files a corpse whose autopsy reads "the
audio was never there." `HeadObject` is a metadata-only read — no body transfer, no PHI in the
API process — and it turns three wasted worker attempts into one honest `409` at the door.

That verification has to distinguish two failures that arrive wearing the same clothes:

| What actually happened | What the caller is told | Why the distinction matters |
|---|---|---|
| The object is not in the bucket (`NotFound`) | `409 chunk_not_uploaded` | Actionable: re-`PUT`, then re-complete. The intent endpoint is idempotent, so a fresh URL is one round trip away. |
| Object storage is unreachable, misconfigured, or denying us | `500 internal` | Our fault. Telling a device "you didn't upload" when the truth is "we cannot see our own bucket" sends it into a retry loop against a problem it cannot fix. |

The guide's original sketch mapped *every* `HeadObject` error to `409`. The landed code branches
on `is_not_found()` first (D6.18) — a one-line difference that decides whether a MinIO outage
looks like a fleet of broken clients or like an outage.

**3. The queue is what makes the request cheap and the work durable.** Transcription takes
seconds to minutes. A handler that awaited Deepgram would hold an HTTP connection open across
network weather, tie a request slot to a third party's latency, and lose the job outright if
either side restarted. §C2's trade is to convert *"do this now, while I wait"* into *"this must
get done"*: the handler's only obligation is to record the debt durably — a row that says
`uploaded` plus a message on `stt-jobs` — and return. Everything after that is the worker's
problem, and the worker can crash freely, because an SQS lease that is never deleted simply
expires and the message comes back.

**4. Ordering inside the handler is load-bearing: verify → mark → enqueue.** Two writes that
cannot be made atomic (Postgres and SQS) means one of them goes first, and the choice decides
which inconsistency is survivable:

```
mark, then enqueue   →  worst case: row says 'uploaded', no message.
   (chosen)             The client's retry re-verifies, re-marks (a no-op — the UPDATE is
                        guarded on status = 'pending'), and re-sends. Recovers by itself.
                        Cost: a duplicate message, which §C2 already forced the worker to shrug at.

enqueue, then mark    →  worst case: a job pointing at a row that still says 'pending'.
   (rejected)           The worker is now the only thing that can repair a state the API
                        broke, and it must special-case a status it should never see.
```

Both leave a gap; only one of them is closed by the retry the client was going to send anyway.

**5. The status read exists so a device never has to guess.** Between "the bytes are up" and
"the transcript is on the note" sits an unbounded wait on a third-party API. `GET
/v1/audio/{chunk_id}` makes that interval observable — one org-scoped row lookup, no S3 call, no
queue traffic — and returns the *same* `ChunkView` the completion ack returned, so a client has
one shape to learn and one shape to render. The poll loop's stop condition is
`chunk_status::is_terminal`, the same function the worker's assembly gate uses (§C3), so the two
sides cannot drift apart about what "finished" means.

**6. What the status read deliberately does *not* return is the point.** `ChunkRow` holds
`org_id`, `s3_key`, and the per-chunk `transcript`; `ChunkView` holds none of them. That is not
tidiness, it is three separate refusals: tenancy is not echoed back to a device that already
authenticated as one org, the raw key is withheld because the valet key exists precisely so
nobody builds their own object requests (§C1), and per-chunk text is withheld because clinical
content has exactly **one** road to the device — an assembled, index-ordered `TranscriptReady`
event on the Step 5 cursor (§C3/§C4). A second, fragmentary path to the same content would be
two sources of truth for the one artifact the entire step exists to produce.

---

### Where it fits in the system design

Step 6 has three planes, and S4 is the only sub-step that touches all three:

```text
CONTROL PLANE — small JSON, policy, tenancy. Every arrow here is authenticated and org-scoped.

  ① DEVICE ──POST …/encounters/{eid}/audio──▶ audio_upload_intent (S3)
                    │                              │ insert audio_chunks, status='pending' ──▶ Postgres
    DEVICE ◀────────┴─ 200 AudioUploadResponse (presigned PUT, 900s) ──┘

  ③ DEVICE ──POST /v1/audio/{chunk_id}/complete──▶ audio_complete (S4)
                    │   1. chunk_row(chunk_id)            org-scoped read       ──▶ Postgres
                    │   2. HeadObject(bucket, s3_key)     metadata only         ──▶ S3 / MinIO
                    │   3. mark_chunk_uploaded            'pending'→'uploaded'  ──▶ Postgres
                    │   4. send_job(TranscribeChunk)      durable hand-off      ──▶ SQS stt-jobs
    DEVICE ◀────────┴─ 200 ChunkView {"status":"uploaded"}        ◀── THE REQUEST ENDS HERE

  ⑤ DEVICE ──GET /v1/audio/{chunk_id}──▶ audio_status (S4) ──▶ Postgres ──▶ 200 ChunkView
             (polled every ~2s until chunk_status::is_terminal — no S3 call, no queue traffic)

DATA PLANE — the audio itself. The API process is not on this hop at all.

  ② DEVICE ══PUT <presigned url>· Content-Type: audio/wav · no Authorization header══▶ S3 / MinIO
                                        key = {org}/{patient}/{encounter}/{index}-{chunk}

WORK PLANE — no device attached. Everything below happens after that HTTP call is over.

  ⑥ SQS stt-jobs ──▶ er-worker (S7)      lease 300s · 3 strikes → stt-jobs-dlq (§C2)
         │  GetObject ──▶ SpeechToText ──▶ per-chunk transcript written onto the chunk row
         └  every index 0..=final terminal? ──▶ assemble in index order (§C3)
                                           ──▶ append TranscriptReady, UUIDv5 event id (§C4)

  ⑦ DEVICE ◀── GET /v1/patients/{id}/events?since=N ◀── events table   (Step 5 cursor, unchanged)
```

Read hop ③ step 4 twice: **that arrow is the end of the request.** The client's HTTP call is
over before any transcription starts, and everything under WORK PLANE happens with no device
attached. That is what "the first pipeline that runs without a device" means in practice, and
S4 — the four lines that record a row and drop a message — is the hinge where it becomes true.
Note also which plane the *result* comes back on: not this one. The audio API's job finishes at
⑤; the transcript returns at ⑦ through the Step 5 cursor, which is why Step 6 adds no sync
machinery at all.

| Layer | S4 uses | Responsibility |
|---|---|---|
| `er-api` | `ChunkView`, `chunk_status::is_terminal` | The one wire shape for both the ack and the poll; the shared definition of "finished" |
| `er-server::routes` | `audio_complete`, `audio_status` | Tenancy via the ledger, verification, transition, enqueue, and the row → wire projection |
| `er-server::queue` | `Job`, `send_job` | The producer half of the job contract the S7 worker consumes |
| `er-server::repository` | `chunk_row`, `mark_chunk_uploaded` | Org-scoped read; forward-only status transition guarded in SQL |
| `AppState` / `aws-sdk-s3` | `head_object` | Metadata-only witness that the bytes exist |
| `AppState` / `aws-sdk-sqs` | `send_message` | Durable hand-off; the API's last involvement with this chunk |

**Why `queue.rs` is its own module rather than three lines inside the handler.** It is a wire
contract between two *separately deployed* programs — one image, two ECS services (§6 of
`phase4.md`) — exactly like `er-api` is a wire contract between the server and the device. Both
halves compile against the same enum, so a job the API can send is a job the worker can decode,
and a rename is a compile error rather than a message that sits in a queue nobody can parse. The
enum is **internally tagged** (`{"kind":"TranscribeChunk", …}`) so Step 7's `GenerateMdm` joins
without a protocol change, and so a worker that predates a new variant fails loudly on an unknown
tag instead of silently mis-decoding it as one it knows. And like every other message in this
step, a job body is PHI-free by construction: opaque identifiers only, so a DLQ dump or an SQS
console exposes nothing clinical (§C5).

**The routes sit at `/v1/audio/{chunk_id}`, not under `/v1/patients/{id}/…`.** The chunk id is
globally unique and client-stamped, the device holds it from the moment it asked for the upload,
and the row itself carries the org — so the scoping the patient prefix would provide is already
in the lookup. `chunk_row` is `WHERE id = $1 AND org_id = $2`: another org's chunk and a chunk
that never existed are the same `404`, no existence oracle, the Step 5 §C6 rule applied to a new
resource. No separate patient guard runs here, because `audio_upload_intent` already proved
ownership when it wrote the row — the ledger row *is* the authorization record.

---

### What the implementation does

`audio_complete`, in order:

1. **Load the ledger row, org-scoped.** `repo.chunk_row(chunk_id)`; `None` → `404`. This is
   simultaneously the existence check and the tenancy check.
2. **Witness the bytes.** `HeadObject` on `state.audio.bucket` + the row's stored `s3_key`.
   `NotFound` → `409 chunk_not_uploaded`; any other SDK error → `500` with the cause in the log
   and nothing in the response body.
3. **Reject the empty object.** `content_length() <= 0` → `409 chunk_empty`. A truncated upload
   leaves a real object holding nothing; transcribing it would burn three worker attempts to
   learn one fact.
4. **Transition, forward-only.** `mark_chunk_uploaded` is `UPDATE … WHERE status = 'pending'`,
   and returns the current row when the guard doesn't match — so a late duplicate completion can
   never drag a `transcribing`, `done`, or `failed` chunk backwards. The database is the referee
   for transitions, exactly as S0 designed it; the handler only reads the verdict.
5. **Skip the enqueue for terminal chunks.** If the row is already `done` or `failed`, log and
   return: a job for finished work is one the worker can only no-op on, and every wasted
   delivery is noise in the DLQ alarm Step 9 builds (D6.19). The guard is deliberately
   `is_terminal`, **not** "only when the row actually transitioned" — the marked-but-not-enqueued
   failure in *Why #4* must still recover, and it only does if an already-`uploaded` row can be
   re-enqueued.
6. **Enqueue.** `queue::send_job(&state.sqs, &state.audio.stt_queue_url, &Job::TranscribeChunk { chunk_id })`.
   A send failure is a `500`; the client retries; §C2 absorbs the duplicate.
7. **Answer with the ledger.** `chunk_view(&row)` — the projection, not the row.

`audio_status` is steps 1 and 7 with nothing in between.

`chunk_view` widens `chunk_index` from the column's `i32` back to the wire's `u32` with a
*checked* conversion. Every index in the table entered through `audio_upload_intent`, which takes
a `u32` and range-checks it into `INT`, so the conversion cannot fail through the API — which is
exactly why a failure deserves a `500` rather than a saturating cast. A negative index would mean
the ledger was written around the API, and the honest answer to a corrupt row is an error, not a
plausible-looking `0`.

**What changed outside `routes.rs`:** `lib.rs` gains `pub mod queue;`; `tests/common/mod.rs`
gains the real-infrastructure fixtures (`AudioFixture`, `ensure_test_audio_infra`,
`test_state_with_audio`, `drain_jobs`, `tiny_wav`) that S7's `worker_gate.rs` will reuse; and the
workspace `.sqlx` offline cache was regenerated. It had not been refreshed since Step 3, so
**every** compile-time `query!`/`query_as!` added since — the Step 4/5 patients, clinicians and
shifts queries as well as S0's `insert_chunk` — was missing from it, and `cargo build` without a
`DATABASE_URL` (i.e. the Docker image build, which sets none) had been failing that whole time.
Nothing else noticed, because every test and every local build runs *with* a `DATABASE_URL`.
`cargo sqlx prepare --workspace -- --all-targets` took the cache from 8 entries to 19; the delta
belongs with this commit, and E1 now names the command that actually maintains it.

---

### Example data flow: one chunk, from claim to queued job

Real values from the E4 walkthrough performed against the live dev stack. Org
`00000000-…-000000000001`, patient `1f3a7726-…`, encounter `79ff2d0b-…`, chunk `e54c922c-…`.

```text
── PRECONDITION (S3, already done) ───────────────────────────────────────────────────────────
   audio_chunks row: status='pending'
   s3_key = "00000000-…0001/1f3a7726-…/79ff2d0b-…/0-e54c922c-…"
   The device holds a presigned PUT URL for that exact key, valid 900s.

── THE MISTAKE THE ENDPOINT EXISTS TO CATCH ──────────────────────────────────────────────────
   POST /v1/audio/e54c922c-…/complete          (before any PUT)
   Authorization: Bearer <jwt>
        │
        ├─ chunk_row → found, org matches
        ├─ HeadObject er-audio-dev/00000000-…/0-e54c922c-…  →  404 NotFound
        ▼
   409 {"error":"chunk_not_uploaded"}
   Ledger unchanged (still 'pending'). Queue untouched. Nothing to clean up.

── THE DATA PLANE (the API is not on this hop) ───────────────────────────────────────────────
   PUT http://localhost:9000/er-audio-dev/…/0-e54c922c-…?X-Amz-Signature=…
   Content-Type: audio/wav            ← must match the signed header byte-for-byte (§C1)
   <44-byte RIFF header + samples>    ← no Authorization header: the URL is the authorization
        ▼
   200. MinIO now holds the object.

── COMPLETION ────────────────────────────────────────────────────────────────────────────────
   POST /v1/audio/e54c922c-…/complete
   Authorization: Bearer <jwt>        ← no body at all: the chunk id in the path is the request
        │
        │ 1. chunk_row(e54c922c-…)                    org-scoped read     → row (status 'pending')
        │ 2. HeadObject(bucket, row.s3_key)           metadata only       → 200, content-length 80
        │ 3. content_length > 0                                           → not empty
        │ 4. UPDATE audio_chunks SET status='uploaded'
        │      WHERE id=$1 AND org_id=$2 AND status='pending'             → row (status 'uploaded')
        │ 5. is_terminal("uploaded") == false                             → proceed
        │ 6. SendMessage → stt-jobs
        │      {"kind":"TranscribeChunk","chunk_id":"e54c922c-…"}         ← verbatim, from the queue
        ▼
   200 {
     "chunk_id":     "e54c922c-5ea8-45a8-ac69-a0498f0f26a9",
     "encounter_id": "79ff2d0b-d679-489f-90eb-f18d500a88c3",
     "chunk_index":  0,
     "is_final":     true,
     "status":       "uploaded",
     "duration_ms":  null,          ← no worker has run yet
     "error":        null
   }
   Note what is absent: no org_id, no s3_key, no transcript. Not filtered — never fields.

── THE POLL LOOP (S8 renders this; the shape never changes) ──────────────────────────────────
   GET /v1/audio/e54c922c-…            t+0s   {"status":"uploaded",     "duration_ms":null }
                                       t+2s   {"status":"transcribing", "duration_ms":null }
                                       t+6s   {"status":"done",         "duration_ms":42680}
   Stop condition: chunk_status::is_terminal(status) — the same function the worker's
   assembly gate uses, so "finished" cannot mean two different things.

   Unhappy path, same shape:           t+9s   {"status":"failed", "error":"audio unavailable"}

── WHAT S4 HANDED OFF (S7 picks it up here) ──────────────────────────────────────────────────
   The message sits on stt-jobs with a 300s visibility lease and 3 strikes to the DLQ. The
   worker will GetObject → transcribe → write the transcript to THIS row → and, once every
   index 0..=final is terminal, assemble and append TranscriptReady with a deterministic
   UUIDv5 event id (§C4). The device learns none of that from the audio API: it learns it
   from GET /v1/patients/{id}/events?since=N, the Step 5 cursor, unchanged.
```

Three idempotency behaviours worth watching, because they are the ones a demo never shows:

| Repeat | What happens | Why |
|---|---|---|
| Complete twice while `uploaded` | Two `200`s, one row, **two** queue messages | At-least-once by design. §C2 made the worker idempotent so the API never has to be exactly-once. |
| Complete after the worker finished | `200` with `"status":"done"`, **no** new message | The `UPDATE` guard refuses to move a terminal row, and `is_terminal` skips the enqueue (D6.19). |
| Complete a chunk from another org | `404`, ledger unchanged, queue empty | `chunk_row` is org-scoped; missing and other-org are indistinguishable. |

---

### Implementation excerpt (as landed)

```rust
// queue.rs — the producer half of the job contract (the S7 worker is the consumer).
// Internally tagged so Step 7's GenerateMdm joins without a protocol change, and so a
// worker that predates a new variant rejects it loudly instead of mis-decoding it.
// PHI-free by construction: opaque identifiers only (§C5).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind")]
pub enum Job {
    TranscribeChunk { chunk_id: Uuid },
}

pub async fn send_job(sqs: &aws_sdk_sqs::Client, queue_url: &str, job: &Job) -> anyhow::Result<()> {
    let body = serde_json::to_string(job).context("serialize background job")?;
    sqs.send_message().queue_url(queue_url).message_body(body).send().await
        .with_context(|| format!("failed to enqueue job on {queue_url}"))?;
    Ok(())
}
```

```rust
// routes.rs — completion. Order is load-bearing: verify, mark, then enqueue.
async fn audio_complete(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(chunk_id): Path<Uuid>,          // no body: the path IS the request
) -> Result<Json<er_api::ChunkView>, ApiError> {
    let repo = state.repo_for(&authed);
    // The ledger row is the tenancy check: chunk_row is org-scoped, so another org's
    // chunk and a chunk that never existed are the same 404. The patient guard already
    // ran in S3 — this row's existence IS the record that it passed.
    let row = repo.chunk_row(chunk_id).await?.ok_or(ApiError::NotFound)?;

    verify_chunk_object(&state, &row).await?;

    // pending → uploaded, forward-only. A later state is returned unchanged, so a late
    // duplicate cannot reopen a chunk the worker already finished.
    let row = repo.mark_chunk_uploaded(chunk_id).await?.ok_or(ApiError::NotFound)?;

    // Finished work is not re-queued (an optimization, not the correctness mechanism —
    // the worker stays idempotent regardless). Deliberately NOT "only on transition":
    // the marked-but-not-enqueued case must still be able to recover.
    if er_api::chunk_status::is_terminal(&row.status) {
        tracing::info!(chunk_id = %row.id, status = %row.status,
                       "completion re-confirmed for an already-terminal audio chunk; not re-queued");
        return Ok(Json(chunk_view(&row)?));
    }

    queue::send_job(&state.sqs, &state.audio.stt_queue_url,
                    &queue::Job::TranscribeChunk { chunk_id }).await.map_err(ApiError::Internal)?;

    // Identifiers and state only — never the key, never the presigned URL, never content.
    tracing::info!(chunk_id = %row.id, encounter_id = %row.encounter_id,
                   chunk_index = row.chunk_index, is_final = row.is_final,
                   "audio chunk queued for transcription");

    Ok(Json(chunk_view(&row)?))
}

/// HeadObject is metadata-only: no body transfer, no PHI in the API process.
async fn verify_chunk_object(state: &AppState, row: &ChunkRow) -> Result<(), ApiError> {
    let head = state.s3.head_object()
        .bucket(state.audio.bucket.as_str())
        .key(row.s3_key.as_str())
        .send().await
        .map_err(|error| {
            // "The object is absent" is the caller's problem; "object storage is
            // unreachable or denying us" is ours. Reporting the second as the first
            // sends a healthy device into a retry loop against a problem it cannot fix.
            if error.as_service_error().is_some_and(|service| service.is_not_found()) {
                ApiError::Conflict("chunk_not_uploaded")
            } else {
                ApiError::Internal(anyhow::Error::new(error).context("head_object on an audio chunk"))
            }
        })?;

    // A truncated upload leaves an object that exists and holds nothing.
    if head.content_length().unwrap_or(0) <= 0 {
        return Err(ApiError::Conflict("chunk_empty"));
    }
    Ok(())
}

/// Storage shape → wire shape. org_id, s3_key and transcript stop here (§C1/§C5).
/// Lives in routes.rs because er-api cannot depend on er-server: arrows point inward.
fn chunk_view(row: &ChunkRow) -> Result<er_api::ChunkView, ApiError> {
    // Provably safe through the API (S3 accepted a u32 and range-checked it into INT),
    // which is exactly why a failure is a 500: a negative index means the ledger was
    // written around the API, and a saturating cast would hide that behind a plausible 0.
    let chunk_index = u32::try_from(row.chunk_index).map_err(|_| {
        ApiError::Internal(anyhow::anyhow!("audio chunk {} has a negative index", row.id))
    })?;
    Ok(er_api::ChunkView { chunk_id: row.id, encounter_id: row.encounter_id, chunk_index,
        is_final: row.is_final, status: row.status.clone(),
        duration_ms: row.duration_ms, error: row.error.clone() })
}
```

Route registration joins the v1 block, inside the `route_layer` auth fence:

```rust
// Chunk ids are globally unique and the row carries its own org, so these two live at
// the root rather than under /v1/patients/{id}: the device holds the chunk id it
// stamped, and the ledger lookup does the scoping.
.route("/v1/audio/{chunk_id}/complete", post(audio_complete))
.route("/v1/audio/{chunk_id}", get(audio_status))
```

---

### Automated gate now implemented

`crates/er-server/tests/audio_complete_gate.rs` — five cases, and the first suite in the repo
that crosses the data plane: it `PUT`s real bytes through the presigned URL into MinIO, which
also proves S3's signing works for real rather than merely parsing as a URL.

| Test | What it pins |
|---|---|
| `complete_after_put_marks_uploaded_and_enqueues_one_job` | 200 + `status:"uploaded"`, DB row `uploaded`, **exactly one** message whose body is `{"kind":"TranscribeChunk","chunk_id":…}`, and no `org_id`/`s3_key`/`transcript` key anywhere in the response |
| `completion_without_bytes_is_409_and_enqueues_nothing` | Both rejection shapes — never uploaded → `chunk_not_uploaded`; uploaded-but-empty → `chunk_empty`; rows stay `pending`, queue stays empty |
| `repeated_completion_is_idempotent_and_finished_chunks_are_not_requeued` | Two completions → two messages (at-least-once, stated as a test); after the worker's transitions land `done`, a third completion returns `done` with its `duration_ms` and enqueues nothing |
| `status_read_tracks_the_ledger_without_exposing_transcripts` | The full ticker `pending → uploaded → transcribing → done`, `is_terminal` agreeing at each step, `duration_ms` surfacing, the `failed` shape carrying `error`, a stored transcript never reaching the wire, and `404` for an unknown id |
| `completion_and_status_are_org_scoped` | Org B gets `404` from both routes, changes no row, enqueues nothing; org A is unaffected |

Isolation is by **name**, not by container: `common::ensure_test_audio_infra()` creates
`er-audio-test-<uuid>` and `stt-jobs-test-<uuid>` per test — the S3/SQS analog of what
`#[sqlx::test]` does with databases — so the suite runs in parallel and one test's queue traffic
can never be counted by another. `drain_jobs()` receives *and deletes*, because a
received-but-undeleted message reappears when its lease expires (§C2) and would turn "one job was
enqueued" into a race. `queue.rs` also carries two unit tests that pin the message JSON and prove
an unknown `kind` fails to decode.

**Mutation checks (each bites exactly one test):**

| Mutation | Test that fails |
|---|---|
| Delete the `verify_chunk_object` call | `completion_without_bytes_is_409_and_enqueues_nothing` |
| Enqueue unconditionally (drop the `is_terminal` guard) | `repeated_completion_is_idempotent_and_finished_chunks_are_not_requeued` |
| Swap the order to mark-then-verify | `completion_without_bytes_is_409_and_enqueues_nothing` (the row moves to `uploaded` on a rejected claim) |
| Look the chunk up across every org | `completion_and_status_are_org_scoped` |

**Done when — and confirmed:** complete-after-`PUT` returns `status:"uploaded"` with exactly one
JSON job on the queue (asserted by receiving it); complete *without* a `PUT` is `409` and
enqueues nothing; double-complete is idempotent; both routes are org-scoped `404`s across
tenants. `cargo test --workspace` is green at **178 tests** with the compose stack up. Verified
by hand against the live dev stack as well (E4 steps 1–4): the real bootstrap path, the real
`er-audio-dev` bucket, the real `stt-jobs` queue — the message body read back off ElasticMQ was
`{"kind":"TranscribeChunk","chunk_id":"e54c922c-…"}`, and the object landed in MinIO under its
UUID-only key.

---

## S5 — The `SpeechToText` seam in `er-pipeline`

**Where:** new `crates/er-pipeline/src/speech_to_text.rs`, one block in
`er-pipeline/src/lib.rs`, and `er-pipeline/Cargo.toml` (the `cloud-stt` feature scaffold plus a
`tokio` dev-dependency — the feature's one implementation arrives in S6).

**What it accomplishes:** the async cloud-STT trait (§C8), its deterministic mock, and the
dispatch enum the worker boots into. Nothing here transcribes anything and nothing here touches
a network; what lands is the *shape* of the call S7 will make, declared before the vendor exists
so that the shape is decided by the caller rather than by Deepgram's URL.

S4 ended with a job sitting on a queue. S5 is the outline of the thing that job will eventually
call — the seam, drawn first, with a working stand-in behind it.

---

### Why it's needed

**1. Whoever is written first defines the interface, and it should not be the vendor.** S7's
worker calls exactly one line of this crate:

```rust
let result = ctx.stt.transcribe(&bytes, &row.content_type).await?;
```

Everything the worker knows about speech-to-text is in that signature: give it the bytes it
fetched and the MIME type the ledger recorded, get a `TranscriptResult` back. Write `deepgram.rs`
first instead and the signature grows a Deepgram shape — a model name, a `diarize` flag, a
`serde_json::Value` — and then the "swap Transcribe Medical in if procurement stalls" story that
`phase4-implementation-guide.md` §6.4 is counting on stops being a swap and becomes a rewrite of
every caller. The seam is the deliverable. Deepgram is one implementation of it, and S6 is
allowed to be the *only* file in the repo that knows the word "Deepgram".

**2. Without a mock, the worker's first test would also be its first network call.** CI has no
`DEEPGRAM_API_KEY`, no vendor account, and (by design in this repo — the `spike_summarizer`
precedent) no outbound network in the automated suite. Every §C2/§C3/§C4 obligation S9 has to
mechanize — duplicate delivery, out-of-order assembly, three strikes into the DLQ, replay from
sequence zero — is a property of the *worker*, not of the transcriber. `MockSpeechToText` is what
lets those be tested at full speed, offline, and deterministically. It is also what D6.12 relies
on at runtime: a dev machine with no key still runs the entire pipeline end to end, minus one
HTTP hop, and says so loudly in the log.

**3. Echo mode is the only thing that can prove *attribution*.** This is the argument that
justifies a mode that otherwise sounds like a joke. A canned transcriber can prove that *a*
transcript arrived and landed on the right note. It cannot prove that chunk 1's audio became
chunk 1's words, at position 1 of the assembled string — because with a canned string every
chunk's transcript is identical, so index order, out-of-order arrival, and gap markers are all
invisible. Echo makes the output a *function of the input*, which turns §C3's contract into an
exact-equality assertion:

```
upload  index 2 → tiny_wav(b"segment two.")     (uploaded FIRST, out of order)
upload  index 0 → tiny_wav(b"segment zero.")
upload  index 1 → tiny_wav(b"segment one.")     is_final on index 2

assert  transcript == "segment zero.\n\nsegment one.\n\nsegment two."
```

That single `assert_eq!` fails if assembly sorts by arrival time, by `created_at`, by chunk id,
or by anything other than `chunk_index` — and it is unwritable without a transcriber that echoes.
The mock is not a placeholder for the real thing; it is a measuring instrument the real thing
cannot replace.

**4. One trait would have to lie to one of its two callers.** The full argument is §C8 and the
decision is D6.1; the short version is that `Transcriber` and `SpeechToText` differ in *call
shape*, not merely in implementation. `Transcriber` is synchronous and eats raw PCM samples
because its future implementor is whisper-rs on an iPhone with no runtime and no container
parser. `SpeechToText` is asynchronous and eats a container file with its MIME type because it is
an HTTP request to a vendor that sniffs formats. Merging them forces either an `async` device
trait — rippling through `EncounterDriver`, `ShiftManager`, and tests in four crates for no
benefit — or a `block_on` inside a tokio worker, which is a deadlock waiting for a busy day.

**5. A fence nobody can see through is not a fence.** The `cloud-stt` feature exists so a Phase 5
iOS build of `er-pipeline` compiles no HTTP client at all. If the feature arrived in S6 *together*
with the thing it gates, there would never be a moment when you could run the check and know what
a pass meant. Declaring it in S5 — optional deps present, nothing behind them yet — makes
"`cargo tree -p er-pipeline` shows no reqwest" a statement about a fence you can still see
through, and it makes S6's job "put something behind the fence" instead of "build the fence and
hope".

**6. The dispatch enum is what keeps `WorkerCtx` a plain struct.** `SpeechToText` is RPITIT and
therefore not dyn-compatible, so `Box<dyn SpeechToText>` does not compile — that is not a style
preference, it is the language. Without `AppSpeechToText` the only remaining way to decide
"Deepgram if the key is set, mock if it isn't" is to make the worker generic: `WorkerCtx<S>`,
which infects `poll_once<S>`, `handle_transcribe_chunk<S>`, every test helper, and `main`. The
enum absorbs the runtime choice at exactly one place — boot — and hands everything downstream a
single concrete type, with static dispatch and no allocation. `AppSummarizer` solved this same
problem in Phase 3 for the same reason (D6.2), which is why this is a pattern here and not an
invention.

---

### Where it fits in the system design

S5 is the only sub-step of Step 6 that lands entirely *inside* the domain-facing crates. It adds
no route, no table, no message, and no network hop. What it adds is a boundary — and the useful
picture is where that boundary sits relative to the one that already exists:

```text
                              er-domain                  pure; no I/O, no sibling crates
                                  ▲
                                  │
                              er-pipeline                ◀── S5 lands here
                 ┌────────────────┴────────────────┐
      stt.rs (untouched)                  speech_to_text.rs (new)
      ─────────────────                   ────────────────────────
      Transcriber          sync           SpeechToText          async
      MockTranscriber                     MockSpeechToText      canned | echo
      whisper-rs (Phase 5)                AppSpeechToText       boot-time dispatch
                                          deepgram.rs (S6, behind `cloud-stt`)
                 ▲                                 ▲
                 │ generic  T: Transcriber         │ concrete  AppSpeechToText
                 │                                 │
            er-app                        er-server::worker      (dependency added in S7)
      EncounterDriver::stop               poll_once → handle_transcribe_chunk
                 │                                 │
                 ▼                                 ▼
      NoteEvent::TranscriptReady          NoteEvent::TranscriptReady
      (device-authored)                   (server-authored, deterministic id — §C4)
                 └────────────────┬────────────────┘
                                  ▼
                  one event stream, one meaning of "a transcript"
```

Two seams that never meet, converging on one event type and one `TranscriptResult`. That
convergence is deliberate: the *transport* of a transcript differs by world, but the **meaning**
of one does not, and duplicating `TranscriptResult` for the cloud would have been the first crack
in that.

Zoomed in, here is the call itself — the WORK PLANE from S4's diagram, with hop ⑥ opened up:

```text
WORK PLANE (no device attached) — the only place S5's trait is ever called

  SQS stt-jobs ──▶ er-worker::poll_once                                          (S7)
                        │  {"kind":"TranscribeChunk","chunk_id":"…"}
                        │
                        │  chunk_row(chunk_id)        ──▶ Postgres    s3_key, content_type, index
                        │  GetObject(bucket, s3_key)  ──▶ S3 / MinIO  the audio bytes, verbatim
                        ▼
        ╔═══════════════════════════════════════════════════╗
        ║  stt.transcribe(&bytes, &row.content_type).await  ║   ◀══ THE SEAM (S5)
        ╚═══════════════════════════════════════════════════╝
                        │                                 │
      AppSpeechToText::Mock                   AppSpeechToText::Deepgram    (S6, `cloud-stt`)
      no network · deterministic              POST api.deepgram.com/v1/listen  (§C7)
      canned string, or the audio's own       nova-3-medical · diarize · utterances
      payload bytes read as UTF-8             2 inner retries on 429/5xx
                        │                                 │
                        └────────────────┬────────────────┘
                                         ▼
                          PipelineResult<TranscriptResult>
                          { text, confidence, audio_duration_secs, … }
                                         │
                                         ▼
              audio_chunks row: transcript = text, duration_ms, status = 'done'
                                         │
                                         ▼
                    every index 0..=final terminal? ──▶ assemble (§C3) ──▶ TranscriptReady
```

Note what is *not* in that box: no bucket, no chunk id, no `org_id`, no patient. The trait takes
bytes and a MIME type and knows nothing about the system it serves — which is why swapping the
implementation is a one-line change at boot and why S6 can be a single file with one HTTP call in
it. It also means the seam carries PHI (audio is PHI you cannot regex — §C5) but carries no
*identifiers*: a transcriber cannot correlate what it hears with who said it, because it is never
told.

| Layer | What S5 adds | Who consumes it |
|---|---|---|
| `er_pipeline::speech_to_text::SpeechToText` | The async, container-shaped trait | `er-server::worker::handle_transcribe_chunk` (S7) — the only caller in the system |
| `…::MockSpeechToText` | Deterministic double: canned, or echoing its input | `worker_gate.rs` (S9); every CI and dev run without a `DEEPGRAM_API_KEY` (D6.12) |
| `…::AppSpeechToText` | Boot-time dispatch, statically dispatched | `bin/worker.rs` (S7) — chooses once at startup, then hands `WorkerCtx` one concrete type |
| `er_pipeline::stt::TranscriptResult` | **Reused, not duplicated** | Both seams; `EncounterDriver` already consumes it from the device side |
| `er-pipeline` `[features] cloud-stt` | The default-off cloud fence | S6's `deepgram.rs` — and nothing at all today, which is exactly the property being checked |

**Why the `Deepgram` variant is a comment and not code, for one step.** The outline sketched
`AppSpeechToText` with both arms. Naming `crate::deepgram::DeepgramTranscriber` before S6 writes
that module would break `cargo check -p er-pipeline --features cloud-stt` for the length of a
sub-step — and a feature flag that cannot be compiled is not a fence, it is a trap for whoever
runs `--all-features` next. So the *feature and its optional dependencies* land now (that is what
makes the fence checkable), the *variant* lands with the implementation it names, and the socket
is marked in place so S6 is a two-line diff there. A single-variant enum reads oddly for one step;
an uncompilable feature reads oddly forever.

**Why `er-server` still does not depend on `er-pipeline` after S5.** It doesn't need to yet — S5
has no server-side caller until `worker.rs` exists. S7 adds `er-pipeline = { workspace = true,
features = ["cloud-stt"] }` to `er-server/Cargo.toml`, and that line is the *only* place in the
workspace that turns the fence on. Every other consumer of `er-pipeline` (`er-app`, `er-cli`)
takes it default-off and therefore compiles no HTTP client through this crate — which is the
Phase 5 property, enforced by manifests rather than by memory.

---

### What the implementation does

`speech_to_text.rs`, in the order it reads:

1. **`SpeechToText`** — one method, `transcribe(&self, audio: &[u8], content_type: &str)`,
   returning `impl Future<Output = PipelineResult<TranscriptResult>> + Send`. RPITIT rather than
   `#[async_trait]` (D6.2). The `+ Send` bound is load-bearing: the worker awaits this from a
   task on a multi-threaded runtime, so a future that isn't `Send` would fail to compile a step
   later, in another crate, as an inscrutable auto-trait error.
2. **`MOCK_AUDIO_DURATION_SECS` / `CANNED_TRANSCRIPT`** — named constants rather than literals
   buried in the impl. The canned sentence is deliberately byte-identical to `MockTranscriber`'s,
   so a fixture that migrates from the device seam to the cloud seam keeps asserting the same
   string. The duration is a constant, not a measurement, because a test double's contract is
   determinism — and because a fixed non-zero value makes "the worker wrote the STT's duration
   onto the row" observable rather than indistinguishable from a default.
3. **`MockSpeechToText { echo: bool }`** — canned by default (`Default` = the safe mode),
   echoing when asked. Struct-literal construction (`MockSpeechToText { echo: true }`) is the
   documented form because it names the mode at the call site.
4. **One enforced precondition.** An empty or whitespace `content_type` is an error, not a
   shrug. Every chunk row carries a content type — S0 made the column `NOT NULL`, S3 validated it
   against an allowlist — so a caller arriving at the seam without one has dropped the ledger's
   value somewhere between the row and the vendor. Failing here surfaces that in a unit test
   instead of at the first real Deepgram call, which is the entire reason to have a strict mock
   rather than a permissive stub.
5. **`audio_payload`** — the RIFF walker that makes echo mode exact. For a RIFF/WAVE buffer it
   returns the contents of the `data` chunk; for anything else, the whole buffer. It walks the
   chunk list rather than assuming the canonical 44-byte prelude, because real encoders
   interleave `LIST`/`fact` chunks before `data`, and it clamps a declared length against the
   real buffer, because a truncated upload should read as bad audio and not as a panicking test
   harness.
6. **`AppSpeechToText`** — the dispatch enum, its `SpeechToText` impl forwarding per variant, and
   the marked S6 socket.
7. **Eight unit tests** covering both modes, all four `audio_payload` branches, the
   precondition, enum dispatch, and the `Send`ness of the returned future — that last one through
   a *generic* helper, because spawning a concrete mock's future proves nothing (see the gate
   below).

**What changed outside `speech_to_text.rs`:** `lib.rs` gains `pub mod speech_to_text;` and a
sentence naming the two seams; `Cargo.toml` gains the `cloud-stt` feature, its two optional
dependencies, and `tokio` as a **dev**-dependency (`#[tokio::test]` needs a runtime; a
dev-dependency is compiled for `cargo test` and nothing else, so the shipped graph is untouched —
the same reasoning as er-api's `serde_json` in D6.17). `stt.rs`, `audio.rs`, and `error.rs` are
byte-for-byte unchanged, which was a done-when clause and is worth stating as a fact: `git diff`
on those three paths is empty.

---

### Example data flow: 56 bytes through the seam, twice

Take the exact fixture S9's worker gate will upload for chunk index 1 —
`common::tiny_wav(b"segment one.")`. That is 56 bytes, and here they are:

```text
00000000  52 49 46 46 30 00 00 00 57 41 56 45 66 6d 74 20  |RIFF0...WAVEfmt |
00000010  10 00 00 00 01 00 01 00 80 3e 00 00 00 7d 00 00  |.........>...}..|
00000020  02 00 10 00 64 61 74 61 0c 00 00 00 73 65 67 6d  |....data....segm|
00000030  65 6e 74 20 6f 6e 65 2e                          |ent one.|
                                    └── 12 bytes of "audio" ──┘
```

**Hop 1 — the worker arrives at the seam.** `poll_once` has already decoded
`{"kind":"TranscribeChunk","chunk_id":"…"}`, read the chunk row (`s3_key`, `content_type =
"audio/wav"`, `chunk_index = 1`), flipped the row to `transcribing`, and pulled those 56 bytes
back out of MinIO with `GetObject`. It calls:

```rust
ctx.stt.transcribe(&bytes /* 56 */, "audio/wav").await
```

**Hop 2 — the precondition.** `"audio/wav"` is non-empty. (Had the worker passed `""` — a bug
where the row's value was lost — the call would end here with
`PipelineError::Transcription("no content type supplied for the audio")`, which S7 maps to a
strike, which after three becomes a DLQ message with a readable cause. Better than Deepgram's
`400`.)

**Hop 3 — `audio_payload` walks the container.** Echo mode only:

```text
len 56 ≥ 12,  bytes[0..4] == "RIFF",  bytes[8..12] == "WAVE"   → a container; walk the chunk list

  pos 12 :  id = "fmt "   len = 16   →  not `data`;  pos = 12 + 8 + 16 + (16 % 2) = 36
  pos 36 :  id = "data"   len = 12   →  body = 44
                                        end  = min(44 + 12, 56) = 56
                                        return &bytes[44..56]

  → b"segment one."
```

A real encoder's file would take one more hop through a `LIST` chunk at `pos 12` and land on
`data` at 36 + whatever; the walker does not care, which is why it walks instead of jumping to
offset 44.

**Hop 4 — the result.** Identical in shape to what `MockTranscriber` returns on the device side,
because it is the same struct:

```rust
TranscriptResult {
    text: "segment one.".into(),       // canned mode: "[mock transcript: 44 year old male …]"
    confidence: Some(0.95),
    audio_duration_secs: 30.0,
    processing_duration_secs: 0.0,
}
```

**Hop 5 — back in the worker (S7).** `text` is written to `audio_chunks.transcript`,
`audio_duration_secs * 1000.0` → `duration_ms = 30000`, `status = 'done'`. Every terminal chunk
then asks whether the encounter is complete; when index 2 (`is_final`) finishes, assembly joins
the `done` transcripts **in `chunk_index` order** and the note receives one server-authored
`TranscriptReady`:

```text
chunk 0  'done'  "segment zero."   ─┐
chunk 1  'done'  "segment one."     ├─▶  "segment zero.\n\nsegment one.\n\nsegment two."
chunk 2  'done'  "segment two."    ─┘         └── uploaded FIRST; index, not arrival, decides
```

That assertion is exact, and it is exact *because* the transcriber echoed. Swap the mock back to
canned and the same assembled string reads
`"[mock transcript…]\n\n[mock transcript…]\n\n[mock transcript…]"` — which passes whether the
chunks were ordered correctly or not.

**The same seam, under S6.** Nothing above the box changes:

| | `MockSpeechToText { echo: true }` | `DeepgramTranscriber` (S6) |
|---|---|---|
| Called as | `transcribe(&bytes, "audio/wav")` | *identical* |
| Does | walks the RIFF header off, reads the payload as UTF-8 | `POST /v1/listen?model=nova-3-medical&…`, parses the JSON (§C7) |
| Network | none | one HTTPS call, 2 inner retries on 429/5xx |
| Returns | `TranscriptResult` | *the same* `TranscriptResult` |
| Chosen by | no `DEEPGRAM_API_KEY` at boot (D6.12) | `DEEPGRAM_API_KEY` present |

The worker cannot tell which one it called, and never asks. That is the whole point of spending a
sub-step on a trait.

---

### Implementation excerpt (as landed)

```rust
// crates/er-pipeline/src/speech_to_text.rs
use crate::error::{PipelineError, PipelineResult};
use crate::stt::TranscriptResult;

pub trait SpeechToText: Send + Sync {
    /// `audio` is a whole container file — header and all, byte-for-byte what the
    /// device PUT to object storage. `content_type` is that file's MIME type, carried
    /// on the chunk row since the upload intent declared it (S3).
    fn transcribe(
        &self,
        audio: &[u8],
        content_type: &str,
    ) -> impl std::future::Future<Output = PipelineResult<TranscriptResult>> + Send;
}

pub struct MockSpeechToText { pub echo: bool }

impl SpeechToText for MockSpeechToText {
    async fn transcribe(&self, audio: &[u8], content_type: &str) -> PipelineResult<TranscriptResult> {
        // The one precondition the mock enforces: every chunk row has a content_type,
        // so a caller without one lost it between the ledger and the vendor.
        if content_type.trim().is_empty() {
            return Err(PipelineError::Transcription(
                "no content type supplied for the audio".into(),
            ));
        }
        let text = if self.echo {
            String::from_utf8_lossy(audio_payload(audio)).into_owned()
        } else {
            CANNED_TRANSCRIPT.to_string()
        };
        Ok(TranscriptResult { text, confidence: Some(0.95),
            audio_duration_secs: MOCK_AUDIO_DURATION_SECS, processing_duration_secs: 0.0 })
    }
}

/// RIFF/WAVE → the `data` chunk's contents; anything else → the whole buffer.
fn audio_payload(audio: &[u8]) -> &[u8] {
    if audio.len() < 12 || &audio[0..4] != b"RIFF" || &audio[8..12] != b"WAVE" {
        return audio;
    }
    let mut pos = 12;
    while pos + 8 <= audio.len() {
        let id = &audio[pos..pos + 4];
        let len = u32::from_le_bytes([audio[pos+4], audio[pos+5], audio[pos+6], audio[pos+7]]) as usize;
        let body = pos + 8;
        if id == b"data" {
            // Clamped: a truncated upload declares more than it carries, and a
            // panicking mock would report that as a harness bug.
            let end = body.saturating_add(len).min(audio.len());
            return audio.get(body..end).unwrap_or(&[]);
        }
        pos = body.saturating_add(len).saturating_add(len % 2);   // chunks are word-aligned
    }
    audio
}

pub enum AppSpeechToText {
    // ── S6 socket ───────────────────────────────────────────────────────────
    // #[cfg(feature = "cloud-stt")]
    // Deepgram(crate::deepgram::DeepgramTranscriber),
    //
    // The feature and its optional deps are already declared in Cargo.toml, so the
    // fence can be *proved* empty before anything hides behind it. The variant lands
    // with the implementation it names: a feature flag nobody can compile is not a
    // fence, it is a trap.
    Mock(MockSpeechToText),
}

impl SpeechToText for AppSpeechToText {
    async fn transcribe(&self, audio: &[u8], content_type: &str) -> PipelineResult<TranscriptResult> {
        match self {
            AppSpeechToText::Mock(m) => m.transcribe(audio, content_type).await,
        }
    }
}
```

```toml
# er-pipeline/Cargo.toml — the fence, scaffolded now, populated in S6.
[dependencies]
er-domain.workspace = true
thiserror.workspace = true
reqwest    = { workspace = true, optional = true }   # unused until S6 — that is the point
serde_json = { workspace = true, optional = true }

[features]
cloud-stt = ["dep:reqwest", "dep:serde_json"]

[dev-dependencies]
tokio.workspace = true   # #[tokio::test] only; never in the shipped graph
```

---

### Automated gate now implemented

Eight unit tests in `speech_to_text.rs` — in-crate, no network, no database, no compose stack,
which is what a crate this far inside the dependency graph should cost to test.

| Test | What it pins |
|---|---|
| `canned_mode_ignores_the_audio_and_reports_a_duration` | Canned mode returns `CANNED_TRANSCRIPT` regardless of input, with `confidence` and the *literal* `30.0` the worker turns into `duration_ms = 30000` |
| `echo_mode_returns_the_wav_payload_without_the_header` | `tiny_wav(b"segment zero.")` → exactly `"segment zero."` — no RIFF prelude, no padding. The assertion S9's exact-equality assembly test rests on |
| `echo_mode_walks_past_chunks_it_does_not_understand` | A `LIST` chunk ahead of `data` (legal RIFF, what real encoders emit) still yields the payload — the walker, not a hardcoded offset 44 |
| `echo_mode_returns_the_whole_buffer_when_it_is_not_a_container` | Non-RIFF bytes pass through untouched, so the mock works for `audio/ogg` and `audio/mp4` fixtures too |
| `echo_mode_survives_a_data_chunk_that_lies_about_its_length` | A header declaring 100 bytes over a 5-byte payload clamps instead of panicking — bad audio reads as bad audio |
| `a_missing_content_type_is_rejected` | The precondition: `"  "` → `PipelineError::Transcription`, not a silent success |
| `app_dispatch_forwards_to_the_mock_arm` | `AppSpeechToText`'s own `SpeechToText` impl routes through to its variant (the `AppSummarizer` dispatch tests, one seam over) |
| `the_returned_future_is_send` | A `tokio::spawn` inside a helper **generic over `S: SpeechToText`** compiles — so dropping `+ Send` from the RPITIT bound fails *here*, in the crate that owns the trait, not two steps later in `er-server` |

**Mutation checks:**

| Mutation | Test that fails |
|---|---|
| Skip a fixed 44 bytes instead of walking the chunk list | `echo_mode_walks_past_chunks_it_does_not_understand` |
| Drop the `.min(audio.len())` clamp on the declared `data` length | `echo_mode_survives_a_data_chunk_that_lies_about_its_length` (panics) |
| Return `&[]` rather than the whole buffer for a non-RIFF input | `echo_mode_returns_the_whole_buffer_when_it_is_not_a_container` |
| Accept an empty `content_type` | `a_missing_content_type_is_rejected` |
| Set `MOCK_AUDIO_DURATION_SECS` to `0.0` | `canned_mode_ignores_the_audio_and_reports_a_duration` |
| Return `CANNED_TRANSCRIPT` from the `AppSpeechToText::Mock` arm | `app_dispatch_forwards_to_the_mock_arm` |
| Remove `+ Send` from the trait's future | `the_returned_future_is_send`, as `error: future cannot be sent between threads safely … required by a bound in tokio::spawn` — a compile error in this crate, which is the outcome being bought |
| Echo the buffer verbatim (delete the `audio_payload` call) | Four at once — `echo_mode_returns_the_wav_payload_without_the_header`, `…_walks_past_chunks_it_does_not_understand`, `…_survives_a_data_chunk_that_lies_about_its_length`, and `app_dispatch_forwards_to_the_mock_arm`. The only mutation here that bites a family rather than a single test, because those four all echo a WAV and so all depend on the one stripping rule. (`…_returns_the_whole_buffer_when_it_is_not_a_container` correctly survives: for a non-RIFF input, verbatim *is* the right answer) |

Running these mutations found two of the eight tests asserting less than this section claimed,
and both were repaired rather than re-described — which is the reason to run them at all:

- `canned_mode_…` compared `result.audio_duration_secs` against `MOCK_AUDIO_DURATION_SECS`, the
  constant it came from. Changing the constant changed both sides of the `assert_eq!` and the
  mutation sailed through. An assertion of a constant against itself is an assertion about
  nothing; it now pins the literal `30.0`, which is what the worker's `duration_ms` depends on.
- `the_returned_future_is_send` spawned the future of a *concrete* `AppSpeechToText`. That future
  is `Send` whether or not the trait promises anything, so the test compiled happily with the
  bound removed. Only code written against the trait actually depends on the bound, so the spawn
  now happens inside a generic `spawn_through_the_trait<S: SpeechToText>` — which is also the
  shape any `er-server::worker` helper takes the moment it is written against `SpeechToText`
  rather than against the enum.

**Done when — and confirmed:**

- `cargo check -p er-pipeline` (no features) compiles, and `cargo tree -p er-pipeline -e normal`
  shows **no reqwest** — the device fence holds, the same check `er-api` gets in Step 5 S9. (The
  tree does list `serde_json`, but transitively through `er-domain`, where it has always been;
  the claim this fence makes is about the HTTP client, and that claim is clean.)
- `cargo check -p er-pipeline --features cloud-stt` also compiles, so the flag is real rather
  than aspirational — it pulls `reqwest` in and nothing uses it yet.
- Unit tests cover both mock modes — eight of them, `cargo test -p er-pipeline` green.
- The `Transcriber`/`stt.rs` diff is empty, as are `audio.rs` and `error.rs`. The device seam did
  not move a byte to make room for the cloud one, which is the entire claim of §C8.
- `cargo test --workspace` is green at **186 tests** with the compose stack up (178 after S4,
  plus these eight).

---

## S6 — `DeepgramTranscriber` behind the `cloud-stt` feature

**Where:** new `crates/er-pipeline/src/deepgram.rs` (`#[cfg(feature = "cloud-stt")]`), one block
in `er-pipeline/src/lib.rs`, the marked S6 socket in `speech_to_text.rs` (the
`AppSpeechToText::Deepgram` variant), and one line in `er-pipeline/Cargo.toml`. The `cloud-stt`
feature and two of its three optional dependencies already exist — S5 built the fence; S6 is the
first thing to stand behind it (D6.21).

**What it accomplishes:** the one real `SpeechToText` implementation — §C7's request, its response
parsing, the speaker formatting, and the transient-retry policy — with the parsing split out as a
pure function so every interesting decision tests without a network, a key, or a vendor account.

S5 drew the seam and put a stand-in behind it. S6 puts the vendor there, and nothing above the
seam changes: the worker will call the same one line either way.

---

### Why it's needed

**1. This is where the audio leaves the building.** Every other sub-step of Step 6 moves bytes and
rows around inside our own trust boundary — a presigned PUT into our bucket, a job onto our queue,
a row in our database. `deepgram.rs` is the single place where a patient's recorded voice crosses
to a third party. That is a HIPAA-relevant boundary, an availability dependency, and a line item
on a bill, all at once. Concentrating it in one file with one HTTP call is not tidiness; it is
what makes the boundary *auditable* — "show me everywhere this system sends audio" has a
one-file answer, and §C5's controls are enforceable because there is exactly one call site to
enforce them at.

**2. The parse is where all the value is, and it must not need a vendor account to test.** The
HTTP call is ten lines of `reqwest` that nobody will ever get wrong twice. The interesting
questions live entirely in the response: *which of two transcript shapes is present, how do
speaker turns become text, and what counts as an answer at all?* Leave that inside the async
method and the only way to exercise it is a real key, a real network, and a real recording —
which means in practice it gets exercised for the first time by a real encounter. Split
`parse_deepgram_response` out as a pure `&Value → PipelineResult<TranscriptResult>` and all of it
becomes canned-JSON unit tests that run in 0.14 s with no `.env` at all. Twelve of S6's eighteen
tests exist only because of that split.

**3. Retry classification is a safety property, not an optimization.** There are two nested retry
loops around every chunk (§C2), and this file owns the inner one. Both directions of error are
expensive, and they are expensive in *different* ways:

```
retrying something that will never succeed   →  a 400 (bad audio) retried three times burns
                                                the visibility budget, delays the DLQ message,
                                                and hides a device bug behind a slow failure
not retrying something transient             →  a 429 during a busy shift becomes a failed chunk,
                                                a gap marker in a medical record, and a page —
                                                for a blip that a 500 ms sleep would have absorbed
```

So the rule is narrow and stated once: **429 and 5xx only**, plus transport failures where no
status ever arrived. Everything else fails immediately toward the SQS strike count, where the
outer loop — which absorbs worker deaths rather than network blips — takes over.

**4. The retry budget has to fit inside the queue's visibility timeout, or the queue duplicates
the work.** This is the constraint that changed a number from the original outline (D6.24). SQS
hands a message to one worker and hides it for `VisibilityTimeout`; if the work outlasts that
window, SQS assumes the worker died and hands the *same message* to a second one. Our queue is
created with a 300 s visibility timeout (`er-server/src/aws.rs`), so the whole job — object
fetch, transcription with all its retries, the row writes, assembly, the event append — must
finish inside 300 s or two workers race for the same chunk, and Deepgram bills for both. The
outline's suggested 300 s HTTP timeout is exactly the whole budget, leaving nothing:

```
outline:      3 attempts × 300 s + backoff  =  ~901 s   ▶  3× over the 300 s window
as landed:    3 attempts ×  60 s + 1.5 s    =   181.5 s  ▶  118.5 s of headroom
```

and a *timed-out* attempt is deliberately not retried, because it has already spent 60 s of that
budget and a request that could not finish in ten times the expected duration is not a blip.
There is a unit test that asserts this arithmetic, so raising either constant without raising the
queue attribute fails in CI rather than at 2 a.m.

**5. It is the swap point, and the promise is only credible if the file stays small.**
`phase4-implementation-guide.md` §6.4 is counting on "swap in AWS Transcribe Medical if Deepgram
procurement stalls" being a real option. What makes that a swap rather than a rewrite is that the
worker's entire knowledge of speech-to-text is `stt.transcribe(&bytes, &content_type).await` —
S5's contribution — and that everything Deepgram-shaped is confined to this one file. A second
vendor is a second file plus one `AppSpeechToText` arm plus one line at boot. Nothing in
`worker.rs`, `routes.rs`, the schema, or the wire types has an opinion about who transcribed.

**6. The fence finally has something behind it.** S5 declared `cloud-stt` and its optional
dependencies while nothing used them, precisely so `cargo tree -p er-pipeline -e normal` showing
no `reqwest` was a check you could see through. S6 is when that check starts meaning something:
there is now a real HTTP client, a real vendor URL, and a real API key in this crate, and the
default build still contains none of it. That is the Phase 5 property — an iOS build of
`er-pipeline` compiles no networking — enforced by a manifest rather than by remembering.

**7. PHI controls belong in the code path, not in a runbook.** §C5 lists what has to be true
before real patient audio flows. Three of those controls are implementable here and therefore
are: `mip_opt_out=true` on every request so the audio never enters Deepgram's Model Improvement
Program (D6.25); a request that carries audio bytes and model parameters and *no identifiers at
all* — no patient, no encounter, no chunk id, no org, no chief complaint, so the vendor cannot
correlate what it hears with anyone; and an API key that travels in a header rather than a URL,
with a hand-written `Debug` that redacts it, so it cannot leak through an error string or a proxy
log. The BAA and the retention lifecycle stay human obligations (E2, Step 8) — but a control that
can be code should not be a checkbox somebody has to remember.

---

### Where it fits in the system design

S6 fills in exactly one box of the WORK PLANE diagram S5 drew — the right-hand branch under the
seam — and adds no route, no table, no message, and no new caller:

```text
WORK PLANE (no device attached)

  SQS stt-jobs ──▶ er-worker::poll_once                                          (S7)
                        │  chunk_row(chunk_id)   ──▶ Postgres   s3_key, content_type, index
                        │  GetObject(…)          ──▶ S3/MinIO   the audio bytes, verbatim
                        ▼
        ╔═══════════════════════════════════════════════════╗
        ║  stt.transcribe(&bytes, &row.content_type).await  ║   ◀══ THE SEAM (S5)
        ╚═══════════════════════════════════════════════════╝
                        │                                 │
      AppSpeechToText::Mock                   AppSpeechToText::Deepgram   ◀══ S6 LANDS HERE
      (unchanged, S5)                                     │
                                    ┌───────────────────────────────────────────┐
                                    │  deepgram.rs — the whole outside world    │
                                    │                                           │
                                    │  send_once()  POST api.deepgram.com       │
                                    │       │       nova-3-medical, diarize,    │
                                    │       │       utterances, mip_opt_out     │
                                    │       ▼                                   │
                                    │  retry loop   429/5xx + transport → again │
                                    │       │       4xx/timeout/bad JSON → stop │
                                    │       ▼                                   │
                                    │  parse_deepgram_response(&Value)  ← pure  │
                                    └───────────────────────────────────────────┘
                        │                                 │
                        └────────────────┬────────────────┘
                                         ▼
                          PipelineResult<TranscriptResult>
                          { text, confidence, audio_duration_secs, processing_duration_secs }
```

**The two nested retry loops, drawn once.** This is the picture worth carrying: S6 owns the inner
box, S4's queue configuration owns the outer one, and they absorb different kinds of failure.

```text
┌─ OUTER LOOP — SQS, maxReceiveCount = 3 (S1/S4) ───────────────────────────────┐
│  absorbs: worker crashes, pod evictions, deploys, anything that kills the     │
│           process mid-job. Costs a full redelivery + a fresh object fetch.    │
│  message hidden for 300 s per delivery; 3rd failure ▶ DLQ (the morgue, §C2)   │
│                                                                              │
│   ┌─ INNER LOOP — DeepgramTranscriber, MAX_ATTEMPTS = 3 (S6) ─────────────┐  │
│   │  absorbs: rate limits, vendor 5xx, DNS/TLS/connection blips.          │  │
│   │  costs nothing but 500 ms — no redelivery, no re-fetch, same process. │  │
│   │                                                                       │  │
│   │    attempt 1 ──429──▶ sleep 500 ms ──▶ attempt 2 ──503──▶ sleep 1 s   │  │
│   │                                          ──▶ attempt 3 ──200──▶ Ok    │  │
│   │                                                                       │  │
│   │    attempt 1 ──400──▶ STOP. A bad request is bad in 500 ms too.       │  │
│   │    attempt 1 ──timeout(60 s)──▶ STOP. The budget is already spent.    │  │
│   └───────────────────────────────────────────────────────────────────────┘  │
│           │                                                                  │
│           └─ Err ▶ chunk row: status='failed', error=<cause> ▶ strike        │
└──────────────────────────────────────────────────────────────────────────────┘
                    worst case inside one delivery: 181.5 s  <  300 s visibility
```

Sizing the inner loop against the outer one is the whole reason those constants have doc comments
and a test. They are not independent knobs; they are one budget.

| Layer | What S6 adds | Who consumes it |
|---|---|---|
| `er_pipeline::deepgram::DeepgramTranscriber` | The real `SpeechToText`: one HTTPS call, one retry policy | `bin/worker.rs` at boot (S7), when `DEEPGRAM_API_KEY` is present |
| `…::parse_deepgram_response` (private) | Vendor JSON → `TranscriptResult`; the unit-testable heart | `transcribe`, and eight unit tests |
| `AppSpeechToText::Deepgram` | The second arm of the boot-time dispatch enum | `bin/worker.rs` (S7) — chooses once, hands `WorkerCtx` one concrete type |
| `er-pipeline` `cloud-stt` → `dep:tokio` | `tokio::time::sleep` for the backoff (D6.27) | The retry loop only; still optional, still off by default |
| *(nothing on the wire)* | No DTO, no route, no column, no migration | — |

**Who turns the fence on.** Still nobody, for one more sub-step — and that is the design working
as intended:

| Crate | Depends on `er-pipeline` | `cloud-stt` | Therefore compiles |
|---|---|---|---|
| `er-app` | yes | off | mocks only; no HTTP client |
| `er-cli` | via `er-app` | off | mocks only; no HTTP client |
| `er-server` | **not yet** — S7 adds it | S7 turns it on, and is the only line in the workspace that does | the real transcriber |
| Phase 5 iOS build | yes | off | the point of the fence |

**Where the API key comes from, and why not from here.** `ClaudeSummarizer::new()` reads
`ANTHROPIC_KEY` from the environment itself. `DeepgramTranscriber::new(api_key)` deliberately does
not (D6.26): `er-pipeline` is a library that must also compile for a phone, and reaching for
`std::env` inside it would put an environment-variable dependency in the one crate whose
selling point is having none. The server already owns the value —
`Config::deepgram_api_key: Option<String>`, read in S1 — and `optional_var` already normalises
`DEEPGRAM_API_KEY=` (blank) to `None`, so today's `.env` boots the worker into
`MockSpeechToText` exactly as D6.12 promises. The constructor still refuses a blank key as
defence in depth, because a caller that builds one directly should not discover the mistake as a
`401` three strikes deep in a DLQ message.

---

### What the implementation does

`deepgram.rs`, in the order it reads:

1. **A module doc that states the PHI posture** (§C5) as four structural claims: the request
   carries no identifiers, `mip_opt_out=true` rides on every call, the key is a header and the
   `Debug` impl redacts it, and errors carry vendor status codes rather than transcript text.
   `log identifiers, never content` is the `routes.rs` house rule; this is it restated where the
   content is rawest.

2. **Five named constants, each with the reason it holds that value.** `LISTEN_URL`, `MODEL`
   (`nova-3-medical` — it knows "metoprolol" and "STEMI"), `ATTEMPT_TIMEOUT` (60 s, with the
   visibility-budget arithmetic in its doc comment), `MAX_ATTEMPTS` (3 = one call plus two
   retries), `BACKOFF_BASE` (500 ms, doubling), and `MAX_ERROR_BODY` (200 bytes of vendor error
   text — enough to carry the cause into a dead-letter message, little enough to stay legible).

3. **`DeepgramTranscriber { http, api_key }`.** One `reqwest::Client`, built once with the
   per-attempt timeout, because the client owns the connection pool and a client per call means a
   TLS handshake per chunk.

4. **`new(api_key: impl Into<String>)`** — takes the key rather than reading the environment
   (D6.26), refuses a blank one, and returns `PipelineResult<Self>` because building an HTTP
   client is itself fallible.

5. **`send_once`** — exactly one HTTP attempt, returning `Result<Value, Attempt>` where
   `Attempt { retryable, error }` carries the verdict alongside the cause. Splitting "did it work"
   from "should we try again" keeps the retry loop three lines instead of a nested `match` on a
   `reqwest::Response`. It reads the error *body* before deciding anything, because Deepgram
   explains itself there and that explanation is the difference between an actionable DLQ message
   and one that says `500`.

6. **A hand-written `Debug`** that prints the model and `api_key: "<redacted>"`. `#[derive(Debug)]`
   would print the key the first time anything logs a struct that holds a transcriber.

7. **`transcribe`** — the trait method: two preconditions, then the retry loop.
   - An empty `content_type` is rejected, the same guard `MockSpeechToText` enforces (D6.22) and
     for the same reason, with more at stake: a caller without one has lost the ledger's value in
     transit, and the alternative to failing here is a vendor `400` and three SQS strikes.
   - An empty `audio` buffer is rejected too. S4's `HeadObject` proves an object *exists*, not
     that it has contents; this is the other half of that check.
   - Then `loop { send_once … }`, sleeping `backoff_for(n)` between retryable failures, and
     stamping `processing_duration_secs` from an `Instant` taken before the first attempt — so the
     number reports what the worker actually waited, retries included.

8. **`is_retryable_status` / `transport_is_retryable` / `backoff_for` / `truncate`** — the policy,
   as four small pure functions. Pure because a policy you cannot test is a policy you are
   guessing at: `only_429_and_5xx_are_worth_retrying` and
   `the_retry_budget_fits_inside_the_sqs_visibility_timeout` are both possible only because the
   decisions are not buried in the async body.

9. **`parse_deepgram_response`** — the pure heart. It walks the response with
   `get(...).and_then(...)` rather than a `#[derive(Deserialize)]` struct, on purpose: a strict
   struct rejects the *whole* response over one added or renamed field, and a vendor adds fields
   whenever it likes. That is the same forward-compatibility argument D6.16 makes for keeping
   `ChunkView::status` a wire `String`. It prefers `utterances` when present and non-empty, falls
   back to the flat `channels[0].alternatives[0].transcript`, takes `confidence` from the channel
   alternative and `duration` from `metadata`, and draws one careful line (D6.23):

   ```
   neither field present   →  Err   "a 200 with no transcript at all" — a contract break,
                                    or our own walk following a renamed path. Surfacing it puts
                                    a readable cause in the DLQ; swallowing it writes a silently
                                    empty section into a medical record.
   "transcript": ""        →  Ok    silence. A chunk cut while nobody was talking is a correct,
                                    successful transcription of nothing — it must not cost the
                                    encounter a gap marker and a dead-letter message.
   ```

10. **`format_utterances`** — speaker turns to `"Speaker 0: …"` lines. Blank turns are dropped (a
    bare `Speaker 1:` teaches the summarizer nothing) and a turn with no `speaker` field keeps its
    text unlabelled rather than being attributed to an invented speaker 0. The dialogue shape
    matters downstream: `MockTranscriber`'s canned sentence and the Phase 3 summarizer prompt both
    already assume a conversation, so the cloud path emits the same *kind* of text the device path
    does.

11. **Eighteen unit tests** — the parse tree, the policy, the preconditions, the redaction, and
    the enum arm.

**What changed outside `deepgram.rs`:** `lib.rs` gains `#[cfg(feature = "cloud-stt")] pub mod
deepgram;`; `speech_to_text.rs`'s S6 socket comment becomes the real two-line variant plus a
`#[cfg]`-gated match arm; `Cargo.toml`'s `cloud-stt` feature grows a third optional dependency,
`tokio` (D6.27). `stt.rs`, `audio.rs`, and `error.rs` are still byte-for-byte unchanged — the
device seam has not moved for either sub-step, which remains the whole claim of §C8.

---

### Example data flow: one 12-second chunk, request to `TranscriptResult`

Chunk index 1 of an ambient encounter. The worker has already read the row (`content_type =
"audio/wav"`, `s3_key = "org/<org>/enc/<enc>/1.wav"`), flipped it to `transcribing`, and pulled
the bytes out of S3. It calls the seam, and the mock is not installed this time.

**Hop 1 — the preconditions.** `"audio/wav"` is non-empty; the buffer is 384 044 bytes. Neither
guard fires, the clock starts, `attempts = 0`.

**Hop 2 — the request, as it goes on the wire.** Everything Deepgram is ever told about this
patient is in these six lines:

```http
POST /v1/listen?model=nova-3-medical&smart_format=true&diarize=true&utterances=true&mip_opt_out=true HTTP/1.1
Host: api.deepgram.com
Authorization: Token dg_••••••••••••          ← a header, never the URL (§C5)
Content-Type: audio/wav                        ← the ledger's declared type, forwarded verbatim
Content-Length: 384044

<384 044 bytes of RIFF/WAVE>
```

No patient id, no encounter id, no chunk id, no org, no chief complaint, no display label. The
vendor hears a voice and is told the file format. It is structurally unable to say whose voice it
was.

**Hop 3 — the response.** A `200`, and this body (pruned to what is read):

```json
{
  "metadata": { "duration": 12.44, "channels": 1, "model_info": { "name": "nova-3-medical" } },
  "results": {
    "channels": [ { "alternatives": [ {
        "transcript": "Any chest pain now? It is about a six, worse when I breathe in.",
        "confidence": 0.96
    } ] } ],
    "utterances": [
      { "speaker": 0, "transcript": "Any chest pain now?",                       "confidence": 0.98 },
      { "speaker": 1, "transcript": "It is about a six, worse when I breathe in.","confidence": 0.94 }
    ]
  }
}
```

**Hop 4 — the walk.** `parse_deepgram_response` never indexes; every step is a `get`:

```text
results.channels[0].alternatives[0]          → present  ─┬─ confidence 0.96
                                                         └─ transcript "Any chest pain now? …"
results.utterances                           → present, len 2   ▶ speaker turns win
metadata.duration                            → 12.44

format_utterances:
  { speaker: 0, transcript: "Any chest pain now?" }                        → "Speaker 0: Any chest pain now?"
  { speaker: 1, transcript: "It is about a six, worse when I breathe in." } → "Speaker 1: It is about a six, …"
  join("\n")
```

**Hop 5 — the result.** The same struct the device seam returns, because it is the same struct:

```rust
TranscriptResult {
    text: "Speaker 0: Any chest pain now?\n\
           Speaker 1: It is about a six, worse when I breathe in.",
    confidence: Some(0.96),          // the channel alternative's, even though the text came from utterances
    audio_duration_secs: 12.44,      // the vendor's own meter → duration_ms = 12440
    processing_duration_secs: 1.83,  // stamped by transcribe(), measured across retries
}
```

**Hop 6 — back in the worker (S7).** `text` → `audio_chunks.transcript`, `12.44 * 1000` →
`duration_ms`, `status = 'done'`. When every index `0..=final` is terminal, assembly joins the
`done` transcripts in `chunk_index` order and appends one server-authored `TranscriptReady`
(§C3/§C4). The worker never learns which transcriber produced the text, and never asks.

---

**The same chunk, second scenario: a rate limit.** Deepgram is busy. Nothing above the seam
notices, and the queue never finds out:

```text
t+0.00  attempt 1  ──▶  429 Too Many Requests   {"err_code":"RATE_LIMIT_EXCEEDED", …}
                        is_retryable_status(429) = true, attempts=1 < 3   ▶ sleep 500 ms
t+0.53  attempt 2  ──▶  503 Service Unavailable
                        is_retryable_status(503) = true, attempts=2 < 3   ▶ sleep 1 000 ms
t+1.58  attempt 3  ──▶  200 OK
        parse ▶ Ok(TranscriptResult { …, processing_duration_secs: 1.83 })

total 1.83 s of the 300 s visibility budget. No redelivery, no second GetObject,
no strike, no DLQ, nothing in the note. A blip stayed a blip.
```

**Third scenario: audio the vendor cannot read.** The device uploaded a truncated file:

```text
t+0.00  attempt 1  ──▶  400 Bad Request   {"err_code":"Bad Request","err_msg":"failed to process audio"}
                        is_retryable_status(400) = false   ▶ STOP, immediately

Err(PipelineError::Transcription("deepgram 400: {\"err_code\":\"Bad Request\",\"err_msg\":\"failed to process audio\"}"))
        │
        ▼  S7 writes it to the chunk row and lets the job fail
audio_chunks: status='failed'|retrying, error='deepgram 400: …'   ▶ SQS strike 1 of 3
        │
        ▼  after the third strike (§C2, D6.14)
DLQ message kept (the alarm needs a corpse) + assemble-with-gap:
        "…segment zero text…\n\n[audio segment 1 unavailable]\n\n…segment two text…"
```

Three retries here would have added 1.5 s and three vendor round trips to reach the identical
answer, while burning budget the outer loop needs. Fast failure is what makes the DLQ message
arrive while the shift is still running.

**Fourth scenario, for contrast: the seam is unchanged.** Boot the same worker on a laptop with
no `DEEPGRAM_API_KEY` and hop 2 onward simply do not exist — `AppSpeechToText::Mock` returns a
canned or echoed string, and hops 1, 5, and 6 are byte-identical. That is D6.12, and it is why
S9's worker gate can mechanize every §C2/§C3/§C4 obligation with no vendor account.

---

### Implementation excerpt (as landed)

```rust
// crates/er-pipeline/src/deepgram.rs        #[cfg(feature = "cloud-stt")] via lib.rs

const LISTEN_URL: &str = "https://api.deepgram.com/v1/listen";
const MODEL: &str = "nova-3-medical";
/// 3 × 60 s + 1.5 s of backoff = 181.5 s, inside the queue's 300 s visibility
/// timeout with 118.5 s left for the fetch, the writes, assembly and the append.
const ATTEMPT_TIMEOUT: Duration = Duration::from_secs(60);
const MAX_ATTEMPTS: u32 = 3;
const BACKOFF_BASE: Duration = Duration::from_millis(500);

pub struct DeepgramTranscriber { http: reqwest::Client, api_key: String }

impl DeepgramTranscriber {
    /// The key is passed in, not read from the environment: er-pipeline also
    /// compiles for a phone, and the server's Config already owns the value.
    pub fn new(api_key: impl Into<String>) -> PipelineResult<Self> { /* blank key → Err */ }

    /// One attempt. `Attempt { retryable, error }` separates "did it work" from
    /// "should we try again" so the retry loop stays three lines.
    async fn send_once(&self, audio: &[u8], content_type: &str) -> Result<Value, Attempt> {
        let response = self.http.post(LISTEN_URL)
            .query(&[("model", MODEL), ("smart_format", "true"), ("diarize", "true"),
                     ("utterances", "true"), ("mip_opt_out", "true")])   // §C5
            .header(reqwest::header::AUTHORIZATION, format!("Token {}", self.api_key))
            .header(reqwest::header::CONTENT_TYPE, content_type)
            .body(audio.to_vec())
            .send().await;
        // transport error  → retryable unless it was our own deadline
        // non-2xx          → read the body first; retryable per is_retryable_status
        // 2xx, bad JSON    → not retryable; that is a vendor incident, not a blip
    }
}

/// Hand-written: #[derive(Debug)] would print the key.
impl fmt::Debug for DeepgramTranscriber { /* api_key: "<redacted>" */ }

impl SpeechToText for DeepgramTranscriber {
    async fn transcribe(&self, audio: &[u8], content_type: &str) -> PipelineResult<TranscriptResult> {
        if content_type.trim().is_empty() { return Err(/* D6.22, same guard as the mock */); }
        if audio.is_empty()               { return Err(/* HeadObject proved existence, not contents */); }

        let started = Instant::now();
        let mut attempts = 0u32;
        loop {
            match self.send_once(audio, content_type).await {
                Ok(body) => {
                    let mut result = parse_deepgram_response(&body)?;
                    result.processing_duration_secs = started.elapsed().as_secs_f32();
                    return Ok(result);
                }
                Err(attempt) => {
                    attempts += 1;
                    if !attempt.retryable || attempts >= MAX_ATTEMPTS { return Err(attempt.error); }
                    tokio::time::sleep(backoff_for(attempts - 1)).await;   // 500 ms, then 1 s
                }
            }
        }
    }
}

/// Statements about the moment, not about the request.
fn is_retryable_status(status: u16) -> bool { status == 429 || (500..600).contains(&status) }

/// No status ever arrived — retry, unless it was our own 60 s deadline: that
/// attempt already spent the budget the outer SQS loop is counting on.
fn transport_is_retryable(err: &reqwest::Error) -> bool { !err.is_timeout() && !err.is_builder() }

/// The pure heart. `get(...).and_then(...)` rather than a Deserialize struct, so
/// a field the vendor adds tomorrow cannot reject the whole response (cf. D6.16).
fn parse_deepgram_response(v: &Value) -> PipelineResult<TranscriptResult> {
    let results     = v.get("results");
    let alternative = results.and_then(|r| r.get("channels")).and_then(Value::as_array)
        .and_then(|c| c.first()).and_then(|c| c.get("alternatives"))
        .and_then(Value::as_array).and_then(|a| a.first());
    let utterances  = results.and_then(|r| r.get("utterances")).and_then(Value::as_array);

    let text = match utterances {
        Some(u) if !u.is_empty() => Some(format_utterances(u)),           // speaker turns win
        _ => alternative.and_then(|a| a.get("transcript"))
                        .and_then(Value::as_str).map(str::to_owned),      // flat fallback
    };
    // D6.23: *absent* is a contract break; a present "" is silence and returns Ok.
    let Some(text) = text else { return Err(/* "…with no transcript…" */); };

    Ok(TranscriptResult {
        text: text.trim_end().to_string(),
        confidence: alternative.and_then(|a| a.get("confidence")).and_then(Value::as_f64).map(|c| c as f32),
        audio_duration_secs: v.get("metadata").and_then(|m| m.get("duration"))
                              .and_then(Value::as_f64).unwrap_or(0.0) as f32,
        processing_duration_secs: 0.0,     // stamped by transcribe(), which holds the clock
    })
}

/// Blank turns dropped; a turn with no `speaker` keeps its text unlabelled.
fn format_utterances(utterances: &[Value]) -> String { /* "Speaker N: …" per line */ }
```

```rust
// crates/er-pipeline/src/speech_to_text.rs — the S6 socket, filled
pub enum AppSpeechToText {
    #[cfg(feature = "cloud-stt")]
    Deepgram(crate::deepgram::DeepgramTranscriber),
    Mock(MockSpeechToText),
}

impl SpeechToText for AppSpeechToText {
    async fn transcribe(&self, audio: &[u8], content_type: &str) -> PipelineResult<TranscriptResult> {
        match self {
            #[cfg(feature = "cloud-stt")]
            AppSpeechToText::Deepgram(d) => d.transcribe(audio, content_type).await,
            AppSpeechToText::Mock(m)     => m.transcribe(audio, content_type).await,
        }
    }
}
```

```toml
# er-pipeline/Cargo.toml — the fence, now populated.
reqwest    = { workspace = true, optional = true }
serde_json = { workspace = true, optional = true }
tokio      = { workspace = true, optional = true }   # NEW in S6: tokio::time::sleep for the
                                                     # backoff. A blocking sleep inside an async
                                                     # worker parks a runtime thread (D6.27).
[features]
cloud-stt = ["dep:reqwest", "dep:serde_json", "dep:tokio"]
```

---

### Automated gate now implemented

Eighteen unit tests in `deepgram.rs`. No network, no key, no database, no compose stack — every
one of them runs against canned JSON or short-circuits before the first HTTP call, which is what
the pure-parse split bought.

```bash
cargo test -p er-pipeline --features cloud-stt      # 26 passed (8 from S5 + these 18)
```

| Test | What it pins |
|---|---|
| `utterances_become_speaker_labelled_lines` | The diarized shape → `"Speaker 0: …\nSpeaker 1: …"`, with `confidence` still read from the channel alternative and `duration` from `metadata` |
| `a_response_without_utterances_falls_back_to_the_flat_transcript` | The §C7 fallback: no utterances is still an answer, not a failure |
| `an_empty_utterances_array_falls_back_rather_than_returning_nothing` | `utterances: []` is present but says nothing — reading it as "empty transcript" would throw away the flat transcript sitting beside it |
| `a_two_hundred_with_no_transcript_at_all_is_an_error` | The "200 but empty" case, *and* that the error text says `no transcript` — a DLQ message nobody can read is not much better than none |
| `silence_transcribes_to_an_empty_string_not_an_error` | D6.23's line: a present `""` is a successful transcription of silence and must not cost the encounter a gap marker |
| `blank_turns_are_dropped_and_unlabelled_turns_keep_their_text` | Both `format_utterances` filters at once |
| `a_missing_duration_is_zero_rather_than_a_thrown_away_transcript` | A missing meter reading is not a reason to discard a good transcript |
| `only_429_and_5xx_are_worth_retrying` | The policy, all eleven boundary cases: 429/500/502/503/599 yes; 400/401/403/413/200/600 no |
| `the_retry_budget_fits_inside_the_sqs_visibility_timeout` | The arithmetic of §C2 as an assertion: `3 × ATTEMPT_TIMEOUT + backoff = 181.5 s < 300 s`. Raising a constant without raising the queue attribute fails **here** |
| `backoff_doubles_from_half_a_second` | 500 ms then 1 s — the schedule the budget test depends on |
| `a_blank_api_key_is_refused_at_construction` | `DEEPGRAM_API_KEY=` fails at boot, not as a `401` three strikes into a real encounter |
| `debug_never_prints_the_api_key` | The hand-written `Debug` — a `#[derive(Debug)]` regression fails here rather than in a log file |
| `a_missing_content_type_is_rejected_before_any_network_call` | D6.22's guard on the real impl too, and that it short-circuits (which is why this test needs no key) |
| `empty_audio_is_rejected_before_any_network_call` | A zero-byte object is a completed upload of nothing; `HeadObject` cannot catch it |
| `the_deepgram_arm_of_the_dispatch_enum_is_reachable` | The enum's new arm compiles, routes, and carries its preconditions — the `AppSummarizer::Claude` precedent, where the happy path is manual (E4) |
| `the_transcriber_is_send_and_sync` | The bound `SpeechToText` requires and the worker's shared state depends on; a future `Rc` field fails in this crate rather than as an auto-trait error in `er-server` |
| `a_long_vendor_error_body_is_truncated_on_a_character_boundary` | A multi-byte glyph straddling the 200-byte cap does not panic — the error path is what carries the cause to the DLQ, so it must not be the thing that breaks |
| `a_short_error_body_is_left_alone` | Truncation is a cap, not a transform |

**Mutation checks:**

| Mutation | Test that fails |
|---|---|
| Prefer the flat transcript over `utterances` | `utterances_become_speaker_labelled_lines` |
| Treat `utterances: []` as "the transcript is empty" | `an_empty_utterances_array_falls_back_rather_than_returning_nothing` |
| Return `Ok("")` when neither transcript shape is present | `a_two_hundred_with_no_transcript_at_all_is_an_error` |
| Return `Err` for a present-but-empty transcript | `silence_transcribes_to_an_empty_string_not_an_error` |
| Attribute an unlabelled utterance to `Speaker 0` | `blank_turns_are_dropped_and_unlabelled_turns_keep_their_text` |
| Make `metadata.duration` mandatory | `a_missing_duration_is_zero_rather_than_a_thrown_away_transcript` |
| Retry every non-2xx (`!status.is_success()`) | `only_429_and_5xx_are_worth_retrying` |
| Retry only 5xx, dropping 429 | `only_429_and_5xx_are_worth_retrying` |
| Restore the outline's 300 s `ATTEMPT_TIMEOUT` | `the_retry_budget_fits_inside_the_sqs_visibility_timeout` — run, and it fails on the final assertion with 901.5 s against a 300 s window |
| Raise `MAX_ATTEMPTS` to 5 | `the_retry_budget_fits_inside_the_sqs_visibility_timeout` — run, and it fails, though on the *backoff* line first (`left: 7.5s, right: 1.5s`) rather than on the budget line. The worst case would be 307.5 s, over budget; the test catches the change either way, and the earlier assertion is the more legible failure message |
| Make the backoff constant instead of doubling | `backoff_doubles_from_half_a_second` |
| Accept a blank API key | `a_blank_api_key_is_refused_at_construction` |
| Replace the hand-written `Debug` with `#[derive(Debug)]` | `debug_never_prints_the_api_key` |
| Drop either precondition from `transcribe` | `a_missing_content_type_is_rejected_before_any_network_call` / `empty_audio_is_rejected_before_any_network_call` — both would otherwise attempt a real HTTP call and fail as a network error in CI, which is exactly the failure mode being designed out |
| Truncate with `&s[..max]` instead of walking to a char boundary | `a_long_vendor_error_body_is_truncated_on_a_character_boundary` — run, and it panics: `end byte index 200 is not a char boundary; it is inside '€'` |

Running the mutations found one test asserting less than this section claimed, and it was
repaired rather than re-described — which is the reason to run them at all:

- `a_long_vendor_error_body_is_truncated_on_a_character_boundary` originally built its fixture
  from `"é"` — a **two**-byte character. `MAX_ERROR_BODY` is 200, which is a multiple of two, so
  the naive `&s[..200]` the test exists to forbid lands exactly on a character boundary and does
  not panic. The test passed with the mutation applied, which is to say it was testing nothing.
  The fixture is now `"€"` (three bytes): `200 % 3 == 2`, byte 200 falls *inside* a character, and
  the mutation panics as the table claims. A boundary test whose fixture cannot straddle the
  boundary is decoration.

**What is deliberately *not* covered by an automated test:** the HTTP call itself. There is no
mock HTTP server in this suite — the transport is ten lines of `reqwest`, and a wiremock fixture
would mostly assert that `reqwest` works. A real one-shot call is manual (E4), the same treatment
`spike_summarizer` gets for Claude. The cost of that choice is honest: a typo in the query string
or the header name would compile, pass all eighteen tests, and be caught by the first real call in
E4. What the tests *do* protect is everything downstream of the response, which is where the
behaviour that matters lives.

**Done when — and confirmed:**

- `cargo check -p er-pipeline` (no features) compiles, and `cargo tree -p er-pipeline -e normal`
  still shows **no `reqwest` and no `tokio`** — the device fence holds now that there is something
  real behind it, which is the first sub-step where that check means anything.
- `cargo check -p er-pipeline --features cloud-stt` compiles, and `cargo check --workspace
  --all-features` compiles — the flag is not a trap for whoever runs `--all-features` next.
- `cargo test -p er-pipeline --features cloud-stt` → **26 passed** (S5's 8 + S6's 18).
- `cargo clippy -p er-pipeline --features cloud-stt --all-targets` is clean.
- `stt.rs`, `audio.rs`, and `error.rs` are unchanged; `git diff` on those three paths is empty for
  the second sub-step running.
- `cargo test --workspace` is green at **186 tests** with the compose stack up — *unchanged from
  S5, and that is correct rather than suspicious.* Nothing in the workspace enables `cloud-stt`
  yet, so `deepgram.rs` is not compiled by a plain workspace build and its eighteen tests do not
  run there. **S7 is what closes this gap**: the moment `er-server/Cargo.toml` gains
  `er-pipeline = { workspace = true, features = ["cloud-stt"] }`, the workspace count jumps by
  eighteen without anyone writing a test. Until then, S6's suite must be run with the feature
  named explicitly — worth a line in CI so the sub-step is not invisible to it.
- A real Deepgram call is deferred to E4, deliberately (network calls are manual in this repo).
  E2 must be done first: an account, a key in `.env`, a signed BAA before any non-synthetic audio,
  and a check that `mip_opt_out` is still the current parameter name.

---

## S7 — The worker: poll, transcribe, assemble, publish

**Where:** new `crates/er-server/src/worker.rs` (the logic, a library module),
new `crates/er-server/src/bin/worker.rs` (the `er-worker` binary: boot + loop),
`crates/er-server/Cargo.toml` (`er-pipeline` with `features = ["cloud-stt"]`, plus a
`[[bin]] er-worker` target), workspace `Cargo.toml` (`uuid` gains `"v5"`),
`crates/er-server/src/lib.rs` (`pub mod worker;`), `crates/er-server/src/repository.rs`
(one stale `#[allow(dead_code)]` removed), `Dockerfile` (one `COPY`), and new
`crates/er-server/tests/worker_gate.rs`.

**What it accomplishes:** the consumer side of everything above — the loop that turns queued
chunk ids into per-chunk transcripts, and completed encounters into one server-authored
`TranscriptReady` event with a gap-marked, index-ordered transcript.

**What it does not do:** summarize. Step 6 ends at `TranscriptReady` on purpose; the socket where
Step 7 bolts on is marked in `try_assemble`, immediately after the append succeeds.

---

### Why it's needed

**1. It is the step's actual product.** S0–S6 built a ledger, a bucket, a queue, a wire contract
and a vendor client. None of that transcribes anything. This file is where an uploaded chunk
becomes words on a note — and everything before it exists so that this file can be boring.

**2. Nothing else can do this work, because nothing else is allowed to be slow.** The alternative
design is an HTTP handler that transcribes inline: the device calls `/complete` and the
connection stays open across a Deepgram round trip. That makes the API's latency a function of
*audio minutes* rather than requests, holds a connection open across a third-party outage, and
puts a retry policy inside a request handler where a client timeout can orphan it half-done. §C2's
whole answer is to record the obligation durably and answer `200`; S7 is the half that discharges
the obligation.

**3. Every §C2/§C3/§C4 rule needs somewhere to be one small named function.** The rules are the
step's real content, and they are individually easy to get wrong: "don't delete" *is* the retry
mechanism, order comes from `chunk_index` and never from arrival, the last chunk to finish is the
one that assembles, a duplicate must be a no-op. Putting them in a library module — with the
binary reduced to a boot sequence and a `loop` — is what lets a test call `poll_once` directly and
drive one cycle at a time instead of spawning a process and hoping about timing.

**4. A second author joins the event stream, and it holds no token.** Every event before Step 6
was written by a device carrying a clinician's JWT, so tenancy came from the caller. The worker
has no caller. It cannot ask "who are you?"; it asks "who owns this row?" — the chunk row carries
`org_id`, captured at mint time by the authenticated request that created it, and the worker
resumes that org to write the event (§C4, D6.8). This is the one place in the system where that
question has a different answer, which is exactly why it deserves its own module rather than
being folded into a handler.

**5. Assembly has no coordinator, and that is a design choice worth naming.** Three chunks finish
at three unpredictable times, possibly on three worker instances. There is no leader election and
no "who assembles?" protocol. Instead every chunk that goes terminal asks the same question —
*is the whole encounter terminal now?* — and all but one get "no". If two ask simultaneously and
both get "yes", both publish, and both publish **the same event id**, so the second collides on
`ON CONFLICT (event_id) DO NOTHING` and becomes a read of the first one's `sequence_id`. The race
is not prevented; it is made harmless.

---

### Where it fits in the system design

S7 closes the loop that S3 and S4 opened. It is the first component in the system with **no HTTP
surface at all** — it is a consumer of a queue and a producer of events:

```text
CONTROL PLANE (device attached)                    WORK PLANE (no device attached)
──────────────────────────────                     ──────────────────────────────
er-cli / iPhone
   │  POST …/audio            (S3)
   ▼
er-server ──▶ audio_chunks row 'pending'
   │          presigned PUT URL
   ▼
   PUT bytes ─────────────────────────────▶ S3 / MinIO
   │
   │  POST /v1/audio/{id}/complete  (S4)
   ▼
er-server ──▶ HeadObject verify
              row → 'uploaded'
              SendMessage ──────────────▶ SQS stt-jobs ──▶ er-worker::poll_once      ◀── S7
                                                                │
                                             chunk_row_any_org ─┤─▶ Postgres  (discover the org)
                                             GetObject ─────────┤─▶ S3/MinIO  (the audio bytes)
                                             stt.transcribe ────┤─▶ Deepgram  (S5/S6 seam)
                                             store_chunk_transcript ─▶ row → 'done'
                                                                │
                                                        try_assemble
                                                                │  all 0..=final terminal?
                                                                ▼
                                                     append_event(TranscriptReady)
                                                                │   org-scoped, UUIDv5 id
                                                                ▼
                                                          events table
                                                                │
reload ◀── GET …/events?since=N ◀── downsync ◀──────────────────┘
```

**Upstream inputs** (all pre-existing; S7 adds no SQL and no DTO):

| Input | Where it comes from | What S7 does with it |
|---|---|---|
| `Job::TranscribeChunk { chunk_id }` | `queue::send_job` in `audio_complete` (S4) | Decodes it; an unknown tag is refused loudly, not guessed at |
| `ApproximateReceiveCount` | SQS message system attribute | Tells a first delivery from a last one — the trigger for the autopsy |
| `audio_chunks` row | `PostgresRepository::chunk_row_any_org` | Supplies `org_id`, `patient_id`, `encounter_id`, `chunk_index`, `content_type`, `s3_key` |
| Audio bytes | `GetObject` on `AudioConfig::bucket` | Handed to the STT seam verbatim, header and all |
| `AppSpeechToText` | S5's dispatch enum, chosen at boot | `transcribe(&bytes, &content_type)` — the one line the worker knows about STT |

**Downstream consumers:**

| Consumer | What it sees |
|---|---|
| `audio_chunks.transcript` / `.duration_ms` / `.status` | The per-chunk result; `duration_ms` is the column Step 7's `usage_log` will bill from (D6.13) |
| `events` table → `NoteEvent::TranscriptReady` | The encounter's assembled transcript, as an ordinary event with a server-authored id |
| `apply_event` / `replay` (Phase 2, unchanged) | Already knows `TranscriptReady`; it cannot tell a device wrote it from a worker writing it |
| `GET /v1/patients/{id}/events?since=N` (Step 5) | Delivers it to the device on the next `reload`, like any other event |
| **Step 7** | The marked socket in `try_assemble`: de-identify `text`, summarize, append `EncounterSummarized` |

**Dependencies added:** exactly one crate edge — `er-server → er-pipeline` with
`features = ["cloud-stt"]`. That manifest line is **the only place in the workspace that turns the
S5/S6 fence on**; `er-app`, `er-cli` and a future iOS build all take `er-pipeline` default-off and
compile no HTTP client through it (§C8, D6.21).

**What S7 deliberately reuses rather than rebuilds:** every chunk query. `chunk_row_any_org`,
`mark_chunk_transcribing`, `store_chunk_transcript`, `mark_chunk_failed` and `encounter_chunks`
all landed in S0/S3/S4 with their status guards already written in SQL — `store_chunk_transcript`
only moves a `transcribing` row, `mark_chunk_failed` refuses to overwrite a `done` one. The worker
therefore contains **no SQL at all**, which is also why S7 needed no `.sqlx` cache refresh.

---

### What the implementation does

`worker.rs`, in the order it reads:

1. **`TRANSCRIPT_EVENT_NS`** — a literal UUID namespace constant. A UUIDv5 is
   `hash(namespace, name)`, so this value is a persisted identity: rotating it would re-derive
   every future event id and silently double-publish on replay. It is written as a literal, never
   derived, precisely so nothing can drift into it.
2. **`MAX_DELIVERIES = 3`** — mirrors `AUDIO_JOB_MAX_RECEIVE_COUNT` in `aws.rs`, which is what
   actually configures the redrive policy. The worker needs its own copy because it must recognise
   the *final* delivery from the inside; that is the one delivery on which it has to record the
   autopsy, because there will not be another.
3. **`gap_marker`** — `[segment N audio unavailable — transcription failed]`. Visible on purpose:
   a clinician must be able to tell "nothing was said here" from "we lost this minute".
4. **`WorkerCtx`** — pool, S3 client, SQS client, bucket, queue URL, `AppSpeechToText`, and
   `wait_time_seconds`. The last field is a small deviation from the outline (see below). `stt` is
   the concrete enum rather than a generic `S: SpeechToText`, which is the entire reason S5 built
   `AppSpeechToText`: the trait is RPITIT and not dyn-compatible, so a generic would infect
   `poll_once`, every helper, and every test signature (D6.2).
5. **`poll_once`** — `receive_batch` then `handle_message` per message, returning the count so
   tests can drain deterministically.
6. **`receive_batch`** — the long poll on its own, split out so `run` can put *only this* inside a
   `tokio::select!` (see the failure-path notes below).
7. **`handle_message`** — infallible by design, because one poison message must not abort a
   polling cycle. It decodes the body, and on success dispatches to `handle_transcribe_chunk`,
   then chooses one of exactly three fates: delete, record-and-release, or release.
8. **`handle_transcribe_chunk`** — discover the row, shrug at a duplicate, claim the chunk,
   `GetObject`, `transcribe`, store, then `try_assemble`. Five statements on the happy path.
9. **`record_failure`** — mark the row `failed` **and then** assemble. The ordering is the point
   and is easy to reverse: assemble first and it would see a chunk still marked `transcribing`,
   conclude the encounter is not ready, and the note would never publish at all.
10. **`try_assemble`** — §C3's rule and §C4's publish, plus the marked **Step 7 socket**.
11. **The pure helpers** — `final_chunk_index`, `assembly_ready`, `assemble_transcript`,
    `clinical_time`, `transcript_event_id`, `duration_to_millis`, `truncate_error`,
    `delivery_count`. Pure because this is where the rules that are easy to get wrong live, and a
    rule you cannot unit-test is a rule you are guessing at. Eleven of S7's tests exist only
    because of this split.
12. **`run`** — the loop, with shutdown racing *only* the receive.

`bin/worker.rs` is ~110 lines and contains no rules: `Config::from_env`, the same `sqlx::PgPool`
and `aws::clients` construction `AppState::build` uses, the same create-if-missing-in-dev /
resolve-only-in-prod queue bootstrap (§C6), `build_transcriber`, and `worker::run`.

**`build_transcriber` warns rather than informs on the mock branch.** A worker silently writing
`[mock transcript: 44 year old male…]` into real charts is the most expensive misconfiguration
this process can have, so the absent-key log line is a `WARN` whose text says *never correct for
real patient audio* (D6.12).

#### Normal path

`uploaded` → claim (`transcribing`) → fetch → transcribe → store (`done`, with `transcript` and
`duration_ms`) → ask whether the encounter is complete → if yes, append one `TranscriptReady` →
delete the message. The message is deleted **only** here.

#### Failure paths

| What happens | What the worker does | Why |
|---|---|---|
| Body will not decode (e.g. a `GenerateMdm` job this worker predates) | Log; **do not delete** | A message we cannot read is exactly DLQ material. Deleting is tidier and destroys the only evidence |
| Chunk id names no row | Error → strike | The API marks the row *before* enqueuing, so the row always precedes the job. A job for a nonexistent chunk is poison, not a race |
| Chunk already `done` or `failed` | Log; return Ok → **delete** | At-least-once means duplicates are normal traffic. The status machine would refuse to reopen it anyway |
| S3 `GetObject` fails, STT fails, DB write fails — deliveries 1–2 | Log at WARN; **do not delete** | Not deleting *is* the retry. The visibility timeout expires and SQS redelivers |
| Same, on delivery 3 (`>= MAX_DELIVERIES`) | Mark row `failed` with a PHI-free reason, **then assemble**, then **do not delete** | The note outranks the chunk: the encounter still becomes a usable note with a visible gap. Not deleting lets the redrive policy take the message to the DLQ, where the Step 9 alarm can find it (D6.14) |
| `mark_chunk_failed` itself fails | Log at ERROR; still do not delete | The message strikes out regardless; the row simply lacks its autopsy |
| `DeleteMessage` fails after success | Log at WARN | Survivable: the job arrives again and the duplicate shrug handles it |
| Assembly finds a missing index (device died mid-upload) | Return Ok, publish nothing | §C3's named stall case. Waiting is *correct* — the audio genuinely is not all there — and Step 9's sweep is what eventually notices |
| Two chunks assemble simultaneously | Both append; second is a no-op | Deterministic `event_id` + `ON CONFLICT DO NOTHING` |
| SIGTERM mid-transcription | The in-flight chunk finishes, then the loop exits | Only `receive_batch` is inside the `select!` — see the deviation below |

---

### Example data flow: one encounter, three chunks, one of them broken

Synthetic but exact — this is `worker_gate.rs::a_chunk_whose_audio_is_missing_becomes_a_visible_gap`
extended to three chunks. Ids are shortened for readability.

**Input state.** The device recorded a 3-minute re-eval, cut into three ~60 s chunks (§C3), and
uploaded them **out of order** on flaky ED wifi. Chunk 1's `PUT` silently failed but its
`/complete` call was retried and succeeded, so the ledger says `uploaded` while the bucket is
empty:

| chunk_id | index | is_final | status | s3_key | object present? |
|---|---:|---|---|---|---|
| `c-2222` | 2 | **true** | uploaded | `org/A/enc/E1/2.wav` | yes — `"and follow up in two days."` |
| `c-0000` | 0 | false | uploaded | `org/A/enc/E1/0.wav` | yes — `"Chest pain is better now."` |
| `c-1111` | 1 | false | uploaded | `org/A/enc/E1/1.wav` | **no** |

Three messages sit on `stt-jobs`, in upload order: `c-2222`, `c-0000`, `c-1111`.

**Cycle 1 — `c-2222` (the final chunk, arriving first).**

```
receive  {"kind":"TranscribeChunk","chunk_id":"c-2222"}   ApproximateReceiveCount=1
  chunk_row_any_org(c-2222)          → org_id=A, patient=P1, encounter=E1, index=2, is_final=true
  is_terminal("uploaded")            → false, so there is work to do
  for_org(pool, A)                   ← tenancy resumed from the ROW, not from a token
  mark_chunk_transcribing(c-2222)    → status='transcribing'
  GetObject(bucket, org/A/enc/E1/2.wav) → 56 bytes of RIFF/WAVE
  stt.transcribe(&bytes,"audio/wav") → TranscriptResult { text: "and follow up in two days.", … }
  store_chunk_transcript(...)        → status='done', transcript set, duration_ms=30000
  try_assemble(E1)
      encounter_chunks(E1)           → [0 uploaded, 1 uploaded, 2 done]     (ORDER BY chunk_index)
      final_chunk_index              → Some(2)
      assembly_ready(.., 2)          → false — indices 0 and 1 are not terminal
      → publish nothing
  DeleteMessage
```

**Cycle 2 — `c-0000`.** Identical, ending in `[0 done, 1 uploaded, 2 done]` → still not ready.

**Cycles 3–5 — `c-1111`, the broken one.** Three deliveries of the *same* message:

```
delivery 1  GetObject(org/A/enc/E1/1.wav) → NoSuchKey
            WARN  "chunk transcription failed; leaving the message for redelivery"
            no delete  →  visibility timeout expires  →  redelivered
delivery 2  identical
delivery 3  delivery_count = 3 >= MAX_DELIVERIES
            ERROR "chunk transcription failed on its final delivery; marking failed"
            record_failure:
              mark_chunk_failed(c-1111, "fetch audio for chunk c-1111: … NoSuchKey …")
                                             → status='failed', error set (≤500 bytes, PHI-free)
              try_assemble(E1)
                  encounter_chunks(E1)   → [0 done, 1 failed, 2 done]
                  final_chunk_index      → Some(2)
                  assembly_ready(.., 2)  → TRUE — `failed` is terminal too
                  assemble_transcript    → see below
                  clinical_time          → max(created_at) = 2026-09-10T17:42:11Z
                  transcript_event_id(E1)→ UUIDv5(TRANSCRIPT_EVENT_NS, E1)
                  append_event(P1, that id, TranscriptReady{…}) → sequence_id 47
            no delete  →  4th receive attempt exceeds maxReceiveCount  →  DLQ
```

**The assembled text.** Index order, one blank line between segments, a visible marker where the
audio was lost:

```
Chest pain is better now.

[segment 1 audio unavailable — transcription failed]

and follow up in two days.
```

**Resulting persisted state.**

```
audio_chunks
  c-0000  index 0  status 'done'    transcript "Chest pain is better now."     duration_ms 30000
  c-1111  index 1  status 'failed'  transcript NULL   error "fetch audio for chunk …: NoSuchKey"
  c-2222  index 2  status 'done'    transcript "and follow up in two days."    duration_ms 30000

events
  sequence_id 47
  event_id    <UUIDv5(TRANSCRIPT_EVENT_NS, E1)>     ← computable from outside; not random
  org_id      A                                      ← resumed from the chunk row
  patient_id  P1
  event_type  'TranscriptReady'
  payload     {"TranscriptReady":{"patient_id":"P1","encounter_id":"E1","text":"Chest pain …","…"}}

stt-jobs-dlq
  {"kind":"TranscribeChunk","chunk_id":"c-1111"}     ← the corpse the Step 9 alarm points at
```

**Replay it.** Redeliver any of the three jobs and nothing moves: `c-0000` and `c-2222` are
terminal so the worker shrugs and deletes; a re-run of assembly recomputes the *same* `event_id`,
collides, and reads back `sequence_id 47`. The event count stays at 1.

#### Sequence diagram

```mermaid
sequenceDiagram
    autonumber
    participant SQS as SQS stt-jobs
    participant W as er-worker (poll_once)
    participant PG as Postgres
    participant S3 as S3 / MinIO
    participant STT as AppSpeechToText
    participant DLQ as stt-jobs-dlq

    SQS-->>W: TranscribeChunk{c-2222} (receive #1)
    W->>PG: chunk_row_any_org(c-2222) → org=A, enc=E1, idx=2, final
    W->>PG: mark_chunk_transcribing
    W->>S3: GetObject(org/A/enc/E1/2.wav)
    S3-->>W: 56 bytes
    W->>STT: transcribe(bytes, "audio/wav")
    STT-->>W: "and follow up in two days."
    W->>PG: store_chunk_transcript → 'done'
    W->>PG: encounter_chunks(E1) → [uploaded, uploaded, done]
    Note over W: index 0 and 1 not terminal → publish nothing
    W->>SQS: DeleteMessage

    Note over W,SQS: cycle 2 (c-0000) is identical → [done, uploaded, done]

    SQS-->>W: TranscribeChunk{c-1111} (receive #1, #2)
    W->>S3: GetObject(org/A/enc/E1/1.wav)
    S3-->>W: NoSuchKey
    Note over W,SQS: no delete → lease lapses → redelivered

    SQS-->>W: TranscribeChunk{c-1111} (receive #3)
    W->>S3: GetObject → NoSuchKey
    Note over W: delivery 3 ≥ MAX_DELIVERIES → final strike
    W->>PG: mark_chunk_failed(c-1111, "…NoSuchKey…")
    W->>PG: encounter_chunks(E1) → [done, failed, done]
    Note over W: every index 0..=2 terminal → assemble with a gap marker
    W->>PG: append_event(P1, UUIDv5(ns, E1), TranscriptReady) → seq 47
    Note over W,SQS: still no delete
    SQS->>DLQ: receive #4 exceeds maxReceiveCount
```

---

### Deviations from the original S7 outline

| # | Deviation | Why |
|---|---|---|
| D6.28 | `wait_time_seconds` is a **field on `WorkerCtx`**, not a hardcoded `1` | The outline's code hardcoded `.wait_time_seconds(1)` while its comment said "the BINARY passes 20" — the two cannot both be true of one function. Making it configuration lets the binary long-poll for 20 s (§C2's actual argument: one held connection instead of a busy loop of empty receives) while tests use 0 and are not paced by a network wait |
| D6.29 | The duplicate-delivery shrug tests `is_terminal(status)`, not `status == "done"` | `failed` is terminal too, and re-processing one is impossible anyway — `mark_chunk_transcribing` only accepts `uploaded`/`transcribing`. Striking a redundant message out over an already-recorded failure would add a *second* DLQ entry for one incident and dilute the Step 9 alarm. Reusing `er_api::chunk_status::is_terminal` is also D6.16's point: one definition, so the worker and the CLI cannot disagree about what "finished" means |
| D6.30 | A `done` chunk whose transcript is **empty** contributes nothing to the assembled text | S6's D6.23 made silence a successful empty transcript rather than an error — correct, and it leaves S7 holding the consequence. Joining `""` with `"\n\n"` separators punches a blank hole in the note that reads as a formatting bug, and a gap marker would be an outright lie (the audio was fine, the room was quiet). Only a genuine `failed` gets a marker |
| D6.31 | Only `receive_batch` sits inside `run`'s `tokio::select!`; message processing runs outside it | `tokio::select!` **drops** the losing future, so anything inside it is cancelled mid-`await`. The first draft put the whole `poll_once` in the select and its comment claimed in-flight work would finish — the opposite of what the code did. A cancelled `handle_message` would strand a chunk at `transcribing` and make the redelivery pay for a Deepgram call already made. Cancelling a *receive* is free, so the signal races only that. The 5 s error backoff is also interruptible, so an outage cannot make shutdown take five seconds longer than it should |
| D6.32 | `MAX_DELIVERIES` is a constant in `worker.rs` duplicating `aws.rs`'s `AUDIO_JOB_MAX_RECEIVE_COUNT` | The two live on opposite sides of the SQS API — one configures the redrive policy, the other recognises the final delivery from inside the consumer — so they cannot share a definition without `worker.rs` depending on queue-construction internals. The duplication is named in both doc comments so a future change to one is visibly a change to both |

---

### How this was verified

**Automated — 18 new tests, all green.**

`cargo test -p er-server --lib worker::` — 11 unit tests, no database, no queue, no bucket:

| Test | What it pins |
|---|---|
| `transcripts_join_in_index_order_regardless_of_arrival` | Index order, exactly one blank line between segments |
| `a_failed_chunk_becomes_a_visible_gap_not_a_silent_omission` | The gap marker's exact text and position |
| `a_chunk_that_transcribed_to_silence_contributes_nothing` | D6.30 — a whitespace-only transcript is dropped, not blank-joined and not marked |
| `chunks_after_the_final_index_are_excluded` | Assembly does not lean on another table's unique index for its own correctness |
| `assembly_waits_until_every_index_is_terminal` | `transcribing` blocks; flipping it to `failed` unblocks — the note gets a gap, not an eternal wait |
| `a_missing_index_stalls_assembly_forever` | §C3's stall case: 0 and 2 present, 1 absent → publish nothing |
| `finality_is_read_from_the_row_not_inferred_from_the_highest_index` | `is_final` is data, not "the largest index seen" |
| `the_event_id_is_a_pure_function_of_the_encounter` | Determinism, distinctness, version 5, **and the literal value** — the id is a persisted identity, so a changed namespace must fail here |
| `clinical_time_is_the_last_chunk_moment_not_now` | The max `created_at`, not `Utc::now()` — replay must be deterministic |
| `a_nonsense_duration_cannot_panic_or_wrap` | NaN, ∞, negative and `f32::MAX` all yield a sane `i32` |
| `a_long_error_chain_is_truncated_on_a_character_boundary` | The autopsy column is bounded and cannot panic on a multi-byte glyph |

`cargo test -p er-server --test worker_gate` — 7 integration tests against **real** Postgres,
MinIO and ElasticMQ, with the STT seam in `MockSpeechToText { echo: true }` so assertions are
exact rather than approximate:

| Test | What it pins |
|---|---|
| `an_encounter_assembles_in_index_order_after_arriving_out_of_order` | The gate: chunk 2 uploaded **first**, three jobs, one event, text equal character-for-character. Fails if assembly ever sorts by arrival, `created_at` or chunk id. Also asserts `duration_ms = 30000` — the STT's number reached the column |
| `no_event_is_published_until_the_final_chunk_is_terminal` | A non-final chunk finishing publishes nothing; the final one publishes exactly once |
| `a_replayed_job_changes_nothing` | §C4: the same job twice → same event count, same text, and a duplicate cannot blank a stored transcript |
| `the_published_event_id_is_the_uuidv5_of_the_encounter` | The id in the `events` table equals `worker::transcript_event_id(encounter_id)` computed independently — auditable idempotency, not merely asserted |
| `a_chunk_whose_audio_is_missing_becomes_a_visible_gap` | The full three-strike path with **real** `ApproximateReceiveCount` increments, then the autopsy, then salvage-with-gap (D6.14) |
| `an_undecodable_message_is_not_deleted` | A `GenerateMdm` body leaves the queue depth at 1 — it survives to reach the DLQ |
| `a_job_for_an_unknown_chunk_does_not_stop_the_worker` | Poison does not abort the cycle; the very next cycle still does real work |

**How the three-strike test drives real retries.** Re-sending a job would not work: each
`SendMessage` is a *new* message whose receive count starts at 1, so the worker would never see a
final delivery. The test instead sets the queue's `VisibilityTimeout` to `0`, so the *same*
message reappears immediately with `ApproximateReceiveCount` incrementing 1 → 2 → 3 — the
production path, compressed from fifteen minutes to milliseconds.

**Manual — the "Done when" clauses:**

- `./target/debug/er-worker` against the compose stack boots, logs its STT mode, and sits quietly
  long-polling. Observed, verbatim:
  ```json
  {"level":"WARN","fields":{"message":"DEEPGRAM_API_KEY is not set — every chunk will receive a
   CANNED transcript. … NEVER correct for real patient audio.","stt":"mock"},"target":"er_worker"}
  {"level":"INFO","fields":{"message":"transcription worker ready","bucket":"er-audio-dev",
   "queue_url":"http://localhost:9324/000000000000/stt-jobs",
   "dlq_url":"http://localhost:9324/000000000000/stt-jobs-dlq","long_poll_seconds":20}}
  ```
- `SIGTERM` produces `"shutdown signal received; transcription worker stopping"` and the process
  exits. **This test is what found D6.31**: the graceful-stop path worked, but reading it back
  showed the `select!` would have cancelled an in-flight transcription, contradicting its own
  comment. The code was changed to match the intent, not the comment to match the code.
- `cargo metadata` confirms both `er-server` and `er-worker` are bin targets of the one package
  (and that the explicit `[[bin]]` did not displace the auto-discovered `mint_dev_token`).
- `cargo clippy -p er-server --all-targets` reports **zero** warnings in `worker.rs`,
  `bin/worker.rs` or `worker_gate.rs`; the warnings that remain are pre-existing and in other files.
- `cargo test --workspace` is green at **236 tests, 0 failures** (186 before Step 6's S6 review).
  Note what accounts for the jump: 18 are S7's, and **32 are S6's own suite becoming visible for
  the first time** — `cargo test --workspace` never compiled `deepgram.rs` until this manifest line
  enabled `cloud-stt`. S6's write-up predicted exactly this ("S7 is what closes this gap"), and it
  closed.

**Limitations, stated plainly:**

- **No real Deepgram call.** Every automated test runs `MockSpeechToText`. The vendor round trip
  remains manual (E4), the `spike_summarizer` precedent.
- **Single-message batches.** `max_number_of_messages(1)` keeps the strike accounting and the
  delete/release decision one-per-message. Batching is a throughput lever for Step 9's load work,
  not a Step 6 concern at pilot scale.
- **The stall case has no janitor yet.** A device that dies mid-upload leaves an encounter that
  never assembles. That is correct behaviour, and S7 makes it *visible* (`status`, `created_at` on
  every row) so Step 9's sweep is a query rather than archaeology — but the sweep itself is Step 9.
- **`MAX_DELIVERIES` duplicates the queue's redrive setting** (D6.32). If one changes and the other
  does not, the worker either records the autopsy too early or never records it at all.
- **No metrics.** Chunk latency, queue depth and DLQ depth are logged but not emitted as
  CloudWatch metrics; the DLQ alarm is Step 9's.
- **Summarization is not wired.** `TranscriptReady` is the end of Step 6 by design; the Step 7
  socket is marked in `try_assemble`.

---

## S8 — CLI: the `audio` command and the honest `stop`

**Where:** `er-cli/src/interface/cli.rs`, `er-api/src/client.rs`,
`er-app/src/shift_manager.rs`, `er-app/src/encounter_driver.rs`.

**What it accomplishes:** the device half, playable by a human: `audio <path.wav>` uploads the
active encounter's audio through the S3 leg (intent → PUT → complete → poll), and `stop` stops
lying — when real audio went to the server, it no longer publishes the mock transcript.

**Why it's needed:** the gate says *recorded WAV → transcript on note*, and per this project's
constitution every feature is CLI-drivable before any UI exists. The `stop` change is not
cosmetic: in remote-STT mode the old path would write `"[mock transcript: 44 year old male…]"`
into the **durable, signed-note-feeding event stream** of a real patient — fabricated
clinical-looking text in a medical record. The suppression is a correctness fix that the audit
(item 4's replay semantics) makes urgent: both transcripts would apply, last-writer-wins by
sequence, and which one is last is a race between `reload` and the worker.

### Implemented S8 behavior and architecture

S8 is implemented in four layers:

| Layer | Implemented code | Architectural responsibility |
|---|---|---|
| HTTP client | ServerApi::request_audio_upload, put_presigned, complete_audio, and audio_chunk in crates/er-api/src/client.rs | Speaks the S3/SQS-backed audio protocol established by S3–S4. The presigned PUT bypasses the bearer-authenticated send helper and scrubs the signed URL from transport errors |
| Capture orchestration | EncounterDriver::active_encounter and stop_encounter_audio_only in crates/er-app/src/encounter_driver.rs | Releases local capture and publishes AudioStopped without running device STT |
| Application ownership | ShiftManager::active_encounter, mark_encounter_server_stt, and stop_active_capture in crates/er-app/src/shift_manager.rs | Transfers transcript authorship after completion succeeds and applies that choice to explicit stop, patient switching, and shutdown |
| Developer interface | Command::Audio, Command::Transcript, observe_audio_chunk, and the observation outcome types in crates/er-cli/src/interface/cli.rs | Makes the remote upload path playable, reports bounded status observations, and exposes replayed encounter transcripts |

This fits between the device-authored AudioStarted event and the S7 worker. Its upstream inputs
are the active (patient_id, encounter_id), a local file, its allowlisted MIME type, and the
remote clinician token used to request and complete an upload. The audio bytes travel directly
to object storage. Its downstream consumers are the audio_chunks ledger, SQS, the worker, and
the existing Step 5 event cursor. Reload remains the durable delivery mechanism:
TranscriptReady is replayed by apply_event into Encounter::transcript, and the transcript
command renders that field.

The CLI intentionally submits one file as chunk index 0 with is_final=true. The server and
worker remain multi-chunk capable; only this developer command is batch-of-one. Extensions map
case-insensitively to the server allowlist: WAV to audio/wav, OGG to audio/ogg, M4A/MP4 to
audio/mp4, and MP3/MPEG to audio/mpeg. Empty files and unsupported extensions are rejected
before an upload intent is created.

On the normal path, audio obtains an intent, uploads the bytes with the exact signed
Content-Type, completes the chunk, and immediately calls mark_encounter_server_stt.
Observation begins from the ChunkView returned by completion. A terminal initial value causes
no GET. Otherwise observe_audio_chunk waits two seconds after each response, permits only one
GET in flight, gives a GET at most five seconds, and clips both requests and sleeps to one
30-second monotonic deadline. It prints only status changes. Done and failed are distinct;
done still tells the operator that encounter assembly may be finishing.

Failure behavior preserves the server obligation. An intent, PUT, or completion failure returns
without transferring ownership because no completed job was acknowledged. After completion,
every observation exit leaves ownership set: a timeout, 401/403, 404, 429/5xx, malformed body,
disconnect, unknown future status, or mismatched chunk id cannot re-enable mock transcription.
User output contains a safe category or HTTP status and never a backend body, bearer token,
presigned URL, or transcript. A 30-second deadline means only that local observation ended; the
worker continues independently. When a server-owned encounter stops, stop_active_capture
chooses stop_encounter_audio_only, so the event stream receives AudioStopped and no
device-authored TranscriptReady or EncounterSummarized.

The only interface-level deviation from the original outline is that
ShiftManager::mark_encounter_server_stt returns AppResult<()> and verifies that the supplied
encounter is still active. This prevents a stale completion response from marking an unrelated
encounter. The implementation also routes patient-switch and shutdown stops through the same
ownership check; limiting the fix to the explicit stop command would leave two paths capable
of publishing fabricated mock text.

### Synthetic example data flow

Assume an active ambient encounter:

~~~text
patient_id   = 019b0000-0000-7000-8000-000000000101
encounter_id = 019b0000-0000-7000-8000-000000000202
file         = /tmp/chest-pain.wav
file bytes   = RIFF/WAVE containing "substernal pressure since 06:00"
chunk_id     = 019b0000-0000-7000-8000-000000000303
~~~

1. Start ambient has already published AudioStarted(patient_id, encounter_id).
2. Audio /tmp/chest-pain.wav sends an AudioUploadRequest with chunk id 0303, chunk index 0,
   is_final=true, and content_type=audio/wav. The server inserts a pending ledger row and
   returns a 15-minute presigned PUT URL.
3. ServerApi::put_presigned sends the WAV bytes straight to the chunk's S3 key without the
   clinician bearer token. complete_audio verifies the object, changes the row to uploaded,
   and enqueues TranscribeChunk for chunk 0303.
4. The manager records that encounter 0202 is server-owned. The completion response prints
   uploaded; a later status GET prints transcribing; another prints done.
5. Stop publishes only AudioStopped. Independently, the worker reads the object, stores the
   per-chunk text and duration_ms, changes the row to done, assembles the encounter, and
   appends one deterministic TranscriptReady.
6. Reload reads the cursor delta. apply_event sets encounter 0202's transcript, and transcript
   prints: Encounter 1 [Ambient]: substernal pressure since 06:00.

~~~mermaid
sequenceDiagram
    participant CLI
    participant Manager as ShiftManager
    participant API as er-server
    participant S3
    participant Q as SQS
    participant W as er-worker
    participant DB as Postgres event stream

    CLI->>Manager: active_encounter()
    CLI->>API: POST upload intent (chunk 0303, index 0, final)
    API->>DB: INSERT audio_chunks status=pending
    API-->>CLI: presigned PUT URL
    CLI->>S3: PUT WAV, Content-Type audio/wav
    CLI->>API: POST chunk 0303 complete
    API->>S3: HeadObject
    API->>DB: status=uploaded
    API->>Q: TranscribeChunk 0303
    API-->>CLI: ChunkView uploaded
    CLI->>Manager: mark encounter 0202 server-owned
    CLI->>API: bounded status GETs
    W->>Q: receive job
    W->>S3: GetObject
    W->>DB: transcript + duration, status=done
    W->>DB: append deterministic TranscriptReady
    CLI->>Manager: stop
    Manager->>DB: AudioStopped only
    CLI->>DB: reload cursor
    DB-->>CLI: TranscriptReady
    CLI->>CLI: transcript shows encounter text
~~~

### Implemented scope and remaining S8 limits

The synchronous developer REPL remains blocked while observing for up to 30 seconds, as planned.
The Phase 5 device client still needs a lifecycle-owned background observer, cancellation,
jitter/backoff, and bounded multi-chunk upload concurrency. Server job cancellation and
push-based status delivery remain future protocol work. Step 7 server-side summarization remains
planned at the S7 worker socket; S8 correctly skips device summarization because the real
transcript has not reached the device yet.

**Implemented interface excerpts:**

```rust
// encounter_driver.rs — one additive accessor + one additive stop variant:
pub fn active_encounter(&self) -> Option<(PatientId, EncounterId)> { /* from self.active_encounter */ }

/// Stop capture and publish AudioStopped — and NOTHING else. The transcript for this
/// encounter is the SERVER's to author (§C4); publishing the mock here would put words
/// in the patient's mouth twice.
pub async fn stop_encounter_audio_only(&mut self) -> AppResult<EncounterId> { /* … */ }
```

```rust
// shift_manager.rs — the manager remembers which encounters the server owns:
server_stt_encounters: HashSet<EncounterId>,          // new field, empty by default

pub fn active_encounter(&self) -> Option<(PatientId, EncounterId)> { self.driver.active_encounter() }
pub fn mark_encounter_server_stt(&mut self, id: EncounterId) -> AppResult<()> { /* verify active, insert */ }

// stop_encounter(): first line grows a branch — if the active encounter is marked,
// delegate to driver.stop_encounter_audio_only() and SKIP the best-effort summarize
// (there is no transcript to summarize yet; Step 7 moves summarize server-side, which
// is when this branch stops being a gap and becomes the design).
```

```rust
// er-api/src/client.rs — four additions on ServerApi (client feature):
pub async fn request_audio_upload(&self, patient: Uuid, encounter: Uuid,
    req: &crate::AudioUploadRequest) -> StoreResult<crate::AudioUploadResponse> { /* POST …/audio */ }
pub async fn complete_audio(&self, chunk: Uuid) -> StoreResult<crate::ChunkView> { /* POST complete */ }
pub async fn audio_chunk(&self, chunk: Uuid) -> StoreResult<crate::ChunkView> { /* GET status */ }

/// The PUT to the presigned URL. Deliberately NOT through send(): the URL is its own
/// authorization (§C1) — attaching the bearer token would be wrong in spirit, and the
/// Content-Type must match the signed one byte-for-byte or S3 rejects the signature.
pub async fn put_presigned(&self, url: &str, bytes: Vec<u8>, content_type: &str) -> StoreResult<()> { /* … */ }
```

```rust
// cli.rs — Command::Audio { path } (remote mode only; local mode gets a one-line
// explanation instead of a stack trace). The handler:
//   1. let (patient, encounter) = manager.active_encounter().ok_or("start an encounter first")?
//   2. read file, infer content_type from extension (wav/ogg/m4a/mp4/mp3/mpeg)
//   3. intent (chunk_id = Uuid::now_v7(), chunk_index 0, is_final true — one file, one chunk;
//      the CONTRACT is multi-chunk, the dev CLI just always sends a batch of one, exactly
//      like append_event has been a batch of one since S9)
//   4. put_presigned → complete → manager.mark_encounter_server_stt(encounter)
//   5. observe audio_chunk() with the bounded async policy below; print transitions.
//      Report done, failed, observation error, or still pending at the deadline separately.
//      Stopping observation does not cancel transcription; `stop` closes capture and
//      `reload` pulls any TranscriptReady event already published by the worker.
//
// Command::Transcript — prints each encounter's number, mode, and transcript (or "‹none›")
// for the active patient. Exists because the formatted note deliberately shows PROSE, not
// raw transcripts (audit: note.rs Display never mentions transcripts) — without this
// command the gate's "transcript on note" would be invisible to a human at the keyboard.
// Works in both modes; helps local dev too. Plus: help text lines for both commands.
```

### Polling, responsiveness, and scaling recommendation

**S8 decision:** keep the developer CLI's sequential command loop. Implement status
observation as a small async helper called through the existing runtime's `block_on` at
the synchronous command boundary. Do not create a runtime or OS thread for each poll,
and do not make `ShiftManager` concurrently mutable just to observe a chunk. The prompt
may wait while the command observes status; that is an explicit developer-CLI tradeoff.
The 30s observation budget starts after completion is acknowledged; it does not bound
the preceding upload or completion requests, which need their own request deadlines.

Three different mechanisms are involved:

| Mechanism | What it does here | Scaling implication |
|---|---|---|
| CLI command loop | `main.rs` blocks on `stdin().read_line()` until a command arrives | Normally waits without spinning or sending HTTP requests; one loop per CLI is reasonable |
| Status polling | Repeats `GET /v1/audio/{chunk_id}` to observe server work | Every device's requests contribute to shared API and database load |
| Async runtime polling | Tokio advances futures and resumes waiting tasks when notified | Allows other tasks to run during network/timer waits; it does not remove status requests or automatically parallelize sequential commands |

The CLI already creates a multithreaded Tokio runtime. Adding threads will not shorten
the vendor's transcription time. Async concurrency helps when the client has independent
work to do during the wait; the future device app will need this for recording, UI input,
uploads, and synchronization. The API already runs on async Axum/Tokio, but database
capacity and request volume still matter.
[Rust Future documentation](https://doc.rust-lang.org/std/future/trait.Future.html),
[Tokio runtime documentation](https://docs.rs/tokio/latest/tokio/runtime/),
[Tokio synchronous/async bridging](https://tokio.rs/tokio/topics/bridging).

**Required S8 observation behavior:**

1. Use the `ChunkView` returned by `complete_audio()` as the initial observation. Print
   its status once. If it is already terminal, return immediately without a status GET.
   Use the shared `chunk_status::is_terminal` function; handle `done` and `failed` as
   distinct outcomes. Unknown status strings remain nonterminal until the deadline.
2. Reuse `ServerApi` and its HTTP connection pool. Await each GET to completion before
   scheduling the next one: at most one request in flight for the observed chunk. This
   helper reads status only; it must never resend the audio, call completion again,
   enqueue work, or modify the chunk ledger as a consequence of polling.
3. Wait with `tokio::time::sleep(Duration::from_secs(2)).await` between completed
   observations. Use a delay after each response, so slow requests reduce the poll rate
   instead of building a backlog. Avoid an interval's catch-up bursts. Do not call
   `std::thread::sleep`, block on terminal input, or nest `Runtime::block_on` inside this
   async helper. The synchronous terminal loop remains outside the helper.
4. Establish one monotonic deadline with `tokio::time::Instant` for the full 30s
   observation window. Bound both sleeps and the complete GET/decode future by that
   deadline; checking elapsed time only between GETs cannot stop a stalled request.
   Give each GET a maximum of 5s, clipped to the remaining overall budget, using
   `timeout_at`. Do not start another request once the overall deadline is reached.
5. Print only status transitions after the initial observation. Return an explicit
   outcome such as `Done`, `Failed`, `PendingAtDeadline`, or `ObservationUnavailable`;
   a deadline is not a failed transcription. Once the server owns transcription,
   observation errors must not restore the mock-transcript path or clear that ownership.
6. Keep S8's error policy simple: an HTTP error, transport/decode failure, or per-request
   timeout stops this observation session and returns control to the CLI. For 401/403,
   identify an authentication/access problem; for 404, report unavailable status without
   inferring whether another tenant owns the chunk. For 429/5xx or connectivity errors,
   say status could not be checked and processing may continue. Do not busy-retry.
   Show safe error categories/status codes rather than raw backend errors, response
   bodies, bearer tokens, presigned URLs, or transcript content.
7. Explain the result accurately: `done` is a chunk result, not proof that encounter
   assembly and the `TranscriptReady` event are already visible. `failed` is a terminal
   chunk failure. At the deadline, report the last observed status and that observation
   ended; the job continues independently. `reload` reads published events, so it may
   need to be run later. Stopping local observation never implies server cancellation.

`ServerApi` currently combines transport and JSON decode errors into `StoreError::Backend`
and does not expose `Retry-After`. The fail-fast observation policy works with that
contract. If automatic retries are later added, first preserve enough typed information
to distinguish temporary transport/status failures from malformed responses and permanent
authorization failures. Backoff policy must not depend on parsing error message text.

**Scale by controlling demand and measuring capacity:** with one active chunk per device,
1,000 devices polling about every 2s produce approximately 500 status requests/second,
plus other application traffic. More generally, status request rate is approximately
`active devices × observed chunks per device ÷ polling interval in seconds`; it is not
the number of installed devices. Response time and the 30s cutoff reduce sustained load.
Each successful status handler performs an org-scoped database lookup, in addition to
authentication work. It does not contact S3, SQS, or Deepgram to read status. This estimate
is a load-model input, not evidence that the deployment can support that rate.

For S8, the short window and single outstanding observation are sufficient design bounds;
record latency, errors, request volume, and database pool wait during the Phase 4 load
gate. Measure these alongside sync traffic and worker throughput, including a burst of
clients starting together. Change the design when measured latency, resource saturation,
rate limits, or required update freshness justify it.

For the Phase 5 device app, add a lifecycle-owned background async task so polling does
not prevent recording or UI interaction. Use cancellation when the observation is no
longer needed, one observer per chunk, and bounded concurrency across chunks. Route
observations/events back through the app's existing state owner; do not let background
tasks race to mutate the same encounter. Use jitter to spread clients' requests and
capped backoff for unchanged status or transient failures, honoring `Retry-After` when
available. Pause/resume according to app lifecycle and connectivity; device cancellation
stops observation, while server job cancellation would require a separate protocol.

If measurements show excessive polling cost, evaluate an org-scoped batch status read
or shared cursor-based updates before introducing SSE/WebSockets. Notifications can
prompt a cursor fetch, but durable event replay remains the recovery mechanism after
disconnects. Any notification subscription must enforce the same authorization as the
existing reads. These are follow-up options, not required infrastructure for S8.

**S8 regression acceptance (implemented):** tests use synthetic responses and a controllable
clock; Tokio test-time utilities are enabled only as a development dependency. They verify an initial
terminal status causes no GET, unchanged status is not repeatedly printed, `done` and
`failed` stop observation, and unknown statuses remain bounded. A stalled GET/body must
not overrun the 30s window; a slow response must not overlap the next GET or cause a
catch-up burst. Exercise 401/403/404/429/5xx, malformed success bodies, disconnects, and
request timeouts, checking the safe outcome and absence of raw diagnostic content.
Assert that no observation exit resubmits audio, changes server job state, or enables a
mock transcript for a server-owned encounter. Verify a later `reload` can consume the
worker's result after local observation has timed out. No live vendor call or benchmark
claim is needed to prove these polling semantics.

**Done when:** the E5 demo runs end-to-end at a keyboard; `audio` in local mode explains itself;
`stop` after `audio` publishes `AudioStopped` and *no* `TranscriptReady` authored by the device
(verify: `GET …/events` shows the only TranscriptReady's `event_id` is the deterministic v5 id);
`transcript` shows the Deepgram/mock text after `reload`; the bounded observation and failure
cases above pass, and the CLI distinguishes a polling deadline from a failed server job.

---

### S8 verification performed

The CLI tests use a fake ChunkStatusSource and Tokio's paused test clock. They prove that a
terminal completion response causes no GET, unchanged statuses are not printed again, done and
failed terminate distinctly, unknown statuses remain bounded, a stalled request cannot exceed
the overall deadline, a per-request timeout ends early, and a slow response cannot overlap the
next request or cause a catch-up burst. Synthetic 401, 403, 404, 429, 5xx, other rejection,
malformed-response, disconnect, and wrong-chunk cases map to safe outcomes without carrying raw
diagnostics into output. MIME mapping, command parsing, and the local-mode explanation are also
covered. A real-socket remote_client test also proves put_presigned sends the signed
Content-Type and bytes without the clinician Authorization header, and that both an object-store
rejection body and a transport error omit the presigned URL and diagnostics from the returned
error.

EncounterDriver and ShiftManager unit tests prove that a server-owned stop releases capture,
publishes AudioStopped, omits device TranscriptReady, and skips device summarization. The
manager's shared stop helper makes the same choice for explicit stop, patient switching, and
shutdown. On 2026-09-10, cargo test -p er-cli passed 23 tests across its binaries and
cargo test -p er-app passed 40 unit/integration tests plus doc tests.

## S9 — Tests + the Step 6 gate

### Implemented S9 gate and acceptance mapping

S9 extends the earlier S3, S4, and S7 suites instead of creating a duplicate umbrella file.
crates/er-server/tests/worker_gate.rs now contains eight real-infrastructure tests. The new
a_wav_uploaded_through_the_client_lands_on_the_replayed_note test is the automated gate: it uses
ServerApi and RemoteRepository over a real socket, sends a synthetic WAV through a real
presigned MinIO PUT, completes it into ElasticMQ, drives WorkerCtx::poll_once with the echo STT
test double, reads the final ChunkView, and reconstructs the note from the Postgres event
stream. It asserts the transcript text, 30-second duration metadata, Idle phase, one
TranscriptReady, and the worker's deterministic UUIDv5 event id.

The poison test now seeds AudioStarted so its result can be replayed as a note. After three
failed deliveries it asserts status=failed, a bounded autopsy, the healthy segment plus a
visible failed-segment marker on the reconstructed encounter, zero messages returned from the
main queue on the redrive attempt, and the original PHI-free TranscribeChunk job in the DLQ.

| Acceptance criterion | Implemented evidence |
|---|---|
| Recorded WAV reaches a note | Full ServerApi intent → presigned PUT → completion → worker → RemoteRepository replay test |
| Chunk order is deterministic | Indexes 2, 0, 1 arrive out of order and assemble as 0, 1, 2 |
| Duplicate delivery is harmless | Replayed chunk job leaves one deterministic TranscriptReady and unchanged text |
| Assembly waits for finality | A completed non-final chunk publishes no transcript until the final chunk is terminal |
| Poison audio is retained and the note survives | Missing object fails on three deliveries, reaches the DLQ, and replays with a visible gap beside the healthy text |
| Server-authored data survives full replay | Every worker fixture now seeds AudioStarted; the full gate and poison gate both call load_patient_note |
| Door authorization and idempotency hold | audio_upload_gate.rs and audio_complete_gate.rs retain their S3/S4 tenancy, validation, HeadObject, completion, and status cases |

On 2026-09-10, cargo test -p er-server --test worker_gate -- --test-threads=1 passed all eight
tests against the running Postgres, MinIO, and ElasticMQ compose services. The focused S8 suites
also passed as recorded above. Cargo test --workspace then passed every unit, integration, gate,
and doc test against the same compose stack.

**Where:** new `er-server/tests/worker_gate.rs`; the er-pipeline unit tests landed with the
seams they cover — eight in `speech_to_text.rs` (S5), the Deepgram parsing fixtures in S6.
The door-level half of this suite **landed with the sub-steps that own it** rather than waiting
here: `audio_upload_gate.rs` (S3, 4 cases) and `audio_complete_gate.rs` (S4, 5 cases) together
cover every `audio_gate.rs` row below, and the shared fixtures they needed
(`ensure_test_audio_infra`, `test_state_with_audio`, `drain_jobs`, `tiny_wav`) are already in
`tests/common/mod.rs` for the worker suite to reuse.

**What it accomplishes:** proof, in the step's own terms — the ledger + presign protocol under
adversarial use, and the worker's §C2/§C3/§C4 obligations mechanized, including the literal
gate sentence.

**Why it's needed:** the failure modes this step exists to survive — duplicate deliveries,
out-of-order arrival, poison audio, races on assembly — are precisely the ones a happy-path
demo never exercises. Same argument as Step 5 S11, new physics.

**Test environment note (the honest cost):** `worker_gate.rs` — like `audio_complete_gate.rs`
since S4 — needs MinIO + ElasticMQ running (`docker compose up -d` — same standing requirement
Postgres already imposes) and the dev `AWS_*` variables exported. Isolation comes from *names*,
not containers: `common::ensure_test_audio_infra()` creates a per-test bucket and queue pair
suffixed with a fresh UUID — the S3/SQS analog of `#[sqlx::test]`'s per-test database. The poison
test changes its uniquely named queue to `VisibilityTimeout: 0` through the SQS API so the same
message can take three strikes immediately without affecting another test.
`common::tiny_wav(bytes)` (landed in S4) builds a minimal valid RIFF header around arbitrary
bytes, which pairs with `MockSpeechToText { echo: true }` to make *content* assertions possible:
what you upload is literally what the transcript says.

**The suites:**

```text
audio_upload_gate.rs — the door, LANDED in S3 (oneshot style, no network):
  valid_intent_persists_pending_row_and_returns_scoped_put_url   bucket + UUID-only key, 900s, signed content-type
  retry_is_idempotent_and_chunk_contract_conflicts_are_409       same body twice → one row; index/final/id conflicts
  mime_and_integer_boundaries_are_rejected_before_insert         four allowed types; bad MIME and u32::MAX write nothing
  ownership_guard_hides_missing_and_other_org_patients           org B: 404, identical to a patient that never existed

audio_complete_gate.rs — the loop closed, LANDED in S4 (real MinIO + ElasticMQ):
  complete_after_put_marks_uploaded_and_enqueues_one_job   PUT through the presigned URL, then receive the
                                                           message and decode Job::TranscribeChunk
  completion_without_bytes_is_409_and_enqueues_nothing     HeadObject is the witness — missing AND zero-byte
  repeated_completion_is_idempotent_and_finished_chunks_are_not_requeued   at-least-once, then the terminal guard
  status_read_tracks_the_ledger_without_exposing_transcripts               the full ticker; transcript never on the wire
  completion_and_status_are_org_scoped                     org B token: complete 404, status 404 — no oracle

worker_gate.rs — the pipeline under fire (spawn_server + real S3/SQS + poll_once loop):
  a_wav_uploaded_through_the_client_lands_on_the_replayed_note
      full ServerApi/RemoteRepository gate, deterministic event id, transcript on replay
  an_encounter_assembles_in_index_order_after_arriving_out_of_order
      indexes 2,0,1 become "segment zero.\n\nsegment one.\n\nsegment two."
  no_event_is_published_until_the_final_chunk_is_terminal
      non-final work cannot publish an encounter transcript
  a_replayed_job_changes_nothing
      duplicate delivery leaves one event and unchanged per-chunk text
  the_published_event_id_is_the_uuidv5_of_the_encounter
      the server-authored id is independently computable
  a_chunk_whose_audio_is_missing_becomes_a_visible_gap
      three strikes → failed row + replayed gap marker + original job in DLQ
  an_undecodable_message_is_not_deleted
      an unknown tagged job remains available for redrive
  a_job_for_an_unknown_chunk_does_not_stop_the_worker
      one poison message does not stop the next healthy job
```

**Done when:** `cargo test --workspace` is green with the compose stack up; every door-level
case maps 1:1 to an S3/S4 "done when" clause (already true — see those sub-steps); mutation
checks bite (the house discipline — the S3/S4 victims are recorded in their sections; the
worker's suggested victims: drop the deterministic id for `Uuid::now_v7()` → duplicate-delivery
test fails; sort assembly by `created_at` instead of `chunk_index` → out-of-order test fails;
delete the third-strike no-delete rule → DLQ test fails); **plus the E5 manual demo performed
once with real Deepgram audio** — that combination is the Step 6 gate.

---

### S9 completion status and remaining external check

The S8 implementation and all automated S9 acceptance criteria are complete. The workspace suite
passed with the local production-shaped services, including the literal synthetic WAV-to-note
gate and poison-to-DLQ gate. No DEEPGRAM_API_KEY was configured in the verification environment,
so the E5 keyboard walkthrough with a real Deepgram account was not performed. That remains an
external vendor/infrastructure validation rather than missing application code; Deepgram request,
response, retry, timeout, redirect, size-limit, and redaction behavior remains covered by the S6
HTTP fixture suite.

## Scope fence: what Step 6 deliberately does NOT do

| Not in Step 6 | Where it lives | Why deferring is safe |
|---|---|---|
| Server-side summarize/MDM (worker → Claude) | Step 7 | The socket is drawn and labeled in S7's code; `TranscriptReady` is the handoff artifact |
| `usage_log` + STT cost metering | Step 7 (migration 0005) | `duration_ms` lands on every chunk now — the ledger backfills the meter (audit item 10) |
| `ai-jobs` queue split | Step 7 decides | The tagged `Job` enum works one-queue or two; nothing here forecloses it |
| Real device capture, chunked recording, offline upload queue | Phase 5 | The chunk contract (client-stamped ids, index, final) is exactly what a store-and-forward device needs — that's why it's shaped this way now |
| S3 lifecycle (30d → Glacier), SSE-KMS, Secrets Manager for the Deepgram key | Step 8 (Terraform) | Dev holds synthetic audio only; §C5 documents the posture so nothing is forgotten |
| DLQ alarms, stale-encounter sweep, redrive runbook | Step 9 | Step 6 makes both states *visible* (DLQ contents, chunk rows); Step 9 makes them *paged* |
| Audio playback / presigned GET | Not planned | Nothing reads audio back in the product; transcripts are the artifact |
| S3 event notifications instead of the complete call | Not planned (pilot) | Device-driven completion keeps one protocol style and works identically on MinIO |

---

## Decisions & deviations recap

| # | Decision | Rationale |
|---|---|---|
| D6.1 | New async `SpeechToText` trait; `Transcriber` untouched — resolves the `phase4.md` §9 vs implementation-guide §6.1 conflict in §6.1's favor | Different call shapes (sync PCM device vs async file-bytes cloud); zero ripple through `EncounterDriver`/`ShiftManager`/four crates of tests (§C8) |
| D6.2 | RPITIT + `AppSpeechToText` enum, not `#[async_trait]` as §6.1 sketched | Repo precedent: `Summarizer`/`AppSummarizer` established the pattern; one async-trait style per codebase |
| D6.3 | `audio_chunks` grows `chunk_index`, `is_final`, `content_type`, `transcript`, `error`; status starts `pending` | The planned schema couldn't express the plan's own chunk contract (audit item 9); rows must precede bytes (§C1) |
| D6.4 | Per-chunk transcript stored on the chunk row, not a separate `encounter_transcripts` table | §6.3 offered both; the row is the natural home, keeps chunks queryable, saves a join and a table at pilot scale |
| D6.5 | Finality = `is_final` flag on the last chunk, refereed by a partial unique index | Survives retries/reordering like all data; no worker-watches-the-event-stream machinery; reuses the S8 referee trick |
| D6.6 | Text concatenation, never audio concatenation | WAV headers make byte-concat garbage; string-join costs nothing; boundary-word loss accepted and documented (§C3) |
| D6.7 | Worker-authored `TranscriptReady` uses a UUIDv5 deterministic `event_id` | Assembly races and duplicate deliveries collapse into S4's existing dedupe — idempotency as coordination (§C4) |
| D6.8 | Worker appends via `PostgresRepository::for_org(pool, chunk.org_id)`, no EventBus | Bus jobs (projection, client snapshots) are meaningless headless; the chunk row is the tenancy context (§C4) |
| D6.9 | Client-stamped `chunk_id` (UUIDv7) | Uniform idempotency doctrine with `event_id`/`patient_id` (Step 5 D5.3) |
| D6.10 | Explicit `/complete` call + `HeadObject` verification, not S3 event notifications | Device-driven protocol, MinIO-identical, and the client's word is not evidence (S4) |
| D6.11 | Queues/bucket created programmatically at dev boot (`ensure_audio_infra`), not via aws-cli bootstrap script (§6.2's sketch) | Same helper serves tests (per-test names); no aws-cli requirement on dev machines; ElasticMQ has no config volume anyway |
| D6.12 | `DEEPGRAM_API_KEY` optional → worker falls back to `MockSpeechToText`, loudly | CI and offline dev run the full pipeline minus the network hop; `AppSummarizer` boot precedent |
| D6.13 | `usage_log` deferred to Step 7 despite §6.4 mentioning it | §6.4 contradicts its own migration schedule and `phase4.md` §9 (audit item 10); `duration_ms` preserves the data |
| D6.14 | Third strike: mark failed + assemble-with-gap + **don't delete** → DLQ keeps the body | The alarm needs a corpse to point at (§C2); the note gets its gap either way |
| D6.15 | `content_type` is client-declared per chunk from an allowlist; nothing hardcodes ogg | §6.2's `.ogg` sketch vs the WAV gate input (audit item 15); iOS will bring m4a in Phase 5 |
| D6.16 | `ChunkView::status` stays a wire `String`, but the five legal values live in an `er-api::chunk_status` module with a shared `is_terminal()` — an addition to S2's original three-struct outline | An enum at a protocol boundary makes an old client fail to parse a status the server added (house style: `ShiftView::status`, `NoteView::phase`); the constants recover compile-time checking without touching the wire format, and `is_terminal` is one definition for the two places that branch on it — the worker's assembly gate (S7, §C3) and the CLI's poll loop (S8) |
| D6.17 | S2 ships four in-crate contract tests plus a `serde_json` **dev**-dependency, rather than deferring all type checking to S9 | `cargo check` proves the DTOs compile, not that their JSON field names are what both sides expect; a hand-written-JSON assertion catches a rename that a round-trip test would happily let through. A dev-dependency is compiled only for `cargo test`, so the shipped no-features dependency graph is unchanged |
| D6.18 | `HeadObject` failures are split: `NotFound` → `409 chunk_not_uploaded`, everything else → `500`, rather than the outline's blanket 409 | The two are different owners' problems. Telling a device "you didn't upload" when the truth is "we cannot reach our own bucket" sends a healthy client into a retry loop against an outage it cannot fix, and hides the outage from the only people who can |
| D6.19 | A completion for an already-terminal chunk (`done`/`failed`) is `200` but is **not** re-queued — a narrowing of the outline's "may re-enqueue" | A job for finished work is one the worker can only no-op on, and each wasted delivery is noise in Step 9's DLQ alarm. The guard is `is_terminal`, deliberately *not* "only when the row transitioned": the mark-succeeded-but-enqueue-failed case must still recover on the client's retry, and it only does if an `uploaded` row can be re-enqueued |
| D6.20 | `MockSpeechToText`'s echo mode returns the container's **payload** (the RIFF `data` chunk), not the raw buffer the outline sketched | The outline's `String::from_utf8_lossy(audio)` would prefix every echoed transcript with `RIFF0\0\0\0WAVEfmt …`, and the assertion the mode exists to enable — S9's assembled transcript equals `"segment zero.\n\nsegment one.\n\nsegment two."` exactly — would degrade into substring guessing. Fifteen lines of RIFF chunk-walking buy character-for-character equality on the one property (§C3 index ordering) that is otherwise invisible |
| D6.21 | The `cloud-stt` feature and its optional deps land in S5; the `AppSpeechToText::Deepgram` variant lands in S6 with the module it names | Naming `crate::deepgram::DeepgramTranscriber` a step early breaks `cargo check --features cloud-stt` for the length of a sub-step, and a feature flag nobody can compile is a trap rather than a fence. Declaring the fence first is also what makes "no reqwest in the default tree" a check with a meaning — you can see through it before anything is behind it |
| D6.22 | `MockSpeechToText` **rejects** an empty `content_type` instead of ignoring the argument | Every chunk row carries a content type (`NOT NULL` since S0, allowlisted in S3), so a caller reaching the seam without one has lost the ledger's value in transit. A permissive stub would let that reach the first real Deepgram call as a `400`; a strict mock turns it into a unit-test failure. A test double that accepts anything cannot catch a caller that sends nothing |
| D6.23 | A transcript field that is *absent* is an error; one that is present but `""` is **silence** and returns `Ok` — a narrowing of the outline's blanket "a 200 with no transcript → Err" | The two are different events with different owners. Neither `results.utterances` nor `results.channels[0].alternatives[0].transcript` present means the vendor answered a request it did not perform, or our own walk is following a path a schema change renamed — a bug, and one worth a readable cause in the DLQ. A present `""` is a chunk cut while nobody was talking, which happens constantly in a real ED, and treating it as a failure would cost that encounter three vendor round trips, a dead-letter message, and a `[audio segment N unavailable]` gap marker in a medical record where the truth is simply that the room was quiet |
| D6.24 | `ATTEMPT_TIMEOUT` is **60 s**, not the outline's 300 s, and a timed-out attempt is **not** retried | 300 s is the queue's entire `VisibilityTimeout`, so the outline's client would allow `3 × 300 s + backoff ≈ 901 s` of work inside a 300 s window — SQS would redeliver the chunk to a second worker while the first was still transcribing, and Deepgram would bill for both. 60 s is ~10× generous for the ~60 s chunks §C3 describes and leaves 118.5 s of the budget for the object fetch, the row writes, assembly and the event append. Not retrying a timeout follows from the same arithmetic: that attempt has already spent 60 s, and a request that could not finish in ten times the expected duration is not the blip the inner loop exists for. `the_retry_budget_fits_inside_the_sqs_visibility_timeout` asserts the sum, so raising either constant without raising the queue attribute fails in CI |
| D6.25 | `mip_opt_out=true` is sent on **every** request, rather than left to an account setting | §C5 requires Deepgram's training/retention controls off before real patient audio flows. A console checkbox is a control that a new account, a new environment, or a re-provisioned key silently loses; a query parameter is a control that travels with the code and is visible in review. It does not replace the BAA (E2) — a request parameter is not a legal instrument — but a control that *can* be code should not be something somebody has to remember |
| D6.26 | `DeepgramTranscriber::new(api_key)` takes the key; it does **not** read `DEEPGRAM_API_KEY`, unlike `ClaudeSummarizer::new()` | `er-ai` is server-side by nature; `er-pipeline` also compiles for a phone, and reaching for `std::env` inside it would put an environment-variable dependency in the one crate whose selling point is having none. `Config::deepgram_api_key` already owns the value (S1) and `optional_var` already normalises a blank `DEEPGRAM_API_KEY=` to `None`, so the D6.12 fallback keeps working untouched. The constructor still refuses a blank key as defence in depth: a caller that builds one directly should not learn about it as a `401` three strikes into a DLQ |
| D6.27 | `cloud-stt` grows a third optional dependency, `tokio` — a Cargo.toml delta S5's sketch did not anticipate | The backoff between retries has to be `tokio::time::sleep`; `std::thread::sleep` inside an async worker parks a runtime thread for the duration. Adding it as an *optional* dependency gated on `cloud-stt` keeps the device fence exactly as strong — `cargo tree -p er-pipeline -e normal` still shows neither `reqwest` nor `tokio` by default — while the one crate that turns the feature on (`er-server`, in S7) already compiles `tokio` with `features = ["full"]` anyway. The existing `tokio` **dev**-dependency stays, because `#[tokio::test]` is still needed in the no-feature build |
| D6.28 | `wait_time_seconds` is a field on `WorkerCtx` rather than a hardcoded `1` in `poll_once` (S7) | The outline's code hardcoded `.wait_time_seconds(1)` while its own comment said "the BINARY passes 20" — both cannot be true of one function. As configuration, the binary long-polls for 20 s (§C2: one held connection instead of a busy loop of empty receives) and tests use 0 and are not paced by a network wait |
| D6.29 | The worker's duplicate-delivery shrug tests `is_terminal(status)`, not `status == "done"` (S7) | `failed` is terminal too, and reprocessing one is impossible anyway — `mark_chunk_transcribing` accepts only `uploaded`/`transcribing`. Striking a redundant message out over an already-recorded failure would put a *second* corpse in the DLQ for one incident and dilute the Step 9 alarm. It also honours D6.16: one definition of "finished", so the worker and the CLI cannot disagree |
| D6.30 | A `done` chunk with an empty transcript contributes nothing to the assembled text (S7) | S6's D6.23 made silence a successful empty transcript rather than an error, which left S7 holding the consequence. Joining `""` with `"\n\n"` separators punches a blank hole in the note that reads as a formatting bug, and a gap marker would be an outright lie — the audio was fine, the room was quiet. Only a genuine `failed` earns a marker |
| D6.31 | Only the SQS *receive* sits inside `run`'s `tokio::select!`; message processing runs outside it (S7) | `tokio::select!` drops the losing future, so anything inside it is cancelled mid-`await`. The first draft selected over the whole `poll_once` and its comment claimed in-flight work would finish — the opposite of what the code did. A cancelled `handle_message` strands a chunk at `transcribing` and makes the redelivery pay for a Deepgram call already made. Cancelling a receive is free, so the signal races only that; the error backoff is interruptible for the same reason |
| D6.32 | `worker::MAX_DELIVERIES` duplicates `aws::AUDIO_JOB_MAX_RECEIVE_COUNT` instead of sharing one constant (S7) | The two sit on opposite sides of the SQS API — one configures the redrive policy at queue creation, the other recognises the final delivery from inside the consumer — so sharing would make `worker.rs` depend on queue-construction internals. The duplication is named in both doc comments, so changing one is visibly a change to both. Listed as a known limitation, not a hidden one |

---

## External tool setup & manual walkthrough

### E1 — The local cloud + env

```bash
docker compose up -d postgres minio elasticmq     # minio console: http://localhost:9001 (dev/devdevdev)
# .env additions from S1 (AUDIO_BUCKET, STT_QUEUE, AWS_* creds, optional DEEPGRAM_API_KEY)

# After S0's migration lands + any new sqlx query, refresh the offline cache (the Step 3
# ritual): run against the dev DB, then commit the .sqlx delta with the code. The cache
# lives at the WORKSPACE root, so prepare from the root with --workspace — a per-crate
# `cargo sqlx prepare` writes a second cache the build never reads. Skipping this breaks
# `cargo build` without a DATABASE_URL — i.e. the Docker image — and nothing else, which is
# exactly why it can rot unnoticed for a whole step (it did: the cache was last written in
# Step 3 and was 11 queries stale by S4).
set -a && . ./.env && set +a
cargo sqlx migrate run --source crates/er-server/migrations
cargo sqlx prepare --workspace -- --all-targets
```

### E2 — Deepgram account (manual, before real audio)

Create an API key at console.deepgram.com (new accounts carry free credit — enough for the
whole pilot's testing). Three boxes to tick while you're there: confirm `nova-3-medical` is
available to your project (E4's curl will also tell you — a 4xx naming an unknown model means
fall back to `nova-3` and note it); **verify `mip_opt_out` is still the current name** of the
Model Improvement Program opt-out (§C5) — S6 already sends `mip_opt_out=true` on every request
(D6.25), so the only manual job left here is confirming the vendor has not renamed the parameter
out from under us, and setting the account-level control too if one exists; and locate the
BAA/HIPAA page — **no real patient audio before that paperwork exists**, synthetic vignettes only
until then. Put the key in `.env`; it never enters the repo or the image (Step 8 moves it to
Secrets Manager). A blank `DEEPGRAM_API_KEY=` is *not* an error: `optional_var` normalises it to
`None` and the worker boots into `MockSpeechToText`, loudly (D6.12).

### E3 — Run the pair

```bash
set -a && . ./.env && set +a
cargo run -p er-server                      # terminal 1 — the API
cargo run -p er-server --bin er-worker      # terminal 2 — watch it announce Deepgram vs Mock
TOKEN=$(cargo run -q -p er-server --bin mint_dev_token -- token --sub <your dev clinician sub>)
```

### E4 — Drive the protocol by hand (every flag explained once)

```bash
PATIENT=$(uuidgen); ENC=$(uuidgen); CHUNK=$(uuidgen)
AUTH="Authorization: Bearer $TOKEN"

# Register the patient (S3 of step 5 — the worker's event needs AudioStarted's patient to exist)
curl -s -X POST localhost:8080/v1/patients -H "$AUTH" -H 'content-type: application/json' \
  -d "{\"patient_id\":\"$PATIENT\",\"chief_complaint\":\"chest pain\"}"

# AudioStarted first — §C4's ordering contract, done by hand here (the CLI's `start` does it for you)
curl -s -X POST localhost:8080/v1/patients/$PATIENT/events -H "$AUTH" -H 'content-type: application/json' \
  -d "{\"events\":[{\"event_id\":\"$(uuidgen)\",\"event\":{\"AudioStarted\":{\"patient_id\":\"$PATIENT\",\"encounter_id\":\"$ENC\",\"capture_mode\":\"Ambient\",\"clinical_occurred_at\":\"$(date -u +%FT%TZ)\"}}}]}"

# 1. Intent → capture the valet key.  jq -r prints the raw string (no JSON quotes) so the
#    shell variable holds a usable URL.
URL=$(curl -s -X POST localhost:8080/v1/patients/$PATIENT/encounters/$ENC/audio \
  -H "$AUTH" -H 'content-type: application/json' \
  -d "{\"chunk_id\":\"$CHUNK\",\"chunk_index\":0,\"is_final\":true,\"content_type\":\"audio/wav\"}" \
  | jq -r .upload_url)

# 2. PUT the bytes. -T uploads a file as the raw request body (--data-binary @file is the
#    equivalent; NEVER -d, which mangles binary — §C1). No auth header: the URL is the auth.
#    The content-type MUST match the intent's declaration — it was signed (§C1).
curl -T vignette.wav "$URL" -H 'content-type: audio/wav'

# 3. Complete → watch terminal 2 wake up within one long-poll (≤20s).
curl -s -X POST localhost:8080/v1/audio/$CHUNK/complete -H "$AUTH"

# 4. Poll the ledger until "done":
curl -s localhost:8080/v1/audio/$CHUNK -H "$AUTH" | jq '{status, duration_ms}'

# 5. The payoff — the server-authored event, in the same stream as everything else:
curl -s "localhost:8080/v1/patients/$PATIENT/events?since=0" -H "$AUTH" \
  | jq '.events[] | select(.event.TranscriptReady) | {sequence_id, event_id}'
# That event_id is UUIDv5(TRANSCRIPT_EVENT_NS, ENC) — deterministic. Re-run the complete
# call and the worker: the id, the sequence, and the count do not move. §C2/§C4, observable.
```

For `vignette.wav`: record ~30–60 seconds of a scripted two-voice fake encounter (phone voice
memo → convert: `ffmpeg -i memo.m4a -ar 16000 -ac 1 vignette.wav`). Scripted and synthetic —
E2's BAA gate applies to anything real.

### E5 — The gate, performed (CLI, two roles)

```bash
ER_SERVER_URL=http://localhost:8080 ER_TOKEN=$TOKEN cargo run --bin er-cli
> new chest pain
> switch 1
> start ambient            # AudioStarted upsyncs — the ordering §C4 depends on
> audio ./vignette.wav     # intent → PUT → complete → status ticker: pending…uploaded…done
> stop                     # AudioStopped only — no mock transcript enters the record (S8)
> reload                   # the Step 5 cursor delivers the worker's TranscriptReady
> transcript               # ← real speech, transcribed in the cloud: the Step 6 gate sentence
```

### E6 — Peek at the truth

```bash
# The ledger:
docker exec -it er-note-app-postgres-1 psql -U postgres -d ernote \
  -c "SELECT chunk_index, is_final, status, duration_ms, left(coalesce(transcript,''),40) FROM audio_chunks ORDER BY created_at DESC LIMIT 5;"

# The bytes (MinIO console at :9001, or):
aws --endpoint-url http://localhost:9000 s3 ls s3://er-audio-dev/ --recursive

# The morgue — after deliberately poisoning one (upload, then delete the object, then complete):
aws --endpoint-url http://localhost:9324 sqs receive-message \
  --queue-url http://localhost:9324/000000000000/stt-jobs-dlq
```

---

*Written 2026-08-13, audited against the working tree at Phase 4 Step 5 complete (S9/S10/S11
landed, 158 workspace tests green). Companion to `phase4-step5-implementation-steps.md`; concept
references of the form "Step 5 §C…" point there.*
