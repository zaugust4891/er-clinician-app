# Phase 4 — Step 5 Implementation Steps (Core API + Sync Protocol + the Remote Client)

*Companion to `phase4.md` (§2 D10 sync protocol, §5 API surface, §9 Step 5) and successor to
`phase4-step4-implementation-steps.md`. Step 4 built the front door — every `/v1` request now
arrives as a verified `AuthedClinician` and every database handle is org-scoped. Step 5 builds
what's behind the door: the endpoints that let a client register patients, run shifts, push and
pull events, and read notes — plus the client itself, so the existing CLI can drive a full patient
lifecycle against the server before a single line of Swift exists. Unlike Step 4, this step's
concepts and build order live in **one document**: §C1–§C9 teach the ideas, S0–S11 build them.*

**The one-sentence goal:** by the end of Step 5, `er-cli` pointed at `ER_SERVER_URL` completes
`register → start/stop encounters → labs/meds/dx/dispo → note → export` with every event stored in
the server's Postgres instead of the local SQLite file — and a second CLI process, logged in as the
same clinician, resumes that exact shift from the cloud.

**The demo that explains why this step exists:** a doctor's phone dies mid-shift in the trauma bay.
They grab a loaner device, log in, and their entire shift — every patient, every encounter, every
half-finished note — is already there. That is what "the server is the system of record" means in
human terms, and Step 5 is where it becomes true.

---

## Table of contents

- [0. Where Step 5 sits in the app's flow](#0-where-step-5-sits-in-the-apps-flow)
- [Current state audit](#current-state-audit-what-this-repo-actually-has-today)
- [Target file layout after Step 5](#target-file-layout-after-step-5)
- [Concepts §C1–§C9](#concepts) (read before the sub-steps; each sub-step points back here)
- [S0 — the `er-api` contract crate](#s0--the-er-api-crate-the-wire-contract)
- [S1 — migration: `patients`, `shifts`, `shift_patients`](#s1--the-care-model-migration-patients-shifts-shift_patients)
- [S2 — `ApiError`: one error type, opaque responses](#s2--apierror-one-error-type-that-becomes-http-responses)
- [S3 — patient registration + the ownership guard](#s3--post-v1patients--the-ownership-guard)
- [S4 — event upsync (the write half of the protocol)](#s4--event-upsync-post-v1patientsidevents)
- [S5 — event downsync (the read half)](#s5--event-downsync-get-v1patientsideventssincen)
- [S6 — snapshot sync](#s6--snapshot-sync-put--get-v1patientsidsnapshot)
- [S7 — read-side endpoints: note, export, stats](#s7--read-side-endpoints-note-noteexport-stats)
- [S8 — shifts](#s8--shifts-start-end-fetch-resume)
- [S9 — the client: `ServerApi` + `RemoteRepository`](#s9--the-client-serverapi--remoterepository-er-api-client-feature)
- [S10 — CLI remote mode](#s10--cli-remote-mode-the-one-line-swap-that-proves-the-architecture)
- [S11 — tests + the gate](#s11--tests--the-step-5-gate)
- [Scope fence: what Step 5 deliberately does NOT do](#scope-fence-what-step-5-deliberately-does-not-do)
- [Decisions & deviations recap](#decisions--deviations-recap)
- [External tool setup & manual walkthrough](#external-tool-setup--manual-walkthrough)

---

## 0. Where Step 5 sits in the app's flow

Everything built in Phases 0–3 runs inside one process: the CLI's `EventBus` persists events to a
local SQLite file, projects them into an in-memory map, and the note is replayed from that local
event stream. Step 3 added a second storage backend (Postgres) and Step 4 added a locked front
door. But nothing *talks across the wire yet* — the server can store events, and nobody sends it
any.

Step 5 closes that loop. After it, the same event that used to travel

```
ShiftManager ─▶ EventBus.publish ─▶ SqliteRepository ─▶ er_notes.db (this machine)
```

can instead travel

```
ShiftManager ─▶ EventBus.publish ─▶ RemoteRepository ─▶ HTTP POST /v1/patients/{id}/events
                                                            │  (JSON over TLS, JWT attached)
                                                            ▼
                                       require_auth ─▶ append_events handler
                                                            │
                                              AppState::repo_for(&authed)      ← org from token
                                                            ▼
                                       PostgresRepository (org-scoped) ─▶ RDS/dockerized Postgres
```

and the reverse read path lets any device rebuild the note:

```
GET /v1/patients/{id}/events?since=N ─▶ StoredEvents JSON ─▶ er_domain::replay::replay(...)
                                                             (the SAME pure function the CLI,
                                                              the server, and the future iPhone
                                                              all run — one codebase, both sides
                                                              of the wire)
```

Three things make this step disproportionately valuable:

1. **It converts the event-sourcing investment into a sync protocol almost for free.** The plan's
   core insight (`phase4.md` §1): upload is `append_event`, download is `get_events_since` — the
   *exact* operations the `Repository` trait has defined since Phase 2. Step 5 doesn't design a
   new protocol; it puts HTTP in front of an existing one.
2. **It proves the API contract with a real client before Swift exists.** The CLI-as-client gate
   is the cheapest possible contract test: if the Rust CLI can drive a full lifecycle through
   `RemoteRepository`, the Phase 5 iOS app is consuming a *proven* API, not a guessed one.
3. **It kills `shift.json`.** Shift metadata was the one thing never event-sourced — a local file
   wart. Step 5 moves it into server tables, which is what makes the dropped-phone resume story
   work.

What Step 5 does **not** move: audio, speech-to-text, and AI generation stay exactly where they
are (mock audio + local summarizer in the CLI). Those relocate server-side in Steps 6 and 7. Step
5 is purely the **data plane** — getting events, notes, and shift state flowing over the wire with
tenancy, idempotency, and ordering done right.

---

## Current state audit (what this repo actually has today)

Facts discovered by inspecting the working tree that **change or sharpen the plan as written in
`phase4.md`** — read these first so the older document doesn't mislead you:

1. **`er-cli` is a binary-only crate — `RemoteRepository` cannot live there.** `phase4.md` §9 says
   "RemoteRepository in er-cli," but `crates/er-cli` has no `src/lib.rs`, only `main.rs` and two
   extra `[[bin]]` targets. In Rust, integration tests (`tests/*.rs`) and other crates can only
   link against a crate's *library* target — code inside a binary target is invisible to both. A
   `RemoteRepository` in `er-cli` would be untestable by the contract suite and unusable by Phase
   5's `er-ffi`. **Correction: the wire types and the client live in a new `er-api` crate** (S0,
   S9), and `er-cli` merely constructs them. The plan's *intent* (CLI is the first consumer) is
   preserved; only the code's home moves.

2. **`crates/er-server/src/error.rs` exists but is empty.** S2 fills it with `ApiError`. Today
   `patient_note` hand-maps errors to `StatusCode` (`routes.rs:41`) — that pattern doesn't scale
   to ten handlers.

3. **The client already stamps event ids.** `EventBus::publish` mints a `Uuid::now_v7()` per event
   before persisting (`er-app/src/event_bus.rs:36`), and its comment explicitly anticipates this
   step: *"The sync API (Step 5) will instead carry an id the remote client already stamped."*
   When the CLI swaps in `RemoteRepository`, that same id travels in the request body and becomes
   the server-side dedupe key. Nothing to build — just don't break it.

4. **`PostgresRepository::sequence_for` is not org-scoped** (`repository.rs:20-29`). It looks up a
   sequence id by `event_id` alone. Harmless while the server had no write endpoint; the moment
   S4 exposes one, it becomes a small cross-tenant crack (§C6 explains, S4 fixes).

5. **`PatientRecord` carries PHI fields the server must never see.** The domain type has
   `first_name`, `last_name`, `age`, `room` (`er-domain/src/patient.rs`). The server's `patients`
   table (S1) deliberately stores only `chief_complaint` + `display_label`. In Step 5 the name/age
   fields simply never leave the device — the wire DTO doesn't have slots for them, so the
   compiler enforces the minimization (§C1).

6. **The generic contract suite already exists.** `er-server/tests/repository_contract.rs` holds
   `suite(Arc<dyn Repository>)` and runs it against SQLite and Postgres. S11 adds the third run
   (Remote) — with one small, instructive refactor (the suite gains a "how do I create a patient
   here" hook, §S11).

7. **Nothing yet guards against the Postgres sequence commit-order anomaly.** With exactly one
   writer (the tests) it can't occur. The moment two connections can append for the same patient
   — an API task and, in Step 6, a worker — a downsync reader can *permanently skip an event*.
   §C5 teaches the failure; S4 installs the two-line fix. This is the single most important
   correctness item in this document.

Also inherited and ready: the auth gate end to end (`require_auth` → `AuthedClinician` extractor),
`AppState::repo_for(&authed)` as the only data-access pattern (`state.rs:57`), idempotent
`append_event` with `ON CONFLICT (event_id) DO NOTHING` on both backends, `#[sqlx::test]`
per-test pristine databases built from `./migrations`, dev-token minting
(`scripts/dev-token.sh`, `mint` helper in `tests/auth_gate.rs`), and `docker-compose.yml` with
Postgres on host port **5433**.

### Target file layout after Step 5

```
er-note-app/
├── Cargo.toml                        (S0: er-api added to workspace.dependencies)
├── crates/
│   ├── er-api/                       (S0/S9: NEW — the wire contract + reference client)
│   │   ├── Cargo.toml                (feature "client" gates reqwest/er-store/async-trait)
│   │   └── src/
│   │       ├── lib.rs
│   │       ├── types.rs              (S0: every request/response body, serde-only)
│   │       └── client.rs             (S9: ServerApi + RemoteRepository, cfg(feature="client"))
│   ├── er-server/
│   │   ├── migrations/
│   │   │   └── 2026XXXXXXXXXX_care_model.sql   (S1: patients, shifts, shift_patients)
│   │   ├── src/
│   │   │   ├── error.rs              (S2: ApiError — was empty)
│   │   │   ├── repository.rs         (S4: advisory lock; scoped sequence_for; inherent
│   │   │   │                              patient/shift methods for the handlers)
│   │   │   ├── routes.rs             (S3–S8: grows from 2 routes to ~12; split into
│   │   │   │                              routes/{mod,patients,events,notes,shifts}.rs
│   │   │   │                              when it passes ~300 lines)
│   │   │   └── state.rs              (untouched — repo_for already the pattern)
│   │   └── tests/
│   │       ├── repository_contract.rs (S11: third run of the suite, via a patient factory)
│   │       ├── sync_gate.rs           (S11: HTTP-level protocol tests)
│   │       └── common/mod.rs          (S11: mint/seed helpers shared across test files)
│   ├── er-store/                     (S9: optional additive StoreError::Remote variant)
│   ├── er-app/                       (S10: ShiftManager::register_patient_with_id — tiny)
│   └── er-cli/
│       └── src/main.rs               (S10: remote mode — repo swap + server-side shift boot)
```

---

## Concepts

*Nine ideas carry this entire step. Each is explained the long way here, once, so the sub-steps
can stay terse. If a sub-step feels like magic, the § it cites is the missing piece.*

### §C1 — A wire contract, and why it's a crate

When two programs talk over a network, they need to agree — exactly — on the *shape* of every
message: which fields exist, what they're named, what type each one is, which are optional. That
agreement is the **wire contract**. Break it and you get the worst class of bug: both sides
compile, both sides run, and the failure appears only when a message crosses the boundary —
possibly weeks later, on a device you don't control.

Most teams write the contract down as documentation (an OpenAPI file) and hope both sides follow
it. We can do something stronger, because both sides of our wire are Rust: **make the contract a
crate** (`er-api`) containing plain structs, and have the server and the client both import it.
Now "the client and server disagree about a field" is not a runtime surprise — it is a *compile
error*. The compiler becomes the contract enforcement mechanism. When Phase 5 needs a Swift
contract, the OpenAPI file gets generated *from* these same types (utoipa annotations, Step 10),
so there is exactly one source of truth from CLI to iPhone.

Two kinds of types appear in the contract, and the distinction matters:

- **Domain types used as vocabulary.** `NoteEvent` — the thing the whole system is made of —
  crosses the wire as-is. Duplicating it into a parallel "wire event" type would create a
  translation layer that can silently drift from the real thing. The cost of this choice: a change
  to `NoteEvent`'s shape is a change to the wire format, so once real devices exist, changes must
  be *additive* (new optional fields, new variants — never renames or removals). The `/v1` path
  prefix is the escape hatch: if the contract must ever break, `/v2` routes carry the new shape
  while `/v1` keeps serving old clients.
- **DTOs (data transfer objects) for everything else.** A DTO is a struct that exists *only* to
  describe a message — `NoteView`, `ShiftView`, `RegisterPatientRequest`. The alternative — 
  serializing internal aggregates like `PatientNote` straight onto the wire — couples every
  internal refactor to every deployed client. A `NoteView` lets `PatientNote` evolve freely; only
  the explicit `From<&PatientNote>` conversion needs updating, and the compiler points at it.

**What JSON is, and what serde does.** JSON is the text format the messages travel in: objects in
braces with quoted keys (`{"chief_complaint": "chest pain"}`), arrays in brackets, strings,
numbers, `true/false/null`. Rust doesn't speak JSON natively; **serde** is the library that
bridges the gap. `#[derive(Serialize)]` on a struct generates the code that turns it into JSON
text; `#[derive(Deserialize)]` generates the reverse. Field names pass through as-is — Rust's
`snake_case` becomes JSON `snake_case` keys, which is our convention on the wire (Swift decodes it
with one `keyDecodingStrategy` setting later).

One serde behavior is a deliberate *feature* here: by default, deserialization **ignores unknown
fields**. If a v1.3 client sends a field the v1.2 server doesn't know, the server doesn't error —
it reads what it understands. That tolerance is what lets you deploy the server and the app on
different days. (There is a `#[serde(deny_unknown_fields)]` attribute; we deliberately do *not*
use it, for exactly this reason.)

One JSON shape will look alien the first time you see it: **how serde writes an enum**. Rust's
`NoteEvent::AudioStopped { patient_id, ... }` becomes

```json
{ "AudioStopped": { "patient_id": "0198c...", "encounter_id": "0198c...", "clinical_occurred_at": "2026-08-02T17:03:11Z" } }
```

— an object with exactly one key, the variant's name, whose value holds the fields. This is
called the *externally tagged* representation, it's serde's default, and it is **already** the
format sitting in every `events.payload` column in both SQLite and Postgres. The wire simply
reuses it, which is why replaying downloaded events is byte-for-byte the same operation as
replaying local ones.

**HIPAA:** the contract crate is also where PHI minimization becomes structural. The wire DTO for
a patient has fields for a chief complaint and a room-style label — and *no fields at all* for
name, age, or MRN. A future developer cannot "accidentally" send a patient name to the server;
there is nowhere to put it. Minimization enforced by a type system beats minimization enforced by
a code-review checklist.

### §C2 — The sync protocol in plain words: at-least-once + idempotent = exactly-once

The device (today the CLI, in Phase 5 the iPhone) works in a place with dead zones. So the rule
is **store-and-forward**: writes land in local storage first, then get pushed to the server when
the network allows. The push can fail halfway. And here is the uncomfortable truth every
distributed system lives with: when a network call fails, *you cannot know whether the server
processed it*. Maybe the request never arrived. Maybe it arrived, was fully processed, and only
the *response* got lost. From the client's side these are indistinguishable.

Given that, you have exactly two honest options:

- **At-most-once:** never retry. If the response was lost but the write happened, fine; if the
  request was lost, the event is *gone*. For a medical record, silently losing an event is
  disqualifying.
- **At-least-once:** always retry until you get a confirmed response. Now nothing is ever lost —
  but the same event may be *delivered* twice.

We choose at-least-once, which means the server must make duplicate delivery harmless. The tool
for that is an **idempotency key**: a unique identifier the *client* attaches to the operation
itself (not to the request). Ours is `event_id`, a UUIDv7 stamped by `EventBus::publish` at the
moment of creation. The server's insert says `ON CONFLICT (event_id) DO NOTHING` — "if a row with
this id already exists, do nothing" — and then returns the sequence number of whichever row exists.
Deliver the same event once or five times: the database ends up in the identical state, and the
client gets the identical answer. The industry phrase is: *exactly-once delivery is impossible;
exactly-once **effect** is achievable.* The `event_id` is how.

This single property quietly powers half the roadmap:

- **Crash-safe uploads (Phase 5):** the device can re-send its whole outbound queue after every
  reconnect without bookkeeping about what "probably" got through.
- **Horizontal scaling:** a retry can land on a *different* server task than the original (behind
  a load balancer it usually will). Because the dedupe lives in the shared database, not in server
  memory, any task gives the correct answer. No sticky sessions, no coordination.
- **Batching:** S4's endpoint accepts a *batch* of events but needs no transaction spanning them.
  If a batch fails at event 7 of 20, the client resends all 20; the first 6 dedupe to their
  original sequence ids and the rest insert. Idempotency *is* the recovery mechanism.

The down direction is simpler: the client asks "give me everything for this patient after
sequence N" (§C3). Crucially, *server-authored* events — the `TranscriptReady` and
`EncounterSummarized` the Step 6/7 worker will publish — flow to the device through this same
cursor. One mechanism, no special cases: the device doesn't distinguish "my events, echoed back"
from "events the cloud created for me."

### §C3 — Cursors, not offsets

There are two classic ways to page through a growing list. **Offset paging** ("give me rows
100–199") breaks the instant the list grows underneath you — insert one row and every offset
shifts, so you see duplicates or miss rows. **Cursor paging** fixes this by keying off a *value in
the data*: "give me rows **after** the last one I saw." Our cursor is `sequence_id` — the
`BIGSERIAL` primary key Postgres assigns each event (a 64-bit integer that the database
auto-increments on insert; SQLite's rowid plays the same role on-device).

The client protocol is a loop a first-year student could hold in their head:

```
cursor = highest sequence_id I have stored for this patient (0 if none)
loop:
    page = GET /v1/patients/{id}/events?since={cursor}&limit=500
    apply page.events to local store, in order
    cursor = last event's sequence_id
    if !page.has_more: break
```

Restart-safe (persist the cursor, resume anywhere), duplicate-free (strictly `>` comparison), and
it needs no server-side session state — the client *is* the state. The `(patient_id,
sequence_id)` index created back in the events migration is exactly the index this query wants;
at pilot scale each request is an index range-scan measured in microseconds.

Two subtleties worth pinning:

- The sequence is **global across patients**, not per-patient (patient A's events might be
  41, 47, 52). That's fine: the cursor contract is only "strictly increasing per patient," which a
  global sequence satisfies. Nobody should ever do arithmetic on the gaps.
- A `u64` sequence in JSON becomes a plain number. JavaScript clients famously corrupt integers
  above 2^53; Swift's `Int64` does not, and no JS client is planned. Noted so the choice is
  conscious, not accidental.

**Why polling, not a live socket connection?** Because the product thesis says the doctor is
*not* staring at the screen mid-encounter — ambient capture is the whole point. A WebSocket (a
persistent two-way connection for server-initiated push) would drag in connection state, and the
moment there are two API tasks, a shared pub/sub layer (the Redis trigger in `phase4.md` D7) — 
real complexity purchased for latency nobody asked for. Poll-on-open and poll-after-actions wins
until pilot feedback says otherwise (`phase4.md` Q3).

### §C4 — The HTTP vocabulary this step actually uses

HTTP is a request/response protocol: the client sends a **method** + **path** + **headers** +
optional **body**; the server answers with a **status code** + headers + body. The subset Step 5
uses, and the reasoning behind each choice:

**Methods.** `GET` = read, must never change state (proxies and browsers assume they can repeat a
GET freely — which is also why our GETs are safe to retry blindly). `POST` = "do this operation"
(register, append, start). `PUT` = "store this thing at this identity, replacing what's there" — 
fits snapshots, where the latest one wins.

**Where data rides, and why it matters for PHI.**

- The **path** carries identifiers: `/v1/patients/0198…/events`. UUIDs are random identifiers,
  meaningless without our database, and acceptable in a path.
- The **query string** (after `?`) carries read parameters: `?since=41&limit=500`.
- The **body** carries everything else, as JSON.
- The **`Authorization` header** carries the JWT (Step 4's territory); the **`Content-Type`
  header** declares the body format (`application/json`, or `text/plain; charset=utf-8` for the
  export endpoint).

The load-bearing rule: **PHI never rides in a path or query string.** URLs are the most-logged
strings on the internet — load balancer access logs, proxy logs, tracing spans all record them by
default, and none of those systems know they're holding medical data. A chief complaint, a
transcript fragment, a room label in a URL would leak PHI into every log tier. Bodies, by
contrast, are not logged unless someone writes code to log them (and S2 sets the rule that we
never do). This is why event *content* is always in a POST body and only opaque UUIDs appear in
paths.

**Status codes used in Step 5, and the division of labor:**

| Code | Name | Means here |
|---|---|---|
| 200 | OK | Success; body has the answer. (Purists use 201 for creations; we return 200 + body everywhere for one fewer thing for clients to branch on.) |
| 400 | Bad Request | The request itself is malformed *in a way the client should fix*: batch too big, event's patient doesn't match the path. Terse machine-readable reason in the body. |
| 401 | Unauthorized | Step 4's gate: no/bad token. Never from Step 5 handlers. |
| 404 | Not Found | Doesn't exist **or belongs to another org** — deliberately indistinguishable (Step 4's fail-closed doctrine, continued: a 403 would confirm to an attacker that the resource exists). |
| 409 | Conflict | Valid request, but state forbids it: starting a shift while one is active. |
| 413 | Payload Too Large | Body over the configured limit (axum emits this for us). |
| 500 | Internal Server Error | Our bug. Body says nothing (§C4→S2); logs say everything. |

### §C5 — The commit-order anomaly: how a cursor can permanently miss an event

This is the one genuinely subtle correctness problem in Step 5, and it is invisible until the
worst possible moment, so walk through it slowly.

Postgres hands out `BIGSERIAL` values from a shared counter **at insert time, inside the writing
transaction** — but transactions don't *commit* in the order they *started*. Two connections
appending events for the same patient:

```
time →
Tx A: BEGIN … INSERT (gets sequence_id 100) … [pause: GC, packet loss, whatever] … COMMIT
Tx B:        BEGIN … INSERT (gets sequence_id 101) … COMMIT
Reader:                                    GET ?since=99  → sees {101}   (100 isn't committed yet —
                                                                          to a reader it doesn't exist)
                                           cursor := 101
Tx A commits. Row 100 exists now.
Reader:                                    GET ?since=101 → sees nothing new
```

Row 100 has fallen *behind* the reader's cursor forever. No error occurred anywhere. The device's
copy of the record is silently missing one event — and in this system an event might be a
medication administration. "Silently incomplete medical record" is the exact failure class this
entire architecture exists to prevent, so it gets fixed *before* the second writer exists (the
Step 6 worker), not after.

Could it happen today? No — the CLI is one writer on one connection. That is precisely why the
fix goes in now: concurrency bugs installed "later, when needed" are installed after the incident.

**The fix: serialize appends *per patient* with an advisory lock.** A Postgres **advisory lock**
is a lock on a number you choose — the database attaches no meaning to it; it just guarantees
that two transactions asking to hold the same number take turns. We derive the number from the
patient id and take the lock inside the insert's transaction:

```sql
SELECT pg_advisory_xact_lock(hashtextextended($1, 0));   -- $1 = patient_id as text
```

- `hashtextextended(text, seed)` is a built-in that hashes any string to a 64-bit integer,
  deterministically — every connection hashing the same patient UUID gets the same number, hence
  the same lock.
- The `_xact_` in the name means the lock releases **automatically when the transaction commits
  or rolls back** — it cannot leak, even if the connection dies mid-request.
- Two different patients hash to different numbers (almost always), so their appends don't wait on
  each other at all. The rare hash collision between two patients merely makes their writes take
  turns — a microsecond courtesy, never an error.

With the lock, appends for one patient are strictly serial: sequence order = commit order =
visibility order *within that patient*, and the §C3 cursor loop is airtight. The cost is
per-patient serialization, and per-patient write concurrency is inherently ~1 in this product
(one treating clinician, one worker) — we are spending nothing to buy correctness.

*(The lock-free alternatives — cursoring on transaction visibility watermarks, or "peek behind
the cursor" re-reads — are real techniques for systems with thousands of writers per stream. At
our write rates they are complexity with no payoff; noted so the road isn't blocked later.)*

### §C6 — Where tenancy is enforced, layer by layer

Step 4 established the doctrine: **org identity comes from the verified token via the
`clinicians` table, never from the client**, and handlers can only obtain org-scoped repositories
(`AppState::repo_for`). Step 5 adds write endpoints, which raises a question Step 4 never faced:
*which layer* rejects a write aimed at another org's patient?

The answer is layered, and each layer has a distinct job:

1. **The API layer decides "does this patient belong to you?"** — S3's ownership guard: before
   any per-patient operation, one indexed lookup (`patients WHERE id = $1 AND org_id = $2`), and a
   miss is a 404 (indistinguishable from "never existed," per §C4). This is the *policy* layer.
2. **The storage layer scopes every query it runs** — `PostgresRepository::for_org` stamps
   `org_id` on writes and filters it on reads, so even a handler bug that skipped the guard could
   only ever create rows invisible to the victim org, never read theirs. This is the *mechanism*
   layer, and S4 closes its one gap: `sequence_for` (the duplicate-append lookup) currently
   matches on `event_id` alone. A caller from org B replaying an `event_id` that exists in org A
   would today get org A's sequence number back — a tiny information leak (it confirms the id
   exists) and a correctness wart. The fix scopes the lookup to `(event_id, org_id, patient_id)`
   and treats a cross-boundary match as an error, fail-closed.
3. **The database itself is the future third belt** — Postgres row-level security (RLS) policies,
   scheduled for the Step 9 hardening pass, make the *database* refuse cross-org rows even if all
   application code is wrong. Step 5 keeps its schema RLS-ready (every table carries `org_id`).

**Why the `events` table gets no foreign key to `patients`** — a decision worth its own
paragraph, because the "obvious" integrity move is wrong here. A foreign key (a database rule
that says "this column must reference an existing row in that table") from `events.patient_id`
to `patients.id` would let the *database* reject events for unregistered patients. But the
`Repository` contract must behave **identically** across SQLite and Postgres — that is the entire
point of the shared contract suite — and the device's SQLite has no `patients` table at all: a
phone in a dead zone must be able to append events for a patient the server hasn't heard of yet.
Adding the FK on only one backend would make the two implementations *legally divergent*, and the
suite would (correctly) fail. So the rule "the server only accepts events for registered
patients" is an **API-layer policy** (S3's guard, run by the handler), not a storage-layer
constraint. Enforcement lives at the boundary where the requirement actually exists.

### §C7 — Statelessness, or: why this API scales by photocopy

The server holds **no per-client state between requests**. No sessions, no "logged-in users"
table in memory, no server-side cursor. Every request carries everything needed to serve it: the
JWT (who), the path (what), the query string (where in the stream). All durable state lives in
Postgres.

This is not an accident of laziness — it is the property that makes the Step 8 infrastructure
plan boring, and boring is the goal:

- **Horizontal scaling is photocopying.** Two Fargate tasks behind the load balancer serve
  interleaved requests from the same phone correctly, because neither holds anything the other
  lacks. Going from 2 tasks to 6 during flu season is a dial, not a redesign.
- **Deploys and crashes are non-events.** Killing a task loses nothing; the client's next request
  lands on a sibling. (This, combined with §C2 idempotency, is why a deploy mid-upload is safe.)
- **The moka caches don't break this.** The JWKS cache and the `sub → clinician` resolver cache
  are *derived* data — pure re-fetchable functions of the database and the identity provider.
  Losing them costs a lookup, never correctness. That's the test for acceptable in-process state.

### §C8 — reqwest in plain words

`reqwest` is the standard Rust HTTP client library (the workspace already ships it for `er-ai`'s
Claude calls). Three habits matter:

- **Build one `Client` and reuse it forever.** A `reqwest::Client` internally maintains a
  *connection pool* — it keeps the TCP + TLS connection to the server open between requests.
  Setting up TLS costs multiple network round-trips; reusing a warm connection makes request 2
  through N dramatically cheaper. Creating a fresh `Client` per call is the classic mistake that
  works fine in dev and melts under load. `Client` is internally reference-counted, so cloning it
  is free — same pattern as `PgPool`.
- **`.bearer_auth(token)`** formats the `Authorization: Bearer <token>` header — the exact header
  Step 4's middleware parses on the other end.
- **Two failure layers.** `.send().await` errs only on *transport* problems (can't connect, TLS,
  timeout). A 404 is a *successful* HTTP conversation with an unhappy answer — you must check
  `response.status()` yourself (or call `.error_for_status()`). S9's client maps both layers into
  `StoreError` so the CLI's existing error handling just works.

### §C9 — Cargo features: shipping one crate with an optional half

A Cargo **feature** is a named, opt-in compile-time switch on a crate. `er-api` uses one:

```toml
[features]
client = ["dep:er-store", "dep:reqwest", "dep:async-trait", "dep:serde_json"]
```

Dependencies marked `optional = true` are not compiled at all unless a feature turns them on
(`dep:reqwest` reads "enabling this feature enables the optional dependency `reqwest`"). Code
behind `#[cfg(feature = "client")]` exists only for consumers who asked for it.

Why bother: `er-server` needs only the *types* — importing `er-api` must not drag an HTTP client
into the server build. `er-cli` (and, in Phase 5, `er-ffi` on the phone) enables `client` and
gets `RemoteRepository`. One contract crate, two audiences, zero waste — and the future iOS build
inherits a client that has been under contract-test since this step.

---

## S0 — The `er-api` crate: the wire contract

**Where:** new `crates/er-api/` (`Cargo.toml`, `src/lib.rs`, `src/types.rs`); one line added to
the root `Cargo.toml`'s `[workspace.dependencies]`.

**What it accomplishes:** every message body the Step 5 API sends or receives, defined once as
serde structs that both `er-server` and the future client import. This is the contract from §C1,
made of code.

**Why it's needed:** without a shared-types crate, the server defines its JSON in handler-local
structs and the client re-declares them by eye — and the two drift. With it, "field renamed on one
side" is a compile error, and Phase 5's OpenAPI generation has a single home. It goes first in the
build order because *every* subsequent sub-step imports it.

**Code outline:**

```toml
# crates/er-api/Cargo.toml
[package]
name = "er-api"
edition.workspace = true
version.workspace = true

# Serde-only. The "client" feature (S9) adds the optional deps — nothing here yet.
[dependencies]
er-domain.workspace = true
serde.workspace = true
uuid.workspace = true
chrono.workspace = true
```

```toml
# root Cargo.toml — [workspace.dependencies], with the other internal crates:
er-api = { path = "crates/er-api" }
```

```rust
// crates/er-api/src/lib.rs
pub mod types;
pub use types::*;
```

```rust
// crates/er-api/src/types.rs — the entire v1 wire contract.
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use er_domain::{Diagnosis, Disposition, Medication, ClinicalResult, NoteEvent, PatientNote};

// ---------- Event sync (§C2, §C3 — the heart of the protocol) ----------

/// One event going up. The client stamps `event_id` (UUIDv7) at creation —
/// EventBus::publish already does this — and it is the idempotency key (§C2).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EventUp {
    pub event_id: Uuid,
    pub event: NoteEvent,          
    // externally-tagged JSON, same as the payload column (§C1)
}

#[derive(Debug, Serialize, Deserialize)]
pub struct AppendEventsRequest { pub events: Vec<EventUp> }

/// Per-event acknowledgment: the server-assigned position in the stream.
/// On a duplicate delivery this is the ORIGINAL sequence_id — same answer every time.
#[derive(Debug, Serialize, Deserialize)]
pub struct EventAck { pub event_id: Uuid, pub sequence_id: u64 }

#[derive(Debug, Serialize, Deserialize)]
pub struct AppendEventsResponse { pub results: Vec<EventAck> }

/// One event coming down — the wire twin of er_store's StoredEvent envelope.
#[derive(Debug, Serialize, Deserialize)]
pub struct EventDown {
    pub sequence_id: u64,
    pub event_id: Uuid,
    pub event: NoteEvent,
    pub occurred_at: DateTime<Utc>,   
    // clinical time, not server-received time
}

/// A page of the stream. `has_more` tells the client to keep looping (§C3).
#[derive(Debug, Serialize, Deserialize)]
pub struct EventsPage { pub events: Vec<EventDown>, pub has_more: bool }

// ---------- Snapshots (S6) ----------

#[derive(Debug, Serialize, Deserialize)]
pub struct SnapshotUp   { pub sequence_id: u64, pub snapshot: PatientNote }
#[derive(Debug, Serialize, Deserialize)]
pub struct SnapshotDown { pub sequence_id: u64, pub snapshot: PatientNote }

// ---------- Patients (S3) ----------

/// PHI-minimal BY CONSTRUCTION (§C1): no name, no age, no MRN — no fields to put them in.
/// `display_label` is "Room 4 – chest pain" territory, never an identity.
#[derive(Debug, Serialize, Deserialize)]
pub struct RegisterPatientRequest {
    pub patient_id: Uuid,              // client-stamped, like event_id — see S3 for why
    pub chief_complaint: String,
    pub display_label: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PatientView {
    pub patient_id: Uuid,
    pub chief_complaint: String,
    pub display_label: Option<String>,
    pub created_at: DateTime<Utc>,
}

// ---------- Shifts (S8) ----------

#[derive(Debug, Serialize, Deserialize)]
pub struct ShiftView {
    pub shift_id: Uuid,
    pub started_at: DateTime<Utc>,
    pub ended_at: Option<DateTime<Utc>>,
    pub status: String,                 // "active" | "ended"
    pub patients: Vec<PatientView>,     // ordered by position — ShiftManager's stable-list invariant
}

// ---------- Note projection (S7) ----------

/// The read model for clients. A deliberate DTO (§C1): PatientNote can gain/rename
/// fields freely; only NoteView::from must keep up, and the compiler enforces that.
#[derive(Debug, Serialize, Deserialize)]
pub struct NoteView {
    pub patient_id: Uuid,
    pub phase: String,                  // "Registered" | "Encountering" | "Idle" | ...
    pub hpi: Option<String>,
    pub ros: Option<String>,
    pub exam: Option<String>,
    pub mdm: Option<String>,
    pub disposition: Option<Disposition>,
    pub medications: Vec<Medication>,
    pub diagnoses: Vec<Diagnosis>,
    pub results: Vec<ClinicalResult>,
    pub data_reviewed: Vec<String>,
    pub encounter_count: u32,
    pub version: u64,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

impl From<&PatientNote> for NoteView {
    fn from(n: &PatientNote) -> Self {
        Self {
            patient_id: n.patient_id,
            phase: format!("{:?}", n.phase),
            hpi: n.note_sections.hpi.clone(),
            ros: n.note_sections.ros.clone(),
            exam: n.note_sections.exam.clone(),
            mdm: n.note_sections.mdm.clone(),
            disposition: n.disposition.clone(),
            medications: n.medication.clone(),
            diagnoses: n.diagnoses.clone(),
            results: n.results.clone(),
            data_reviewed: n.data_reviewed.clone(),
            encounter_count: n.encounter_count,
            version: n.version,
            created_at: n.created_at,
            updated_at: n.updated_at,
        }
    }
}

// ---------- Ops (S7) ----------

#[derive(Debug, Serialize, Deserialize)]
pub struct StatsView { pub event_count: u64, pub snapshot_count: u64 }
```

Then in `crates/er-server/Cargo.toml`: `er-api.workspace = true`.

**Scaling note:** resist the urge to add fields "while we're here." Every field shipped is a field
some client may depend on forever; the cheapest contract to evolve is the smallest one that works.

**Done when:** `cargo check -p er-api` and `cargo check -p er-server` pass; a scratch unit test
round-trips one `EventUp` through `serde_json::to_string` / `from_str` and the printed JSON shows
the externally-tagged `NoteEvent` shape from §C1.

---

## S1 — The care-model migration: `patients`, `shifts`, `shift_patients`

**Where:** new file via `sqlx migrate add care_model` run inside `crates/er-server/` (creates
`migrations/<timestamp>_care_model.sql`, timestamped after the tenancy migration — same additive
discipline as Step 4 S1: applied migrations are never edited, only appended to).

**What it accomplishes:** the three tables that give the server a memory of *who is being treated
and by whom* — which is what lets `shift.json` die (S8/S10) and gives the ownership guard (S3)
something to check.

**Why it's needed:** until now the server knows only *events* — anonymous streams keyed by UUID.
Registration ("this patient id exists, belongs to org X, presented with chest pain") and shift
membership ("Dr. A is currently carrying these 11 patients, in this order") lived in `shift.json`
on one laptop. That design cannot answer the only question that matters when the phone is in
pieces on the trauma-bay floor: *"server, what was I doing?"* These tables are that answer. They
are also deliberately **PHI-minimal** (§C1): the server-side patient is a chief complaint and a
room-style label — the fields the note needs — not a demographic record.

**Code outline (the migration SQL, each clause explained):**

```sql
CREATE TABLE patients (
    id              UUID PRIMARY KEY,                       -- client-stamped UUIDv7 (S3)
    org_id          UUID NOT NULL REFERENCES orgs(id),      -- tenancy column, like every table
    created_by      UUID NOT NULL REFERENCES clinicians(id),-- audit: who registered them
    chief_complaint TEXT NOT NULL,
    display_label   TEXT,                                   -- "Room 4" — NEVER a name (HIPAA)
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_patients_org ON patients (org_id);

CREATE TABLE shifts (
    id            UUID PRIMARY KEY,
    org_id        UUID NOT NULL REFERENCES orgs(id),
    clinician_id  UUID NOT NULL REFERENCES clinicians(id),  -- from the TOKEN, never the body (§C6)
    started_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    ended_at      TIMESTAMPTZ,
    status        TEXT NOT NULL DEFAULT 'active'            -- 'active' | 'ended'
);
-- A PARTIAL UNIQUE INDEX: uniqueness enforced only over rows matching the WHERE.
-- Plain-English reading: "a clinician may have at most one row whose status is
-- 'active'; ended shifts may pile up freely." This makes the DATABASE the enforcer
-- of the one-active-shift rule — two devices racing to start a shift cannot both
-- win, no matter what the application code does. S8's handler turns the losing
-- insert's unique-violation error into a 409.
CREATE UNIQUE INDEX one_active_shift_per_clinician
    ON shifts (clinician_id) WHERE status = 'active';
CREATE INDEX idx_shifts_org ON shifts (org_id);

CREATE TABLE shift_patients (
    shift_id    UUID NOT NULL REFERENCES shifts(id),
    patient_id  UUID NOT NULL REFERENCES patients(id),
    position    INT  NOT NULL,               -- ShiftManager's stable list order, now durable
    PRIMARY KEY (shift_id, patient_id),      -- composite key: a patient appears once per shift
    UNIQUE (shift_id, position)              -- and each slot is used once (see note below)
);
```

- `REFERENCES x(id)` is a **foreign key**: the database refuses a row whose value doesn't exist
  in the referenced table. Registration with a bogus org becomes impossible at the storage layer.
- **Deliberate absence:** no foreign key from `events.patient_id` to `patients` — §C6 explains
  why that rule belongs to the API layer, not the schema (device-SQLite parity).
- `UNIQUE (shift_id, position)` keeps the ordering deterministic. If two devices for the same
  clinician ever race to attach patients (not possible in Step 5 — one CLI), one insert loses
  with a unique violation and retries with the next position. Determinism now, a documented retry
  later, no silent duplicate row 4s ever.

Then refresh sqlx's offline query cache (this repo commits `.sqlx/` so CI type-checks queries
without a database):

```bash
cd crates/er-server
sqlx migrate run                       # applies against DATABASE_URL (see External Tools §E1)
cargo sqlx prepare -- --all-targets    # regenerate .sqlx/ for the new queries as they appear
```

**Done when:** `sqlx migrate info` lists `care_model` as applied; `psql … -c '\d shifts'` shows
the partial index; inserting two `status='active'` shifts for one clinician by hand in `psql`
fails with a unique violation (prove the invariant *before* trusting code to it); the full
existing test suite still passes (`#[sqlx::test]` rebuilds per-test databases from `./migrations`,
and nothing existing touches the new tables — this migration is purely additive).

---

## S2 — `ApiError`: one error type that becomes HTTP responses

**Where:** `crates/er-server/src/error.rs` (currently an empty file); handlers adopt it from S3
onward.

**What it accomplishes:** a single `ApiError` enum that every handler returns, with one
`IntoResponse` implementation deciding, in exactly one place, what callers see for each failure
class — and enforcing the two non-negotiables: **internals never leak** and **PHI never appears
in an error**.

**Why it's needed:** today's only real handler maps errors by hand
(`.map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)` — `routes.rs:41`). At two routes that's
tolerable; at twelve it guarantees drift — one handler answering 500 where its sibling answers
404, one developer helpfully embedding an sqlx error string ("relation events does not exist… at
host 10.0.1.7") into a body that ends up in a hospital security-review finding. Centralizing the
mapping is how the Step 4 opacity doctrine (reasons to `tracing`, bare status to the wire)
survives contact with a growing codebase. In axum, any type implementing `IntoResponse` can be a
handler's error side, so `Result<Json<T>, ApiError>` plus the `?` operator gives every handler
uniform behavior for free.

**Code outline:**

```rust
// crates/er-server/src/error.rs
use axum::{Json, http::StatusCode, response::{IntoResponse, Response}};
use serde_json::json;

#[derive(Debug, thiserror::Error)]
pub enum ApiError {
    /// Missing OR other-org (indistinguishable on purpose — §C4, Step 4 doctrine).
    #[error("not found")]
    NotFound,

    /// The client sent something structurally wrong it should fix before retrying.
    /// &'static str is a quiet security device: a compile-time string literal
    /// CANNOT contain runtime data, so a validation message can never
    /// accidentally interpolate a chief complaint or a transcript into a
    /// response body. The type system is doing HIPAA work here.
    #[error("validation: {0}")]
    Validation(&'static str),

    /// Valid request, but current state forbids it (active shift exists, …).
    #[error("conflict: {0}")]
    Conflict(&'static str),

    /// Our fault. Details go to tracing; the caller learns nothing.
    #[error("internal: {0}")]
    Internal(#[from] anyhow::Error),
}

// Funnel the lower layers in so `?` just works in handlers.
impl From<er_store::StoreError> for ApiError {
    fn from(e: er_store::StoreError) -> Self { Self::Internal(e.into()) }
}
impl From<sqlx::Error> for ApiError {
    fn from(e: sqlx::Error) -> Self { Self::Internal(e.into()) }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let (status, code) = match &self {
            ApiError::NotFound      => (StatusCode::NOT_FOUND, "not_found"),
            ApiError::Validation(m) => (StatusCode::BAD_REQUEST, *m),
            ApiError::Conflict(m)   => (StatusCode::CONFLICT, *m),
            ApiError::Internal(e)   => {
                // The ONLY place a 500's cause exists is the server log.
                tracing::error!(error = ?e, "internal error");
                (StatusCode::INTERNAL_SERVER_ERROR, "internal")
            }
        };
        // Machine-readable, human-terse, PHI-free. Clients branch on status;
        // the code string is for humans reading a debugger, not for parsing.
        (status, Json(json!({ "error": code }))).into_response()
    }
}
```

**HIPAA:** pair this with the standing log rule, worth writing at the top of `routes.rs` as a
comment for every future contributor: *log identifiers, never content.* `patient_id = %id` is
always fine; `payload = ?event` never is — an event payload can contain a full transcript. The
`tracing` spans from `TraceLayer` already record method/path/status; that plus IDs is everything
debugging needs.

**Done when:** `cargo check -p er-server` passes with the module filled in; a scratch handler
returning `Err(ApiError::Validation("batch_too_large"))` produces
`400 {"error":"batch_too_large"}` via curl, and a forced `Internal` produces a bare
`500 {"error":"internal"}` with the real cause visible only in the server's log output.

---

## S3 — `POST /v1/patients` + the ownership guard

**Where:** `crates/er-server/src/routes.rs` (new handler + a guard helper), inherent methods on
`PostgresRepository` (`crates/er-server/src/repository.rs`).

**What it accomplishes:** patients exist server-side, created idempotently with a
**client-stamped id**, auto-attached to the caller's active shift — and every subsequent
per-patient endpoint gets a one-line precondition: `guard: patient is registered in *your* org,
else 404`.

**Why it's needed:** two reasons, one per artifact. *Registration* is what gives events a home:
S4 will refuse to append events for patients the org hasn't registered — without that policy, any
authenticated caller could write event streams under arbitrary UUIDs, and org B could pollute a
UUID org A happens to use (their rows would be invisible to org A thanks to org scoping, but a
shared-UUID mess is still a mess — see §C6 for why this check is API policy, not a schema FK).
*The guard* is what makes "belongs to someone else" and "doesn't exist" the same 404 everywhere,
instead of only on the note route where it currently falls out of "empty events" by accident.

**Why the client stamps `patient_id`** (a deviation from `phase4.md` §5, which implied a
server-assigned id): the device must be able to create a patient *offline* — in the ED basement,
`new chest pain` has to work with zero bars, which means the id must be born on the device, and
registration becomes "announcing" an id, not "requesting" one. It also makes registration
retry-safe by the same idempotency logic as events (§C2): re-announcing the same id is a no-op.
This is the same doctrine already applied to `event_id`, now applied uniformly: **every id a
client can create offline is client-stamped; every client write is idempotent.**

**Code outline:**

```rust
// repository.rs — inherent methods (NOT on the Repository trait: these are
// server-only concerns; the trait stays the pure event-store contract shared
// with SQLite and Remote). PostgresRepository is becoming the org-scoped
// gateway for ALL server data access — which is exactly the tenancy invariant
// doing its job: these methods cannot forget the org because they're born with it.
impl PostgresRepository {
    /// The ownership guard's question. One indexed point-read.
    pub async fn patient_registered(&self, patient_id: Uuid) -> StoreResult<bool> {
        let hit = sqlx::query_scalar!(
            "SELECT 1 AS one FROM patients WHERE id = $1 AND org_id = $2",
            patient_id, self.org_id,
        )
        .fetch_optional(&self.pool).await.map_err(StoreError::backend)?;
        Ok(hit.is_some())
    }

    /// Idempotent insert + attach to the clinician's active shift, atomically.
    /// A transaction makes it both-or-neither: no registered-but-unlisted
    /// patients if the process dies between the two inserts.
    pub async fn register_patient(
        &self,
        patient_id: Uuid,
        created_by: Uuid,
        chief_complaint: &str,
        display_label: Option<&str>,
    ) -> StoreResult<()> {
        let mut tx = self.pool.begin().await.map_err(StoreError::backend)?;

        sqlx::query!(
            r#"INSERT INTO patients (id, org_id, created_by, chief_complaint, display_label)
               VALUES ($1, $2, $3, $4, $5)
               ON CONFLICT (id) DO NOTHING"#,             // retry-safe (§C2)
            patient_id, self.org_id, created_by, chief_complaint, display_label,
        ).execute(&mut *tx).await.map_err(StoreError::backend)?;

        // Attach to the active shift if one exists; next free position.
        // COALESCE(x, 0) = "x, or 0 if x is NULL" — first patient gets position 0.
        sqlx::query!(
            r#"INSERT INTO shift_patients (shift_id, patient_id, position)
               SELECT s.id, $2,
                      COALESCE((SELECT MAX(sp.position) + 1
                                  FROM shift_patients sp WHERE sp.shift_id = s.id), 0)
                 FROM shifts s
                WHERE s.clinician_id = $1 AND s.status = 'active'
               ON CONFLICT DO NOTHING"#,
            created_by, patient_id,
        ).execute(&mut *tx).await.map_err(StoreError::backend)?;

        tx.commit().await.map_err(StoreError::backend)?;
        Ok(())
    }
}
```

```rust
// routes.rs — the guard used by EVERY /v1/patients/{id}/* handler from here on,
// and the registration handler.
async fn ensure_patient_in_org(
    repo: &PostgresRepository,
    patient_id: Uuid,
) -> Result<(), ApiError> {
    if repo.patient_registered(patient_id).await? { Ok(()) } else { Err(ApiError::NotFound) }
}

async fn register_patient(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Json(body): Json<er_api::RegisterPatientRequest>,   // Json<T> CONSUMES the request
                                                        // body, so it must be the LAST
                                                        // extractor argument (axum rule)
) -> Result<Json<er_api::PatientView>, ApiError> {
    if body.chief_complaint.trim().is_empty() {
        return Err(ApiError::Validation("chief_complaint_required"));
    }
    let repo = state.repo_for(&authed);
    repo.register_patient(
        body.patient_id, authed.clinician_id,
        &body.chief_complaint, body.display_label.as_deref(),
    ).await?;
    Ok(Json(er_api::PatientView {
        patient_id: body.patient_id,
        chief_complaint: body.chief_complaint,
        display_label: body.display_label,
        created_at: chrono::Utc::now(),
    }))
}
```

Also **retrofit `patient_note`**: guard first, then load. This changes one behavior on purpose — a
registered patient with no events yet now returns **200 with a fresh empty note** (phase
`Registered`) instead of today's 404-because-no-events. That is the correct contract: "you own
this patient; nothing has happened yet" and "no such patient" are different truths, and only the
second one hides behind 404.

**Done when:** registering twice with the same `patient_id` returns 200 both times and one row
exists; registering with an org-B token then fetching with an org-A token 404s
(`tests/auth_gate.rs` patterns reuse directly); a registered-no-events patient's note returns 200
with `"phase":"Registered"`.

---

## S4 — Event upsync: `POST /v1/patients/{id}/events`

**Where:** `routes.rs` (handler), `repository.rs` (advisory lock in `append_event`, scoped
`sequence_for`), `main.rs` (body-size limit layer).

**What it accomplishes:** the write half of the sync protocol (§C2): batched, idempotent,
validated, org-scoped event append — plus the two hardening fixes from the audit (§C5 anomaly,
§C6 `sequence_for` gap). After this sub-step, the server is a legitimate event store for remote
clients.

**Why it's needed:** this endpoint *is* the product's durability story once devices exist —
everything else in Phase 4 assumes events reliably reach Postgres. It is also where three
attacks/accidents are neutralized: replay (idempotency key), cross-patient smuggling (path/payload
match check), and the silent-gap anomaly (per-patient serialization). None of these can be
retrofitted "later" without re-auditing every event ever synced — they go in before the first
real event does.

**Code outline — the handler:**

```rust
const MAX_EVENT_BATCH: usize = 500;   // one shift's worth of taps; far under the body limit

async fn append_events(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(patient_id): Path<Uuid>,                    // {id} from the path, parsed as a Uuid —
                                                     // non-UUID garbage 404s before we run
    Json(body): Json<er_api::AppendEventsRequest>,
) -> Result<Json<er_api::AppendEventsResponse>, ApiError> {
    if body.events.is_empty()               { return Err(ApiError::Validation("empty_batch")); }
    if body.events.len() > MAX_EVENT_BATCH  { return Err(ApiError::Validation("batch_too_large")); }

    // Every event's own patient_id must match the path. Without this, a client
    // could smuggle events for patient X under patient Y's URL — the ownership
    // guard below would have checked the WRONG patient. Cheap, total, first.
    for e in &body.events {
        if e.event.extract_patient_id() != patient_id {
            return Err(ApiError::Validation("event_patient_mismatch"));
        }
    }

    let repo = state.repo_for(&authed);
    ensure_patient_in_org(&repo, patient_id).await?;          // S3 guard: 404 fail-closed

    // Sequential, one row per event, each internally idempotent. NO wrapping
    // transaction — deliberately (§C2): if this loop dies at event 7, the client
    // resends the whole batch; 1–6 dedupe to their original sequence_ids, 7+ insert.
    // Idempotency IS the recovery mechanism, so partial failure needs no cleanup.
    let mut results = Vec::with_capacity(body.events.len());
    for e in body.events {
        let seq = repo.append_event(patient_id, e.event_id, e.event).await?;
        results.push(er_api::EventAck { event_id: e.event_id, sequence_id: seq });
    }
    Ok(Json(er_api::AppendEventsResponse { results }))
}
```

**Code outline — the two repository fixes:**

```rust
// repository.rs — append_event grows a transaction whose only extra work is the
// per-patient advisory lock (§C5). Same INSERT, same idempotency, same return.
async fn append_event(&self, patient_id: PatientId, event_id: Uuid, event: NoteEvent)
    -> StoreResult<u64>
{
    let payload = serde_json::to_value(&event)?;
    let occurred = event.clinical_occurred_at();

    let mut tx = self.pool.begin().await.map_err(StoreError::backend)?;

    // Serialize appends per patient: sequence order == commit order == the order
    // downsync readers observe. Released automatically at commit/rollback.
    // (Unchecked sqlx::query, not query!: no table involved, nothing to type-check.)
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(patient_id.to_string())
        .execute(&mut *tx).await.map_err(StoreError::backend)?;

    let rec = sqlx::query!(
        r#"INSERT INTO events
                (event_id, org_id, patient_id, event_type, payload, clinical_occurred_at)
            VALUES ($1, $2, $3, $4, $5, $6)
            ON CONFLICT (event_id) DO NOTHING
            RETURNING sequence_id"#,
        event_id, self.org_id, patient_id, event.event_type(), payload, occurred,
    )
    .fetch_optional(&mut *tx).await.map_err(StoreError::backend)?;

    tx.commit().await.map_err(StoreError::backend)?;

    match rec {
        Some(r) => Ok(r.sequence_id as u64),
        None    => self.sequence_for(patient_id, event_id).await,   // duplicate → original seq
    }
}

// The duplicate-lookup is now scoped to tenant AND patient (§C6 audit item #4).
// If the event_id exists but under a DIFFERENT org or patient, that is not "your
// earlier append" — it's a collision or an attack, and we fail closed instead of
// leaking the other stream's sequence number.
async fn sequence_for(&self, patient_id: PatientId, event_id: Uuid) -> StoreResult<u64> {
    let seq = sqlx::query_scalar!(
        "SELECT sequence_id FROM events
          WHERE event_id = $1 AND org_id = $2 AND patient_id = $3",
        event_id, self.org_id, patient_id,
    )
    .fetch_optional(&self.pool).await.map_err(StoreError::backend)?;
    match seq {
        Some(s) => Ok(s as u64),
        None => Err(StoreError::Backend(
            "event_id conflict outside this org/patient — refusing".into(),
        )),
    }
}
```

And one line in `main.rs`, next to the existing timeout layer — an explicit request-body cap so
the limit is a decision, not a default nobody remembers:

```rust
.layer(axum::extract::DefaultBodyLimit::max(2 * 1024 * 1024))   // 2 MiB; a full-shift
// transcript event is ~100 KB, so 500-event batches fit with an order of magnitude
// to spare. Oversized bodies get 413 before any handler runs — cheap DoS hygiene
// until the WAF (Step 8) adds the real rate limiting.
```

**Scaling note:** one round-trip per event inside a batch is fine at pilot write rates (a busy
shift is a few hundred events over *hours*). When it isn't — 10k users, chunked transcript events
— the upgrade is a multi-row `INSERT … SELECT FROM UNNEST(...)` inside one locked transaction.
The wire contract doesn't change; that's the point of settling the contract now.

**Done when:** the repository contract suite still passes on both backends (the lock changed
*how* append runs, not *what* it promises — the suite is the referee); posting the same 3-event
batch twice returns identical `sequence_id`s and `event_count` shows 3, not 6; a batch containing
one event whose `patient_id` mismatches the path 400s with `event_patient_mismatch` and inserts
nothing before the mismatch check; appending to an unregistered/foreign patient 404s.

---

## S5 — Event downsync: `GET /v1/patients/{id}/events?since=N`

**Where:** `routes.rs`.

**What it accomplishes:** the read half of §C2/§C3 — the cursor endpoint every device uses to
catch up, and the transport by which *server-authored* events (Step 6's transcripts, Step 7's
summaries and MDMs) will reach phones without any new mechanism.

**Why it's needed:** this is `get_events_since` — the method the `Repository` trait has promised
since Phase 2 and `load_patient_note` already leans on — given an HTTP address. It's also the
recovery path in the dropped-phone story: a fresh device replays a patient from `since=0` and
arrives at the identical `PatientNote`, because replay is deterministic. The paging *contract*
(`limit` + `has_more`) ships now even though pilot streams are small, because adding paging to a
deployed contract later means every old client ignores it and re-downloads the world; the
contract is cheap today and impossible to retrofit cleanly tomorrow.

**Code outline:**

```rust
/// Query-string parameters. serde fills in defaults when a parameter is absent,
/// so `GET …/events` alone means "from the beginning, first 500".
#[derive(serde::Deserialize)]
struct SinceParams {
    #[serde(default)]                        // absent → 0 → "from the beginning"
    since: u64,
    #[serde(default = "default_page")]       // absent → 500
    limit: usize,
}
fn default_page() -> usize { 500 }
const MAX_PAGE: usize = 1_000;

async fn events_since(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(patient_id): Path<Uuid>,
    Query(q): Query<SinceParams>,            // axum's Query extractor: deserializes
                                             // "?since=41&limit=500" into SinceParams
) -> Result<Json<er_api::EventsPage>, ApiError> {
    let limit = q.limit.clamp(1, MAX_PAGE);  // clients don't get to ask for 10^9 rows
    let repo = state.repo_for(&authed);
    ensure_patient_in_org(&repo, patient_id).await?;

    // Pilot-honest implementation: fetch the delta, truncate to the page size.
    // has_more = "there was at least one event beyond this page."
    let mut events = repo.get_events_since(patient_id, q.since).await?;
    let has_more = events.len() > limit;
    events.truncate(limit);

    Ok(Json(er_api::EventsPage {
        events: events.into_iter().map(|se| er_api::EventDown {
            sequence_id: se.sequence_id,
            event_id:    se.event_id,
            event:       se.event,
            occurred_at: se.occurred_at,
        }).collect(),
        has_more,
    }))
}
```

The fetch-then-truncate is a conscious pilot shortcut: `get_events_since` has no `LIMIT`
parameter, and changing the `Repository` trait ripples through three implementations for a
optimization no pilot stream needs (hundreds of events, not millions). The wire contract is
already right, so pushing `LIMIT $3` into the SQL later is **invisible to every client** — the
whole reason to design the contract independently of the implementation.

**Two clocks, one truth — worth internalizing here:** each `EventDown` carries `occurred_at`, the
*clinical* time stamped by the device ("when it happened to the patient"), while the database
separately records `recorded_at` ("when the server learned of it"). Device clocks skew and
offline events arrive hours late, so **nothing about ordering ever trusts a timestamp** — order
is `sequence_id`, full stop. Clinical time is for display and for deterministic replay
(`apply_event` uses it for `updated_at`/audit); `recorded_at` is for the audit trail. Keeping the
two roles separate is what makes "synced Tuesday's events on Wednesday" a non-event instead of a
corrupted note.

**Done when:** seed 5 events; `?since=0&limit=2` returns 2 + `has_more:true`; following the §C3
loop from 0 visits all 5 exactly once in order; `since=<last>` returns empty + `has_more:false`;
replaying the downloaded events through `er_domain::replay::replay` equals the note produced by
local replay (determinism proven over the wire); foreign-org access 404s.

---

## S6 — Snapshot sync: `PUT` / `GET /v1/patients/{id}/snapshot`

**Where:** `routes.rs`.

**What it accomplishes:** completes the `Repository` surface over HTTP — snapshots up and down —
so `RemoteRepository` (S9) can satisfy the whole trait and the CLI's snapshot-accelerated load
path (`load_patient_note`'s fast path) works against the cloud exactly as it does against local
SQLite.

**Why it's needed:** without it, every remote reload replays a patient's full stream. Fine for a
pilot demo; wrong shape for the Phase 5 morning ritual, where a phone re-opens 15 patients ×
hundreds of events on ED wifi. The snapshot fast-path ("load checkpoint at sequence N, replay
only the delta") already exists in `load_patient_note` — this endpoint just lets the checkpoint
live server-side. `EventBus` already decides *when* (phase transitions to `Idle` / `Finalizing` /
`Signed`), so no new logic — the existing call simply travels.

**Code outline:**

```rust
async fn put_snapshot(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(patient_id): Path<Uuid>,
    Json(body): Json<er_api::SnapshotUp>,
) -> Result<StatusCode, ApiError> {
    let repo = state.repo_for(&authed);
    ensure_patient_in_org(&repo, patient_id).await?;
    repo.save_snapshot(patient_id, body.sequence_id, &body.snapshot).await?;
    Ok(StatusCode::OK)
}

async fn get_snapshot(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(patient_id): Path<Uuid>,
) -> Result<Json<er_api::SnapshotDown>, ApiError> {
    let repo = state.repo_for(&authed);
    ensure_patient_in_org(&repo, patient_id).await?;
    match repo.get_latest_snapshot(patient_id).await? {
        Some((sequence_id, snapshot)) => Ok(Json(er_api::SnapshotDown { sequence_id, snapshot })),
        None => Err(ApiError::NotFound),       // "no snapshot yet" is a normal 404 —
                                               // the client falls back to full replay,
                                               // mirroring the local Ok(None) contract
    }
}
```

Two integrity details, both inherited rather than invented:

- **The checksum is server-computed on write.** `save_snapshot` serializes the note it received
  and hashes *that* string (`snapshot_checksum`, `repository.rs:130`). The client never sends a
  checksum — so byte-level serialization differences between client and server (key order, float
  formatting) cannot cause false corruption alarms. The checksum guards *storage* integrity
  (write-to-read), which is its one job; `get_latest_snapshot` still falls back to full replay on
  mismatch.
- **Trust boundary, stated honestly:** a snapshot is client-authored *state*, and the server
  cannot cheaply verify it semantically matches the events (that would mean replaying — the very
  work snapshots avoid). This is acceptable because (a) events remain the system of record and
  every dispute resolves by replay, (b) the writer is our own signed-in client, and (c) the
  radius of a bad snapshot is the patient's own fast-path, self-healing on next full replay. When
  the Step 6/7 worker starts projecting notes server-side anyway, flip snapshot authorship to the
  server and retire the PUT — noted in the decisions table so it isn't forgotten.

**Done when:** PUT then GET round-trips a snapshot (note the GET response's note passes
`hydrate()`-dependent operations client-side — S9 owns calling it); a patient with no snapshot
GETs 404 and `load_patient_note` against `RemoteRepository` still succeeds via full replay;
corrupting the stored row in the test DB (UPDATE the snapshot column by hand) makes the next GET
path fall back to replay exactly as the SQLite tests prove today.

---

## S7 — Read-side endpoints: note, note/export, stats

**Where:** `routes.rs` (upgrade `patient_note`, add `note_export` and `stats`).

**What it accomplishes:** the server can answer, for any patient you own, "what does the note say
right now?" in two dialects — structured (`NoteView` JSON, for programs) and flat text (the Epic
clipboard export, for humans) — plus the tiny org-scoped stats endpoint the CLI `status` command
and the contract suite need (`event_count` / `snapshot_count`).

**Why it's needed:** `GET /note` is the read model for every thin surface that shouldn't replay
events itself — Phase 5's watch complication, a future org-admin dashboard, a hospital reviewer.
The export endpoint moves the **clipboard MVP** (the V1 EMR strategy from the doctor-feedback
docs) server-side: any logged-in device can produce paste-ready text even if the phone that
captured the encounters is dead — the demo's closing beat. Both routes also finally exercise the
snapshot fast-path server-side by delegating to `load_patient_note` instead of the current
replay-it-all inline code.

**Code outline:**

```rust
async fn patient_note(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(patient_id): Path<Uuid>,
) -> Result<Json<er_api::NoteView>, ApiError> {
    let repo = state.repo_for(&authed);
    ensure_patient_in_org(&repo, patient_id).await?;
    // Snapshot fast-path + delta replay, or full replay — the SAME function the
    // CLI boot uses (er-app/src/load.rs). Registered-but-quiet patients get a
    // fresh empty note, per the S3 contract change.
    let note = er_app::load_patient_note(&repo, patient_id).await
        .map_err(|e| ApiError::Internal(anyhow::anyhow!(e)))?
        .unwrap_or_else(|| er_domain::PatientNote::new(patient_id));
    Ok(Json(er_api::NoteView::from(&note)))
}

async fn note_export(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(patient_id): Path<Uuid>,
) -> Result<impl IntoResponse, ApiError> {
    let repo = state.repo_for(&authed);
    ensure_patient_in_org(&repo, patient_id).await?;

    let note = er_app::load_patient_note(&repo, patient_id).await
        .map_err(|e| ApiError::Internal(anyhow::anyhow!(e)))?
        .ok_or(ApiError::NotFound)?;                    // exporting nothing IS a 404

    // format_note wants a PatientRecord; the server's PHI-minimal patients row
    // maps onto it with the identity fields deliberately empty (§C1 / audit #5).
    let row = repo.patient_row(patient_id).await?;      // small inherent SELECT, S3's sibling
    let record = er_domain::PatientRecord {
        id: patient_id,
        first_name: None, last_name: None, age: None,   // the server never knew these
        chief_complaint: row.chief_complaint,
        room: row.display_label,
        created_at: row.created_at,
    };
    let results_text = /* join note.results through er_domain::note::format_result_line,
                          mirroring ShiftManager::export_active_note (shift_manager.rs:378) —
                          extract that little block into a shared fn in er-app rather
                          than paste it */;
    let text = er_app::export::format_note(
        &record, &note.note_sections, note.disposition.as_ref(),
        results_text.as_deref(), &note.medication, &note.diagnoses, &note.data_reviewed,
    );
    // Explicit Content-Type: this body is flat text for a clipboard, not JSON.
    Ok(([(axum::http::header::CONTENT_TYPE, "text/plain; charset=utf-8")], text))
}

async fn stats(
    State(state): State<AppState>,
    authed: AuthedClinician,
) -> Result<Json<er_api::StatsView>, ApiError> {
    let repo = state.repo_for(&authed);   // org-scoped ⇒ these are YOUR counts only
    Ok(Json(er_api::StatsView {
        event_count:    repo.event_count().await? as u64,
        snapshot_count: repo.snapshot_count().await? as u64,
    }))
}
```

**Scaling note:** `GET /note` is the future hot read. Its cost profile is exactly why S6 exists —
snapshot + delta keeps it flat as streams grow. If pilot telemetry ever shows it hot *and* slow,
the next lever is opportunistic snapshot-on-read (server saves a fresh snapshot after an
expensive replay — "read repair"), a five-line change confined to this handler. Then read
replicas. In that order, and only when measured.

**Done when:** for a patient with a signed note, `GET /note` shows `"phase":"Signed"` with all
sections populated; `GET /note/export` returns `text/plain` starting with `ED PROVIDER NOTE` and
containing the chief complaint; `GET /v1/stats` matches the counts the contract suite computes;
all three 404 across orgs.

---

## S8 — Shifts: start, end, fetch, resume

**Where:** `routes.rs` + inherent shift methods on `PostgresRepository`; router registration for
all Step 5 routes lands here.

**What it accomplishes:** the server owns shift state: start (409 if one is already active),
end (idempotent), fetch by id, and — the resume key — **`GET /v1/shifts/active`**: "what am I in
the middle of?" This is the request the dropped-phone demo opens with, and the request that
replaces `shift.json`.

**Why it's needed:** shift membership and ordering were the last state living in a local file —
which means they currently *die with the device*. Moving them server-side is what makes a shift a
durable clinical object: it survives crashes, it's queryable for the usage/billing rollups
(`usage_log` joins arrive in Step 7), and its `ended_at` is the anchor the retention story hangs
timers off (the `Shift` doc-comment has promised that since Phase 0). `GET /v1/shifts/active` is
an addition to the plan's endpoint list (§5 lists only `GET /shifts/{id}`) — without it a fresh
device has no way to *discover* the shift id, which would force clients to store it locally…
which is `shift.json` with extra steps. One route dissolves the whole problem.

**Code outline (handlers; the repository methods are routine org-scoped SQL):**

```rust
async fn start_shift(
    State(state): State<AppState>,
    authed: AuthedClinician,
) -> Result<Json<er_api::ShiftView>, ApiError> {
    let repo = state.repo_for(&authed);
    // INSERT INTO shifts (id, org_id, clinician_id) VALUES (uuid_v7, org, clinician)
    // The partial unique index (S1) referees the race: a second active shift
    // fails with a unique violation, which we translate — sqlx surfaces it via
    // err.as_database_error().and_then(|d| d.constraint())
    //     == Some("one_active_shift_per_clinician")
    match repo.create_shift(authed.clinician_id).await {
        Ok(view) => Ok(Json(view)),
        Err(e) if is_active_shift_violation(&e) =>
            Err(ApiError::Conflict("shift_already_active")),   // client: GET /active instead
        Err(e) => Err(e.into()),
    }
}

async fn end_shift(/* Path(shift_id) */) -> Result<Json<er_api::ShiftView>, ApiError> {
    // Fetch org-scoped (404 if foreign/missing — §C4). If already ended, return
    // it unchanged: ending twice is a retry, not an error (§C2 doctrine again —
    // every mutation a client might resend answers the same way twice).
    // Else: UPDATE shifts SET ended_at = now(), status = 'ended' WHERE id AND org_id.
}

async fn get_shift(/* Path(shift_id) */) -> Result<Json<er_api::ShiftView>, ApiError> {
    // Org-scoped SELECT; patients joined through shift_patients ORDER BY position —
    // the ShiftManager stable-ordering invariant, now enforced by the database.
}

async fn active_shift(/* no path params */) -> Result<Json<er_api::ShiftView>, ApiError> {
    // SELECT … WHERE clinician_id = $1 AND status = 'active'  → 404 if none
    // (a fresh clinician's first boot: 404 here, then POST /v1/shifts).
    // Scoped to the CALLER's clinician_id from the token — "my shift", never a parameter.
}
```

Router growth, same shape as today (full paths + one `route_layer` gate — Step 4 S8's reasoning
unchanged):

```rust
let v1 = Router::new()
    .route("/v1/me", get(me))
    .route("/v1/patients", post(register_patient))
    .route("/v1/patients/{id}/note", get(patient_note))
    .route("/v1/patients/{id}/note/export", get(note_export))
    .route("/v1/patients/{id}/events", post(append_events).get(events_since))
    .route("/v1/patients/{id}/snapshot", put(put_snapshot).get(get_snapshot))
    .route("/v1/shifts", post(start_shift))
    .route("/v1/shifts/active", get(active_shift))   // BEFORE {id} conceptually, but axum
    .route("/v1/shifts/{id}", get(get_shift))        // matches literals over captures, so
    .route("/v1/shifts/{id}/end", post(end_shift))   // /active is never swallowed by {id}
    .route("/v1/stats", get(stats))
    .route_layer(middleware::from_fn_with_state(state.clone(), auth::middleware::require_auth));
```

(`post(append_events).get(events_since)` chains two methods onto one path — the `MethodRouter`
composition from the Step 4 S8 walkthrough.)

**Done when:** start → 200; start again → 409 `shift_already_active`; `GET /active` → the same
shift, patients in registration order; end → 200; end again → 200 identical body; `GET /active`
→ 404; org-B token fetching org-A's shift id → 404.

---

## S9 — The client: `ServerApi` + `RemoteRepository` (`er-api` "client" feature)

**Where:** `crates/er-api/src/client.rs` behind `#[cfg(feature = "client")]`; feature block in
`er-api/Cargo.toml`; one additive variant in `er-store/src/error.rs`.

**What it accomplishes, in plain language:** it makes the existing application treat the server
as another storage backend. Before S9, a `Repository` call ends in SQLite or Postgres. After S9,
it can instead become an authenticated HTTP request. The caller still asks to "append this event"
or "load this snapshot"; it does not need to know that JSON and a network now sit between it and
the stored data.

There are two new types because they have different jobs:

| Type | Responsibility | Example caller |
|---|---|---|
| `ServerApi` | Speaks the complete HTTP API: builds URLs, attaches the bearer token, sends JSON, checks status codes, and decodes responses. It includes operations that are not storage operations. | S10's CLI calls `start_shift()` directly. |
| `RemoteRepository` | Adapts the seven existing `Repository` methods to `ServerApi` calls. It makes remote storage look like `SqliteRepository` or `PostgresRepository`. | `EventBus` calls `append_event()` without knowing that it becomes HTTP. |

The full dependency and data flow is:

```text
ShiftManager / EventBus / load_patient_note
                  │
                  │ Repository methods
                  ▼
          RemoteRepository
      (trait call ↔ API operation)
                  │
                  ▼
             ServerApi
 (URL + bearer token + JSON + status handling)
                  │
                  │ HTTPS
                  ▼
              er-server
                  │
                  ▼
       PostgresRepository → Postgres
```

That split is important because not every endpoint is a `Repository` operation. Events,
snapshots, and counts belong to `Repository`; patient registration, shifts, and note export do
not. Both kinds still reuse the same authenticated HTTP plumbing in `ServerApi`.

The existing application code depends on `Arc<dyn Repository>`, so the repository swap is the
proof that the abstraction held: idempotent append, cursor reads, snapshot fast-path, and
checksum fallback can cross a network boundary **without changing `EventBus`, `ShiftManager`, or
`load_patient_note`**.

### Part 1 — enable the HTTP half only for client programs

The server imports `er-api` for the shared request/response types, but should not compile an HTTP
client it never uses. The `client` Cargo feature turns on the client-only dependencies and makes
the `client` module available to consumers such as `er-cli`:

```toml
# er-api/Cargo.toml — additions (§C9 explains the mechanics):
[dependencies]
er-store    = { workspace = true, optional = true }
reqwest     = { workspace = true, optional = true }
async-trait = { workspace = true, optional = true }
serde_json  = { workspace = true, optional = true }

[features]
client = ["dep:er-store", "dep:reqwest", "dep:async-trait", "dep:serde_json"]
```

```rust
// er-api/src/lib.rs — the client module exists only for feature="client" consumers:
pub mod types;
pub use types::*;
#[cfg(feature = "client")]
pub mod client;
```

In other words, `er-server → er-api` gets DTOs only, while
`er-cli → er-api(feature = "client")` gets the DTOs plus `ServerApi` and `RemoteRepository`.

### Part 2 — keep server rejections distinguishable from network failures

```rust
// er-store/src/error.rs — add this variant and update any exhaustive matches.
#[error("server returned {status}: {message}")]
Remote { status: u16, message: String },
```

This produces two useful failure categories:

- `StoreError::Backend(...)`: no usable HTTP response came back—for example, the server is
  offline, DNS failed, or the request timed out.
- `StoreError::Remote { status, message }`: the server did answer, but rejected the operation—for
  example, `401 invalid_token`, `404 patient_not_found`, or `409 shift_already_active`.

The status must survive the translation because the meaning can depend on the operation. A
snapshot `404` is normal and means "there is no checkpoint; replay all events." An event-upload
`404` is not normal and must still reach the caller as an error.

### Part 3 — `ServerApi` owns the reusable HTTP mechanics

`ServerApi` stores the normalized server address, the current credential, and one reusable HTTP
client. Reusing `reqwest::Client` preserves its connection pool (§C8).

```rust
// er-api/src/client.rs
use er_store::repository::{Repository, StoredEvent};
use er_store::{StoreError, StoreResult};

pub struct ServerApi {
    base: String,               // "http://localhost:8080", normalized without a trailing slash
    token: String,              // pasted dev JWT today, Cognito access token in Phase 5
    http: reqwest::Client,      // built once; §C8 — the connection pool is the point
}

impl ServerApi {
    pub fn new(base: impl Into<String>, token: impl Into<String>) -> Self {
        let base = base.into().trim_end_matches('/').to_owned();
        Self { base, token: token.into(), http: reqwest::Client::new() }
    }

    /// Every call funnels through here: attach the bearer token, send, translate
    /// the two failure layers (§C8) into StoreError. 404 keeps its identity so
    /// callers can branch on it (get_latest_snapshot's None, helpful CLI errors).
    async fn send(&self, req: reqwest::RequestBuilder) -> StoreResult<reqwest::Response> {
        let resp = req.bearer_auth(&self.token).send().await
            .map_err(StoreError::backend)?;                       // transport failure
        let status = resp.status();
        if status.is_success() { return Ok(resp); }
        let message = resp.json::<serde_json::Value>().await.ok() // {"error": code} from S2
            .and_then(|v| v["error"].as_str().map(String::from))
            .unwrap_or_default();
        Err(StoreError::Remote { status: status.as_u16(), message }) // server said no
    }

    // Non-Repository operations, used directly by the CLI (S10):
    pub async fn register_patient(&self, req: &crate::RegisterPatientRequest) -> StoreResult<()> { … }
    pub async fn start_shift(&self)  -> StoreResult<crate::ShiftView> { … }
    pub async fn active_shift(&self) -> StoreResult<Option<crate::ShiftView>> { … } // 404 → None
    pub async fn end_shift(&self, id: uuid::Uuid) -> StoreResult<crate::ShiftView> { … }
    pub async fn export(&self, patient: uuid::Uuid) -> StoreResult<String> { … }    // text body
}
```

Every endpoint method builds a request and passes it through `send()`. For example,
`start_shift()` builds `POST /v1/shifts/start`; `send()` adds
`Authorization: Bearer <token>` and checks the response; then `start_shift()` decodes the
successful JSON body into `ShiftView`. Endpoint methods do not duplicate authentication or
status handling.

### Part 4 — `RemoteRepository` maps the storage trait to endpoints

The mapping should stay mechanical and easy to audit:

| `Repository` method | HTTP request | Client-side translation |
|---|---|---|
| `append_event(patient, id, event)` | `POST /v1/patients/{patient}/events` | Wrap the one event in `AppendEventsRequest`; return the acknowledged `sequence_id`. |
| `get_events(patient)` | `GET .../events?since=0&limit=500` | Follow every page and convert each `EventDown` to `StoredEvent`. |
| `get_events_since(patient, n)` | `GET .../events?since={n}&limit=500` | Follow every page after cursor `n`; return the complete result, not one HTTP page. |
| `save_snapshot(patient, n, note)` | `PUT .../snapshot` | Send `SnapshotUp { sequence_id: n, snapshot: note.clone() }`. |
| `get_latest_snapshot(patient)` | `GET .../snapshot` | Decode `SnapshotDown`, call `hydrate()`, and return `Some`; translate `404` to `None`. |
| `event_count()` | `GET /v1/stats` | Return `StatsView.event_count` as `usize`. |
| `snapshot_count()` | `GET /v1/stats` | Return `StatsView.snapshot_count` as `usize`. |

`get_events` is simply `get_events_since(patient_id, 0)`. The two count methods may each call
`/v1/stats`; they are test/diagnostic operations, so adding a cache just to combine those calls
would introduce unnecessary stale-data behavior.

The adapter itself contains only the shared `ServerApi`:

```rust

pub struct RemoteRepository { api: ServerApi }

impl RemoteRepository {
    pub fn new(base: impl Into<String>, token: impl Into<String>) -> Self {
        Self { api: ServerApi::new(base, token) }
    }
    fn url(&self, path: &str) -> String { format!("{}{}", self.api.base, path) }
}

#[async_trait::async_trait]
impl Repository for RemoteRepository {
    async fn append_event(&self, patient_id: PatientId, event_id: Uuid, event: NoteEvent)
        -> StoreResult<u64>
    {
        // EventBus publishes one event at a time, so this is a batch of one.
        // The endpoint is batch-shaped so Phase 5's offline queue can upload a
        // backlog efficiently without changing the wire contract.
        let body = crate::AppendEventsRequest {
            events: vec![crate::EventUp { event_id, event }],
        };
        let resp = self.api.send(
            self.api.http.post(self.url(&format!("/v1/patients/{patient_id}/events")))
                .json(&body)                                  // serializes + sets Content-Type
        ).await?;
        let acks: crate::AppendEventsResponse =
            resp.json().await.map_err(StoreError::backend)?;
        acks.results.first().map(|a| a.sequence_id)
            .ok_or_else(|| StoreError::backend(
                std::io::Error::other("empty event acknowledgment from server")
            ))
    }

    async fn get_events(&self, patient_id: PatientId) -> StoreResult<Vec<StoredEvent>> {
        self.get_events_since(patient_id, 0).await
    }

    async fn get_events_since(&self, patient_id: PatientId, sequence_id: u64)
        -> StoreResult<Vec<StoredEvent>>
    {
        // The §C3 cursor loop, verbatim. get_events is this with since = 0.
        let mut all = Vec::new();
        let mut cursor = sequence_id;
        loop {
            let resp = self.api.send(self.api.http.get(
                self.url(&format!("/v1/patients/{patient_id}/events?since={cursor}&limit=500"))
            )).await?;
            let page: crate::EventsPage = resp.json().await.map_err(StoreError::backend)?;
            let has_more = page.has_more;
            if let Some(last) = page.events.last() { cursor = last.sequence_id; }
            all.extend(page.events.into_iter().map(|e| StoredEvent {
                sequence_id: e.sequence_id, event_id: e.event_id,
                event: e.event, occurred_at: e.occurred_at,
            }));
            if !has_more { break; }
        }
        Ok(all)
    }

    async fn get_latest_snapshot(&self, patient_id: PatientId)
        -> StoreResult<Option<(u64, PatientNote)>>
    {
        match self.api.send(self.api.http.get(
            self.url(&format!("/v1/patients/{patient_id}/snapshot")))).await
        {
            Ok(resp) => {
                let down: crate::SnapshotDown = resp.json().await.map_err(StoreError::backend)?;
                let mut note = down.snapshot;
                note.hydrate();   // SAME rule as SQLite/Postgres impls: the state trait
                                  // object is #[serde(skip)] and MUST be rebuilt after
                                  // any deserialization, or the first state-machine
                                  // call panics. Easy to forget; the contract suite
                                  // (S11) is what catches it if you do.
                Ok(Some((down.sequence_id, note)))
            }
            Err(StoreError::Remote { status: 404, .. }) => Ok(None),   // normal: full replay
            Err(e) => Err(e),
        }
    }

    // save_snapshot → PUT SnapshotUp;  event_count / snapshot_count → GET /v1/stats.
}
```

### Concrete flow A — publishing one event

Suppose `EventBus` publishes `AudioStopped` for patient
`0198f012-1111-7000-8000-000000000001`. It has already assigned the stable event id
`0198f012-1111-7000-8000-000000000002`.

1. `EventBus` calls
   `repo.append_event(patient_id, event_id, NoteEvent::AudioStopped { … })`.
2. Because `repo` is a `RemoteRepository`, the call becomes this batch-of-one JSON body:

   ```json
   {
     "events": [
       {
         "event_id": "0198f012-1111-7000-8000-000000000002",
         "event": {
           "AudioStopped": {
             "patient_id": "0198f012-1111-7000-8000-000000000001",
             "encounter_id": "0198f012-1111-7000-8000-000000000003",
             "clinical_occurred_at": "2026-08-11T14:32:00Z"
           }
         }
       }
     ]
   }
   ```

3. `ServerApi` sends it with the token:

   ```http
   POST /v1/patients/0198f012-1111-7000-8000-000000000001/events
   Authorization: Bearer <token>
   Content-Type: application/json
   ```

4. Assume Postgres assigns sequence 42 and the server replies:

   ```json
   {
     "results": [
       {
         "event_id": "0198f012-1111-7000-8000-000000000002",
         "sequence_id": 42
       }
     ]
   }
   ```

5. `RemoteRepository` extracts `42` and returns `Ok(42)` to `EventBus`, just as SQLite returns an
   inserted row's sequence. If a timeout makes the client submit the same `event_id` again, the
   server returns the original `42`; it does not create sequence 43.

### Concrete flow B — downloading events after a cursor

Suppose this device already has everything through sequence 40. The server has three later events
for this patient at sequences 42, 47, and 51. Gaps are normal because sequence numbers can also be
assigned to other patients. The production client requests 500 at a time; this example uses a
limit of 2 only to make the page boundary visible.

```text
get_events_since(patient, 40)
  GET ?since=40&limit=2  → [42, 47], has_more=true
  set cursor to 47
  GET ?since=47&limit=2  → [51],     has_more=false
  return StoredEvent[42, 47, 51]
```

The next cursor is the **last sequence actually received**, not `cursor + 1` and not the number
of events in the page. Because the server query means `sequence_id > since`, asking for events
after 47 cannot skip 51. `RemoteRepository` hides these pages and returns one complete vector,
which is what the `Repository` trait promises.

The server must not return `has_more: true` with an empty `events` array. That would leave the
cursor unchanged and make the client loop forever, so S11's HTTP tests should enforce this page
invariant.

### Concrete flow C — loading a note from a snapshot plus newer events

`load_patient_note` already owns the recovery algorithm; S9 only supplies its data remotely:

```text
load_patient_note(patient)
  │
  ├─ get_latest_snapshot(patient)
  │    ├─ HTTP 200 → snapshot at sequence 40 → hydrate it
  │    │             get_events_since(patient, 40) → [42, 47, 51]
  │    │             apply only those three events
  │    │
  │    └─ HTTP 404 → RemoteRepository returns None
  │                  get_events(patient) → full stream from cursor 0
  │                  replay every event
  ▼
usable PatientNote
```

The server-side repository verifies the snapshot checksum before sending it. The client still
must call `hydrate()` after decoding the JSON: `PatientNote`'s internal state-machine object is
marked `#[serde(skip)]`, so deserialization cannot restore it. `hydrate()` reconstructs that
object from the stored phase. Forgetting it can make the first later state transition panic even
though the snapshot JSON itself was valid.

### Concrete flow D — the same status code can mean different things

```text
GET /v1/patients/{id}/snapshot → 404 snapshot_not_found
  RemoteRepository::get_latest_snapshot → Ok(None) → full replay (expected)

POST /v1/patients/{id}/events → 404 patient_not_found
  RemoteRepository::append_event → Err(StoreError::Remote { status: 404, ... })
  (the caller must register or select the correct patient)

POST /v1/patients/{id}/events → connection refused
  RemoteRepository::append_event → Err(StoreError::Backend(...))
  (there was no server response to interpret)
```

### What S9 does not do

S9 does not decide when to publish an event, when to save a snapshot, how to replay a note, or how
a shift behaves. Those policies already live in `EventBus`, `load_patient_note`, and
`ShiftManager`. S9 only transports their existing storage operations across HTTP. That narrow
responsibility is why local and remote modes share the same application code.

**Done when:**

- `cargo check -p er-api --features client` passes.
- Plain `cargo check -p er-api` still passes, and `cargo tree -p er-api` does not contain
  `reqwest`, `er-store`, or `async-trait` (the feature fence holds). `serde_json` may still appear
  transitively through `er-domain`; the check is that `er-api` does not enable its own optional
  client dependency without the feature.
- Retrying `append_event` returns the same server-assigned sequence id.
- `get_events_since` follows all pages and returns ordered `StoredEvent` values.
- Snapshot `404` becomes `Ok(None)`, while unrelated `404`, `401`, and `409` responses remain
  `StoreError::Remote` values.
- A downloaded snapshot is hydrated before it is returned.
- The real behavioral proof is S11's existing repository contract suite running against
  `RemoteRepository`.

---

## S10 — CLI remote mode: the one-line swap that proves the architecture

**Where:** `crates/er-cli/src/main.rs` (+ a small extension to `handle_command`'s inputs in
`interface/cli.rs`); one additive method on `ShiftManager`
(`crates/er-app/src/shift_manager.rs`); `er-cli/Cargo.toml` gains
`er-api = { workspace = true, features = ["client"] }`.

**What it accomplishes:** `ER_SERVER_URL` + `ER_TOKEN` in the environment flip the CLI from
"local SQLite app" to "cloud client": the repository swap, server-side shift boot (goodbye
`shift.json`), and server-registered patients. Every other command — `start`, `stop`, `lab`,
`dispo`, `mdm`, `sign`, `reload` — is untouched and simply *works over the wire*, because none of
them ever knew what a repository was made of.

**Why it's needed:** this is the step's gate made flesh, and the moment the plan's promise gets
cashed: *"the dev CLI becomes the API's first consumer and contract test — before a line of Swift
exists."* Every rough edge the CLI hits here (a missing endpoint, an awkward flow, a wrong status
code) is a bug report against the API that would otherwise have been filed by the iOS build in
three months, at ten times the cost.

**Code outline:**

```rust
// main.rs — the swap. Note what does NOT change: EventBus, ShiftManager,
// load_patient_note all take the same Arc<dyn Repository> they always did.
let remote = std::env::var("ER_SERVER_URL").ok()
    .zip(std::env::var("ER_TOKEN").ok());

let repo: Arc<dyn Repository> = match &remote {
    Some((url, token)) => Arc::new(er_api::client::RemoteRepository::new(url, token)),
    None => {
        let conn = bail("Failed to open database", db::open_db(sql_lite_db_path));
        Arc::new(SqliteRepository::new(conn))
    }
};
let server: Option<er_api::client::ServerApi> =
    remote.map(|(url, token)| er_api::client::ServerApi::new(url, token));
```

```rust
// Boot: in remote mode the SERVER is the shift memory — shift.json is neither
// read nor written. (Local mode keeps the old path; the file dies for good when
// local mode does.)
let (shift, patients) = match &server {
    Some(api) => {
        let view = match threaded_rt.block_on(api.active_shift())? {
            Some(v) => v,                                      // resume — the demo moment
            None => threaded_rt.block_on(api.start_shift())?,  // first boot of the day
        };
        let shift = Shift {
            id: view.shift_id,
            started_at: view.started_at,
            ended_at: view.ended_at,
            patient_ids: view.patients.iter().map(|p| p.patient_id).collect(),
        };
        let patients: HashMap<PatientId, PatientRecord> = view.patients.iter().map(|p| {
            (p.patient_id, PatientRecord {
                id: p.patient_id,
                first_name: None, last_name: None, age: None,   // never left the device (§C1)
                chief_complaint: p.chief_complaint.clone(),
                room: p.display_label.clone(),
                created_at: p.created_at,
            })
        }).collect();
        (shift, patients)
    }
    None => /* existing shift.json read, unchanged */,
};
// The existing per-patient load_patient_note loop then runs against `repo` —
// in remote mode that IS the cloud reload, no new code.
```

```rust
// er-app/src/shift_manager.rs — one additive method; register_patient(cc)
// becomes a thin wrapper so nothing existing changes:
pub fn register_patient_with_id(&mut self, id: PatientId, chief_complaint: &str) -> PatientId {
    // identical body to register_patient, but the caller supplies the id
}
```

```rust
// cli.rs — the New arm, remote-aware. SERVER-FIRST on purpose: if registration
// fails (network down, token expired), NO local ghost patient is created whose
// every later event-append would 404. Fail loudly at the first step, not
// confusingly at the fifth. The server insert is idempotent (S3), so a retry
// after a timeout is always safe.
Commands::New { chief_complaint } => {
    let id = match server {
        Some(api) => {
            let id = uuid::Uuid::now_v7();          // client-stamped (S3 doctrine)
            rt.block_on(api.register_patient(&er_api::RegisterPatientRequest {
                patient_id: id,
                chief_complaint: chief_complaint.clone(),
                display_label: None,
            }))?;
            manager.register_patient_with_id(id, &chief_complaint)
        }
        None => manager.register_patient(&chief_complaint),
    };
    println!("Registered patient {id}");
}
```

`handle_command` grows access to `Option<&ServerApi>` and the runtime — pass them as parameters
or bundle a small context struct, whichever reads better in `cli.rs`.

**What stays local in Step 5, said plainly so nobody over-promises the demo:** audio and STT are
still mocks; the summarizer still runs *inside the CLI* (Claude if `ANTHROPIC_KEY` is set) — so
`stop` produces an `EncounterSummarized` event locally, which then syncs up like any other event.
Steps 6/7 move capture and AI server-side; Step 5 moved *truth*. And one honest limitation: this
CLI has **no offline queue** — if the server is unreachable, `EventBus::publish` returns an error
and the command fails visibly. Store-and-forward with a durable local queue is the Phase 5 device
discipline (`phase4.md` R2); the CLI is the contract test, not the offline client.

**Done when:** the two-terminal demo in the walkthrough section runs end to end: terminal A
registers + records + stops + quits; terminal B (same `ER_TOKEN`, empty directory) boots, prints
the resumed shift and patient, and `note` shows the summarized HPI — the dropped-phone story,
live, with `er_notes.db` and `shift.json` nowhere in sight.

---

## S11 — Tests + the Step 5 gate

**Where:** `crates/er-server/tests/repository_contract.rs` (small refactor + third run), new
`crates/er-server/tests/sync_gate.rs`, new `crates/er-server/tests/common/mod.rs`;
`er-server/Cargo.toml` gains `[dev-dependencies] er-api = { workspace = true, features = ["client"] }`.

**What it accomplishes:** proof, in three tiers — (1) `RemoteRepository` honors the identical
storage contract as SQLite and Postgres (acceptance criterion #2: *one trait, three impls, same
suite*); (2) the HTTP protocol behaves under adversarial and retry conditions (criteria #4/#5:
idempotency proven, tenancy fails closed); (3) a full clinical lifecycle survives the wire.

**Why it's needed:** the sync protocol's correctness claims are exactly the kind that *look* fine
in a happy-path demo and fail in the field (§C2, §C5). Tests are the only place a duplicate
delivery, a cross-tenant probe, or a paged cursor gets exercised on purpose. And the shared-suite
refactor carries a lesson worth the diff: the remote impl adds a **precondition** the raw engines
don't have (the server only accepts events for *registered* patients — §C6). The contract was
always implicitly "append for a known patient"; SQLite and Postgres just accept any UUID as
known. Making "how a patient becomes known here" an explicit, injectable step is the honest
statement of the contract.

**Code outline:**

```rust
// tests/common/mod.rs — Rust integration-test sharing: each file in tests/ compiles
// as its OWN crate, so helpers shared between them live in a `common` subdirectory
// that each file pulls in with `mod common;`. Move mint(), seed_org_and_clinician(),
// test_state() here from auth_gate.rs (auth_gate switches to `mod common;` too).
```

```rust
// tests/repository_contract.rs — the suite gains a patient factory:
//   BEFORE: async fn suite(repo: Arc<dyn Repository>)          // invents Uuids inline
//   AFTER:  async fn suite(repo: Arc<dyn Repository>, new_patient: &PatientFactory)
// (BoxFuture is a boxed, heap-allocated future — the standard trick for storing
//  "an async closure" in a type; add `futures` to er-server's [dev-dependencies].)
type PatientFactory = Box<dyn Fn() -> futures::future::BoxFuture<'static, Uuid> + Send + Sync>;
// SQLite + Postgres callers pass the trivial factory: any UUID is a patient.
//   Box::new(|| Box::pin(async { Uuid::now_v7() }))
// The remote caller's factory REGISTERS first, then returns the id — the
// server's precondition, injected where the server is the backend.

#[sqlx::test]
async fn remote_repository_satisfies_contract(pool: PgPool) {
    common::seed_org_and_clinician(&pool, ORG_A, "remote-doc").await;
    let app = routes::router(common::test_state(pool).await);

    // A real TCP server on an OS-assigned free port ("127.0.0.1:0" means
    // "any port you have lying around" — the OS picks, local_addr() reveals).
    // axum::serve(..) implements IntoFuture, so .into_future() turns it into
    // something tokio::spawn can run in the background for the test's lifetime.
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(axum::serve(listener, app).into_future());

    let token = common::mint("remote-doc");
    let api = er_api::client::ServerApi::new(format!("http://{addr}"), token.clone());
    let repo: Arc<dyn Repository> =
        Arc::new(er_api::client::RemoteRepository::new(format!("http://{addr}"), token));

    let factory: PatientFactory = Box::new(move || { /* api.register_patient(fresh id) → id */ });
    suite(repo, &factory).await;    // the SAME assertions SQLite and Postgres pass
}
```

```rust
// tests/sync_gate.rs — the protocol under fire (oneshot style from auth_gate.rs
// for pure-HTTP cases; the spawned-server style above where a real client helps):
//
//  double_batch_is_idempotent        POST same 3-event batch twice → identical
//                                    sequence_ids in both acks; event_count == 3.
//                                    (Acceptance criterion #4, verbatim.)
//  mismatched_patient_id_is_400      batch with one foreign-patient event → 400
//                                    "event_patient_mismatch", nothing inserted.
//  cross_tenant_sync_fails_closed    org-A token vs org-B patient: POST events,
//                                    GET events, GET note, GET shift → all 404,
//                                    indistinguishable from nonexistent.
//  cursor_pages_completely           seed 7, limit=3 → 3+3+1, has_more true/true/false,
//                                    no duplicates, no gaps (the §C3 loop, mechanized).
//  registered_empty_note_is_200      S3's contract change, pinned so it can't regress.
//  shift_lifecycle                   start → 409 on second start → active → end →
//                                    idempotent end → active is 404.
//  full_remote_lifecycle             through RemoteRepository + ServerApi: register →
//                                    audio_started/transcript/audio_stopped →
//                                    EncounterSummarized (mock text) → labs/med/dx/dispo →
//                                    MdmGenerated → TriggerMDM → ReviewReady → Sign →
//                                    GET note is Signed with sections → export contains
//                                    the chief complaint. The gate, as a test.
```

**Done when:** `cargo test --workspace` is green with the suite passing **three** times (SQLite,
Postgres, Remote) and every `sync_gate` case above passing — plus the S10 manual demo. That
combination *is* the plan's Step 5 gate: "CLI-as-client (RemoteRepository) drives full lifecycle
remotely."

---

## Scope fence: what Step 5 deliberately does NOT do

| Not in Step 5 | Where it lives | Why deferring is safe |
|---|---|---|
| Audio upload, S3 presigned URLs, SQS, worker | Step 6 | The chunk contract is already specified (`phase4.md` §5); nothing in Step 5 constrains it |
| Server-side STT + AI, model routing, usage metering | Step 7 | Server-authored events will ride S5's existing cursor — zero new sync mechanism needed |
| OpenAPI/utoipa publication | Step 10 | `er-api` is the single place annotations will go; the types were designed for it |
| Rate limiting / WAF | Step 8 | S4's batch + body caps are the interim abuse guards |
| Postgres row-level security | Step 9 hardening | Schema is RLS-ready (org_id everywhere); §C6's two app-layer belts are active now |
| Device offline queue | Phase 5 | §C2's idempotency is the server half, done; the device half is Swift-adjacent work |
| WebSockets / live push | Post-pilot decision (Q3) | §C3 — polling matches the product thesis; sockets would force the Redis trigger |

---

## Decisions & deviations recap

| # | Decision | Rationale (and the § that teaches it) |
|---|---|---|
| D5.1 | Wire contract is a crate (`er-api`), not a document | Compiler-enforced client/server agreement; utoipa target later (§C1) |
| D5.2 | `RemoteRepository` lives in `er-api` behind a `client` feature — **deviation** from `phase4.md` §9 "in er-cli" | `er-cli` has no library target: code there is untestable and unreusable (audit #1); Phase 5 `er-ffi` inherits the client for free (§C9) |
| D5.3 | Client-stamped `patient_id` — **deviation** from the plan's implied server-assigned id | Offline creation requires device-born ids; uniform idempotency doctrine with `event_id` (S3, §C2) |
| D5.4 | No FK `events.patient_id → patients`; registration enforced at the API layer | Repository contract must stay identical across device SQLite (no patients table) and server Postgres (§C6) |
| D5.5 | Per-patient advisory lock in `append_event` | Kills the commit-order gap before the second writer (Step 6 worker) exists (§C5) |
| D5.6 | `GET /v1/shifts/active` added to the plan's route list | Without it, clients must store the shift id locally — `shift.json` reborn (S8) |
| D5.7 | Snapshots are client-authored in Step 5; flip to server-authored when the worker projects notes (Step 6/7) | Events stay the system of record; bounded trust, explicitly noted (S6) |
| D5.8 | Paging contract (`limit`/`has_more`) ships now; SQL `LIMIT` optimization later | Contracts are forever, implementations are Tuesday (§C3, S5) |
| Future | Consider `PatientRegistered` as a domain **event**, making the patients table a projection | Would dissolve the registration-RPC-vs-offline tension entirely; revisit at Phase 5 sync design |

---

## External tool setup & manual walkthrough

### E1 — Postgres + env

```bash
docker compose up -d postgres        # compose maps host 5433 → container 5432
export DATABASE_URL='postgres://postgres:dev@localhost:5433/ernote'
cd crates/er-server
sqlx migrate run && sqlx migrate info
```

`DATABASE_URL` is a connection string: `postgres://USER:PASSWORD@HOST:PORT/DBNAME`. Dev
credentials for a throwaway local container — real credentials come from Secrets Manager in
Step 8 and never appear in a file.

**HIPAA gate, restated from `phase4.md` R1:** everything in Step 5 runs against local Docker with
synthetic data — keep it that way. No real patient information may touch any cloud environment
(AWS, or a teammate's shared box) until the BAAs are signed at Step 8. A Business Associate
Agreement is the contract that makes a vendor legally responsible for safeguarding PHI; without
one, even a perfectly encrypted database is a compliance violation. Synthetic-only until then is
the cheapest control you will ever implement.

### E2 — sqlx offline cache

After any new `sqlx::query!` / `query_scalar!` (S3, S4, S7, S8):

```bash
cargo sqlx prepare -- --all-targets   # regenerates .sqlx/ (committed) so CI
                                      # type-checks queries with NO database
git add .sqlx
```

If CI fails with "no cached data for this query," this step was skipped.

### E3 — Run the server + mint a token

```bash
cargo run -p er-server &              # needs the .env from Step 4 (AUTH_MODE=dev …)
TOKEN=$(./scripts/dev-token.sh)       # signs a 24h dev JWT for sub=test-doc
# (sub must exist in clinicians — seed per Step 4 §E4 if the dev DB is fresh)
```

### E4 — Drive the protocol by hand (every flag explained once)

`curl` flags used below: `-s` silence the progress bar; `-X POST` set the method (GET is the
default); `-H` add a header; `-d @-` read the request body from stdin (the `<<EOF … EOF` heredoc
feeds it); `| jq` pretty-print JSON responses.

```bash
AUTH="Authorization: Bearer $TOKEN"
CT="Content-Type: application/json"
PID=$(uuidgen)      # client-stamped patient id (S3)

# Start a shift, register a patient
curl -s -X POST -H "$AUTH" localhost:8080/v1/shifts | jq
curl -s -X POST -H "$AUTH" -H "$CT" localhost:8080/v1/patients -d @- <<EOF | jq
{ "patient_id": "$PID", "chief_complaint": "chest pain", "display_label": "Room 4" }
EOF

# Upsync a batch (event JSON is the externally-tagged NoteEvent shape from §C1;
# stamp fresh uuidgen values for event_id / encounter_id)
curl -s -X POST -H "$AUTH" -H "$CT" "localhost:8080/v1/patients/$PID/events" -d @- <<EOF | jq
{ "events": [ { "event_id": "$(uuidgen)",
                "event": { "AudioStarted": {
                  "patient_id": "$PID", "encounter_id": "$(uuidgen)",
                  "capture_mode": "Ambient",
                  "clinical_occurred_at": "2026-08-02T17:03:11Z" } } } ] }
EOF
# → {"results":[{"event_id":"…","sequence_id":1}]}
# Re-run the SAME body: same sequence_id back. That's §C2, observable.

# Downsync, note, export, resume
curl -s -H "$AUTH" "localhost:8080/v1/patients/$PID/events?since=0&limit=500" | jq
curl -s -H "$AUTH" "localhost:8080/v1/patients/$PID/note" | jq
curl -s -H "$AUTH" "localhost:8080/v1/patients/$PID/note/export"
curl -s -H "$AUTH" "localhost:8080/v1/shifts/active" | jq
```

### E5 — The two-terminal demo (the gate, performed)

```bash
# Terminal A — record, then "drop the phone" (quit)
export ER_SERVER_URL=http://localhost:8080  ER_TOKEN=$(./scripts/dev-token.sh)
cargo run -p er-cli
> new chest pain
> start ambient
> stop            # summarizes locally, syncs the events up
> quit

# Terminal B — the loaner device: same clinician, EMPTY working directory
cd "$(mktemp -d)" && export ER_SERVER_URL=http://localhost:8080 ER_TOKEN=<same token>
cargo run -p er-cli --manifest-path /path/to/er-note-app/Cargo.toml
# Banner: "Resumed shift … Patient records loaded: 1 … Notes reloaded from DB: 1"
> list            # Room-less chest-pain patient, phase Idle
> note            # HPI is there. The shift survived the phone.
```

### E6 — Peek at the truth

```bash
psql "$DATABASE_URL" -c "SELECT sequence_id, event_type, org_id, recorded_at,
                                clinical_occurred_at FROM events ORDER BY sequence_id;"
psql "$DATABASE_URL" -c "SELECT s.status, sp.position, p.chief_complaint
                           FROM shifts s
                           JOIN shift_patients sp ON sp.shift_id = s.id
                           JOIN patients p ON p.id = sp.patient_id
                          ORDER BY sp.position;"
```

Note `recorded_at` vs `clinical_occurred_at` diverging on any event you synced late — the two
clocks from S5, visible in a table.

---

*End of Step 5 implementation steps. The gate, restated: `cargo test --workspace` green with the
contract suite passing three ways, `sync_gate.rs` proving idempotency and closed tenancy, and the
two-terminal resume demo performed. When it holds, the API contract is real, and Step 6 (audio →
S3 → SQS → Deepgram) starts with a server that already knows how to tell every device what
happened.*
