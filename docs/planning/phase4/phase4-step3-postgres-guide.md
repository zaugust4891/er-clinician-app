# Phase 4 — Step 3 Postgres Implementation Guide (`PostgresRepository` + sqlx + migrations)

*Hands-on companion to `phase4-step3-deep-dive.md` §5 and `phase4-implementation-guide.md` §3.2. The
deep dive explained the **concepts** (what sqlx is, compile-time-checked queries, the org-scoped
constructor, `ON CONFLICT`, the offline cache). This document is the **how**: the exact commands,
schema, and method-by-method code to build `PostgresRepository`, with the reasoning behind each line
and the real gotchas that the terse guide sketch hides.*

**State when you start (verified):** the async `Repository` trait, `SqliteRepository`, the `event_id`
plumbing, and `NoteEvent::clinical_occurred_at()` all exist and pass (`cargo test --workspace` is
green). What does **not** exist yet: `sqlx` as a dependency, any `migrations/` directory, and the
`PostgresRepository` itself. `docker-compose.yml` already defines `postgres:16` and `.env` already has
`DATABASE_URL=postgres://postgres:dev@localhost:5432/ernote`. `PatientId` and `EncounterId` are both
`type … = Uuid`, so they map to Postgres `UUID` with no conversion.

---

## 0. The shape of the work, and the one thing that trips everyone up

You are writing a *second* implementation of the **same** `Repository` trait (the one in
`crates/er-store/src/repository.rs`), this time backed by Postgres via `sqlx`, living in `er-server`.
The method bodies do the same logical work as `SqliteRepository` — append an event, read events,
save/load a snapshot — but against a real networked database, asynchronously, and **scoped to one
org**.

The thing that trips people up first is **not** Rust — it's that `sqlx`'s checked query macro
(`sqlx::query!`) **connects to a live database at compile time** to verify your SQL. So you can't just
write code and `cargo build`; you have to bring Postgres up and run migrations *first*, or builds
fail. §1 and §5 are entirely about managing that. Internalize it now and the rest is mechanical.

The second thing that trips people up is a subtle data-integrity gotcha with `JSONB` and the snapshot
checksum (§4.5). It's the kind of bug that passes locally and corrupts a reload later. I flag it
loudly where it lands.

---

## 1. Concept refresher: how `sqlx` checked queries actually work

You'll use `sqlx::query!` / `sqlx::query_scalar!` — **macros**, not functions. At **compile time**
they:

1. Connect to the database named by the `DATABASE_URL` environment variable (or read a cached schema
   — §5).
2. Ask Postgres to *prepare* your SQL: "is this valid? what types are the `$1, $2…` parameters? what
   columns and types come back?"
3. Generate a typed Rust struct for the result and type-check your parameters against it.

So `let r = sqlx::query!("… RETURNING sequence_id", …)` gives you a value where `r.sequence_id` is a
real `i64`, and if you typo a column or pass a `String` where a `UUID` is expected, **`cargo build`
fails** — not production. That compile-time safety is the entire reason to use `sqlx` over a
stringly-typed driver.

The cost: **`cargo build` needs either a live, migrated database reachable at `DATABASE_URL`, or a
committed `.sqlx/` offline cache** (§5). There is no third option with the checked macros.

> **Escape hatch if you want to start without the compile-time DB:** the *unchecked* forms
> `sqlx::query("…")` and `sqlx::query_as::<_, T>("…")` (no `!`) don't touch a DB at compile time — they
> bind parameters and map rows at runtime, losing the compile-time check. Some teams use these.
> I recommend the **checked** macros (the safety is the point), which means doing the §2 setup before
> §4 compiles. If you get blocked on the macro tooling, you can prototype with the unchecked forms and
> switch later.

---

## 2. Setup (do this before any `PostgresRepository` code will compile)

### 2.1 Add dependencies to `er-server`

```
$ cargo add -p er-server sqlx --no-default-features \
    --features runtime-tokio,tls-rustls,postgres,uuid,chrono,json,macros,migrate
$ cargo add -p er-server er-store --path crates/er-store
$ cargo add -p er-server er-domain --path crates/er-domain
```

Why each:

- **`sqlx` features**, one by one (they're not obvious):
  - `runtime-tokio` + `tls-rustls` — sqlx needs to know your async runtime (Tokio, which you already
    use) and a TLS backend (rustls = pure-Rust, no OpenSSL system dep — matches the Step 2 Dockerfile
    that installs only `ca-certificates`).
  - `postgres` — the Postgres driver.
  - `uuid`, `chrono`, `json` — the type-mapping features that let sqlx convert Postgres `UUID ↔
    uuid::Uuid`, `TIMESTAMPTZ ↔ chrono::DateTime<Utc>`, and `JSONB ↔ serde_json::Value`. **Without
    these the `query!` macro won't know how to map those columns** and you'll get confusing type
    errors.
  - `macros` — provides `query!` / `query_scalar!` themselves.
  - `migrate` — provides the migration runner (`sqlx::migrate!` and `#[sqlx::test]`).
- **`er-store`** — `PostgresRepository` implements `er_store::repository::Repository` and returns
  `er_store::StoreError`, so `er-server` must depend on `er-store` *directly* (today it only gets it
  transitively through `er-app`, which isn't enough to *name* the trait in an `impl`).
- **`er-domain`** — you need `PatientNote`, `PatientId`, `NoteEvent` by name.

(`async-trait`, `uuid`, `chrono`, `serde_json`, `tokio`, `tracing` are already in `er-server`.)

> Add `sqlx` to the workspace `[workspace.dependencies]` table too if you prefer the `sqlx.workspace =
> true` style the other crates use — either is fine; the per-crate `cargo add` above is simplest.

### 2.2 Bring up Postgres and point `DATABASE_URL` at it

```
$ docker compose up -d postgres                 # postgres:16 on localhost:5432 (already in compose)
$ export DATABASE_URL=postgres://postgres:dev@localhost:5432/ernote    # already your .env value
```

The `query!` macro reads `DATABASE_URL` from the environment at compile time. `sqlx-cli` (installed in
Part 0.1) reads it too. Exporting it in your shell is the simplest path; `sqlx` also reads a `.env`
file in the crate dir.

### 2.3 Create the first migration

```
$ mkdir -p crates/er-server/migrations
$ cd crates/er-server
$ sqlx migrate add events_and_snapshots          # creates migrations/0001_events_and_snapshots.sql
```

Put this DDL in that file. It is the Step 3 slice of `phase4.md` §4, with **two deliberate decisions
explained below**:

```sql
-- 0001_events_and_snapshots.sql

CREATE TABLE events (
    sequence_id          BIGSERIAL PRIMARY KEY,         -- server order (≈ SQLite AUTOINCREMENT)
    event_id             UUID NOT NULL UNIQUE,          -- client-stamped UUIDv7 → idempotency (D10)
    org_id               UUID NOT NULL,                 -- tenant scope (no FK yet — see note A)
    patient_id           UUID NOT NULL,
    event_type           TEXT NOT NULL,
    payload              JSONB NOT NULL,                -- the serde NoteEvent (queryable; no checksum)
    clinical_occurred_at TIMESTAMPTZ NOT NULL,          -- when it happened to the patient
    recorded_at          TIMESTAMPTZ NOT NULL DEFAULT now()  -- when the DB wrote it
);
CREATE INDEX idx_events_patient_seq ON events (patient_id, sequence_id);
CREATE INDEX idx_events_org         ON events (org_id, recorded_at);

CREATE TABLE snapshots (
    patient_id  UUID PRIMARY KEY,
    org_id      UUID NOT NULL,
    sequence_id BIGINT NOT NULL,
    snapshot    TEXT NOT NULL,          -- TEXT, NOT JSONB — see note B (checksum byte-exactness)
    checksum    TEXT NOT NULL,          -- SHA-256 hex of `snapshot`, verified on load
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
```

**Note A — why `org_id` has no foreign key yet.** `phase4.md` shows `events.org_id` referencing
`orgs(id)`. But the `orgs` table is created in **Step 4** (tenancy). If you add the FK now, the
migration won't apply (no `orgs` table) and your Step 3 tests can't insert without seeding an org. So
for Step 3, `org_id` is a plain `NOT NULL` column with no FK — tests pass any constant UUID. When you
do Step 4, add `orgs`/`clinicians` in migration `0001`-before-this (reorder) **or** add the FK with an
`ALTER TABLE events ADD CONSTRAINT … FOREIGN KEY (org_id) REFERENCES orgs(id)` in the Step 4 migration.
The Step 4 deep dive (§7.1) recommends orgs-first ordering; either is fine as long as you pick one.

**Note B — why `snapshot` is `TEXT`, not `JSONB` (this is the important one).** The snapshot design
checksums the serialized note: on save you compute `SHA-256(serialized_json)` and store it; on load you
re-serialize, re-hash, and compare to detect corruption (`SqliteRepository::get_latest_snapshot`,
`repository.rs:215`). **`JSONB` does not preserve bytes** — Postgres reorders object keys and strips
whitespace when it stores `JSONB`. So if you stored the snapshot as `JSONB`, read it back, and
re-serialized, the bytes would differ from what you hashed → the checksum would mismatch on *every*
load → every reload would fall back to full replay (or fail the integrity test). Storing the snapshot
as **`TEXT`** preserves the exact bytes you hashed, so the checksum round-trips and the behavior is
**identical to SQLite** — which is exactly what lets the generic test suite (§6) pass against both
backends. `events.payload` stays `JSONB` because it has *no* checksum and benefits from being
queryable; only the checksummed `snapshot` needs `TEXT`.

### 2.4 Apply the migration

```
$ sqlx migrate run --source crates/er-server/migrations     # or: cd crates/er-server && sqlx migrate run
```

This creates the tables and records the migration in a `_sqlx_migrations` bookkeeping table. Now the
`query!` macro has a real schema to check against.

---

## 3. Fix `StoreError` so it can carry a sqlx error (without `er-store` depending on sqlx)

Here's a real design constraint. `PostgresRepository` returns `StoreResult<T>` =
`Result<T, er_store::StoreError>`. But `StoreError` today is:

```rust
// crates/er-store/src/error.rs
pub enum StoreError {
    Db(#[from] rusqlite::Error),                         // rusqlite-specific!
    Serialization(#[from] serde_json::Error),
    Parse { context: String, source: Box<dyn std::error::Error + Send + Sync> },
}
```

The `Db` variant wraps a **`rusqlite::Error`** — a Postgres query can't produce one of those, and you
must **not** add `#[from] sqlx::Error` here, because that would make `er-store` (the device crate)
depend on `sqlx` — exactly what putting `PostgresRepository` in `er-server` was meant to avoid (Step 3
deep dive §5.7). So add a **backend-agnostic** variant that holds any boxed error:

```rust
// crates/er-store/src/error.rs — add this variant + a small constructor
#[error("backend error: {0}")]
Backend(#[source] Box<dyn std::error::Error + Send + Sync>),
```

```rust
impl StoreError {
    /// Wrap any backend driver error (e.g. sqlx::Error) without er-store
    /// needing to know that driver's type.
    pub fn backend(e: impl std::error::Error + Send + Sync + 'static) -> Self {
        StoreError::Backend(Box::new(e))
    }
}
```

Now `er-store` stays sqlx-free (it just holds a `Box<dyn Error>`), and in `er-server` you convert sqlx
failures with `.map_err(StoreError::backend)`. `serde_json` errors already convert automatically via
the existing `#[from] serde_json::Error`, so `serde_json::to_value(&event)?` "just works".

**Optional but recommended — share the checksum logic.** The SHA-256 snapshot checksum lives inside
`SqliteRepository` today. Rather than duplicate it (and add the `sha2` dependency to `er-server`),
expose it once from `er-store`:

```rust
// crates/er-store/src/repository.rs (or a small util module)
pub fn snapshot_checksum(serialized: &str) -> String {
    format!("{:x}", sha2::Sha256::digest(serialized.as_bytes()))
}
```

Have *both* `SqliteRepository` and `PostgresRepository` call `er_store::snapshot_checksum(...)`. One
definition, guaranteed identical hashing on both backends. (If you'd rather not refactor SQLite right
now, just add `sha2` to `er-server` and inline the same one-liner — but the shared helper is cleaner
and prevents drift.)

---

## 4. `PostgresRepository`, method by method

Create `crates/er-server/src/repository.rs` (and `mod repository;` in `main.rs`). Here is each method
with the full body and the reasoning. The `query!` result types below assume the schema from §2.3.

### 4.0 The struct and the org-scoped constructor

```rust
use async_trait::async_trait;
use sqlx::PgPool;
use uuid::Uuid;

use er_domain::{NoteEvent, PatientId, PatientNote};
use er_store::repository::{Repository, StoredEvent};
use er_store::{StoreError, StoreResult, snapshot_checksum};

pub struct PostgresRepository {
    pool: PgPool,
    org_id: Uuid,
}

impl PostgresRepository {
    /// D9: a repository is constructed *for one org*. Every query below filters
    /// by `self.org_id`, so there is no code path that can read another tenant's
    /// rows. Step 4's auth middleware builds one of these per request from the
    /// org in the verified token.
    pub fn for_org(pool: PgPool, org_id: Uuid) -> Self {
        Self { pool, org_id }
    }
}
```

`PgPool` is a **connection pool** (Step 3 deep dive §5.4): a set of live connections shared across
requests, cheap to clone (it's internally reference-counted). You create it once at boot and store it
in `AppState` (§7). The `org_id` baked into the struct is what makes tenancy un-forgettable.

### 4.1 `append_event` — insert, idempotently, return the sequence

```rust
#[async_trait]
impl Repository for PostgresRepository {
    async fn append_event(
        &self,
        patient_id: PatientId,
        event_id: Uuid,
        event: NoteEvent,
    ) -> StoreResult<u64> {
        // serde_json::Error converts to StoreError::Serialization via #[from].
        let payload = serde_json::to_value(&event)?;
        let occurred = event.clinical_occurred_at();        // the §3.7 accessor we added

        let rec = sqlx::query!(
            r#"INSERT INTO events
                   (event_id, org_id, patient_id, event_type, payload, clinical_occurred_at)
               VALUES ($1, $2, $3, $4, $5, $6)
               ON CONFLICT (event_id) DO NOTHING
               RETURNING sequence_id"#,
            event_id,
            self.org_id,
            patient_id,
            event.event_type(),
            payload,
            occurred,
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(StoreError::backend)?;

        match rec {
            Some(r) => Ok(r.sequence_id as u64),     // fresh insert: RETURNING gave us the new seq
            None => self.sequence_for(event_id).await, // duplicate event_id: look up the original
        }
    }
```

What's happening, and the type mapping (this is where the `uuid`/`chrono`/`json` features earn their
keep):

- `event_id`, `self.org_id`, `patient_id` are `Uuid` → bound to the `UUID` columns natively.
- `event.event_type()` is `&'static str` → the `TEXT` column.
- `payload` is `serde_json::Value` → the `JSONB` column.
- `occurred` is `DateTime<Utc>` → the `TIMESTAMPTZ` column.
- `RETURNING sequence_id` hands back the `BIGSERIAL` the DB just assigned; `r.sequence_id` is typed
  `i64` (non-null, it's the PK), which you widen to `u64`.
- **`ON CONFLICT (event_id) DO NOTHING`** is the Postgres realization of idempotency (deep dive §4.2):
  if this `event_id` already exists (a sync retry), don't insert and don't error.
- **`fetch_optional`** returns `Option<Record>`. On a *successful* insert, `RETURNING` yields a row →
  `Some`. On a *conflict*, nothing was inserted → `RETURNING` yields nothing → `None`. So `Some`/`None`
  *is* your "did I insert, or was this a duplicate?" signal — same logic as the SQLite `rows_inserted
  == 1` branch, just expressed through `fetch_optional`.
- The `None` branch calls `sequence_for` (next), because a duplicate must still return the *original*
  row's `sequence_id` so the caller gets a stable answer every time.

### 4.2 `sequence_for` — the duplicate lookup helper

```rust
    // (inherent helper — put it in `impl PostgresRepository`, not the trait impl)
    async fn sequence_for(&self, event_id: Uuid) -> StoreResult<u64> {
        let seq = sqlx::query_scalar!(
            "SELECT sequence_id FROM events WHERE event_id = $1",
            event_id,
        )
        .fetch_one(&self.pool)
        .await
        .map_err(StoreError::backend)?;
        Ok(seq as u64)
    }
```

`query_scalar!` is `query!` for a single column — it returns the value directly (here `i64`) instead of
a record struct. `fetch_one` because the row is guaranteed to exist (it's the row whose `UNIQUE`
constraint caused the conflict). This mirrors the SQLite `SELECT sequence_id … WHERE event_id = ?`
fallback exactly.

### 4.3 `get_events` / `get_events_since` — org-scoped reads

```rust
    async fn get_events(&self, patient_id: PatientId) -> StoreResult<Vec<StoredEvent>> {
        let rows = sqlx::query!(
            r#"SELECT sequence_id, event_id, payload, clinical_occurred_at
               FROM events
               WHERE org_id = $1 AND patient_id = $2
               ORDER BY sequence_id ASC"#,
            self.org_id,
            patient_id,
        )
        .fetch_all(&self.pool)
        .await
        .map_err(StoreError::backend)?;

        rows_to_stored_events(rows)
    }

    async fn get_events_since(
        &self,
        patient_id: PatientId,
        sequence_id: u64,
    ) -> StoreResult<Vec<StoredEvent>> {
        let rows = sqlx::query!(
            r#"SELECT sequence_id, event_id, payload, clinical_occurred_at
               FROM events
               WHERE org_id = $1 AND patient_id = $2 AND sequence_id > $3
               ORDER BY sequence_id ASC"#,
            self.org_id,
            patient_id,
            sequence_id as i64,
        )
        .fetch_all(&self.pool)
        .await
        .map_err(StoreError::backend)?;

        rows_to_stored_events(rows)
    }
```

The new thing vs. SQLite is **`WHERE org_id = $1`** — the tenant filter (SQLite is single-tenant, so it
has no such clause). This is the read-side half of the org-scoping; combined with §4.0's constructor,
*every* read is automatically constrained to the caller's org.

The row→`StoredEvent` mapping (factor it out so both methods share it):

```rust
fn rows_to_stored_events(rows: Vec<…>) -> StoreResult<Vec<StoredEvent>> {
    let mut out = Vec::with_capacity(rows.len());
    for r in rows {
        // payload is serde_json::Value (JSONB) → deserialize to the domain event.
        let event: NoteEvent = serde_json::from_value(r.payload)?;
        out.push(StoredEvent {
            sequence_id: r.sequence_id as u64,
            event_id: r.event_id,                 // already a Uuid (native UUID column)
            event,
            occurred_at: r.clinical_occurred_at,  // DateTime<Utc>; we store the *clinical* time here
        });
    }
    Ok(out)
}
```

(You can't name the anonymous `query!` record type in a function signature, so either keep this inline
in each method or have `query!` map into a struct via `query_as!`. Inlining the loop is simplest.)

Two notes:

- **`serde_json::from_value(r.payload)`** reverses `to_value` from `append_event`. JSONB reorders keys,
  but that's irrelevant to *deserialization* — serde reads fields by name. (This is exactly why JSONB is
  fine for `payload` but *not* for the checksummed `snapshot`.)
- **`StoredEvent.occurred_at` gets the *clinical* time.** The Postgres table has both
  `clinical_occurred_at` and `recorded_at`; replay cares about the clinical time (deep dive §3.7), so
  that's the one we surface. (If you later align SQLite to store clinical time too, the two backends
  become bit-for-bit consistent on this field.)

### 4.4 `save_snapshot` — upsert with checksum

```rust
    async fn save_snapshot(
        &self,
        patient_id: PatientId,
        sequence_id: u64,
        snapshot: &PatientNote,
    ) -> StoreResult<()> {
        let snapshot_json = serde_json::to_string(snapshot)?;     // exact text we will hash
        let checksum = snapshot_checksum(&snapshot_json);         // shared er-store helper

        sqlx::query!(
            r#"INSERT INTO snapshots (patient_id, org_id, sequence_id, snapshot, checksum, created_at)
               VALUES ($1, $2, $3, $4, $5, now())
               ON CONFLICT (patient_id) DO UPDATE
                 SET org_id      = EXCLUDED.org_id,
                     sequence_id = EXCLUDED.sequence_id,
                     snapshot    = EXCLUDED.snapshot,
                     checksum    = EXCLUDED.checksum,
                     created_at  = EXCLUDED.created_at"#,
            patient_id,
            self.org_id,
            sequence_id as i64,
            snapshot_json,            // → the TEXT column, byte-exact (see §2.3 note B)
            checksum,
        )
        .execute(&self.pool)
        .await
        .map_err(StoreError::backend)?;
        Ok(())
    }
```

- SQLite used `INSERT OR REPLACE`; Postgres's idiom for "one row per patient, latest wins" is
  **`INSERT … ON CONFLICT (patient_id) DO UPDATE SET …`** (an "upsert"). `EXCLUDED` refers to the row
  you tried to insert.
- `snapshot_json` goes into the `TEXT` column unchanged, so the bytes you hashed are the bytes stored
  — the checksum will round-trip (the whole point of §2.3 note B).
- `.execute(...)` (not `fetch_*`) because you don't need any returned rows.

### 4.5 `get_latest_snapshot` — read, verify checksum, hydrate

```rust
    async fn get_latest_snapshot(
        &self,
        patient_id: PatientId,
    ) -> StoreResult<Option<(u64, PatientNote)>> {
        let rec = sqlx::query!(
            r#"SELECT sequence_id, snapshot, checksum
               FROM snapshots
               WHERE org_id = $1 AND patient_id = $2"#,
            self.org_id,
            patient_id,
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(StoreError::backend)?;

        let Some(r) = rec else { return Ok(None); };   // no snapshot → caller does full replay

        // Integrity check, identical to SQLite. Mismatch ⇒ treat as "no snapshot"
        // so load_patient_note falls back to replaying the event stream.
        let computed = snapshot_checksum(&r.snapshot);
        if computed != r.checksum {
            tracing::warn!(
                patient_id = %patient_id,
                sequence_id = r.sequence_id,
                "snapshot checksum mismatch — falling back to full replay"
            );
            return Ok(None);
        }

        let mut note: PatientNote = serde_json::from_str(&r.snapshot)?;
        note.hydrate();   // rebuild the #[serde(skip)] state trait object from the phase enum
        Ok(Some((r.sequence_id as u64, note)))
    }
```

This is a near-verbatim port of `SqliteRepository::get_latest_snapshot` (`repository.rs:186`): no row →
`Ok(None)`; checksum mismatch → log + `Ok(None)` (the event stream is the source of truth, so a bad
snapshot just triggers replay, never an error to the clinician); good row → deserialize → **`hydrate()`**
(required because `PatientNote::state` is `#[serde(skip)]` and comes back as `None`). Because the
`snapshot` column is `TEXT`, `serde_json::from_str(&r.snapshot)` sees the exact bytes you saved, and the
checksum matches — the behavior the generic suite asserts.

### 4.6 `event_count` / `snapshot_count` — org-scoped counts

```rust
    async fn event_count(&self) -> StoreResult<usize> {
        let n = sqlx::query_scalar!(
            r#"SELECT COUNT(*) AS "count!" FROM events WHERE org_id = $1"#,
            self.org_id,
        )
        .fetch_one(&self.pool)
        .await
        .map_err(StoreError::backend)?;
        Ok(n as usize)
    }

    async fn snapshot_count(&self) -> StoreResult<usize> {
        let n = sqlx::query_scalar!(
            r#"SELECT COUNT(*) AS "count!" FROM snapshots WHERE org_id = $1"#,
            self.org_id,
        )
        .fetch_one(&self.pool)
        .await
        .map_err(StoreError::backend)?;
        Ok(n as usize)
    }
}   // end impl Repository
```

The **`AS "count!"`** is a sqlx-specific quirk worth knowing: sqlx infers aggregate results like
`COUNT(*)` as **nullable** (`Option<i64>`), because in general SQL aggregates *can* be null. The `!` in
the column alias is a sqlx override that says "trust me, this is non-null," so you get a plain `i64`.
Without it you'd write `n.unwrap_or(0)`. Also note these are now **org-scoped** (`WHERE org_id = $1`),
unlike the SQLite global counts — so in tests, the count reflects only the repo's org.

---

## 5. The offline cache — make builds and CI work without a live DB

Right now your `query!` macros compile only because `DATABASE_URL` points at a migrated Postgres. CI
(and a teammate) won't have that. Generate the **offline cache**:

```
$ cargo install sqlx-cli --no-default-features --features rustls,postgres   # if not already (Part 0.1)
$ docker compose up -d postgres && sqlx migrate run --source crates/er-server/migrations
$ cargo sqlx prepare --workspace          # writes .sqlx/ with the query metadata
$ git add .sqlx && git commit             # commit it
```

`cargo sqlx prepare` connects once, records every `query!`'s metadata into a `.sqlx/` directory, and
commits it. Thereafter, with **`SQLX_OFFLINE=true`** (set this in CI), the macros read `.sqlx/` instead
of connecting — so `cargo build` needs no database. **The rule:** every time you add or change a
`query!`, re-run `cargo sqlx prepare` and commit the updated `.sqlx/`, or CI will fail with "query not
found in cache." This is the single most common day-to-day sqlx friction; make it a habit.

---

## 6. Testing `PostgresRepository`

`#[sqlx::test]` is the tool: for each test it **creates a fresh, isolated database, runs your
migrations into it, and hands you a `PgPool`** — then drops it after. No shared state between tests,
all against your compose Postgres.

```rust
// crates/er-server/tests/postgres_repository.rs
use std::sync::Arc;
use uuid::Uuid;
use er_store::repository::Repository;
use er_server::repository::PostgresRepository;   // expose it: `pub mod repository;` in a lib target,
                                                  // or test the binary crate's module — see note below
use er_domain::{NoteEvent, CaptureMode};

const TEST_ORG: Uuid = Uuid::from_u128(0x0000_0000_0000_0000_0000_0000_0000_0001);

#[sqlx::test(migrations = "./migrations")]
async fn append_is_idempotent_on_event_id(pool: sqlx::PgPool) {
    let repo = PostgresRepository::for_org(pool, TEST_ORG);
    let patient_id = Uuid::now_v7();
    let encounter_id = Uuid::now_v7();
    let event_id = Uuid::now_v7();
    let event = NoteEvent::audio_started(patient_id, encounter_id, CaptureMode::Ambient);

    // Same (event_id, event) appended twice…
    let seq1 = repo.append_event(patient_id, event_id, event.clone()).await.unwrap();
    let seq2 = repo.append_event(patient_id, event_id, event).await.unwrap();

    assert_eq!(seq1, seq2, "duplicate append must return the same sequence_id");
    assert_eq!(repo.event_count().await.unwrap(), 1, "duplicate must not create a second row");
}
```

That single test *is* the idempotency proof the Step 3 gate (§3.4) calls for — "append the same
(event_id, event) twice → event_count == 1, both calls return the same sequence_id." Because
`events.org_id` has no FK yet (§2.3 note A), `TEST_ORG` doesn't need a seeded `orgs` row.

**The shared generic suite (§3.3 / deep dive §6).** The cleanest end state runs *the same* assertion
body against both backends: `async fn suite(repo: Arc<dyn Repository>)` with a SQLite entry point (in
`er-store/tests`) and a Postgres entry point (here, via `#[sqlx::test]`). The wrinkle is *where* `suite`
lives so both crates can call it — options: (a) duplicate the handful of assertions in each crate
(simplest, fine for this size); (b) put `suite` in a small `pub` test-support module gated behind a
feature in `er-store` and call it from both. For now, getting the Postgres-side tests above green is
the Step 3 deliverable; the shared-suite refactor is a nice-to-have.

> **Exposing `PostgresRepository` to a test:** `er-server` is currently a binary-only crate
> (`main.rs`). Integration tests in `tests/` compile against a crate's *library* target. Easiest path:
> add a `src/lib.rs` to `er-server` that does `pub mod repository;` (and `pub mod config;` etc.), and
> have `main.rs` use the lib. Alternatively keep `PostgresRepository` reachable via `#[cfg(test)]` unit
> tests inside `repository.rs`. The lib-target split is the conventional axum-app layout and pays off
> in Steps 4–7 anyway.

Run it:

```
$ docker compose up -d postgres
$ DATABASE_URL=postgres://postgres:dev@localhost:5432/ernote cargo test -p er-server
```

---

## 7. Wiring it into the server (the small Step-3 part; the rest is Steps 4–5)

For Step 3 you only need the pool to exist at boot so tests and later steps can build repositories:

```rust
// crates/er-server/src/state.rs — AppState gains the pool (the state.rs TODO already anticipates this)
#[derive(Clone)]
pub struct AppState {
    config: Config,
    pool: sqlx::PgPool,          // internally Arc'd → AppState stays cheap to Clone
}

impl AppState {
    pub async fn build(config: &Config) -> anyhow::Result<AppState> {
        let pool = sqlx::postgres::PgPoolOptions::new()
            .max_connections(10)
            .connect(&config.database_url)
            .await?;             // fail fast at boot if the DB is unreachable
        Ok(AppState { config: config.clone(), pool })
    }
}
```

This is why `AppState::build` was already `async` and fallible (the comment in `state.rs` called it
"the canonical reason build is async+fallible"). **Do not** expose `pool` to handlers directly — in
Step 4 you'll construct `PostgresRepository::for_org(state.pool.clone(), authed.org_id)` per request
from the org in the verified token. For Step 3, building the pool and proving the repository against it
in tests is the whole job.

---

## 8. Pitfalls specific to this implementation

- **`cargo build` fails with "set DATABASE_URL" or "error communicating with database"** → you didn't
  bring up Postgres / export `DATABASE_URL`, or you haven't committed `.sqlx/` and CI isn't running
  with a DB. Fix: `docker compose up -d postgres`, `export DATABASE_URL=…`, `sqlx migrate run`; for CI,
  `cargo sqlx prepare` + commit `.sqlx/` and set `SQLX_OFFLINE=true`.
- **Snapshot as `JSONB` → checksum mismatch on every load.** The single most damaging silent bug here.
  Keep `snapshot` as `TEXT` (§2.3 note B). If you "tidy it up" to `JSONB` later, the corruption-fallback
  test will start passing for the *wrong reason* (every load mismatches and replays).
- **Forgetting `WHERE org_id = $1`** on any read/count silently breaks tenant isolation — the exact
  failure a security review hunts for. The org filter must be on *every* query that touches
  events/snapshots. (Step 9 adds Postgres RLS as a second belt, but the app-level filter is belt #1.)
- **`COUNT(*)` typed as `Option<i64>`** → use the `AS "count!"` non-null override (§4.6) or
  `.unwrap_or(0)`.
- **JSONB column won't map** in `query!` → you forgot the sqlx `json` feature (§2.1), or sqlx needs a
  hint: `payload as "payload: serde_json::Value"`. Same story for `uuid`/`chrono` features and their
  columns.
- **Re-run `cargo sqlx prepare` after editing any query** (§5) — green locally, red in CI is almost
  always a stale `.sqlx/`.
- **Adding the `orgs` FK too early** breaks migration `0001` (no `orgs` table in Step 3). Defer the FK
  to Step 4 (§2.3 note A).
- **`StoreError` must not gain a `sqlx` `#[from]`** (§3) — that would drag sqlx into the device crate.
  Use the backend-boxing `StoreError::backend(e)` instead.

---

*When `cargo test -p er-server` is green against Postgres (idempotency proven, snapshot round-trips,
events read back org-scoped), Step 3 is genuinely complete on both backends — and Step 4 can build the
auth/tenancy gate that turns `state.pool` into a per-request `PostgresRepository::for_org(...)`.*
