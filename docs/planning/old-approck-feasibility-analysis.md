# approck Framework Feasibility Analysis for er-note-app

> **Date:** 2026-05-10
> **Scope:** Read-only architecture and feasibility analysis. No files modified, no commits, no dependencies installed.
> **Sources:** `/home/zach/code/acp7r/ace2-master/lib/` (approck) and `/home/zach/code-personal/projects/er-note-app/` (this project).

---

# Executive Summary

- **Do not build an "approck-for-er-note-app."** Approck is a multi-crate full-stack web framework (~50 crates, hyper/TLS/WS/HTML/Postgres/codegen). er-note-app is a single-crate library destined for an iOS FFI binary. Overlap of useful surface area is small (~5%).
- **Borrow ~4 small patterns** that solve real problems already visible in the source: a single `AppContext` composition root, error-context chains with correlation IDs, a `catch_unwind` boundary at the FFI seam, and structured tracing spans tagged with `patient_id`/`encounter_id`/`sequence_id`. Each is 50–200 lines, no new crates required.
- **The real near-term gaps are mundane,** not framework-shaped: `encounter_driver.rs:58` panics on `unwrap`, `shift_manager.rs` is empty (orchestration above `EncounterDriver` doesn't exist yet), `lib.rs` has no composition root, and there's no FFI seam planned. Fix those *first*; "framework" is a distraction until they are stable.
- **Do not adopt approck's macro/codegen system.** Route macros, `pg_row` codegen, TypeScript bridge, and the cross-module aggregator are powerful but earn their cost only at multi-crate, multi-route, multi-tenant scale that er-note-app doesn't have and probably won't.
- **Re-evaluate this question only when V3/V4 EMR integration forces a backend service** (per `product-summary.md:64-71`). At that point either pick a thin off-the-shelf framework (axum) or — given existing familiarity — adopt approck wholesale rather than re-implement a parallel layer.

---

# What approck Provides

Approck is a Rust+Deno full-stack framework that bundles every web-app concern into one workspace. Top-level concepts (`approck/README.md:1-62`):

- **Apps and Modules.** A *module* is a crate with `[package.metadata.approck]` in its `Cargo.toml`; an *app* is a module with an additional `[package.metadata.approck.app]` block declaring port and human name. Modules contribute routes, tables, and config; the app composes them. Service definitions for Postgres/Redis/MariaDB/ClickHouse/MongoDB/RustFS/OpenObserve are declared as `[package.metadata.approck.service.*]` so dev tooling can launch them per-app (`approck/Cargo.toml:13-82`).
- **Core (`lib/approck/`).** The `App` trait defines the contract every application implements: `approck()`, `call_callable()`, `processes()`, `callables()`, `uuid_to_label()` (`approck/src/lib.rs:66-91`). The `Module` struct holds per-process state including a `DashMap<Uuid, String>` "UUID label cache" (`approck/src/lib.rs:101-125`). A `ShutdownTrigger`/`ShutdownSignal` watch-channel pair propagates graceful shutdown to every spawned module (`approck/src/lib.rs:131-189`). The crate re-exports proc-macros: `#[http]`, `#[websocket_function]`, `#[prefix]`, `#[process]`, `#[callable]`, `#[openapi]`, plus DB-row macros `pg_row`, `my_row`, etc. (`approck/src/lib.rs:11-14`).
- **Web layer (`lib/approck-web/`).** Built on hyper 1.x + rustls.
  - `App` trait (extends `approck::App`): `auth()`, `webserver_route()`, `handle_api()`, `webserver_handle_error()`, `request_certificate()`, `request_tls_alpns_challenge_response()` (`approck-web/src/lib.rs:44-130`).
  - Request lifecycle (`approck-web/src/handle_request.rs:8-124`): build a `Request` from `hyper::Request` (auto-extract session token, generate request UUID), open a tracing span tagged with `id/ip/method/uri/session_token`, run the handler inside `AssertUnwindSafe(...).catch_unwind().await` so a panicking handler can't crash the server, render the error via `app.webserver_handle_error()`, then attach a 3650-day `HttpOnly` session cookie before returning.
  - TLS via `LazyConfigAcceptor` so SNI is read before deciding which cert to serve, with ALPN-based ACME challenge support (`approck-web/src/lib.rs:74-96`).
  - Response enum covering `Raw/Bytes/Stream/Text/Empty/HTML/JavaScript/CSS/JSON/SVG/NotFound/Redirect/WebSocketUpgrade` plus default static-vs-dynamic cache headers (`approck-web/src/response.rs:362-419`).
  - WebSocket RPC: `Hello → ApiInvoke {uuid, api, data} → ApiOutflow*/ApiInflow* → ApiReturn` with a per-connection semaphore capping in-flight handlers at 32 (summarized in the user's own `approck-web-architecture.md:97-157`).
- **Routing macro grammar (`lib/approck-web/directive/web/http-macro-grammar.md`).** `#[approck::http(METHOD /path/{p:Type}?q=Type; return HTML|Redirect;)]` annotates a module whose `request(...)` function takes only the named injected params (`app: App`, `req: Request`, `identity: Identity`, `doc: Document`, `path: Path`, `qs: QueryString`, `form: PostForm`). The macro generates a route-local `Response` enum containing only the variants declared in `return ...;`. Routes live under `src/web/<route>.rs` mirroring URL structure (`approck-web/directive/web/web-layer-structure.md`).
- **Errors (`lib/arerr/`).** Typed `Error` with `add_context()`, `set_external_message()`, `set_request_uuid()`, `set_uri()`, `render_http_response()`. The `ResultExt::amend(|e| ...)` adapter is used liberally to attach context at every layer (`approck-web/src/handle_request.rs:62-67`, `87-87`). External-vs-internal message separation lets the framework safely render an error page without leaking internals.
- **Validation (`lib/arval/`).** Domain-specific validators: `bool/string/email/phone/number/domain/option`. Used for request param validation and form processing.
- **Persistence.** `lib/approck-postgres/`, `lib/approck-mariadb/`, `lib/approck-redis/`, plus `lib/pgctx/` (Postgres connection orchestration), `lib/pgmig/` (migrations), `lib/pgtyp/` (typed columns). The `pg_row`/`pg_value` macros generate type-safe row mappers.
- **HTML/CSS/JS pipeline.** Server-side HTML via `maud`, CSS bundled via `lightningcss`, TypeScript types auto-generated from annotated Rust types (`artel`), all embedded into the binary at compile time (`approck/README.md:13-16`).
- **Dev/tooling crates.** `arsrv` (introspection server that walks every module's mappers, services, patterns, requirements — see the deep tree under `lib/arsrv/src/web/module/mapper/`), `arbld` (build), `ardev` (dev runtime), `ardkr` (Docker-related), `argit` (git ops), `arcli` (CLI scaffolding), `arcog` (codegen), `arexp` (export/expansion), `archk` (checks).
- **Operational baseline.** ACME TLS issuance (`approck-acme`), AWS integration (`approck-aws`), tracing + OpenTelemetry OTLP, Redis-backed sessions, `ProcessInfo`/`CallableInfo` metadata so the framework can introspect every background job and RPC entry point at runtime (`approck/src/lib.rs:31-62`).

What approck *solves*: **everything between TCP accept and a typed JSON/HTML response, across many crates collaborating in one app, with codegen wherever boilerplate would otherwise dominate**. It's a heavyweight framework that pays for itself only at the scale it targets.

---

# Current er-note-app Architecture

Single Cargo crate, `edition = "2024"`, library + two binaries (`Cargo.toml:6-39`). Dependencies (`Cargo.toml:6-21`) are deliberately minimal:

```
tokio, serde, serde_json, uuid (v4+v7), chrono, rusqlite (bundled),
reqwest (json), dashmap, regex, dotenvy, thiserror, tracing,
tracing-subscriber, sha2
```

Source layout (`src/lib.rs:1-17`, confirmed via `find`):

```
src/
├── lib.rs              # 13 flat module declarations
├── main.rs             # demo binary, exercises FSM end-to-end
├── error.rs            # AppError (thiserror) + AppResult
├── audio.rs            # AudioCapture trait
├── stt.rs              # Transcriber trait
├── summarizer.rs       # Summarizer trait + Mock
├── claude_summarizer.rs# real Claude API client (HPI/ROS/Exam/MDM)
├── deidentify.rs       # regex PHI stripper
├── export.rs           # plain-text formatter
├── db.rs               # SQLite schema + open_db/open_memory_db
├── repository.rs       # Repository trait + SqliteRepository (events + snapshots)
├── events.rs           # NoteEvent + EventBus (persist-first broadcast)
├── state.rs            # NoteState trait, replay, apply_event, PatientNoteStore
├── encounter_driver.rs # start/stop/switch encounter
├── shift_manager.rs    # **EMPTY (0 bytes)** — orchestration not yet written
├── models/             # patient, note, encounter, result, disposition, shift, audit
├── tests/              # persistence_integration.rs
└── bin/spike_summarizer.rs
```

What's actually built (corroborated by `CLAUDE.md` and the source I read):

- **Event-sourced core is live.** `EventBus::publish` persists to SQLite first (`events.rs:138-193`), projects synchronously to `PatientNoteStore` (`DashMap<PatientId, PatientNote>`), then broadcasts. Snapshots fire on `Idle/Finalizing/Signed` transitions (`events.rs:152-188`). `SqliteRepository` checksums every snapshot with SHA-256 and falls back to full replay on mismatch (`repository.rs:144-220`). State pattern via `Box<dyn NoteState>` with one struct per phase (`state.rs:24-120`).
- **State machine** has 6 phases with intentional cycles `Idle ↔ Encountering` (`ARCHITECTURE.md:215-251`).
- **Errors** are a single thiserror enum with 12 variants including a recursive `ParseError { context, source }` (`error.rs:1-47`). No correlation IDs, no external-vs-internal separation, no chain helper.
- **Concurrency model.** `tokio::sync::broadcast` for events, `dashmap::DashMap` for the in-memory store, `std::sync::Mutex<Connection>` for SQLite (deliberate — `rusqlite::Connection` is `!Sync` and ops are fast enough not to span `.await`).

What is *not* built and shapes the framework question:

- **No HTTP server, no router, no middleware, no auth, no session, no HTML/CSS/JS, no background-job framework.** Network I/O is exactly one outbound HTTPS call to Anthropic via `reqwest` from `claude_summarizer.rs`.
- **No FFI layer yet.** `Cargo.toml:25` lists `uniffi` as a future dependency behind a comment block. The "iOS app" in `product-summary.md:23-25` is a planned native UI that will call this crate over uniffi; the crate currently exposes only `pub mod`s.
- **`shift_manager.rs` is empty** — the orchestration layer above `EncounterDriver` exists only as a placeholder. There is no single "AppContext" type that owns `(EventBus, Repository, ClaudeSummarizer, ShiftManager, EncounterDriver)`.
- **`encounter_driver.rs:58`**: `let active = self.active_encounter.take().unwrap();` — panic-by-design if `stop_encounter` is called when none is active. Every other method handles the "already in progress" case explicitly (`encounter_driver.rs:32-34`); this one doesn't.
- **No FHIR/EMR backend** today. Per `product-summary.md:64-71`, MVP = clipboard, V2/V3 = SMART-on-FHIR, V4 = "deep Epic/HL7." If V3/V4 ever materialize they may need a sync server — that's the only realistic future scenario where a "web framework" question becomes load-bearing.
- **The `approck-web-architecture.md` already in the repo root** is research notes from a prior reading of approck-web. It's a catalog, not a plan; nothing in the codebase has been built against it.

---

# Useful Parts to Borrow

| approck concept | Usefulness for er-note-app | Adaptation needed | Priority | Rationale |
|---|---|---|---|---|
| `App` trait as single composition root (`approck-web/src/lib.rs:44-100`) | High | Recast as plain `AppContext` struct (no traits, no async lifecycle hooks). Owns `Arc<EventBus>`, `Arc<dyn Repository>`, `Arc<ClaudeSummarizer>`, `Mutex<ShiftManager>`, `EncounterDriver`. Constructed once in `main.rs`/FFI init. | **P0** | Replaces the empty `shift_manager.rs` with a real, single-responsibility composition root. Eliminates the current "everything is a `pub mod` in `lib.rs`" pattern (`src/lib.rs:1-17`). |
| Error-context chains: `arerr::Error::add_context(...).set_request_uuid(...)` (`approck-web/src/handle_request.rs:62-67`) | High | Add two methods to `AppError`: `with_context(impl Into<String>)` and `with_correlation(EncounterId or u64 sequence_id)`. Keep `thiserror`. No new crates. | **P0** | Today `error.rs` returns flat strings (e.g. `"encounter already in progress."` at `encounter_driver.rs:33`). For medical records you want every error correlated to a `patient_id`+`sequence_id` for audit. |
| `catch_unwind` panic boundary at the entry seam (`approck-web/src/handle_request.rs:39-58`) | High | Apply at the **uniffi FFI boundary**, not at HTTP — wrap each `pub fn` exported to Swift in `std::panic::catch_unwind`. Convert panics into `AppError::Internal { msg, location }`. | **P0** (when FFI lands) | A panic crossing the FFI boundary into Swift is undefined behavior in some uniffi configurations; even when safe, it kills the iOS app. Same shape as approck's; different seam. |
| Tracing span with domain identifiers (`approck-web/src/handle_request.rs:21-28`) | High | Open a `tracing::info_span!("encounter", patient_id, encounter_id, capture_mode)` in `EncounterDriver::start_encounter` and `.instrument()` the bus publishes. Mirror for shift lifecycle. | **P1** | `state.rs` and `events.rs` use `tracing::warn!`/`info!` (e.g. `repository.rs:202-209`) but no spans tie sibling events together. Critical for incident debriefs. |
| Module convention — `#[package.metadata.approck]` declaring services (`approck/Cargo.toml:13-82`) | Medium | Don't import the convention; do mirror its *clarity discipline* by adding a `[package.metadata.er-note-app.services]` table for things like Postgres-when-V3-arrives. Pure documentation; no codegen. | **P3** | Useful only when a backend lands. Premature today. |
| External-vs-internal error message split (`approck-web/src/lib.rs:64-72`, `arerr::Error::set_external_message`) | Medium | Add `external_message: Option<String>` to `AppError`. The summarizer/MDM path will eventually surface user-visible errors via FFI; you want a clean separation between "what to show the clinician" and "what to log for forensics." | **P2** | Useful, not urgent. The current single `Display` impl is fine until you have a UI. |
| Response/`Frame` streaming pattern (`approck-web/src/response.rs:82-126`) | Low (today), Medium (later) | Ignore for the iOS app. Revisit if you ever stream STT/MDM tokens to the UI; tokio `mpsc` + uniffi callback interfaces handle this without the abstraction. | **P3** | Solves a server problem. Mobile uses platform callbacks. |
| `ProcessInfo`/`CallableInfo` runtime metadata (`approck/src/lib.rs:31-62`) | Low | Skip. You have one process. | **P4** | Pure overhead at this scale. |

---

# Parts to Avoid or Defer

| approck concept | Reason to avoid/defer | Possible future trigger |
|---|---|---|
| `#[approck::http(...)]` route macro + cross-module route aggregation (`approck-web/directive/web/http-macro-grammar.md`) | No HTTP server exists; building one to host the macro is enormous tail-wagging-dog. The macro depends on `approck-macros`, `approck-web`, `arlib`, `artyp`, `arerr`, `arval`, `artel`, `maud`, `phf`, `hyper`, `rustls`, `cookie`, `dashmap`, `tracing-subscriber`, etc. (`approck-web/Cargo.toml:10-54`). | Adopt only if a backend service is built and reaches >20 routes across >2 contributing crates. Below that, `axum` is simpler. |
| Multi-crate workspace (`lib/approck/Cargo.toml`, ~50 sibling crates) | er-note-app has 13 modules totaling ~50KB of source. Splitting into crates would slow `cargo check` more than it helps boundaries. | When the project crosses ~10K lines or onboards a second engineer who needs to work on a subsystem in isolation. |
| `lib/approck-postgres`, `lib/pgctx`, `lib/pgmig`, `lib/pgtyp` and the `pg_row!`/`pg_value!` codegen | The data store is and should remain SQLite for the on-device case. SQLCipher is the planned encryption path (`ARCHITECTURE.md:188-194`). Postgres only enters the picture if a sync server emerges. | Server-side multi-tenant store for V3/V4 EMR integration. |
| Maud/lightningcss/TypeScript codegen pipeline (`approck/README.md:13-16`) | iOS app renders natively. No HTML, no CSS, no TS in this product. | Only relevant if a separate web admin console is ever built. |
| WebSocket RPC layer with semaphore-bounded `ApiInvoke` handlers (`approck-web-architecture.md:97-157`) | No browser client, no RPC over WebSockets in scope. The Apple Watch ↔ iPhone path uses Bluetooth/WatchConnectivity, not WebSockets. | A real-time synchronization plane between multiple devices in V4. |
| `lib/approck-acme`, `lib/artls` ACME issuance + `LazyConfigAcceptor` (`approck-web/src/lib.rs:74-96`) | No public-facing TCP listener. iOS apps don't issue their own certs. | Adopt only if a server with public TLS endpoints is built. |
| `arsrv` introspection server + the deep `web/module/mapper/...` tree | Tooling for managing a large multi-module workspace. Pure overhead at one-crate scale. | Same as multi-crate trigger above. |
| `lib/granite`, `lib/bux`, `lib/araid`, `lib/artel` (TS codegen) | Each solves a problem you don't have. `bux` is HTML components; `granite` is a client-side index DB; `artel` generates TS types. | Ignore unless a web frontend is added. |
| `[package.metadata.approck.app]` apps-and-modules convention with cross-app service definitions (`approck/Cargo.toml:13-82`) | Useful at "we run 4 apps that share Postgres-17 in dev" scale. You run 1 binary. | When you have multiple deployable services. |
| Borrowing approck's directive/`directive/...` documentation pattern (`lib/approck/directive/`, `lib/approck-web/directive/`) | Tempting but premature — these directives are valuable because approck has many contributors and conventions to enforce. You have a small surface; conventions can live in `CLAUDE.md` and `ARCHITECTURE.md`. | Adopt when contributor count > 1 and convention drift becomes a real cost. |

---

# Recommendation

**Borrow ~4 specific patterns into the existing single crate. Do not build a framework layer.**

Rationale (each tied to evidence):

1. **The framework solves problems that don't exist here.** Approck's value proposition is "everything between TCP accept and an HTML/JSON response in one box" (`approck/README.md:1-16`). er-note-app makes one outbound HTTPS call (to Anthropic, in `claude_summarizer.rs`) and otherwise does on-device event sourcing. Importing approck or building a parallel layer would add thousands of lines of infrastructure you would never exercise.
2. **The real friction is small and localized.** The empty `shift_manager.rs`, the `unwrap` at `encounter_driver.rs:58`, the flat `lib.rs` module list, and the lack of error correlation IDs are *individual ~10-line fixes*. Wrapping them in a "framework" is over-engineering that obscures what's actually broken.
3. **Migration risk is asymmetric.** Lifting 4 patterns is reversible; introducing a multi-crate framework architecture is not. Once `lib.rs` becomes `app/Cargo.toml + module-foo/Cargo.toml + module-bar/Cargo.toml + …`, you've taken on permanent build-time and IDE-navigation costs.
4. **The patterns worth borrowing are *patterns*, not *code*.** The `App` trait → plain `AppContext` struct. Approck's `catch_unwind` at the HTTP seam → your `catch_unwind` at the FFI seam. The tracing span with `request_uuid/ip/method/uri` → your span with `patient_id/encounter_id/capture_mode/sequence_id`. The `arerr` context-chain idea → two new methods on `AppError`. Each is 50–200 lines of focused code that doesn't pull in any new dependency.
5. **Keep the framework question open for V3/V4.** When/if EMR integration forces a real backend service (`product-summary.md:64-71`), reassess with concrete requirements. At that point either pick `axum` for a small service or — given existing approck familiarity — adopt approck wholesale rather than reinvent it.

---

# Roadmap

Each phase is a discrete, mergeable change. Phases 0–3 are the recommendation in action; Phases 4–5 are conditional.

### Phase 0 — Discovery and guardrails *(2–4 hours)*

- **Objective:** Establish a documented baseline so future "should we add a framework?" debates have a fixed reference point.
- **Steps:**
  1. Add a short ADR (`docs/adr/0001-no-framework.md`) summarizing this analysis: "We are not building a framework. We are borrowing 4 patterns. Re-evaluate iff a backend service is required for EMR integration."
  2. Move `approck-web-architecture.md` into `docs/research/` so it stops looking like an active design doc at the repo root.
  3. Delete the empty `src/shift_manager.rs` file (it'll be re-created in Phase 1 with real content), or alternatively add a `// re-introduced in Phase 1 as part of AppContext` comment explaining its placeholder status.
  4. Run `cargo clippy --all-targets --all-features` and capture the current warning baseline.
- **Files touched:** `docs/adr/0001-no-framework.md` (new), `docs/research/approck-web-architecture.md` (moved), `src/shift_manager.rs` (deleted or annotated).
- **Outcome:** Future readers see the explicit decision; repo root stops implying a web framework is in scope.
- **Risks:** None.
- **Validation:** `cargo build && cargo test` still pass.

### Phase 1 — `AppContext` composition root *(1–2 days)*

- **Objective:** Replace the implicit "everything is a `pub mod` in `lib.rs`" pattern with a single owned struct that holds every shared dependency. This is the *only* structural change borrowed from approck.
- **Steps:**
  1. Create `src/app.rs` with `pub struct AppContext { bus: Arc<EventBus>, repo: Arc<dyn Repository>, store: PatientNoteStore, summarizer: Arc<ClaudeSummarizer>, /* later: shift_manager, encounter_driver */ }`.
  2. Add `impl AppContext` with `pub fn new_in_memory() -> AppResult<Self>` and `pub fn new_with_db(path: &Path) -> AppResult<Self>` constructors.
  3. Move construction logic out of `main.rs` and `bin/spike_summarizer.rs` into these constructors; both binaries become 5-line wrappers.
  4. Re-introduce `src/shift_manager.rs` as a real type (`pub struct ShiftManager { active_patient: Option<PatientId>, /* ... */ }`) owned by `AppContext`. Implement `start_shift`, `end_shift`, `set_active_patient`. Wire `set_active_patient` to call `EncounterDriver::switch_patient`.
  5. Make `EncounterDriver`'s constructor take `&AppContext` (or borrow `bus`+`store`+`repo`) so its dependencies are explicit instead of being `Arc`-juggled at every call site.
  6. Fix `encounter_driver.rs:58` while you're there: replace `take().unwrap()` with a proper `ok_or(AppError::InvalidTransition { from: NotePhase::Idle, event: "AudioStopped".into() })`.
- **Files touched:** `src/app.rs` (new), `src/shift_manager.rs` (rewritten), `src/encounter_driver.rs` (constructor + bug fix), `src/lib.rs` (add `pub mod app;`), `src/main.rs`, `src/bin/spike_summarizer.rs`.
- **Outcome:** A single point that constructs the whole world. FFI initialization in Phase 3 becomes trivial.
- **Risks:** Borrowing/lifetime juggling for `Arc<dyn Repository>` shared across `EncounterDriver`, `EventBus`, and `ShiftManager`. Mitigate by deciding upfront: every long-lived shared service is `Arc<T>` or `Arc<dyn Trait>`, never `&T` stored in a struct.
- **Validation:** Add `tests/app_context.rs` with: (a) construct in-memory `AppContext`; (b) drive a full lifecycle through `ShiftManager`+`EncounterDriver`; (c) replay from `Repository` and assert state matches. Add a unit test for the `stop_encounter` "no active encounter" error path.

### Phase 2 — Error context + correlation IDs *(0.5–1 day)*

- **Objective:** Bring approck-style error context chains into `AppError` so every failure carries `patient_id`/`encounter_id`/`sequence_id` correlation without abandoning `thiserror`.
- **Steps:**
  1. Add a wrapping variant: `AppError::Contextual { context: String, correlation: Option<Correlation>, source: Box<AppError> }` where `Correlation { patient_id, encounter_id, sequence_id }`.
  2. Add an extension trait `pub trait ResultExt<T> { fn with_context(self, msg: impl Into<String>) -> AppResult<T>; fn with_correlation(self, c: Correlation) -> AppResult<T>; }` (mirrors `arerr::ResultExt`).
  3. Add an `AppError::external_message: Option<String>` field (or a new `AppError::UserFacing { internal, external }` variant) so the FFI layer in Phase 3 can render a clinician-safe message without leaking internals.
  4. Wire `EventBus::publish` to attach `with_correlation(...)` to any error it surfaces (`events.rs:138-193`). Same for `EncounterDriver` methods.
- **Files touched:** `src/error.rs`, `src/events.rs`, `src/encounter_driver.rs`, `src/repository.rs` (where appropriate).
- **Outcome:** Every error log line is correlated to a patient and the event sequence; clinician-visible messages are explicit, not accidental.
- **Risks:** Variant proliferation in `AppError`. Mitigate by keeping `Contextual` as a single recursive wrapper rather than adding one per call site.
- **Validation:** Add tests asserting context chains survive `?`-propagation and that `Display` for `Contextual` produces a flat, readable chain.

### Phase 3 — FFI seam: panic boundary + DTO layer *(2–4 days)*

- **Objective:** When uniffi is added, every Rust → Swift entry point is panic-safe and uses an explicit DTO layer rather than serializing internal domain types directly.
- **Steps:**
  1. Add `uniffi = "0.28"` to `Cargo.toml` (currently a comment at line 25). Add `uniffi-bindgen` build dependency and a `udl/er_note_app.udl` file declaring the FFI surface.
  2. Create `src/ffi/mod.rs` with `#[uniffi::export]` functions: `start_shift`, `end_shift`, `set_active_patient`, `start_recording`, `stop_recording`, `get_active_note`, `sign_note`, `export_note_text`. Each function is a thin wrapper around `AppContext` methods.
  3. Wrap the body of every exported function in `std::panic::catch_unwind(AssertUnwindSafe(|| { ... }))`. Convert any caught panic into `AppError::Internal { msg: format!("panic: {payload}"), location: ... }`. Mirror the pattern at `approck-web/src/handle_request.rs:39-58`.
  4. Create `src/ffi/dto.rs` with FFI-specific types (`PatientNoteDto`, `EncounterDto`, etc.) that are *not* the same as the domain types. Add `From<PatientNote> for PatientNoteDto` conversions. Rationale: domain types embed `Box<dyn NoteState>` (`state.rs:24-62`) which is `#[serde(skip)]` and reconstructed via `hydrate()` (`repository.rs:217`); the FFI surface must not leak this internal complexity.
  5. Open a tracing span at the start of every FFI call: `tracing::info_span!("ffi", fn = stringify!(func), patient_id = ?...)`. Mirror approck's request-span pattern from `approck-web/src/handle_request.rs:21-28`.
  6. Document the rule in CLAUDE.md: *"Every `#[uniffi::export]` function must be wrapped in `catch_unwind` and use DTOs from `src/ffi/dto.rs`. Domain types do not cross the FFI boundary."*
- **Files touched:** `Cargo.toml`, `udl/er_note_app.udl` (new), `src/ffi/mod.rs` (new), `src/ffi/dto.rs` (new), `src/lib.rs`, `CLAUDE.md`.
- **Outcome:** A panic in any Rust code path can no longer take down the iOS app. The Swift side sees a typed error. The internal domain model can refactor without breaking the Swift SDK.
- **Risks:** uniffi version churn; DTO duplication adds maintenance. Mitigate by writing a single round-trip property test per DTO and using `#[derive]` heavily.
- **Validation:** Build the iOS bindings (`uniffi-bindgen generate`) and link a smoke-test Swift CLI that exercises each exported function. Add a test that deliberately panics inside an exported function and asserts the FFI returns an error rather than aborting.

### Phase 4 — Testing and documentation *(1–2 days)*

- **Objective:** Lock in the conventions so they don't decay.
- **Steps:**
  1. Move `src/tests/` to a top-level `tests/` directory (Cargo integration test convention) and add: full lifecycle test through `AppContext`, FFI panic-boundary test, error-correlation-chain test.
  2. Add `cargo deny`/`cargo audit` to a `make check` recipe.
  3. Update `CLAUDE.md` with a new "Conventions" section covering: AppContext composition root, ResultExt for context, FFI catch_unwind rule, tracing span tags.
  4. Update `ARCHITECTURE.md` to delete the placeholder modules in the project-tree diagram (`ARCHITECTURE.md:13-40`) and replace with the AppContext-rooted structure.
  5. Add a one-paragraph "Why we did not build a framework" pointer in `ARCHITECTURE.md` linking to the Phase 0 ADR.
- **Files touched:** `tests/`, `Makefile`, `CLAUDE.md`, `ARCHITECTURE.md`.
- **Outcome:** The next contributor (or future-you) sees the rules and the rationale.
- **Risks:** Doc drift. Mitigate by linking ADR ↔ CLAUDE.md ↔ ARCHITECTURE.md.
- **Validation:** `cargo test --all-targets` green; manual readthrough of the docs by someone unfamiliar with the project.

### Phase 5 — *Optional*, only triggered by V3/V4 EMR integration

- **Objective:** If and only if a backend sync/integration service becomes necessary, extract a `er-note-server` crate.
- **Steps (for future reference; do not execute now):**
  1. Decide between `axum` (stdlib-shaped, well-known, low ceremony) vs adopting approck wholesale (heavier but consistent with the user's existing toolchain).
  2. Convert the workspace to a multi-crate layout: `er-note-core` (current crate, FFI removed), `er-note-server` (new HTTP service), `er-note-ffi` (uniffi exports). Both binaries depend on `er-note-core`.
  3. Move `Repository` trait + SQLite impl to `er-note-core`; add a Postgres impl to `er-note-server`.
  4. Add SMART-on-FHIR client + Epic adapters to `er-note-server`.
- **Files touched:** Workspace `Cargo.toml`, three crate roots, server route handlers, server Dockerfile.
- **Outcome:** A backend exists when justified by product, not before.
- **Risks:** This is a major architectural change; only do it once the V3 product requirements are firm. If approck is the chosen path here, expect a multi-week migration; reuse this analysis to scope it.
- **Validation:** End-to-end test: iOS app authenticates against server, pulls patient list from FHIR, pushes signed note back into Epic.

---

# Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| **Phase 1 expands into a full refactor** ("while we're here, let's also…") | Medium | High | Hard scope: only AppContext + ShiftManager + the one bug fix. New work goes in a new branch. |
| **`Arc` lifetime/ownership churn** during AppContext extraction | Medium | Medium | Establish the rule "shared services are `Arc<T>` or `Arc<dyn Trait>`" before touching code. |
| **Error variant explosion** in Phase 2 | Medium | Low | Single `Contextual` recursive wrapper. Resist adding per-domain variants. |
| **DTO layer becomes parallel to domain layer** (duplication burden) | Medium | Medium | Use `#[derive(From)]` (or `derive_more`) and property-test round-trips. Keep DTOs deliberately *flatter* than domain types — that's their job. |
| **FFI panic boundary swallows real bugs** (errors get caught, root cause obscured) | Low | High | Always log the panic payload + location at `tracing::error!` *before* converting to `AppError`. Same pattern as `approck/src/lib.rs:147-171`. |
| **Documentation rots** because Phase 0 ADR and Phase 4 docs drift from code | Medium | Medium | Make the ADR a checklist that PR reviewers reference. Add a CI grep for the rule strings. |
| **Premature multi-crate split** (Phase 5 attempted before V3 lands) | Low (if disciplined) | High | The Phase 0 ADR explicitly forbids this without a concrete server requirement. |
| **Approck adoption later is harder because of borrowed patterns** | Low | Low | The borrowed patterns (composition root, error context, panic boundary, tracing span) are framework-agnostic; they translate cleanly into approck's `App` trait if ever adopted. |

---

# Open Questions

1. **Is V3 EMR integration on the actual roadmap, or aspirational?** `product-summary.md:64-71` lists V3 (FHIR write) and V4 (deep Epic), but no timeline. The framework question is sensitive to this — a V3 in 6 months changes Phase 5 from "optional" to "scheduled."
2. **Is uniffi the chosen FFI bridge, or is the team considering swift-bridge / cxx?** Phase 3 assumes uniffi based on the `Cargo.toml:25` comment, but this should be confirmed before adding the dependency.
3. **Will any of the iOS UI logic live in Rust** (e.g. shared business logic via uniffi) **or is Rust strictly the data/domain core?** Affects how rich the DTO layer needs to be.
4. **Is there an Apple Watch ↔ iPhone state sync requirement?** `product-summary.md:23-25` implies one-tap watch interaction. If state is replicated across devices in real time, that introduces a streaming/sync question that *neither* approck-web nor the current architecture addresses.
5. **What's the encryption-at-rest plan in production** — `aes-gcm` field-level (per `ARCHITECTURE.md:188-193`) or SQLCipher? The choice changes the Phase 1 `AppContext` constructor signature (does it take a key, a key-derivation parameter, or an opened SQLCipher connection?).
6. **Is the `repo-impl-explanation.txt` and `state_pattern.md` in the repo root** a finished record or still-evolving working notes? If finished, they should move to `docs/`. (Symptom of the same root-clutter pattern as the borrowed `approck-web-architecture.md`.)
7. **Inspect needed:** `src/audio.rs`, `src/stt.rs`, `src/summarizer.rs`, `src/models/*.rs` were not read in depth. The roadmap above does not depend on their internals, but Phase 1's `AppContext` field list should be confirmed against what they actually expose before implementation.
