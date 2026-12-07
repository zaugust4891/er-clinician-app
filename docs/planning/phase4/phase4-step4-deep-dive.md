# Phase 4 — Step 4 Deep Dive (Auth Middleware + Tenancy)

*Companion to `phase4-implementation-guide.md` §Step 4. Like the Step 3 deep dive, this explains
**why each piece exists and what concept it teaches**, grounded in the real files in this repo. Read
it before coding. Step 4 assumes Step 3 is done: an async `Repository`, a `PostgresRepository`, and
`PostgresRepository::for_org(pool, org_id)` (Step 3 deep dive §5.5) already exist. Step 4 is what
decides **who** is allowed to reach that repository, and **whose data** they get.*
What it covers

  The thesis up front: Step 4 answers two questions beginners blur — authentication ("who are you?", the JWT half) and
  tenancy/authorization ("whose data?", the org-scoping half) — bound by one hard rule: org comes from the verified token via
  the clinician record, never from the client, and is enforced in the repository constructor so no handler can forget it.

  Then, ground-up, with the same "why each piece exists / what attack it stops" framing:

  1. Stateless auth — sessions vs tokens, why JWT fits a load-balanced multi-task ECS service.
  2. JWT anatomy — header.payload.signature, the Claims struct, and the cardinal rule: the payload is just base64 (readable
  and forgeable), so never trust a claim before verifying the signature.
  3. Signing — symmetric vs asymmetric, why RS256 means your server holds only the public key (can verify, can't mint), JWKS,
  and kid/key-rotation.
  4. The validation pipeline — the exact 7-step flow with the specific attack each check (exp, iss, token_use, client_id)
  defends against.
  5. axum mechanics — middleware as tower layers, request extensions, the FromRequestParts extractor, and why
  gate-once/consume-many beats inline parsing.
  6. dev vs cognito modes — why a local-keypair dev mode exists (zero-AWS/CI/offline) and that both modes run the identical
  validator.
  7. Tenancy tables — clinicians.cognito_sub as the bridge from token to domain, migration ordering vs Step 3, and the moka
  5-min cache.
  8. Enforcement by construction — org-from-token → for_org(pool, org) → handler; handlers never see a bare PgPool.
  9. Fail closed: 404 not 403 — why 403 leaks existence, and how org-scoping gives you the 404 for free.
  10. The Cognito sandbox external steps, 11. the gate explained, 12. attack order (zero-AWS until the last step), 13.
  codebase-specific pitfalls.

  Two things I flagged that the guide glosses

  - Resolve org from the DB, not the token claim. The guide's Claims.org_id is Option because Cognito access tokens often
  don't carry custom attributes (they're on the ID token). The authoritative org is the clinicians row keyed by the verified
  sub. Trusting the claim works in dev (you mint the tokens) and then surprises you in cognito mode — I called this out in
  §4, §8.1, and the pitfalls.
  - er-server has no HTTP client yet — cognito-mode JWKS fetch needs reqwest added; dev mode doesn't.

  Note this is documentation only — no code written, consistent with the Step 3 deep-dive being a learning companion ahead of
  implementation. When you start Step 4, the natural first move (per §12) is the 0001_tenancy migration, since it also fixes
  the Step 3 migration ordering for the org_id foreign keys.

---

## 0. The thesis: two different questions, one hard rule

Step 4 answers two questions that beginners often blur together:

1. **Authentication — "who are you?"** Prove the caller is a specific, known clinician. This is the
   JWT-validation half: a request arrives carrying a token; the server cryptographically verifies the
   token is genuine and not expired, and reads the clinician's identity out of it.
2. **Authorization / tenancy — "what are you allowed to touch?"** A clinician belongs to exactly one
   organization (a hospital/group — the "tenant"). They may see *their* org's patients and **no one
   else's**. This is the multi-tenancy half: every database query must be silently constrained to the
   caller's org.

The hard rule that ties them together, and the single most important sentence in Step 4:

> **The org is derived from the verified token (via the clinician record), never from anything the
> client sends in the URL or body. And the org constraint is applied in the *repository
> constructor*, so no individual handler can forget it.**

Everything below is in service of making that rule true and impossible to violate by accident. This
is the "security-review centerpiece" the guide keeps referring to: a hospital's privacy officer will
specifically probe whether org A can ever see org B's data. Step 4's job is to make the answer
*structurally* no.

Where it sits relative to Step 3: Step 3 built the async `PostgresRepository` and its org-scoped
constructor `for_org`. Step 4 builds the gate *in front* of it — the middleware that turns an HTTP
request into a verified `AuthedClinician { clinician_id, org_id }`, and the wiring that constructs a
`PostgresRepository::for_org(pool, authed.org_id)` for each request so the handler physically cannot
query without an org.

---

## 1. Foundational concept: stateless authentication and why a token

### 1.1 Sessions vs. tokens

The old way to know "who is this request from" is a **server-side session**: on login the server
creates a random session id, stores `session_id → user` in a database/Redis, and the client sends the
session id back on every request. The server looks it up each time. This works, but it means every
single API call hits a shared session store, and that store becomes a scaling and availability
concern — awkward for a horizontally-scaled, multi-task ECS service like this one (Step 8 runs
multiple `api` tasks behind a load balancer; they'd all need to share session state).

The modern alternative is a **token the server can verify without looking anything up**: a **JWT**
(JSON Web Token). The token itself *contains* the identity claims (who, which org, when it expires),
and it's cryptographically **signed** so the server can confirm it's genuine using only math — no
database, no shared store. Any of the N API tasks can validate any token independently. This
"stateless" property is exactly why JWT fits a load-balanced, multi-instance backend.

### 1.2 What this buys the architecture specifically

- The `api` service can scale to many tasks with no shared session store (the Step 8 autoscaling
  story stays simple).
- Phase 5's Swift app gets tokens from **Cognito** (AWS's managed identity service) directly via the
  Amplify SDK, and your server just *validates* them — you never build a login/password system
  yourself (plan D9: "roll-your-own (never, this is medical software)").
- The CLI (Step 5's `RemoteRepository` client) can obtain a token and call the same API the phone
  will — one auth path for every client.

---

## 2. Foundational concept: what a JWT actually is

A JWT is three base64url-encoded chunks joined by dots: **`header.payload.signature`**.

- **Header** — JSON like `{"alg":"RS256","kid":"abc123","typ":"JWT"}`. `alg` is the signing algorithm
  (§3); `kid` is the **key id** that tells you *which* key signed this token (§3.3).
- **Payload** — the **claims**: JSON key/value facts about the caller. This is what the guide's
  `Claims` struct deserializes:
  ```rust
  #[derive(Deserialize)]
  struct Claims {
      sub: String,                                      // subject = the user's unique id
      #[serde(rename = "custom:org_id")] org_id: Option<Uuid>,
      token_use: Option<String>,                        // "access" | "id" (Cognito)
      exp: usize,                                        // expiry, Unix seconds
      iss: String,                                       // issuer (who minted it)
      client_id: Option<String>,                        // which app client it was minted for
  }
  ```
- **Signature** — the cryptographic proof that the header+payload were produced by the holder of the
  signing key and haven't been altered (§3).

**The single most important security fact about JWTs:** the header and payload are *just base64* —
**not encrypted**. Anyone who has the token can decode and read the claims, *and anyone can fabricate
a token with any claims they like*. What they **cannot** fabricate is a valid **signature**, because
that requires the secret signing key. Therefore:

> **Never trust a single claim until you have verified the signature.** Reading `org_id` or `sub` out
> of an unverified token is exactly equivalent to letting the client type their own org id into the
> URL — the very thing the tenancy rule forbids. Signature verification is what converts "bytes the
> client sent" into "facts the server can rely on."

Internalize that and most of Step 4's ordering (verify *first*, read claims *after*) becomes obvious.

---

## 3. Foundational concept: signing, verification, RS256, and JWKS

### 3.1 Symmetric vs. asymmetric signing

There are two families of signature algorithm:

- **Symmetric (e.g. HS256)** — one shared secret both signs *and* verifies. Problem here: every
  service that needs to *verify* would also be able to *mint* tokens (it holds the same secret). You
  don't want your API servers able to forge identity tokens.
- **Asymmetric (e.g. RS256 — RSA signature with SHA-256)** — a **key pair**: a **private key** signs,
  and a *different* **public key** verifies. Crucially, the public key can only *check* signatures, not
  *create* them. This is the right model: **Cognito holds the private key and mints tokens; your
  server holds only the public key and can only verify.** Even if your server is fully compromised, the
  attacker can't mint new valid tokens — they never had the private key.

Cognito uses **RS256**. Your dev mode (§6) will too, so the validation code path is identical in both
modes.

### 3.2 Why the server fetches a *public key set*

To verify an RS256 signature your server needs the issuer's **public key**. Cognito publishes its
public keys at a well-known URL as a **JWKS** — a **JSON Web Key Set**, a JSON document listing one or
more public keys. For a Cognito pool it lives at:

```
https://cognito-idp.us-east-1.amazonaws.com/{POOL_ID}/.well-known/jwks.json
```

Your server fetches this once at boot and caches it. (Note: `er-server` has no HTTP client dependency
yet — you'll add `reqwest` for the cognito-mode fetch. The Step 3 `er-ai` crate already uses reqwest;
the version is in the workspace deps.)

### 3.3 `kid` and key rotation — why there can be more than one key

Identity providers **rotate** their signing keys periodically (a security hygiene practice: if a key
is ever compromised, rotation limits the blast radius). During a rotation window, tokens signed with
the *old* key and tokens signed with the *new* key are both valid in the wild. That's why JWKS is a
*set* — it can hold several public keys at once.

How do you know which one verifies a given token? The token's **header carries a `kid`**, and each
key in the JWKS has a matching `kid`. So the validation step is: read `kid` from the token header →
find the JWKS key with that `kid` → verify with it. The guide's cognito-mode refinement — "fetch at
boot, **refresh on unknown `kid`**" — handles rotation: if a token arrives with a `kid` you don't
have cached, that's the signal a rotation happened, so re-fetch the JWKS and try again. (Don't refetch
on *every* request — that would hammer Cognito and add latency; refetch only on a cache miss.)

---

## 4. The validation pipeline — and the attack each check stops

The guide's middleware flow (§4.1) is a precise sequence. Each step exists to stop a specific attack;
understanding the *why* keeps you from "simplifying" away a load-bearing check.

```
Authorization: Bearer <token>
  1. Extract the token after "Bearer ".
  2. Decode the header → read `kid`.
  3. Look up the public key for that `kid` in the cached JWKS.
  4. Verify the signature with that key.                ← converts bytes → trusted facts
  5. Verify the standard claims:
       - exp   (not expired)
       - iss   (issuer is *our* pool, not someone else's)
       - token_use == "access"   (cognito mode)
       - client_id is our app client   (cognito mode)
  6. Map `sub` → a `clinicians` row (cached, §7) → get clinician_id + org_id.
  7. Insert `AuthedClinician { clinician_id, org_id }` into the request's extensions.
  Any failure → 401, with the real reason only in the logs (never in the response body).
```

What each check defends against:

- **Signature (4)** — forged or tampered tokens. Without this, a client could base64-encode
  `{"sub":"anyone","custom:org_id":"<any org>"}` and walk in as anyone. This is *the* check; all the
  others assume it passed.
- **`exp` (5)** — replay of a stolen-but-old token. Tokens are short-lived; an expired one is
  refused even if its signature is genuine.
- **`iss` (5)** — a validly-signed token from a *different* identity provider or a *different* Cognito
  pool. You only trust tokens minted by *your* issuer. Without it, anyone with their own Cognito pool
  could mint tokens your server would accept.
- **`token_use == "access" (5)`** — Cognito issues two token types: an **ID token** (describes the
  user, meant to be consumed by the *client* app) and an **access token** (meant to authorize API
  calls). Using an ID token as an API credential is a classic confused-deputy mistake; this check
  refuses it. You want the access token for authorization.
- **`client_id` (5)** — confirms the token was minted for *your* application client, not some other
  client registered in the same pool.

> **A note the guide implies but is worth stating outright:** the *authoritative* source of the
> caller's org is the **`clinicians` table row** you resolve in step 6 (keyed by `sub`), not the
> `custom:org_id` claim. That's why the guide's `Claims.org_id` is `Option<Uuid>` — it may be absent.
> (Cognito access tokens historically don't carry custom attributes unless you add them via a
> pre-token-generation Lambda.) Resolving org from your own database, keyed by the verified `sub`, is
> both more robust and more clearly "server-enforced tenancy" (D9): the token proves *who*, your DB
> decides *which org*. Treat any `org_id` in the token as a convenience/cross-check at most.

---

## 5. Foundational concept: how this attaches to axum (middleware + extractors)

Two axum mechanisms do the wiring. They're worth understanding because they're how *all*
cross-cutting concerns (auth, logging, rate limits) attach to handlers in this stack.

### 5.1 Middleware = a layer wrapping every protected route

axum is built on **tower**, whose core idea is a **`Service`**: something that takes a request and
returns a response. **Middleware** (a tower `Layer`) wraps a service to run code *before* and/or
*after* it. You already have two such layers in `crates/er-server/src/main.rs:20-22`:
`TraceLayer` (logging) and `TimeoutLayer`. The auth middleware is the same shape: it runs on every
request to a protected route, does the §4 pipeline, and either (a) inserts `AuthedClinician` and
calls the inner handler, or (b) short-circuits with `401` and never calls the handler at all.

Key structural decision: apply the auth layer to the **`/v1` route group only**, *not* to
`/healthz`. The health check must stay unauthenticated so the load balancer (Step 8) can probe it
without a token (the plan's API surface marks `GET /healthz (no auth)`). Concretely, the current
`router()` (`crates/er-server/src/routes.rs:6`) will grow into two nested routers: an open one with
`/healthz`, and a `/v1` one with `.route_layer(middleware::from_fn_with_state(state, auth))` applied.

### 5.2 Request extensions = a typed side-channel through the request

How does data computed in the middleware (the `AuthedClinician`) reach the handler? Through the
request's **extensions** — a type-keyed map that rides along with the request. The middleware does
`req.extensions_mut().insert(authed)`; anything downstream can pull it back out **by type**. This is
the standard axum pattern for "middleware computes something the handler needs."

### 5.3 The extractor = ergonomic, type-safe access in the handler

You *could* make handlers dig `AuthedClinician` out of extensions by hand, but axum's **extractor**
pattern is cleaner. An extractor is a type that implements `FromRequestParts` — axum calls it
automatically to build a handler's arguments from the request. So you implement `FromRequestParts for
AuthedClinician` to pull the value out of extensions, and then any handler simply writes:

```rust
async fn me(authed: AuthedClinician, /* … */) -> impl IntoResponse { … }
```

and axum injects it. If it's missing (route wasn't behind the middleware), the extractor returns
`401`/`500` — a compile-and-runtime guarantee that a handler asking for `AuthedClinician` can only run
authenticated. This is the same idea as `State<AppState>` extraction you already use in `routes.rs`;
you're adding a custom extractor of your own.

**Why split middleware and extractor instead of doing it all in the extractor?** You *could* put the
whole §4 pipeline inside the extractor. The split is deliberate: the **middleware** is the *gate* that
uniformly protects the whole `/v1` tree (you can't forget to apply it to a route the way you might
forget to add an extractor argument), while the **extractor** is the *ergonomic typed handle* handlers
use. Gate once, consume many times.

---

## 6. The dev / cognito split — why two modes, and how each works

`Config` already carries `auth_mode: String` (`crates/er-server/src/config.rs:16`), fed by
`AUTH_MODE` in `.env.example` (`dev | cognito`). Step 4 makes that switch real. Both modes run the
**exact same validation code** (§4) — they differ only in *where the public keys come from* and
*who can mint tokens*.

### 6.1 Why a dev mode exists at all

The guiding constraint of Steps 1–7 is **zero AWS spend / works offline** (guide Part 0). If auth
*required* Cognito, then every local run, every CI job, and every `cargo test` of a protected handler
would need a live AWS Cognito pool and network access. That's slow, costly, and brittle. So dev mode
provides a **self-contained identity provider you run locally**:

- Generate an RS256 key pair once with `openssl` (`genrsa` for the private key, `rsa -pubout` for the
  public key).
- Serve a **static JWKS JSON from disk** containing your dev public key — this is what the §4
  validator reads in dev mode, exactly as it would read Cognito's JWKS in cognito mode.
- Add a tiny subcommand — `er-server --mint-dev-token --sub test-doc --org <uuid>` (or a
  `scripts/dev-token.sh`) — that signs a 24-hour token with the dev **private key**. CI and local
  `curl` call this to get a real, valid token.

The payoff: the **same middleware** you ship to production is exercised in every local run and CI
job — you're not testing a bypassed/stubbed auth path, you're testing the real one against a local
key. Only the key source differs.

### 6.2 Cognito mode

- The JWKS comes from the pool's `.well-known/jwks.json` URL (§3.2), fetched at boot and refreshed on
  unknown `kid` (§3.3).
- You do **not** hold a private key — Cognito mints tokens (the Swift app via Amplify, or the CLI via
  the `USER_PASSWORD_AUTH` flow in §9). Your server only verifies.
- The extra claim checks (`token_use == "access"`, `client_id`) are cognito-specific and switch on
  here.

The fact that both modes terminate in one identical validation function is the design goal: dev mode
is a faithful stand-in, not a different code path that could drift out of sync with production.

---

## 7. Tenancy data model + the `sub → clinician` resolution

### 7.1 The tables

Migration `000X_tenancy` adds `orgs` and `clinicians` (DDL in `phase4.md` §4, lines 191–204):

```sql
CREATE TABLE orgs (
    id         UUID PRIMARY KEY,
    name       TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE clinicians (
    id           UUID PRIMARY KEY,
    org_id       UUID NOT NULL REFERENCES orgs(id),
    cognito_sub  TEXT NOT NULL UNIQUE,    -- the JWT `sub` ← the join key
    display_name TEXT NOT NULL,
    role         TEXT NOT NULL DEFAULT 'physician',
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
```

The pivotal column is `clinicians.cognito_sub`: it's the **bridge from the token to your domain**. The
JWT proves "the caller is `sub = X`"; this table says "`sub = X` is clinician `id = …` in org
`org_id = …`." That's where authentication (the token's `sub`) becomes authorization (the row's
`org_id`).

**Migration ordering matters:** because Step 3's `events.org_id` (and the other tables) reference
orgs, `orgs`/`clinicians` should be migration **0001**, and Step 3's `events`/`snapshots` **0002**, so
the foreign keys resolve in order (Step 3 deep dive §5.3 flagged this choice — make it concrete now).

### 7.2 Why cache the lookup (moka / 5-min TTL)

Step 6 of the §4 flow maps `sub → clinicians row` on **every request**. Hitting Postgres for that on
every single API call is wasteful — the mapping changes almost never. So cache it in-process: the
guide suggests **moka** (a concurrent, TTL-aware in-memory cache) or a simple `Mutex<HashMap>` with
timestamps, **5-minute TTL**. The TTL is the staleness bound: if a clinician's org or role changes
(rare), the change is picked up within five minutes without a process restart. This is a pure
latency/load optimization layered on top of correctness — the cache is keyed by `sub` and returns the
same `AuthedClinician` the DB would.

---

## 8. The enforcement architecture — tenancy that can't be forgotten

This is the part a security reviewer cares about most. The mechanism has three pieces that together
make cross-tenant access *structurally* impossible, not merely *discouraged*.

### 8.1 Org comes from the token/clinician, never the request

The `org_id` used for scoping is the one resolved in §4 step 6 — from the verified token's `sub` via
the `clinicians` row. **No handler ever reads an org id from the URL, query string, or body.** A
client literally has no way to express "I want org B's data," because the only org the server will
ever use is the one bound to their own identity. (D9: "Every repository query is org-scoped by the
server; never trust client-supplied org.")

### 8.2 The per-request `PostgresRepository::for_org`

Recall from Step 3 (§5.5) that `PostgresRepository` is constructed *for one org* and every query it
runs includes `WHERE org_id = self.org_id`. Step 4 closes the loop: **for each request**, after the
middleware has produced `AuthedClinician`, you construct
`PostgresRepository::for_org(pool, authed.org_id)` and hand *that* to the handler. So the handler's
repository is physically incapable of seeing another org's rows — the filter is baked into the object
it was given.

### 8.3 Handlers never see a bare `PgPool` — encode it in `AppState`

Make the invariant explicit and self-documenting. The guide says to write it as a doc-comment on
`AppState`: *handlers never receive a `PgPool`; they receive a per-request
`PostgresRepository::for_org(pool, authed.org_id)` (and org-scoped helpers for the non-event tables).
There is no code path that queries without an org.* Today `AppState` holds only `config`
(`crates/er-server/src/state.rs:21`); Step 3 adds the `pool`; Step 4's discipline is that the pool is
**private plumbing** used only to build per-request org-scoped repositories, never exposed to a
handler directly. If a handler can't *get* an unscoped pool, it can't *write* an unscoped query.

Putting §8.1–8.3 together: identity → org (from DB) → `for_org(pool, org)` → handler. There is no
branch in that chain where a client-supplied value can redirect the org, and no handler that holds an
un-scoped database handle. That's "fail closed by construction."

---

## 9. Foundational concept: fail closed — 404, not 403

When org A requests a patient id that belongs to org B, what status should the server return? The
intuitive answer is **403 Forbidden** ("you're not allowed"). The guide insists on **404 Not Found**,
and the reasoning is a genuine security principle worth learning:

**403 leaks existence.** A 403 tells the caller "this resource *exists*, you just can't have it." A
404 says "there is no such resource" — *indistinguishable from a patient id that was never real*. For
medical data, the mere fact that "patient X has a record at hospital Y" is sensitive
(existence itself is information an attacker can harvest — enumerate ids, learn who's a patient
where). So you **don't confirm existence to someone not entitled to it**: cross-tenant access returns
the same 404 as a nonexistent id.

The elegant part: §8.2 gives you this **for free**. Because the request's repository is
`for_org(pool, org_A)`, a query for an org-B patient id simply returns *no rows* — the handler sees
"not found" and naturally responds 404, with no special "is this cross-tenant?" branch to write (or
forget). The safe behavior falls out of the org-scoped query. The Step 4 gate test (§11) seeds two
orgs and asserts exactly this: org-A token requesting an org-B patient → 404.

---

## 10. The external setup (🌐 Cognito sandbox) — what each step is for

Guide §4.3 walks a manual Cognito user-pool setup. Worth understanding *why* each toggle:

- **Sign-in: email; custom attribute `org_id` (string, immutable).** The immutable `org_id` attribute
  ties a Cognito user to a tenant at creation. "Immutable" matters: a user's org shouldn't be
  reassignable by editing an attribute (tenancy is not a profile preference). Even so, per §4 your
  server treats the `clinicians` row as authoritative — the attribute is convenience/seed data.
- **App client: *public client, no secret*; enable `ALLOW_USER_PASSWORD_AUTH`.** A "public client with
  no secret" is the right shape for native/CLI apps that can't safely keep a secret. `USER_PASSWORD_AUTH`
  lets the **CLI log in with username+password and no browser** (`aws cognito-idp initiate-auth …`),
  which is how Step 5's CLI-as-client obtains a token for `curl`/tests without a hosted login UI.
- **Create a test org row in your DB, then a test user with the attribute + a permanent password.** You
  seed both sides of the bridge: the Cognito user (which mints tokens with a `sub`) *and* the
  matching `clinicians` row (so your server can resolve that `sub` to an org). If you forget the DB
  row, a perfectly valid token will still 401 at §4 step 6 — a good thing to anticipate while
  debugging.

This is all replaced by Terraform in Step 8; here it's a 20-minute manual sandbox so you can develop
cognito mode against something real.

---

## 11. The gate (§4.4), explained — what each line proves

- **No/garbage token → 401; dev token → 200 on `GET /v1/me`.** Proves the middleware actually gates
  `/v1` (rejects the unauthenticated) and the dev-mode mint+validate loop works end to end. `/v1/me`
  is the natural first protected handler: it just echoes the `AuthedClinician` back, so it tests the
  *whole* pipeline with the simplest possible handler body.
- **Cognito access token (sandbox pool) → 200, correct clinician/org resolved.** Proves cognito mode:
  real JWKS fetch, real RS256 verification, `sub → clinician` resolution against your seeded row.
- **Cross-tenant test fails closed: org-A token requesting an org-B patient id → 404 (not 403).**
  Proves the §8/§9 enforcement: seed two orgs, confirm org isolation returns the existence-hiding 404.
  This is *the* acceptance test of Step 4 — if only one test survives, it's this one.

---

## 12. Suggested order of attack

1. **Migration first** (`0001_tenancy`): `orgs` + `clinicians`. Re-order Step 3's events migration to
   `0002` if needed so FKs resolve (§7.1). `sqlx migrate run`, then `cargo sqlx prepare` for any new
   queries.
2. **`Claims` + the pure validation function** (`jsonwebtoken` v9): given a token string + a key set +
   a mode, return `Result<Claims, AuthError>`. Pure and unit-testable with a locally-minted token —
   no axum, no DB yet. Get the §4 checks right here.
3. **Dev key infrastructure** (§6.1): generate the keypair, the static JWKS file, the
   `--mint-dev-token` subcommand. Now you can produce tokens to feed step 2's tests.
4. **`sub → clinician` resolver** (§7) with the cache, against Postgres. Unit/integration test it with
   a seeded org+clinician.
5. **The axum middleware + `AuthedClinician` extractor** (§5): wire steps 2+4 into a
   `from_fn_with_state` layer on a `/v1` router; insert into extensions; implement `FromRequestParts`.
6. **`GET /v1/me`** — the smallest protected handler — to satisfy the first gate line.
7. **Per-request `for_org` wiring** (§8) + a throwaway protected route that reads a patient, then the
   **cross-tenant 404 test** (§11). This proves the whole tenancy story before Step 5 adds real
   handlers.
8. **Cognito mode** (§6.2) + the sandbox pool (§10), last — it needs AWS and is the only part that
   can't run fully offline.

Steps 1–7 need **zero AWS**; only step 8 touches Cognito. That ordering keeps you in the fast,
offline loop as long as possible (the same philosophy as the dev/cognito split itself).

---

## 13. Pitfalls specific to *this* codebase

- **`er-server` has no HTTP client yet.** Cognito-mode JWKS fetch needs `reqwest` added to
  `crates/er-server/Cargo.toml` (workspace version exists). Dev mode doesn't (it reads a local file).
- **Don't gate `/healthz`.** Apply the auth layer to the `/v1` subrouter only
  (`routes.rs:6` currently has a single flat router) — the load balancer health check in Step 8 is
  unauthenticated by design (`phase4.md` §5: "GET /healthz (no auth)").
- **Resolve org from the DB, not the token claim.** `Claims.org_id` is `Option` for a reason
  (§4 note): Cognito access tokens may not carry `custom:org_id`. The `clinicians` row keyed by `sub`
  is the authority. Building `AuthedClinician.org_id` from the token claim will work in dev (you
  control the minting) and then surprise you in cognito mode.
- **401 vs 404 are different failures.** *Authentication* failure (bad/missing/expired token) is
  **401** at the middleware. *Tenancy* failure (valid clinician, wrong org's resource) is **404** at
  the handler/repo (§9). Don't collapse them.
- **Never put the failure reason in the response body.** Both 401 and 404 should be opaque to the
  caller; the real reason ("expired exp", "unknown kid", "cross-tenant patient") goes only to the
  logs/tracing span. Leaking *why* auth failed helps attackers. (This is also why Step 2's `ApiError`
  separates external message from internal detail — extend that here.)
- **A valid token can still 401 if the `clinicians` row is missing** (§10). When debugging "my token
  works but I get 401," check that you seeded the matching `clinicians.cognito_sub` row, not just the
  Cognito user.
- **Cache invalidation is a 5-minute window, by design.** If you change a clinician's org in the DB
  during testing, the in-process cache (§7.2) may serve the old org for up to the TTL. Restart the
  process or lower the TTL while developing if this bites.

---

*Once §11's gate is green, every `/v1` request arrives as a verified `AuthedClinician`, and every
database handle a handler can touch is already org-scoped — so Step 5 can build real CRUD/sync
handlers without writing a single tenancy check by hand. That is the entire purpose of Step 4:
authentication at the edge, tenancy by construction.*
