# Phase 4 — Step 4 Implementation Steps (Auth Middleware + Tenancy)

*Companion to `phase4-step4-deep-dive.md`. The deep dive explains the **concepts** (read it first);
this doc is the **build order**: eleven concrete sub-steps, each with the exact files to touch, what
the sub-step accomplishes, why it exists (with a pointer back to the deep-dive section that teaches
the underlying concept), an outline of the code, and a "done when" check. External tool setup
(openssl, sqlx-cli, Docker, psql, AWS CLI) is collected in the final section.*

**The one-sentence goal, restated from the deep dive §0:** every `/v1` request must arrive at its
handler as a verified `AuthedClinician { clinician_id, org_id }`, and every database handle a handler
can touch must already be org-scoped via `PostgresRepository::for_org` — org from the verified token
(via the `clinicians` table), never from the client.

---

## Current state audit (what this repo actually has today)

Before the steps, four facts discovered by inspecting the working tree that **change the plan as
written in the guide/deep-dive** — read these so the older docs don't mislead you:

1. **`jsonwebtoken` is already added, but at v10.4, and it's currently a footgun.**
   `crates/er-server/Cargo.toml` has `jsonwebtoken = "10.4.0"` with default features. In v10 the
   crate split its crypto into two backend features (`rust_crypto` / `aws_lc_rs`) and **neither is
   on by default** — with the current line, the first call to `encode`/`decode` will **panic at
   runtime** with "Could not automatically determine the process-level CryptoProvider". Sub-step S0
   fixes this. (The guide says "v9" — the API surface you'll use is the same shape
   (`decode`, `decode_header`, `Validation`, `DecodingKey::from_jwk`), but the backend feature is a
   v10-only requirement, and v9's `dangerous_insecure_decode` is now `insecure_decode`.)

2. **Migration ordering is a non-issue now.** The deep dive §7.1 says "make tenancy migration 0001,
   re-order events to 0002." But the applied migration
   (`crates/er-server/migrations/20260616192617_events_and_snapshots.sql`) declares `org_id UUID NOT
   NULL` with **no foreign key**, and sqlx migrations here are timestamp-named, already applied, and
   checksummed in `_sqlx_migrations` (editing or renaming an applied migration makes `sqlx migrate
   run` fail with a checksum error). So: the tenancy migration is simply a **new, later** migration
   that creates `orgs`/`clinicians` and *optionally* back-fills FKs onto `events`/`snapshots` with
   `ALTER TABLE`. No renumbering. (S1.)

3. **`er-server`'s modules live in `main.rs`, not `lib.rs`.** `lib.rs` exports only `repository`;
   `config`, `routes`, `state`, `error` are `mod`-declared in `main.rs`. This blocks two things Step
   4 needs: the `mint-dev-token` bin must reuse the auth code, and the gate tests must build the
   router with `tower::ServiceExt::oneshot` — both require the modules to be in the **library**
   crate. S0 includes this small refactor.

4. **`er-server` has no HTTP client.** Cognito-mode JWKS fetch needs `reqwest` (workspace dep
   exists; `er-ai` already uses it). Dev mode reads a local file and doesn't need it. (S0/S10.)

Also inherited and ready: `PostgresRepository::for_org(pool, org_id)` exists and every query it runs
is org-filtered (`crates/er-server/src/repository.rs:16`), `Config.auth_mode` is read from
`AUTH_MODE` (`crates/er-server/src/config.rs:28`), and `tests/repository_contract.rs` shows the
`#[sqlx::test]` pattern (pristine per-test DB created from `./migrations`) that S9's gate tests reuse.

### Target file layout after Step 4

```
crates/er-server/
├── migrations/
│   ├── 20260616192617_events_and_snapshots.sql   (existing, untouched)
│   └── 2026XXXXXXXXXX_tenancy.sql                (S1: orgs, clinicians, FKs)
├── src/
│   ├── lib.rs            (S0: now declares ALL modules; main.rs becomes thin)
│   ├── main.rs           (S0: uses er_server::{config, routes, state})
│   ├── config.rs         (S2: + AuthConfig enum)
│   ├── state.rs          (S5: + pool, keys, resolver; tenancy invariant doc-comment)
│   ├── routes.rs         (S8: open router + protected /v1 router)
│   ├── repository.rs     (untouched — for_org already exists)
│   ├── auth/
│   │   ├── mod.rs        (AuthedClinician, AuthError, re-exports)
│   │   ├── claims.rs     (S3: Claims + validate_token — the pure core)
│   │   ├── keys.rs       (S3/S10: KeySet — file-backed dev / fetched cognito JWKS)
│   │   ├── resolver.rs   (S6: sub → clinician, moka cache)
│   │   ├── middleware.rs (S7: the axum gate)
│   │   └── extractor.rs  (S7: FromRequestParts for AuthedClinician)
│   └── bin/
│       └── mint_dev_token.rs  (S4: mints dev JWTs + emits the dev JWKS)
├── tests/
│   ├── repository_contract.rs (existing)
│   └── auth_gate.rs      (S9: 401 / /v1/me 200 / cross-tenant 404)
dev/keys/                 (S4: gitignored — dev_private.pem, dev_public.pem, jwks.json)
scripts/dev-token.sh      (S4: convenience wrapper)
```

Order of attack = deep dive §12: everything through S9 is **zero-AWS, fully offline**; only S10
touches Cognito.

---

## S0 — Dependencies + the lib.rs refactor

**Where:** `crates/er-server/Cargo.toml`, `crates/er-server/src/lib.rs`,
`crates/er-server/src/main.rs`, `.gitignore`.

**What it accomplishes:** makes the crate *able* to do Step 4 — a working JWT crypto backend, an
HTTP client for JWKS, a TTL cache, and a module layout where the auth code is reachable from the
bin target and the integration tests.

**Why it's needed:** (1) is the v10 footgun from the audit — without a backend feature the token
code panics at first use, and it will pass `cargo build` silently (it's a runtime panic, not a
compile error). (2) `src/bin/*.rs` targets and `tests/*.rs` integration tests link against the
crate's **library**, not its binary — code declared in `main.rs` is invisible to them. Moving module
declarations to `lib.rs` is what lets S4's minting bin share `auth::claims` and S9's tests call
`routes::router`.

**Code outline:**

```toml
# crates/er-server/Cargo.toml — edit the existing line:
jsonwebtoken = { version = "10.4.0", features = ["rust_crypto"] }
# rust_crypto = pure-Rust (rsa/sha2 crates), no cmake/system deps; aws_lc_rs also works.
# Exactly one of the two must be enabled.

# add:
reqwest.workspace = true                 # cognito-mode JWKS fetch (S10)
moka = { version = "0.12", features = ["future"] }   # sub→clinician TTL cache (S6)
rsa = "0.9"                              # already transitive via rust_crypto; used directly
                                         # by mint_dev_token to export the public key as a JWK (S4)
base64 = "0.22"                          # base64url (no-pad) encoding for JWK n/e (S4)
```

```rust
// src/lib.rs — becomes the single module root:
pub mod auth;
pub mod config;
pub mod error;
pub mod repository;
pub mod routes;
pub mod state;

// src/main.rs — delete the `mod` lines, import from the lib instead:
use er_server::{config, routes, state};
// (main.rs keeps init_tracing/shutdown_signal or move them into the lib too — either is fine.)
```

```gitignore
# .gitignore — the dev private key must never be committed:
dev/keys/
```

**Done when:** `cargo check -p er-server` passes with the moved modules; `cargo tree -p er-server -f
"{p} {f}" | grep jsonwebtoken` shows the `rust_crypto` feature enabled.

---

## S1 — The `tenancy` migration: `orgs` + `clinicians`

**Where:** new file via `sqlx migrate add tenancy` run inside `crates/er-server/` (creates
`crates/er-server/migrations/<timestamp>_tenancy.sql`, timestamped **after** the events migration).

**What it accomplishes:** creates the two tables that turn a token identity into a tenant: `orgs`
(the tenants) and `clinicians` (the bridge row keyed by `cognito_sub`). Optionally retro-fits the
foreign keys the events migration omitted.

**Why it's needed:** deep dive §7 — `clinicians.cognito_sub` is where authentication becomes
authorization: the JWT proves "caller is `sub = X`"; this table says "`sub = X` is clinician `id` in
org `org_id`". Every later sub-step reads from it. It goes **first** in the build order because S6's
resolver query is compile-time checked by sqlx — the table must exist in your dev DB before that
code can even build.

**Code outline (the migration SQL, DDL per `phase4.md` §4):**

```sql
CREATE TABLE orgs (
    id         UUID PRIMARY KEY,
    name       TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE clinicians (
    id           UUID PRIMARY KEY,
    org_id       UUID NOT NULL REFERENCES orgs(id),
    cognito_sub  TEXT NOT NULL UNIQUE,     -- the JWT `sub` ← the join key (UNIQUE ⇒ indexed)
    display_name TEXT NOT NULL,
    role         TEXT NOT NULL DEFAULT 'physician',
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Back-fill the FKs the events migration couldn't declare (orgs didn't exist yet).
-- Fine in dev where events/snapshots are empty or test data; if orphan org_ids exist,
-- either seed those orgs first or `sqlx database reset` (dev data is disposable).
ALTER TABLE events    ADD CONSTRAINT fk_events_org    FOREIGN KEY (org_id) REFERENCES orgs(id);
ALTER TABLE snapshots ADD CONSTRAINT fk_snapshots_org FOREIGN KEY (org_id) REFERENCES orgs(id);
```

Run it, then refresh the offline query cache (the repo commits `.sqlx/`):

```bash
cd crates/er-server
sqlx migrate run                 # needs DATABASE_URL — see External Tools §E2
cargo sqlx prepare -- --all-targets
```

**Done when:** `sqlx migrate info` lists the tenancy migration as applied; `psql … -c '\d clinicians'`
shows the table; **note the FK consequence for tests**: any test (existing or new) that inserts
events must now insert an `orgs` row first — check `tests/repository_contract.rs` still passes
(`#[sqlx::test]` creates its DB from these same migrations, so its org UUIDs now need parent rows;
fix the test setup, not the migration).

---

## S2 — Config: make `AUTH_MODE` a real type

**Where:** `crates/er-server/src/config.rs`, `crates/er-server/.env.example`.

**What it accomplishes:** replaces the stringly-typed `auth_mode: String`
(`config.rs:16`) with a parsed enum carrying each mode's required settings, so an invalid or
half-configured mode fails **at boot**, not at first request.

**Why it's needed:** deep dive §6 — both modes run the identical validator; they differ only in
where public keys come from (a local file vs. a Cognito URL) and which extra claims are checked.
Encoding that as an enum makes the difference explicit and unforgettable: cognito mode *cannot* be
constructed without a pool id, dev mode *cannot* be constructed without a JWKS path. "Parse, don't
validate" applied to configuration.

**Code outline:**

```rust
#[derive(Clone)]
pub enum AuthConfig {
    /// Local RS256 keypair; JWKS read from disk; tokens minted by `mint-dev-token`. Zero AWS.
    Dev { jwks_path: PathBuf },
    /// Cognito mints; we verify against the pool's published JWKS.
    Cognito { region: String, pool_id: String, client_id: String },
}

pub const DEV_ISSUER: &str = "https://dev.local";   // the `iss` dev tokens carry (S3/S4 agree on it)

impl AuthConfig {
    /// The issuer the validator will require (deep dive §4: the `iss` check).
    pub fn issuer(&self) -> String {
        match self {
            Self::Dev { .. } => DEV_ISSUER.to_string(),
            Self::Cognito { region, pool_id, .. } =>
                format!("https://cognito-idp.{region}.amazonaws.com/{pool_id}"),
        }
    }
    pub fn jwks_url(&self) -> Option<String> {      // None in dev (file, not URL)
        match self {
            Self::Dev { .. } => None,
            Self::Cognito { .. } => Some(format!("{}/.well-known/jwks.json", self.issuer())),
        }
    }
}

// In Config::from_env(), replace `auth_mode: String` with `auth: AuthConfig`:
let auth = match var("AUTH_MODE")?.as_str() {
    "dev" => AuthConfig::Dev { jwks_path: var("DEV_JWKS_PATH")?.into() },
    "cognito" => AuthConfig::Cognito {
        region: var("COGNITO_REGION")?,
        pool_id: var("COGNITO_POOL_ID")?,
        client_id: var("COGNITO_CLIENT_ID")?,
    },
    other => anyhow::bail!("AUTH_MODE must be dev|cognito, got {other}"),
};
```

```bash
# .env.example additions:
AUTH_MODE=dev
DEV_JWKS_PATH=dev/keys/jwks.json
# cognito mode only:
# COGNITO_REGION=us-east-1
# COGNITO_POOL_ID=us-east-1_XXXXXXXXX
# COGNITO_CLIENT_ID=xxxxxxxxxxxxxxxxxxxxxxxxxx
```

**Done when:** boot with `AUTH_MODE=banana` exits with a clear error; `AUTH_MODE=cognito` without
`COGNITO_POOL_ID` exits with a clear error; `AUTH_MODE=dev` + a path boots.

---

## S3 — `Claims`, `AuthError`, `KeySet`, and the pure validator

**Where:** new `crates/er-server/src/auth/claims.rs` and `auth/keys.rs` (+ `auth/mod.rs` declaring
them).

**What it accomplishes:** the cryptographic core of Step 4 as a **pure, unit-testable function**:
token string in → verified `Claims` out, or a precise `AuthError`. No axum, no database, no network
(dev mode). This is deep dive §4's seven-step pipeline, steps 1–5.

**Why it's needed:** deep dive §2's cardinal rule — the payload is just base64; *nothing* in the
token is a fact until the signature verifies. Keeping validation pure (separate from the middleware)
means you can hammer it with unit tests using locally minted tokens: expired, tampered, wrong
issuer, wrong `token_use`, unknown `kid`. Each test maps to a named attack (§4's list). If this
function is right, the middleware is a thin wrapper; if it's wrong, nothing downstream can save you.

**Code outline:**

```rust
// auth/mod.rs
pub mod claims;
pub mod keys;
pub mod resolver;     // S6
pub mod middleware;   // S7
pub mod extractor;    // S7

/// What the middleware inserts and handlers extract. Clone is required (extensions + cache).
#[derive(Clone, Debug)]
pub struct AuthedClinician { pub clinician_id: Uuid, pub org_id: Uuid }

/// Internal reasons — logged, NEVER serialized into a response body (deep dive §13:
/// both 401 and 404 are opaque to the caller; the *why* goes only to tracing).
#[derive(Debug, thiserror::Error)]
pub enum AuthError {
    #[error("missing or malformed Authorization header")] MissingToken,
    #[error("jwt validation failed: {0}")] Jwt(#[from] jsonwebtoken::errors::Error),
    #[error("token header has no kid")] MissingKid,
    #[error("no key with kid {0} in key set")] UnknownKid(String),
    #[error("token_use is not 'access'")] WrongTokenUse,
    #[error("client_id mismatch")] WrongClientId,
    #[error("no clinician for sub {0}")] UnknownClinician(String),
    #[error("db error during auth: {0}")] Db(#[from] sqlx::Error),
}
```

```rust
// auth/claims.rs
#[derive(Debug, serde::Deserialize)]
pub struct Claims {
    pub sub: String,
    #[serde(rename = "custom:org_id")]
    pub org_id: Option<Uuid>,        // convenience/cross-check ONLY — never authoritative
                                     // (deep dive §4 note: access tokens may not carry it;
                                     //  the clinicians row resolved in S6 is the authority)
    pub token_use: Option<String>,   // "access" | "id" (cognito)
    pub exp: usize,
    pub iss: String,
    pub client_id: Option<String>,
}

/// Deep dive §4, steps 1–5. Pure with respect to the KeySet it's handed.
pub async fn validate_token(
    token: &str,
    keys: &KeySet,
    auth: &AuthConfig,
) -> Result<Claims, AuthError> {
    // (2) decode ONLY the header — this does not trust the payload
    let header = jsonwebtoken::decode_header(token)?;
    let kid = header.kid.ok_or(AuthError::MissingKid)?;

    // (3) pick the public key by kid (KeySet refreshes on miss in cognito mode — S10)
    let key = keys.key_for(&kid).await?;

    // (4)+(5) signature + exp + iss in one call
    let mut validation = jsonwebtoken::Validation::new(jsonwebtoken::Algorithm::RS256);
    validation.set_issuer(&[auth.issuer()]);
    validation.set_required_spec_claims(&["exp", "iss"]);   // default leeway of 60 s is fine
    let data = jsonwebtoken::decode::<Claims>(token, &key, &validation)?;

    // (5, cognito-only) token_use == "access", client_id is ours (deep dive §4 explains
    // the confused-deputy attack each blocks; dev tokens are minted with token_use=access)
    if let AuthConfig::Cognito { client_id, .. } = auth {
        if data.claims.token_use.as_deref() != Some("access") { return Err(AuthError::WrongTokenUse); }
        if data.claims.client_id.as_deref() != Some(client_id) { return Err(AuthError::WrongClientId); }
    }
    Ok(data.claims)
}
```

```rust
// auth/keys.rs — one type serves both modes (deep dive §3.2–3.3, §6)
pub struct KeySet {
    jwks: tokio::sync::RwLock<jsonwebtoken::jwk::JwkSet>,
    refresh_url: Option<String>,          // Some(..) only in cognito mode
    http: Option<reqwest::Client>,
}

impl KeySet {
    pub fn from_file(path: &Path) -> anyhow::Result<Self> { /* serde_json read; dev mode */ }
    pub async fn from_url(url: String) -> anyhow::Result<Self> { /* boot fetch; cognito (S10) */ }

    pub async fn key_for(&self, kid: &str) -> Result<jsonwebtoken::DecodingKey, AuthError> {
        if let Some(jwk) = self.jwks.read().await.find(kid) {
            return Ok(jsonwebtoken::DecodingKey::from_jwk(jwk)?);
        }
        // Unknown kid + cognito mode ⇒ key rotation happened ⇒ refetch ONCE, retry (S10).
        // Refetch only on miss — never per-request (deep dive §3.3).
        if self.refresh_url.is_some() {
            self.refresh().await?;
            if let Some(jwk) = self.jwks.read().await.find(kid) {
                return Ok(jsonwebtoken::DecodingKey::from_jwk(jwk)?);
            }
        }
        Err(AuthError::UnknownKid(kid.to_string()))
    }
}
```

**Unit tests (same file, `#[cfg(test)]`)** — mint tokens in-test with `jsonwebtoken::encode` and a
test-only keypair (or the S4 dev keys), then assert:

| test | proves (deep dive §4) |
|---|---|
| valid token → `Ok(Claims)` with right `sub` | happy path |
| garbage string → `Err(Jwt)` | malformed input |
| signature from a *different* keypair → `Err(Jwt)` | forgery/tamper — *the* check |
| `exp` in the past → `Err(Jwt)` | replay of stale token |
| `iss: "https://evil.example"` → `Err(Jwt)` | wrong-issuer token |
| header without `kid` → `Err(MissingKid)` | key-selection integrity |
| cognito cfg + `token_use:"id"` → `Err(WrongTokenUse)` | ID-token-as-credential |

**Done when:** `cargo test -p er-server --lib` passes all of the above with **no network and no DB**.

---

## S4 — Dev key infrastructure: keypair, JWKS file, `mint-dev-token`

**Where:** `dev/keys/` (gitignored), new bin `crates/er-server/src/bin/mint_dev_token.rs`, new
`scripts/dev-token.sh`.

**What it accomplishes:** a self-contained local identity provider: an RS256 keypair on disk, a
JWKS file the dev-mode `KeySet` reads, and a command that mints real 24-hour tokens. After this,
S3's tests and every later manual `curl` have a token source.

**Why it's needed:** deep dive §6.1 — the zero-AWS constraint. Without this, testing any protected
route needs a live Cognito pool. With it, CI and local runs exercise the **identical** validator
production uses; only the key source differs. The bin also emits the JWKS itself (deriving `n`/`e`
from the public key) so you never hand-craft base64url JWK fields.

**External commands (once):**

```bash
mkdir -p dev/keys
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out dev/keys/dev_private.pem
openssl rsa -in dev/keys/dev_private.pem -pubout -out dev/keys/dev_public.pem
cargo run -p er-server --bin mint_dev_token -- jwks > dev/keys/jwks.json
```

**Code outline (the bin):**

```rust
// src/bin/mint_dev_token.rs — two subcommands, plain std::env::args (no clap needed):
//   mint_dev_token jwks                          → prints the JWKS JSON for dev_public.pem
//   mint_dev_token token --sub test-doc          → prints a signed 24 h JWT
const KID: &str = "dev-key-1";

fn jwks() -> anyhow::Result<()> {
    use rsa::{RsaPublicKey, pkcs8::DecodePublicKey, traits::PublicKeyParts};
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
    let key = RsaPublicKey::from_public_key_pem(&fs::read_to_string("dev/keys/dev_public.pem")?)?;
    let (n, e) = (URL_SAFE_NO_PAD.encode(key.n().to_bytes_be()),
                  URL_SAFE_NO_PAD.encode(key.e().to_bytes_be()));
    println!("{}", serde_json::json!({ "keys": [{
        "kty": "RSA", "alg": "RS256", "use": "sig", "kid": KID, "n": n, "e": e }] }));
    Ok(())
}

fn token(sub: &str) -> anyhow::Result<()> {
    let header = jsonwebtoken::Header {
        alg: jsonwebtoken::Algorithm::RS256, kid: Some(KID.into()), ..Default::default() };
    let key = jsonwebtoken::EncodingKey::from_rsa_pem(&fs::read("dev/keys/dev_private.pem")?)?;
    let claims = serde_json::json!({
        "sub": sub,
        "iss": er_server::config::DEV_ISSUER,      // must match what S3 validates
        "token_use": "access",
        "exp": jsonwebtoken::get_current_timestamp() + 86_400,
    });
    println!("{}", jsonwebtoken::encode(&header, &claims, &key)?);
    Ok(())
}
```

```bash
# scripts/dev-token.sh — so `curl -H "Authorization: Bearer $(scripts/dev-token.sh)"` just works:
#!/usr/bin/env bash
set -euo pipefail
cargo run -q -p er-server --bin mint_dev_token -- token --sub "${1:-test-doc}"

to run: curl -H "Authorization: Bearer $(./scripts/dev-token.sh)" http://localhost:8080/whatever

```

Note there is **no `--org` flag**: deep dive §4's note is load-bearing here — org is resolved from
the `clinicians` row by `sub`, so the token doesn't need (and shouldn't teach you to rely on) an org
claim. The `sub` you mint must match a seeded `clinicians.cognito_sub` row (S6).

**Done when:** `mint_dev_token jwks | jq .keys[0].kid` prints `"dev-key-1"`; a minted token pasted
into the S3 unit-test helper validates; decoding the payload by hand (External Tools §E6) shows
`iss: https://dev.local`.

---

## S5 — Grow `AppState`: pool, keys, resolver — and write the invariant down

**Where:** `crates/er-server/src/state.rs`, `crates/er-server/src/main.rs`.

**What it accomplishes:** `AppState::build` becomes the boot sequence that fails fast: connect the
`PgPool`, load/fetch the `KeySet` per `AuthConfig`, construct the `ClinicianResolver`. Handlers and
middleware get everything through this one cheaply-Cloneable struct.

**Why it's needed:** deep dive §8.3 — the pool exists in `AppState` but is **private plumbing**:
the only thing allowed to touch it directly is the code that builds per-request org-scoped
repositories (and the resolver's own clinician lookup). Making the field private with a
doc-comment stating the rule is the "tenancy by construction" discipline: if a handler can't *get*
an unscoped pool, it can't *write* an unscoped query. (The existing comment block in `state.rs:4-19`
already anticipated the pool; this replaces it with the real thing.)

**Code outline:**

```rust
/// TENANCY INVARIANT (Step 4, deep dive §8): handlers NEVER receive a `PgPool`.
/// They receive a per-request `PostgresRepository::for_org(pool, authed.org_id)`
/// built via `AppState::repo_for`. There is no code path that queries without an org.
#[derive(Clone)]
pub struct AppState {
    pub config: Config,
    pool: PgPool,                              // private — see invariant above
    pub keys: Arc<auth::keys::KeySet>,         // Arc: KeySet holds a RwLock, not Clone
    pub resolver: auth::resolver::ClinicianResolver,   // internally Arc'd (pool + moka cache)
}

impl AppState {
    pub async fn build(config: &Config) -> anyhow::Result<AppState> {
        let pool = PgPool::connect(&config.database_url).await?;   // fail at boot, not first request
        let keys = Arc::new(match &config.auth {
            AuthConfig::Dev { jwks_path } => auth::keys::KeySet::from_file(jwks_path)?,
            AuthConfig::Cognito { .. } =>
                auth::keys::KeySet::from_url(config.auth.jwks_url().unwrap()).await?,
        });
        let resolver = auth::resolver::ClinicianResolver::new(pool.clone());
        Ok(AppState { config: config.clone(), pool, keys, resolver })
    }

    /// The ONLY way handler code obtains a database handle.
    pub fn repo_for(&self, authed: &AuthedClinician) -> PostgresRepository {
        PostgresRepository::for_org(self.pool.clone(), authed.org_id)
    }
}
```

(`PgPool` is internally `Arc`'d, so `AppState` stays cheap to clone — axum clones it per request.)

**Done when:** server boots against the compose Postgres in dev mode (`cargo run -p er-server`);
booting with Postgres stopped fails immediately with a connection error, not lazily on first request.

---

## S6 — The `sub → clinician` resolver (with the 5-minute cache)

**Where:** new `crates/er-server/src/auth/resolver.rs`; seed data via psql (External Tools §E4).

**What it accomplishes:** step 6 of the §4 pipeline — turns a verified `sub` into
`AuthedClinician { clinician_id, org_id }` from the `clinicians` table, memoized in-process for
5 minutes.

**Why it's needed:** deep dive §7 — this lookup is *where the org comes from*, full stop (the
token's `custom:org_id` is never consulted). And §7.2 — it runs on **every request**, so a moka TTL
cache keeps Postgres out of the hot path; 5 minutes is the accepted staleness bound for the rare
"clinician changed org" case.

**Code outline:**

```rust
#[derive(Clone)]                                  // Clone: moka Cache + PgPool are both Arc'd
pub struct ClinicianResolver {
    pool: PgPool,
    cache: moka::future::Cache<String, AuthedClinician>,
}

impl ClinicianResolver {
    pub fn new(pool: PgPool) -> Self {
        Self { pool, cache: moka::future::Cache::builder()
            .max_capacity(10_000)
            .time_to_live(Duration::from_secs(300))    // deep dive §7.2 / pitfall §13
            .build() }
    }

    pub async fn resolve(&self, sub: &str) -> Result<AuthedClinician, AuthError> {
        if let Some(hit) = self.cache.get(sub).await { return Ok(hit); }
        let row = sqlx::query!(
            "SELECT id, org_id FROM clinicians WHERE cognito_sub = $1", sub)
            .fetch_optional(&self.pool).await?
            .ok_or_else(|| AuthError::UnknownClinician(sub.to_string()))?;   // valid token,
            // no row ⇒ 401 (deep dive §13: the classic "my token works but I get 401")
        let authed = AuthedClinician { clinician_id: row.id, org_id: row.org_id };
        self.cache.insert(sub.to_string(), authed.clone()).await;
        Ok(authed)
    }
}
```

The `sqlx::query!` macro is compile-time checked → after writing it, re-run
`cargo sqlx prepare -- --all-targets` (S1 must be applied to the dev DB first).

**Integration test** (can live in `tests/auth_gate.rs` started here, `#[sqlx::test]` pattern from
`repository_contract.rs`): insert an org + clinician row, `resolve("test-doc")` returns the right
ids; `resolve("nobody")` returns `UnknownClinician`.

**Done when:** both tests pass; a second `resolve` of the same sub does not hit the DB (assert via
`cache.entry_count()` or just trust the TTL — the correctness tests are the two above).

---

## S7 — The axum middleware + the `AuthedClinician` extractor

**Where:** new `crates/er-server/src/auth/middleware.rs` and `auth/extractor.rs`.

**What it accomplishes:** the gate itself. The middleware runs S3 (validate) + S6 (resolve) on
every `/v1` request, inserts `AuthedClinician` into request extensions on success, short-circuits
`401` on any failure. The extractor lets handlers receive `authed: AuthedClinician` as a typed
argument.

**Why it's needed:** deep dive §5 — gate once (middleware on the whole `/v1` tree: impossible to
forget a route), consume many (extractor: ergonomic, and a handler that asks for `AuthedClinician`
*cannot run* unauthenticated). Extensions are the type-keyed side-channel between the two. And the
opacity rule: the response is a bare 401; the *reason* goes to tracing only (deep dive §13 — error
detail helps attackers).

**Code outline:**

```rust
// auth/middleware.rs
pub async fn require_auth(
    State(state): State<AppState>,
    mut req: axum::extract::Request,
    next: axum::middleware::Next,
) -> axum::response::Response {
    match authenticate(&state, req.headers()).await {
        Ok(authed) => {
            req.extensions_mut().insert(authed);        // §5.2 — the typed side-channel
            next.run(req).await
        }
        Err(err) => {
            tracing::warn!(error = %err, "auth rejected");   // reason in logs ONLY
            axum::http::StatusCode::UNAUTHORIZED.into_response()  // opaque to caller
        }
    }
}

async fn authenticate(state: &AppState, headers: &HeaderMap) -> Result<AuthedClinician, AuthError> {
    let token = headers.get(axum::http::header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))          // §4 step 1
        .ok_or(AuthError::MissingToken)?;
    let claims = claims::validate_token(token, &state.keys, &state.config.auth).await?;  // steps 2–5
    state.resolver.resolve(&claims.sub).await             // step 6
}
```

```rust
// auth/extractor.rs — axum 0.8: FromRequestParts is a plain async trait, no macro needed
impl<S: Send + Sync> FromRequestParts<S> for AuthedClinician {
    type Rejection = StatusCode;
    async fn from_request_parts(parts: &mut Parts, _: &S) -> Result<Self, Self::Rejection> {
        parts.extensions.get::<AuthedClinician>().cloned()
            // Reachable only if a route asked for AuthedClinician without being behind
            // the middleware — a wiring bug. 401 keeps the response fail-closed anyway.
            .ok_or(StatusCode::UNAUTHORIZED)
    }
}
```

**Done when:** it compiles wired into S8's router; behavior is proven by S9's tests (unit-testing
middleware in isolation buys little — the router-level oneshot tests are the real check).

### S7 walkthrough — one request, line by line

> A concrete trace of the two functions above, with example data flowing through and every axum
> type explained. (Note: the outline writes `state.config.auth`; the real field is
> `state.config.auth_mode` — `config.rs`. Use `auth_mode` when you write it.)

#### The example: one request, one app state

Incoming HTTP request — what `curl -H "Authorization: Bearer $(./scripts/dev-token.sh)"
localhost:8080/v1/me` puts on the wire:

```
GET /v1/me HTTP/1.1
host: localhost:8080
authorization: Bearer eyJ0eXAiOiJKV1QiLCJhbGciOiJSUzI1NiIsImtpZCI6ImRldi1rZXktMSJ9.eyJzdWIiOiJ0ZXN0LWRvYyIsImlzcyI6Imh0dHBzOi8vZGV2LmxvY2FsIiwidG9rZW5fdXNlIjoiYWNjZXNzIiwiZXhwIjoxNzg0MzI0NDQxfQ.GPPAN_z1Cy...
```

`AppState` (built once at boot, cloned per request):

- `state.keys` → a `KeySet` trusting `dev-key-1`
- `state.resolver` → a `ClinicianResolver` whose `clinicians` table has one row:
  `cognito_sub = "test-doc"` → `id = …0002`, `org_id = …0001`
- `state.config.auth_mode` → `AuthConfig::Dev { .. }`

The decoded JWT payload we carry around:

```json
{ "sub": "test-doc", "iss": "https://dev.local", "token_use": "access", "exp": 1784324441 }
```

#### Part 1 — `middleware.rs`: the gate

```rust
pub async fn require_auth(
    State(state): State<AppState>,
    mut req: axum::extract::Request,
    next: axum::middleware::Next,
) -> axum::response::Response {
```

This is an axum middleware function, wired in S8 with
`middleware::from_fn_with_state(state.clone(), require_auth)`. That wrapper is what makes a plain
`async fn` conform to axum's middleware machinery, and it dictates the argument shape:

- **`State(state): State<AppState>`** — `State<T>` is an axum *extractor* that pulls out the state
  you registered with `.with_state(state)`. `State(state)` on the left is pattern-destructuring:
  `State` is a tuple struct, so this binds the inner `AppState` to `state` (otherwise you'd write
  `state.0`). Because you used `from_fn_with_state`, axum injects it here — this is how the
  middleware reaches `keys` and `resolver` with no globals.
- **`mut req: axum::extract::Request`** — `Request` aliases `http::Request<Body>`: the *entire*
  incoming request — method (`GET`), URI (`/v1/me`), version, the `HeaderMap`, an **extensions**
  bag, and the body. It's `mut` because we insert the authenticated identity into its extensions
  before passing it on.
- **`next: axum::middleware::Next`** — `Next` represents "the rest of the pipeline": every
  middleware after this one, and ultimately the handler. Calling `next.run(req)` continues into the
  app; *not* calling it short-circuits so the handler never runs. That is the whole power of the
  gate — on failure we simply never call `next`.
- **`-> axum::response::Response`** — `Response` is `http::Response<Body>`. Middleware must always
  produce a response, whether by running the inner app or by manufacturing one (the 401).

```rust
    match authenticate(&state, req.headers()).await {
```

`req.headers()` returns `&HeaderMap` — an efficient multimap of header-name → `HeaderValue`. We pass
it read-only because `authenticate` only *reads* the `Authorization` header. `authenticate` returns
`Result<AuthedClinician, AuthError>`; `.await` because token validation and the DB resolve are async.

```rust
        Ok(authed) => {
            req.extensions_mut().insert(authed);        // the typed side-channel
            next.run(req).await
        }
```

Success — `authed = AuthedClinician { clinician_id: …0002, org_id: …0001 }`.

- **`req.extensions_mut()`** returns `&mut Extensions`. **`Extensions` is a type-indexed map** — a
  map whose *key is a Rust type*, at most one value per type. `.insert(authed)` stores the
  `AuthedClinician` under the key "the `AuthedClinician` type." This is the side-channel: axum can't
  add a typed argument to the downstream handler directly, so middleware stashes a value here and
  the handler's extractor fishes it back out by type (Part 2).
- **`next.run(req).await`** hands the *mutated* request (now carrying identity in extensions) to the
  rest of the pipeline, runs `me`, and returns its `Response` unchanged.

```rust
        Err(err) => {
            tracing::warn!(error = %err, "auth rejected");   // reason in logs ONLY
            axum::http::StatusCode::UNAUTHORIZED.into_response()  // opaque to caller
        }
    }
}
```

Failure (say, expired token → `Err(AuthError::Jwt(..))`):

- **`tracing::warn!(error = %err, …)`** logs the reason server-side; `%err` uses the value's
  `Display` (your `thiserror` `#[error("…")]` strings). This is the *only* place the reason exists.
- **`StatusCode::UNAUTHORIZED.into_response()`** — `.into_response()` (from axum's `IntoResponse`)
  builds a `Response` with status 401 and an *empty body*. The caller learns nothing; the logs know
  everything. Crucially, **`next` is never called** — the handler cannot run.

```rust
async fn authenticate(state: &AppState, headers: &HeaderMap) -> Result<AuthedClinician, AuthError> {
    let token = headers.get(axum::http::header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))          // step 1
        .ok_or(AuthError::MissingToken)?;
```

A four-stage `Option` pipeline. Tracing our `Bearer eyJ0…` header:

1. **`headers.get(AUTHORIZATION)`** → `Option<&HeaderValue>`. `AUTHORIZATION` is a predefined
   `HeaderName` constant (no stringly-typed typos). → `Some(HeaderValue(b"Bearer eyJ0…"))`.
2. **`.and_then(|v| v.to_str().ok())`** → `Option<&str>`. `and_then` runs only on `Some` and its
   closure returns an `Option`, keeping the chain flat. A `HeaderValue` is raw bytes and can be
   non-ASCII, so `to_str()` is `Result<&str, ToStrError>`; `.ok()` drops the error to an `Option`.
   → `Some("Bearer eyJ0…")`.
3. **`.and_then(|v| v.strip_prefix("Bearer "))`** → `Option<&str>`. Checks the scheme *and* strips
   it in one move. `Basic abc123` → `None`. → `Some("eyJ0…")`.
4. **`.ok_or(AuthError::MissingToken)?`** — `Option → Result`, then `?` unwraps: on `Ok`,
   `token = "eyJ0…"`; on `None` (any of the three failures above), return `Err(MissingToken)` from
   `authenticate` immediately → eventual 401.

```rust
    let claims = claims::validate_token(token, &state.keys, &state.config.auth).await?;  // steps 2–5
```

Hands the bare token to the pure validator from S3 → `Ok(Claims { sub: "test-doc", … })`. `?`
propagates any `Jwt` / `MissingKid` / … straight to the middleware's `Err` arm → 401. (Real field:
`state.config.auth_mode`.)

```rust
    state.resolver.resolve(&claims.sub).await             // step 6
}
```

The return value (no `?`, no `;` — it *is* the result). Take `claims.sub = "test-doc"` — the one
field we trust as identity — and resolve to a tenant:

- cache miss → `SELECT id, org_id FROM clinicians WHERE cognito_sub = 'test-doc'` →
  `Ok(AuthedClinician { …0002, …0001 })`, also cached.
- valid token but *no clinicians row* → `Err(UnknownClinician)` → 401 (the "my token works but I
  still get 401" case — a valid signature is not membership).

The key insight: `org_id` comes from the *database row*, never from the token. The token proves only
"caller is `sub = test-doc`"; the `clinicians` table decides what org that means.

#### Part 2 — `extractor.rs`: consuming the identity in a handler

The middleware stashed an `AuthedClinician` in extensions; the handler wants it as a typed argument:

```rust
async fn me(authed: AuthedClinician) -> impl IntoResponse { … }
```

For that to work, `AuthedClinician` must implement an axum extractor trait:

```rust
impl<S: Send + Sync> FromRequestParts<S> for AuthedClinician {
    type Rejection = StatusCode;
    async fn from_request_parts(parts: &mut Parts, _: &S) -> Result<Self, Self::Rejection> {
        parts.extensions.get::<AuthedClinician>().cloned()
            .ok_or(StatusCode::UNAUTHORIZED)
    }
}
```

- **`FromRequestParts<S>`** — the trait for extractors that need only the request *parts*, not the
  body. axum has two:
  - `FromRequest` — *consumes the body* (e.g. `Json<T>`); a handler may have **at most one**, and it
    must be **last**.
  - `FromRequestParts` — touches only method/uri/headers/extensions; a handler may have **many**, in
    any order.

  `AuthedClinician` only reads extensions → `FromRequestParts`. So a handler can write
  `async fn h(authed: AuthedClinician, Json(body): Json<Foo>)` and both coexist.
- **`<S: Send + Sync>`** — generic over the router's state type. We don't use it (`_: &S`), so any
  state works; `Send + Sync` are what axum needs to hold it across `.await`.
- **`type Rejection = StatusCode`** — the error returned if extraction fails; must implement
  `IntoResponse` (`StatusCode` does). On `Err`, axum turns it into the response and the handler body
  never runs — same fail-closed shape as the middleware.
- **`parts: &mut Parts`** — `Parts` is `http::request::Parts`: everything in a `Request` *except* the
  body — method, uri, version, `HeaderMap`, and **`Extensions`**. Same extensions bag the middleware
  wrote into; the body was split off by the time extractors run, but extensions survive.
- **`parts.extensions.get::<AuthedClinician>()`** → `Option<&AuthedClinician>`. The turbofish names
  the type-key: "give me the value stored under `AuthedClinician`." For our request →
  `Some(&{…0002, …0001})`.
- **`.cloned()`** → `Option<AuthedClinician>`. The map owns the value and lends only a `&`; the
  handler wants its own copy (cheap — two `Uuid`s), which is why `AuthedClinician` derives `Clone`.
- **`.ok_or(StatusCode::UNAUTHORIZED)`** → `Result<AuthedClinician, StatusCode>`. `Some(a)` → `Ok(a)`
  (handed to the handler as `authed`); `None` → `Err(401)`. `None` happens only if a route asked for
  `AuthedClinician` *without* sitting behind `require_auth` — a wiring bug — and 401 keeps that
  fail-closed: a misconfigured route denies rather than runs unauthenticated.

#### The whole flow, end to end

Success (`GET /v1/me`, good dev token):

```
wire request
  → router: /v1/me matches; /v1 has .route_layer(require_auth)
  → require_auth(State(state), req, next)
      → authenticate(&state, req.headers())
          headers.get(AUTHORIZATION)   → Some("Bearer eyJ0…")
          .to_str().ok()               → Some("Bearer eyJ0…")
          .strip_prefix("Bearer ")     → Some("eyJ0…")
          .ok_or(MissingToken)?        → token = "eyJ0…"
          validate_token(token,…)?     → Claims { sub: "test-doc", … }
          resolver.resolve("test-doc") → AuthedClinician { …0002, …0001 }
      Ok(authed)
      req.extensions_mut().insert(authed)   // stash in the type-map
      next.run(req).await                    // ↓ into the handler
          → me(authed: AuthedClinician)
              FromRequestParts: parts.extensions.get::<AuthedClinician>()
                → Some(&{…0002,…0001}) → cloned → Ok(authed)
              returns Json({ "clinician_id": …0002, "org_id": …0001 })
  ← 200 + JSON body
```

Failure (no header, `Bearer garbage`, or expired):

```
  → require_auth
      → authenticate → Err(MissingToken | Jwt | UnknownClinician | …)
      tracing::warn!(…)                 // reason logged here, ONLY here
      StatusCode::UNAUTHORIZED.into_response()
      // next is NEVER called — handler does not run
  ← 401, empty body
```

#### Why this shape

The pattern is **gate once, consume many**. The middleware is the single gate on the whole `/v1`
subtree (via `.route_layer` in S8) — impossible to forget to protect a route, because protection is
attached to the tree, not each handler. Extensions are the typed side-channel that carries the
result of that one check to any handler that wants it. The extractor makes consumption ergonomic and
safe: a handler that names `AuthedClinician` *cannot* run unauthenticated — either the value is in
extensions (it passed the gate) or extraction 401s. And the strict opacity — reason to `tracing`,
bare `StatusCode` to the caller — means the gate never becomes an oracle that helps an attacker
distinguish "wrong signature" from "unknown user" from "expired."

---

## S8 — Router split: open `/healthz`, protected `/v1`, and `GET /v1/me`

**Where:** `crates/er-server/src/routes.rs` (currently a single flat router, `routes.rs:6`).

**What it accomplishes:** two nested routers — `/healthz` stays tokenless; everything under `/v1`
sits behind `require_auth`. Adds the first protected handler, `GET /v1/me`, which echoes the
`AuthedClinician`.

**Why it's needed:** deep dive §5.1 — the load balancer (Step 8) probes `/healthz` without
credentials, so the auth layer must scope to `/v1` only (`route_layer` on the `/v1` router, not a
global `.layer`). `/v1/me` is the smallest possible end-to-end proof: if it returns your
clinician/org ids, then header parsing, JWKS, signature, claims, DB resolution, extensions, and
extraction all worked in sequence.

**Code outline:**

```rust
pub fn router(state: AppState) -> Router {
    let v1 = Router::new()
        .route("/v1/me", get(me))
        // S9 adds: .route("/v1/patients/{id}/note", get(patient_note))
        .route_layer(middleware::from_fn_with_state(state.clone(), auth::middleware::require_auth));

    Router::new()
        .route("/healthz", get(healthz))    // NO auth — LB probe (deep dive §13)
        .merge(v1)
        .with_state(state)
}

async fn me(authed: AuthedClinician) -> impl IntoResponse {
    Json(json!({ "clinician_id": authed.clinician_id, "org_id": authed.org_id }))
}
```

**Done when (first gate line, manually):**

```bash
docker compose up -d postgres && cargo run -p er-server &
curl -s -o /dev/null -w '%{http_code}\n' localhost:8080/v1/me                  # → 401
curl -s -H "Authorization: Bearer garbage" -o /dev/null -w '%{http_code}\n' \
     localhost:8080/v1/me                                                       # → 401
curl -s -H "Authorization: Bearer $(scripts/dev-token.sh)" localhost:8080/v1/me # → 200 + ids
curl -s -o /dev/null -w '%{http_code}\n' localhost:8080/healthz                 # → 200, no token
```

(Requires the S6 seed rows — §E4. A valid token with no seed row correctly 401s.)

### S8 walkthrough — the router, line by line

> A concrete trace of the `router` builder and the `me` handler above, with example requests flowing
> through and every axum type explained. This is the step that *wires S7's gate to a route tree*, so
> the emphasis is on routing types (`Router`, `MethodRouter`, layers, state) rather than the auth
> logic itself.

#### The mental model: a Router is a routing table plus a state slot

An axum `Router<S>` is two things: a **map from (path, method) → handler**, and a pending **state
type `S`** that its handlers still need before it can serve traffic. You build the table with
`.route(...)`, attach cross-cutting behavior with layers, and finally *satisfy the state* with
`.with_state(...)`, which flips the type from `Router<AppState>` to a servable `Router<()>` (written
just `Router`). The whole S8 function is that arc: build two small tables, gate one of them, merge
them, hand over the state.

#### The builder, line by line

```rust
pub fn router(state: AppState) -> Router {
    let v1 = Router::new()
        .route("/v1/me", get(me))
        // S9 adds: .route("/v1/patients/{id}/note", get(patient_note))
        .route_layer(middleware::from_fn_with_state(state.clone(), auth::middleware::require_auth));
```

- **`Router::new()`** — an empty routing table. Its state type is still *inferred* — it becomes
  `AppState` as soon as we add a handler that needs `AppState`, or call `.with_state::<AppState>`.
- **`.route("/v1/me", get(me))`** — registers one entry. Two parts:
  - The **path** `"/v1/me"` — matched literally. (Path params would use braces, e.g.
    `"/v1/patients/{id}/note"` in S9; `{id}` is a capture the `Path` extractor reads.) Note the
    outline registers the *full* path `/v1/me` on this router, then merges — an alternative to
    `.nest("/v1", …)`. Merging with full paths keeps the paths explicit and is why the layer below
    lands on exactly these routes.
  - **`get(me)`** — `get` is a constructor for a **`MethodRouter`**: a little sub-table keyed by HTTP
    *method*. `get(me)` means "GET → run `me`; any other method on this path → **405 Method Not
    Allowed** automatically." You compose methods by chaining, e.g. `get(me).post(update)`.
- **`.route_layer(from_fn_with_state(state.clone(), require_auth))`** — this is the load-bearing
  line, and the choice of `route_layer` (not `layer`) is deliberate:
  - **`from_fn_with_state(state, f)`** adapts your `async fn` middleware into a **`Layer`** (tower's
    unit of middleware) and *captures a clone of `state`* so the middleware's `State(state)`
    parameter can be injected. This is why `require_auth` could take `State<AppState>` as its first
    argument (S7) — the state is bound here, at wiring time. `state.clone()` is cheap: `AppState`
    is `#[derive(Clone)]` over `Arc`-backed fields.
  - **`route_layer` vs `layer`** — both wrap the routes on this router with the middleware, but
    `route_layer` applies **only to requests that match a route already on this router**. A request
    that matches *no* route here falls through to the merged router's `/healthz` (or a 404)
    **without** running `require_auth`. `.layer` would wrap *everything*, including the fallback —
    which would run auth on unmatched paths and, worse if placed globally, on `/healthz`. Using
    `route_layer` on the `v1` router is exactly what scopes the gate to `/v1` and leaves the health
    probe open (deep dive §5.1).

```rust
    Router::new()
        .route("/healthz", get(healthz))    // NO auth — LB probe
        .merge(v1)
        .with_state(state)
}
```

- A **second, separate `Router`** holds the ungated `/healthz`. Because the auth layer was attached
  to `v1` and *not* to this outer router, `/healthz` has no gate — a load balancer can probe it with
  no token.
- **`.merge(v1)`** — combines two routers by **unioning their routing tables** into one. After this,
  the outer router knows `/healthz` (open) *and* `/v1/me` (carrying its `route_layer` gate). `merge`
  is the right tool when both routers describe paths in the same space; each route keeps whatever
  layers were attached to it. (Contrast `.nest("/v1", r)`, which would prefix every path in `r` with
  `/v1` — here the paths are already fully written, so `merge` is the clean fit.)
- **`.with_state(state)`** — supplies the `AppState` every `State<AppState>` extractor (in handlers
  and in the captured middleware) resolves against, and **finalizes the type**: `Router<AppState>`
  becomes `Router<()>`. Only a `Router<()>` can be served by `axum::serve`, because "state `()`"
  means "nothing left to inject." This is the compile-time proof that you didn't forget to provide
  state.

#### The handler

```rust
async fn me(authed: AuthedClinician) -> impl IntoResponse {
    Json(json!({ "clinician_id": authed.clinician_id, "org_id": authed.org_id }))
}
```

- **`authed: AuthedClinician`** — this parameter *is* the S7 extractor firing. axum sees a handler
  argument of a type implementing `FromRequestParts`, so before calling `me` it runs
  `AuthedClinician::from_request_parts`, which pulls the value the middleware stashed in extensions.
  If it isn't there (route not behind the gate), extraction 401s and `me`'s body never runs. So `me`
  is *statically guaranteed* to run only with a resolved identity.
- **`-> impl IntoResponse`** — the return type says "something axum can turn into a `Response`." You
  don't hand-build status/headers/body; you return a type that knows how (`Json`, `StatusCode`,
  tuples of them, `Result<T, E>` where both ends are `IntoResponse`, …). Keeps handlers terse.
- **`Json(json!({ … }))`** — `json!` is `serde_json`'s macro building a `serde_json::Value` at
  runtime; **`Json(...)`** is axum's wrapper whose `IntoResponse` serializes the value to a body and
  sets `content-type: application/json`. For our request this emits
  `{"clinician_id":"…0002","org_id":"…0001"}` with a 200.

#### Two requests through the finished router

Gated route, valid token:

```
GET /v1/me  (Authorization: Bearer eyJ0…)
  → router matches /v1/me on the merged table
  → its route_layer fires: require_auth (S7) → Ok, inserts AuthedClinician into extensions
  → me(authed): FromRequestParts pulls it back → Json({clinician_id, org_id})
  ← 200 + JSON
```

Open route, no token:

```
GET /healthz  (no Authorization header)
  → matches /healthz, which carries NO layer (auth was scoped to v1)
  → healthz() runs directly
  ← 200 {"status":"ok"}
```

Gated route, no/garbage token, and an unknown path:

```
GET /v1/me  (no header)      → route_layer runs require_auth → Err → 401 (handler never runs)
GET /nope                    → matches no route → 404; require_auth never runs (route_layer, not layer)
POST /healthz                → path matches, method doesn't → 405 from get()'s MethodRouter
```

Those four behaviors are exactly the S8 "Done when" curls: 401 without a token, 401 with garbage,
200 + ids with a dev token, and 200 on `/healthz` with no token.

#### Why this shape

The router is where "gate once, consume many" becomes concrete: **one** `route_layer` on the `v1`
subtree protects every current and future `/v1/*` route, while `/healthz` stays deliberately outside
it for the load balancer. `merge` keeps those two concerns in separate builders that read
independently, and `with_state` turns "I have handlers that need `AppState`" into a compile-time
requirement you can't skip. `me` is intentionally the *smallest* protected handler — echoing the
extracted ids — so that a single 200 proves the entire chain end to end: header parse → signature →
claims → DB resolution → extensions → extraction.

---

## S9 — Per-request `for_org` wiring + the cross-tenant 404 test

**Where:** `crates/er-server/src/routes.rs` (one throwaway route), new
`crates/er-server/tests/auth_gate.rs`.

**What it accomplishes:** closes the tenancy loop — a protected route that reads patient data
through `state.repo_for(&authed)` — and writes **the** acceptance test of Step 4: org-A token
requesting an org-B patient gets `404`.

**Why it's needed:** deep dive §8 + §9. The route demonstrates the only sanctioned data-access
pattern (identity → org → `for_org` → query), and the 404 falls out *for free*: the org-scoped query
returns no rows for a cross-tenant id, indistinguishable from a nonexistent id — existence is never
leaked (403 would leak it). The route itself is throwaway (Step 5 replaces it with the real
`GET /v1/patients/{id}/note`); the *test* is permanent.

**Code outline (route):**

```rust
async fn patient_note(
    State(state): State<AppState>,
    authed: AuthedClinician,
    Path(patient_id): Path<Uuid>,
) -> Result<Json<serde_json::Value>, StatusCode> {
    let repo = state.repo_for(&authed);            // the ONLY data-access pattern (S5)
    let events = repo.get_events(patient_id).await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    if events.is_empty() {
        return Err(StatusCode::NOT_FOUND);         // cross-tenant AND nonexistent look identical
    }
    let note = er_domain::replay::replay(events.into_iter().map(|e| e.event))
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    Ok(Json(json!({ "phase": format!("{:?}", note.phase()), "hpi": note.hpi() /* … */ })))
}
```

**Code outline (tests — `#[sqlx::test]` gives a pristine DB from `./migrations`, same as
`repository_contract.rs`; `tower::ServiceExt::oneshot` drives the router with no TCP):**

```rust
// tests/auth_gate.rs
use tower::ServiceExt;   // dev-dependency `tower` already present; add features if needed

async fn test_state(pool: PgPool) -> AppState { /* dev-mode AppState around this pool +
    KeySet::from_file("../../dev/keys/jwks.json") — add an AppState test constructor
    (e.g. AppState::for_tests(pool, keys)) rather than forcing env vars */ }

#[sqlx::test]
async fn no_token_is_401_and_healthz_is_open(pool: PgPool) {
    let app = routes::router(test_state(pool).await);
    assert_eq!(get(&app, "/v1/me", None).await, 401);
    assert_eq!(get(&app, "/healthz", None).await, 200);
}

#[sqlx::test]
async fn dev_token_reaches_me(pool: PgPool) {
    seed_org_and_clinician(&pool, ORG_A, "test-doc").await;
    let app = routes::router(test_state(pool).await);
    assert_eq!(get(&app, "/v1/me", Some(&mint("test-doc"))).await, 200);
}

/// "belongs to another org" and "doesn't exist" are indistinguishable to the caller.
#[sqlx::test]
async fn cross_tenant_fails_closed_with_404(pool: PgPool) {
    // Seed TWO orgs, a clinician in each, and one patient's events in org B.
    seed_org_and_clinician(&pool, ORG_A, "doc-a").await;
    seed_org_and_clinician(&pool, ORG_B, "doc-b").await;
    let patient_b = seed_patient_events(&pool, ORG_B).await;   // via for_org(pool, ORG_B)

    let app = routes::router(test_state(pool).await);
    // Org-A token asks for org-B's patient: 404, NOT 403 — existence is not confirmed.
    assert_eq!(get(&app, &format!("/v1/patients/{patient_b}/note"), Some(&mint("doc-a"))).await, 404);
    // Sanity: the rightful owner sees it.
    assert_eq!(get(&app, &format!("/v1/patients/{patient_b}/note"), Some(&mint("doc-b"))).await, 200);
    // And a random never-existed id is the SAME 404 for doc-b — indistinguishability.
    assert_eq!(get(&app, &format!("/v1/patients/{}/note", Uuid::now_v7()), Some(&mint("doc-b"))).await, 404);
    
}
```

(`mint(sub)` can call `jsonwebtoken::encode` directly against `dev/keys/dev_private.pem`, or shell
out to the S4 bin. Keys checked in? No — gitignored; CI generates them in a setup step with the two
openssl commands, or the test helper generates a throwaway keypair + JwkSet in-memory at test start,
which is the most self-contained option.)

**Done when:** `cargo test -p er-server` is green, including all three gate tests. At this point
gate lines 1 and 3 of guide §4.4 are satisfied and **Step 4 is functionally complete offline**.

---

## S10 — Cognito mode: JWKS fetch + the sandbox pool

**Where:** `crates/er-server/src/auth/keys.rs` (fill in `from_url`/`refresh`), AWS console + CLI
(External Tools §E5).

**What it accomplishes:** flips `AUTH_MODE=cognito` from a config variant into a working mode:
fetch the pool's JWKS at boot, refresh once on unknown `kid` (rotation), and verify a real token
minted by Cognito for the sandbox user. Satisfies gate line 2.

**Why it's needed:** deep dive §3.2–3.3 and §6.2 — this is the production trust model (Cognito
holds the private key; your server can verify but never mint) and the only part of Step 4 that
cannot run offline. It's deliberately **last**: everything else was proven against the identical
validator in dev mode, so this step is only "point the KeySet at a URL and check the two
cognito-only claims" — both already written in S3.

**Code outline:**

```rust
impl KeySet {
    pub async fn from_url(url: String) -> anyhow::Result<Self> {
        let http = reqwest::Client::new();
        let jwks: JwkSet = http.get(&url).send().await?.error_for_status()?.json().await?;
        Ok(Self { jwks: RwLock::new(jwks), refresh_url: Some(url), http: Some(http) })
    }
    async fn refresh(&self) -> Result<(), AuthError> {
        // called by key_for ONLY on kid miss (S3): fetch → *self.jwks.write().await = new;
    }
}
```

**Manual verification (needs §E5 done: pool, app client, test user, seeded clinicians row whose
`cognito_sub` = the Cognito user's real `sub` UUID — not the email):**

```bash
TOKEN=$(aws cognito-idp initiate-auth --auth-flow USER_PASSWORD_AUTH --client-id $CLIENT \
  --auth-parameters USERNAME=drjoey@example.com,PASSWORD="$PW" \
  --query 'AuthenticationResult.AccessToken' --output text)
AUTH_MODE=cognito COGNITO_REGION=us-east-1 COGNITO_POOL_ID=$POOL COGNITO_CLIENT_ID=$CLIENT \
  cargo run -p er-server &
curl -s -H "Authorization: Bearer $TOKEN" localhost:8080/v1/me    # → 200, seeded clinician/org ids
```

One trap to anticipate (deep dive §10/§13): Cognito's `sub` is a UUID assigned at user creation —
fetch it with `aws cognito-idp admin-get-user … --query 'UserAttributes[?Name==`sub`].Value'` and
put **that** in `clinicians.cognito_sub`. A valid Cognito token + missing/mismatched row = 401 by
design.

**Done when:** the curl above returns 200 with the right ids; the same request with the **ID token**
(`AuthenticationResult.IdToken`) returns 401 (proves the `token_use` check); all three §4.4 gate
boxes are checked.

---

## Gate checklist → sub-step map (guide §4.4)

| Gate line | Proven by |
|---|---|
| No/garbage token → 401; dev token → 200 on `GET /v1/me` | S8 curls + S9 tests 1–2 |
| Cognito access token → 200, correct clinician/org | S10 manual curl |
| Cross-tenant: org-A token, org-B patient → **404** (not 403) | S9 test 3 |

---

## External tools — install, configure, use

### E1. Docker Compose (Postgres)

Already configured (`docker-compose.yml`). Step 4 needs only Postgres — MinIO/ElasticMQ are for
Steps 6+:

```bash
docker compose up -d postgres
```

⚠️ **Port mismatch to resolve once:** compose maps the container to host port **5433**
(`"5433:5432"`), but `.env.example` says `localhost:5432`. Pick one and align both (if your local
`.env` already says 5433 and works, fix `.env.example` to match). Every tool below (sqlx-cli, psql,
`#[sqlx::test]`) reads `DATABASE_URL`, so one wrong port shows up as "connection refused" in three
different tools.

### E2. sqlx-cli (migrations + offline query cache)

```bash
cargo install sqlx-cli --no-default-features --features rustls,postgres
cd crates/er-server            # migrations/ lives here; run sqlx from this dir
sqlx migrate add tenancy       # S1: creates migrations/<timestamp>_tenancy.sql
sqlx migrate run               # apply (uses DATABASE_URL from env/.env)
sqlx migrate info              # verify applied state
cargo sqlx prepare -- --all-targets   # refresh .sqlx/ after ANY new query! macro; commit .sqlx/
sqlx database reset -y         # nuke + re-migrate the dev DB (fine — dev data is disposable)
```

Rules of thumb: never edit or rename an **applied** migration (checksum failure); after adding the
S6 resolver query, `cargo build` in CI fails until `.sqlx/` is re-prepared and committed.

### E3. openssl (dev keypair — once per machine/CI job)

```bash
mkdir -p dev/keys
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out dev/keys/dev_private.pem
openssl rsa -in dev/keys/dev_private.pem -pubout -out dev/keys/dev_public.pem
cargo run -p er-server --bin mint_dev_token -- jwks > dev/keys/jwks.json
```

`dev/keys/` is gitignored (S0). The private key signs dev tokens (S4); the JWKS is what the
validator trusts (S3). In CI, run these three lines in a setup step (or use S9's in-memory
throwaway-keypair helper and skip disk entirely).

### E4. psql (seed the dev org + clinician)

The bridge row the resolver needs (S6/S8). `sub` here must match what you mint (`test-doc`):

```bash
psql "$DATABASE_URL" <<'SQL'
INSERT INTO orgs (id, name) VALUES
  ('00000000-0000-0000-0000-000000000001', 'Dev General Hospital')
  ON CONFLICT DO NOTHING;
INSERT INTO clinicians (id, org_id, cognito_sub, display_name) VALUES
  ('00000000-0000-0000-0000-000000000002',
   '00000000-0000-0000-0000-000000000001', 'test-doc', 'Dr. Dev')
  ON CONFLICT DO NOTHING;
SQL
```

(Worth wrapping as `scripts/seed-dev.sh` — you'll re-run it after every `sqlx database reset`.)

### E5. AWS CLI + Cognito sandbox (S10 only — the single online step)

Prereq: `aws configure` with an IAM user that can administer Cognito. Console → Cognito → *Create
user pool*, per guide §4.3: sign-in by **email**; custom attribute **`org_id`** (string, immutable —
tenancy is not a profile preference, though your server treats the DB row as authoritative anyway);
app client = **public client, no secret**, auth flow **`ALLOW_USER_PASSWORD_AUTH`** (lets the CLI
log in with no browser). Then:

```bash
POOL=us-east-1_XXXXXXXXX CLIENT=xxxxxxxxxxxx ORG_UUID=00000000-0000-0000-0000-000000000001

aws cognito-idp admin-create-user --user-pool-id $POOL --username drjoey@example.com \
  --user-attributes Name=email,Value=drjoey@example.com Name=custom:org_id,Value=$ORG_UUID
aws cognito-idp admin-set-user-password --user-pool-id $POOL --username drjoey@example.com \
  --password "$PW" --permanent

# The sub is a Cognito-assigned UUID — THIS goes in clinicians.cognito_sub, not the email:
aws cognito-idp admin-get-user --user-pool-id $POOL --username drjoey@example.com \
  --query 'UserAttributes[?Name==`sub`].Value' --output text
# → seed a clinicians row with that value (E4 pattern), then mint a token:
aws cognito-idp initiate-auth --auth-flow USER_PASSWORD_AUTH --client-id $CLIENT \
  --auth-parameters USERNAME=drjoey@example.com,PASSWORD="$PW" \
  --query 'AuthenticationResult.AccessToken' --output text
```

Cost: $0 (Cognito free tier covers this by orders of magnitude). Terraform replaces all of it in
Step 8 — don't polish it.

### E6. Debugging tokens (no external service needed)

The payload is just base64url — decode it locally instead of pasting PHI-adjacent tokens into
jwt.io:

```bash
TOKEN=$(scripts/dev-token.sh)
echo "$TOKEN" | cut -d. -f2 | tr '_-' '/+' | base64 -d 2>/dev/null | jq .   # claims
echo "$TOKEN" | cut -d. -f1 | tr '_-' '/+' | base64 -d 2>/dev/null | jq .   # header (alg, kid)
```

(The `2>/dev/null` swallows the harmless base64 padding complaint. Reading claims this way is
exactly the "it's not encrypted" lesson of deep dive §2 — anyone can read them; only the signature
makes them trustworthy.)

---

## Pitfall quick-reference (deltas + the ones that will actually bite)

- **`jsonwebtoken` panics without a backend feature** — S0. `cargo build` will not warn you.
- **S1's new FKs break existing tests' seed data** — `repository_contract.rs` inserts events with
  arbitrary org UUIDs; after the FK back-fill those need parent `orgs` rows. Fix the test setup.
- **Valid token, 401 anyway** → missing/mismatched `clinicians.cognito_sub` row (dev: seed E4;
  cognito: you probably stored the email instead of the `sub` UUID — E5).
- **401 vs 404 stay distinct**: authentication failure = 401 at the middleware; tenancy miss =
  404 at the handler. Never collapse them, never explain either in the body.
- **Cache staleness window**: changing a clinician's org mid-test can serve stale
  `AuthedClinician` for up to 5 min (S6). Restart or lower the TTL while developing.
- **Port 5432 vs 5433** — E1. One `DATABASE_URL`, three tools, align it once.

*When S9's tests and S10's curl are green, Step 4's contract holds: authentication at the edge,
tenancy by construction — and Step 5 can add real handlers without writing a single org check by
hand.*
