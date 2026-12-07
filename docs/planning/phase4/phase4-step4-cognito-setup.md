# Phase 4 — Step 4 S10: AWS Cognito Setup, Step by Step

*Companion to `phase4-step4-implementation-steps.md` (this expands S10 and §E5 into full
directions) and `phase4-step4-deep-dive.md` (§3.2–3.3 key distribution & rotation, §4 the
validation pipeline, §6.2 cognito mode, §7 the sub→clinician bridge). Design authority:
`phase4.md` D9. Everything through S9 was proven offline against the identical validator; this
document is the **single online step** of Step 4 — pointing that validator at a real AWS Cognito
user pool and proving a real Cognito-minted token reaches `GET /v1/me`.*

**The one-sentence goal:** create a sandbox Cognito user pool + app client + one test clinician,
wire their four values into the server's environment, and end with three observable facts:
a Cognito **access token** → `200` with your seeded clinician/org ids, the matching **ID token**
→ `401`, and your **dev token** → `401` — which together prove the production trust model works
and the dev/prod modes are cleanly separated.

**What you are building, in one paragraph (plain language):** Cognito is AWS's hosted identity
service. A **user pool** is a user directory that also mints tokens: it stores usernames and
(hashed) passwords, handles login, and signs a JWT for each successful login with a private key
that *only AWS holds*. Your server never sees a password and can never mint a token — it can only
**verify** them, using the pool's public keys, which Cognito publishes at a well-known HTTPS
address (the **JWKS URL** — JSON Web Key Set, literally a JSON file of public keys). An **app
client** is a named consumer of the pool (your CLI today, the iPhone app in Phase 5) identified
by a client id; tokens record which client they were minted for, and your validator checks it.
Each user gets a permanent random UUID called the **`sub`** (subject); that string is the bridge
into your `clinicians` table — the deep dive §7 design where a token proves *who* and the
database row decides *which org*. Nothing in your Rust code changes modes except where public
keys come from: a local file (dev) vs. this URL (cognito).

---

## Current state audit (what the repo has today, and the one blocker)

1. **🚨 BLOCKER — the issuer URL in `config.rs` is malformed.** Line 25:

   ```rust
   format!("https//cognito-idp.{region}.amazonaws.com/{pool_id}"),
   //            ^ missing the colon — "https//", not "https://"
   ```

   This one missing character breaks Cognito mode twice over. First, `jwks_url()` builds the JWKS
   fetch URL from `issuer()`, so `AppState::build` hands reqwest the string
   `https//cognito-idp…/.well-known/jwks.json` — not a valid URL — and the server **fails at
   boot**. Second, even if boot succeeded, `validate_token` requires the token's `iss` claim to
   equal `issuer()` exactly; real Cognito tokens carry `https://cognito-idp…`, which can never
   match a string missing its colon, so **every real token would be rejected**.

   Why the existing tests didn't catch it: the one Cognito-shaped unit test
   (`cognito_rejects_id_token` in `claims.rs`) mints its test token with
   `"iss": cognito.issuer()` — the *same broken string* the validator checks against. Both sides
   agree with each other, so the test passes while both are wrong. That is a classic
   self-consistency trap: a test that derives its expected value from the code under test can
   never catch a constant being wrong. C0 fixes the bug and pins the literal.

2. **The Rust half of S10 is already done.** `KeySet::from_url` (boot-time JWKS fetch) and
   `refresh` (re-fetch once on unknown `kid` — the key-rotation path from deep dive §3.3) are
   implemented in `auth/keys.rs`, and `AppState::build` already branches on
   `AuthConfig::Cognito` to call them (`state.rs:41-46`). `AuthError` has the needed
   `Fetch(reqwest::Error)` / `NotRefreshable` variants. **Nothing else in the server needs
   writing — this document is almost entirely AWS-side work.**

3. **The validator's exact demands** — the AWS resources you create must satisfy every row of
   this table, because each row is a hard check in `claims.rs` / `keys.rs` / `resolver.rs`:

   | The code checks | So the AWS side must |
   |---|---|
   | Signature via RS256 against a key found by the header's `kid` | Nothing to configure — Cognito user pools sign with RS256 and publish `kid`-labeled keys at the JWKS URL |
   | `iss` == `https://cognito-idp.{region}.amazonaws.com/{pool_id}` | `COGNITO_REGION` and `COGNITO_POOL_ID` env vars must exactly match the pool you create (after C0's fix) |
   | `token_use == "access"` | You must send the **AccessToken** from login, never the IdToken |
   | `client_id` claim == `COGNITO_CLIENT_ID` env var | The app client you create in C3 is the one you mint tokens from **and** the one in the env |
   | `exp` in the future (60 s leeway) | Tokens expire — 60 minutes by default (C3 sets it explicitly); re-mint when curl starts 401ing |
   | `sub` has a row in `clinicians.cognito_sub` | C5 fetches the user's `sub` UUID and C6 seeds it into Postgres — **the UUID, not the email** |

4. **All four base env vars are required in every mode.** `Config::from_env` reads `BIND_ADDR`,
   `DATABASE_URL`, `S3_ENDPOINT_URL`, `SQS_ENDPOINT_URL` unconditionally (`config.rs:51-54` use
   `var(...)?`, which errors if the variable is absent). So "boot in cognito mode" means: your
   existing root `.env` stays as-is, and you *add* the three Cognito variables — you can't run
   with only the Cognito ones. (Your root `.env.example` is also missing `DEV_JWKS_PATH` and the
   Cognito block; C7 patches it so the template stops lying.)

5. **AWS CLI v2 is already installed on this machine** (`aws-cli/2.22.22`). C1 only needs to
   confirm credentials and region.

---

## C0 — Fix the issuer, pin it with a test (do this before touching AWS)

**Where:** `crates/er-server/src/config.rs`.

**What it accomplishes:** Cognito mode can construct a valid HTTPS issuer/JWKS URL, and a unit
test guarantees the exact literal so the self-consistency trap from the audit can never recur.

**The fix** (one character):

```rust
// config.rs, in AuthConfig::issuer():
Self::Cognito { region, pool_id, .. } =>
    format!("https://cognito-idp.{region}.amazonaws.com/{pool_id}"),
//               ^^ colon restored
```

**The pin** (add to the existing `#[cfg(test)]` tests in `claims.rs`, or a small test module in
`config.rs`) — note the expected value is a **hand-written literal**, not derived from the code:

```rust
#[test]
fn cognito_issuer_matches_aws_format_exactly() {
    let cfg = AuthConfig::Cognito {
        region: "us-east-1".into(),
        pool_id: "us-east-1_ABC123def".into(),
        client_id: "irrelevant".into(),
    };
    // Literal on the right — if anyone "simplifies" the format string again, this fails.
    assert_eq!(cfg.issuer(), "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_ABC123def");
    assert_eq!(
        cfg.jwks_url().unwrap(),
        "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_ABC123def/.well-known/jwks.json"
    );
}
```

**Done when:** `cargo test -p er-server --lib` is green including the new test, and the whole
existing suite still passes (dev mode never used `issuer()`'s Cognito arm, so nothing else moves).

---

## C1 — AWS account, credentials, region

**What it accomplishes:** a terminal that can administer Cognito in the right region.

**Why it's needed:** everything below is `aws cognito-idp …` calls, which are signed API requests
— they need an identity with permission to manage Cognito. Region matters doubly here: a user
pool lives in exactly one region, and the region string is *baked into the issuer URL* your
validator checks — mismatch it and every token fails.

**Steps:**

1. **Account:** any AWS account works for this sandbox. Per `phase4.md`, everything lands in
   **us-east-1**; use it now so nothing needs re-learning at Step 8.

2. **An identity with Cognito admin rights.** For a personal dev account the simplest is an IAM
   user (or IAM Identity Center user) with the AWS-managed policy **`AmazonCognitoPowerUser`**
   attached — it grants full Cognito administration and nothing else. (An account-admin identity
   also works; least-privilege is the habit worth practicing before a hospital security review
   asks about it.) Create an **access key** for CLI use: IAM console → your user → *Security
   credentials* → *Create access key* → "Command Line Interface". You get an *access key id*
   (public, like a username) and a *secret access key* (shown once — treat like a password).

3. **Configure the CLI** (v2.22 is already installed):

   ```bash
   aws configure
   # AWS Access Key ID:     AKIA…            ← from step 2
   # AWS Secret Access Key: ****             ← from step 2
   # Default region name:   us-east-1        ← the pool's home
   # Default output format: json
   ```

   `aws configure` writes `~/.aws/credentials` (the keys) and `~/.aws/config` (region/format).
   Every later command reads them automatically — no flags needed.

4. **Verify** with the "who am I" call:

   ```bash
   aws sts get-caller-identity
   # → {"UserId": "…", "Account": "123456789012", "Arn": "arn:aws:iam::…:user/zach"}
   ```

   STS is AWS's token service; this call just echoes the identity your CLI is signing with. If it
   errors, credentials are wrong — fix that before anything else, because every failure below
   would be ambiguous otherwise.

**HIPAA note (now, not later):** this sandbox will hold only synthetic users — but sign the AWS
**BAA anyway** while you're in the console: AWS Artifact → Agreements → accept the Business
Associate Addendum. It's free, instant, self-service, and `phase4.md` R1 says to start it at
Step 0. A BAA is the contract that makes AWS legally responsible as a handler of PHI; having it
signed early means no compliance scramble the day real pilot data appears. Cognito is on AWS's
HIPAA-eligible services list, so this same BAA will cover it in production.

**Done when:** `get-caller-identity` prints your account, and `aws configure get region` prints
`us-east-1`.

---

## C2 — Create the user pool

**What it accomplishes:** the user directory + token mint. Its generated **pool id**
(`us-east-1_XXXXXXXXX`) becomes `COGNITO_POOL_ID` and the tail of the issuer URL.

**Why it's needed:** deep dive §6.2 — this is the production trust model. In dev mode *you* hold
the private key (`dev/keys/dev_private.pem`); from here, **AWS holds it and you never can**. Your
server's blast radius shrinks accordingly: a fully compromised server can verify tokens but
cannot forge one.

**The command** (one shot; every flag explained below):

```bash
POOL=$(aws cognito-idp create-user-pool \
  --pool-name er-note-dev \
  --username-attributes email \
  --auto-verified-attributes email \
  --mfa-configuration OFF \
  --policies 'PasswordPolicy={MinimumLength=12,RequireUppercase=true,RequireLowercase=true,RequireNumbers=true,RequireSymbols=false}' \
  --schema Name=org_id,AttributeDataType=String,Mutable=false \
  --user-pool-tags Project=er-note,Env=dev \
  --query 'UserPool.Id' --output text)
echo "$POOL"     # → us-east-1_XXXXXXXXX   ← save this; it's COGNITO_POOL_ID
```

- `--pool-name er-note-dev` — display name only, but the `-dev` suffix matters: Terraform will
  create the real pools at Step 8, and an unambiguous name is what saves this one from being
  mistaken for production later.
- `--username-attributes email` — users sign in with an email address instead of a separate
  username (the guide §4.3 decision, and what clinicians will expect on the iPhone).
- `--auto-verified-attributes email` — tells Cognito email is the verifiable contact attribute.
  Our sandbox users get `email_verified` set manually in C5, so no real email is ever sent.
- `--mfa-configuration OFF` — for the *sandbox*. The plan (`phase4.md` §6) ships the pilot with
  MFA **optional-on**; that's a Terraform setting at Step 8. Leaving it off here keeps token
  minting scriptable (MFA would inject an interactive challenge into `initiate-auth`).
- `--policies 'PasswordPolicy={…}'` — the shorthand syntax AWS CLI uses for nested structures:
  `Key={SubKey=value,…}`. 12+ chars with upper/lower/digits is a sane floor; symbols off keeps
  the sandbox password shell-quoting painless.
- `--schema Name=org_id,AttributeDataType=String,Mutable=false` — declares a **custom
  attribute**, which Cognito exposes as `custom:org_id` (the prefix is automatic — this is why
  `Claims` has `#[serde(rename = "custom:org_id")]`). `Mutable=false` means it can never change
  after being set on a user: tenancy is not a profile preference. Two honest caveats, both
  already reflected in your code: (a) Cognito **access tokens do not carry custom attributes**
  (only ID tokens do), and (b) your resolver treats the `clinicians` row as the sole authority
  anyway — which is exactly why `Claims.org_id` is `Option` and documented "never authoritative."
  We declare it because D9 planned it, it costs nothing, and custom attributes can never be
  *removed* once users exist — but nothing in Step 4 reads it.
- `--user-pool-tags` — labels for the AWS bill and for finding strays later.
- `--query 'UserPool.Id' --output text` — `--query` is **JMESPath**, a small expression language
  for plucking values out of AWS's JSON responses (`UserPool.Id` = "the `Id` field inside the
  `UserPool` object"); `--output text` prints it bare instead of quoted JSON, so it lands cleanly
  in the shell variable.

**Console alternative:** Cognito → *User pools* → *Create user pool* → sign-in by **Email** →
password policy as above → MFA off → self-registration **off** → skip email config (default
Cognito-sent email) → name `er-note-dev`. The wizard also creates an app client — if you go this
route, still read C3 to make sure its settings match (no secret, `USER_PASSWORD_AUTH` enabled),
because the wizard's defaults don't.

**Done when:** `echo $POOL` prints a `us-east-1_…` id, and
`aws cognito-idp describe-user-pool --user-pool-id "$POOL" --query 'UserPool.Name'` returns
`"er-note-dev"`.

---

## C3 — Create the app client

**What it accomplishes:** the client id (`COGNITO_CLIENT_ID`) that tokens are minted under — and
the value your validator compares against the token's `client_id` claim (the confused-deputy
check from deep dive §4: a token minted for *some other* app registered against the same pool is
not a credential for *your* API).

```bash
CLIENT=$(aws cognito-idp create-user-pool-client \
  --user-pool-id "$POOL" \
  --client-name er-note-cli \
  --no-generate-secret \
  --explicit-auth-flows ALLOW_USER_PASSWORD_AUTH ALLOW_USER_SRP_AUTH ALLOW_REFRESH_TOKEN_AUTH \
  --access-token-validity 60 --id-token-validity 60 --refresh-token-validity 30 \
  --token-validity-units AccessToken=minutes,IdToken=minutes,RefreshToken=days \
  --query 'UserPoolClient.ClientId' --output text)
echo "$CLIENT"    # → 26-char string   ← save this; it's COGNITO_CLIENT_ID
```

- `--no-generate-secret` — **the important one.** App clients can have a secret (a password for
  the *app itself*), but a secret only makes sense for confidential backends. Your consumers are
  a CLI on a laptop and, in Phase 5, an iOS binary — and anything shipped inside an app binary is
  extractable, the exact reasoning that keeps the Anthropic key off the phone (`phase4.md` §0).
  So this is a **public client**: no secret, and security rests entirely on user credentials +
  short-lived tokens. (If a secret exists, every `initiate-auth` call must also send a computed
  HMAC — needless pain for zero gain here.)
- `--explicit-auth-flows` — which login *protocols* this client may use. Flows not listed are
  refused. `ALLOW_USER_PASSWORD_AUTH` sends the password to Cognito over TLS — simplest possible
  scripting, which is why the sandbox uses it. `ALLOW_USER_SRP_AUTH` is the challenge-response
  protocol where the password never crosses the wire (Amplify's default — listed now so the
  Phase 5 Swift client needs no pool change). `ALLOW_REFRESH_TOKEN_AUTH` lets a client trade a
  refresh token for fresh access tokens without re-entering the password.
- `--access-token-validity 60 … --token-validity-units …` — token lifetimes, explicitly: access
  and ID tokens live 60 **minutes**, the refresh token 30 **days**. These are the defaults, but
  stating them makes them a decision: 60 minutes is the window a stolen access token works, and
  30 days is roughly "log in about once a month per device" — both fine for a pilot, both
  revisited with hospital security at the enterprise tier.

**The three tokens a login returns, in plain words** (you'll see all three in C8):

| Token | What it is | Your server's stance |
|---|---|---|
| **Access token** | The credential — "this bearer may call APIs as `sub` X" (`token_use: "access"`) | The **only** one accepted (`claims.rs:42`) |
| **ID token** | A profile card *for the client app* — name/email claims for rendering a UI (`token_use: "id"`) | Rejected with 401 `WrongTokenUse` — an identity statement is not an API credential |
| **Refresh token** | Long-lived, exchangeable for new access tokens | Never sent to your server at all; the client uses it against Cognito |

**Done when:** `echo $CLIENT` prints an id, and
`aws cognito-idp describe-user-pool-client --user-pool-id "$POOL" --client-id "$CLIENT" --query 'UserPoolClient.ExplicitAuthFlows'`
lists all three flows.

---

## C4 — Look at the pool's public keys (connect the dots to `keys.rs`)

**What it accomplishes:** you see, with your own eyes, the JWKS document your server will fetch
at boot — and why the `kid`-refresh logic exists.

```bash
curl -s "https://cognito-idp.us-east-2.amazonaws.com/$POOL/.well-known/jwks.json" | jq .
```

`/.well-known/` is a web convention for machine-readable metadata at a predictable path — the
same convention `jwks_url()` builds. The response is a JSON object with a `keys` array; each
entry is one RSA public key as a **JWK** (JSON Web Key): `kty: "RSA"` (key type), `alg: "RS256"`,
`use: "sig"` (for signatures), the `n`/`e` fields (the public key's two numbers, base64url), and
a **`kid`** — the key id that token headers reference. This is the hosted twin of your
`dev/keys/jwks.json`, and `KeySet::from_url` deserializes it into the *identical*
`jsonwebtoken::jwk::JwkSet` type — the whole reason dev and cognito modes share one validator.

Notice there are **two** keys. Cognito keeps a spare so it can rotate signing keys without an
outage; when it someday signs with a `kid` your boot-time copy hasn't seen, `key_for`'s
refresh-on-miss (`keys.rs:43-48`) re-fetches once and finds it — deep dive §3.3, now pointed at
real infrastructure.

**Done when:** the curl returns two RSA keys and `jq '.keys[].kid'` prints two ids.

---

## C5 — Create the sandbox clinician and capture their `sub`

**What it accomplishes:** one test user with a permanent password, and the **`sub` UUID** — the
single string that ties a Cognito login to a `clinicians` row.

```bash
ORG_UUID=00000000-0000-0000-0000-000000000001     # the E4 dev org you already seed
PW='CorrectHorse-Battery9-Staple'                  # meets the C2 policy; sandbox-only

aws cognito-idp admin-create-user \
  --user-pool-id "$POOL" \
  --username drjoey@example.com \
  --user-attributes Name=email,Value=drjoey@example.com \
                    Name=email_verified,Value=true \
                    Name=custom:org_id,Value=$ORG_UUID \
  --message-action SUPPRESS

aws cognito-idp admin-set-user-password \
  --user-pool-id "$POOL" --username drjoey@example.com \
  --password "$PW" --permanent

SUB=$(aws cognito-idp admin-get-user \
  --user-pool-id "$POOL" --username drjoey@example.com \
  --query 'UserAttributes[?Name==`sub`].Value | [0]' --output text)
echo "$SUB"     # → a UUID like 91b2c3d4-…   ← THIS goes in clinicians.cognito_sub
```

- `admin-create-user` — the administrator-side way to create a user (no self-signup, no email
  round-trip; self-registration stays off — clinicians get provisioned, they don't sign up).
  `--message-action SUPPRESS` skips the invite email entirely — right for a fake address, and it
  also skips the temporary-password flow.
- `Name=email_verified,Value=true` — marks the address verified without sending anything.
- `admin-set-user-password --permanent` — **the flag that keeps C8 scriptable.** Without
  `--permanent`, the user sits in a `FORCE_CHANGE_PASSWORD` state, and login returns a
  "new password required" *challenge* instead of tokens (the classic first-run stumble — see the
  troubleshooting table).
- The `--query` deserves unpacking, because it's the least-obvious JMESPath in this document:
  `UserAttributes[?Name==`sub`].Value | [0]` reads as "in the `UserAttributes` array, keep
  entries whose `Name` equals the literal string `sub` (JMESPath quotes literals with
  **backticks**), take their `Value`s, then `| [0]` takes the first of the resulting list." The
  result: the sub, bare.

**The trap this step exists to defuse** (S10's "one trap to anticipate," now with the mechanism):
your resolver runs `SELECT id, org_id FROM clinicians WHERE cognito_sub = $1` with the token's
`sub`. Cognito's `sub` is this generated UUID — **not** the email you type at login. Seed the
email and every login "works" (valid token!) yet every request 401s with `UnknownClinician` in
the logs — the "my token works but I still get 401" pitfall from deep dive §13, and the reason
`$SUB` is captured into a variable instead of retyped.

**HIPAA note:** synthetic identities only in this pool — `drjoey@example.com`, never a real
person's details, until BAAs and pilot onboarding say otherwise. (Clinician emails are workforce
data rather than patient PHI, but the discipline of "nothing real in the sandbox" is free and
removes all doubt.)

**Done when:** `echo $SUB` prints a UUID, and
`aws cognito-idp admin-get-user --user-pool-id "$POOL" --username drjoey@example.com --query 'UserStatus'`
prints `"CONFIRMED"` (not `"FORCE_CHANGE_PASSWORD"`).

---

## C6 — Seed the `clinicians` bridge row

**What it accomplishes:** the database half of the identity chain — the row that turns "verified
`sub` `$SUB`" into `AuthedClinician { clinician_id, org_id }` (deep dive §7: authentication
becomes authorization *here*, and org comes from this row, never the token).

```bash
# Postgres from docker-compose (note host port 5433 — the E1 port trap):
export DATABASE_URL='postgres://postgres:dev@localhost:5433/ernote'

psql "$DATABASE_URL" <<SQL
INSERT INTO orgs (id, name) VALUES
  ('$ORG_UUID', 'Dev General Hospital')
  ON CONFLICT DO NOTHING;
INSERT INTO clinicians (id, org_id, cognito_sub, display_name) VALUES
  ('00000000-0000-0000-0000-000000000003', '$ORG_UUID', '$SUB', 'Dr. Joey (cognito sandbox)')
  ON CONFLICT DO NOTHING;
SQL
```

Same shape as the E4 dev seed, two differences worth noticing: the heredoc marker is `SQL`
*without* quotes so the shell substitutes `$ORG_UUID`/`$SUB` before psql sees it (E4 used
`<<'SQL'`, quoted, precisely to *prevent* substitution — both are correct for their purpose);
and the clinician id `…0003` keeps the dev-mode `test-doc` row (`…0002`) untouched, so dev and
cognito modes coexist in one database. `ON CONFLICT DO NOTHING` makes the script re-runnable —
worth folding into `scripts/seed-dev.sh` alongside the E4 rows, since every
`sqlx database reset` wipes it.

**Done when:** `psql "$DATABASE_URL" -c "SELECT display_name, org_id FROM clinicians WHERE cognito_sub = '$SUB';"`
returns exactly one row with your org UUID.

---

## C7 — Point the server at the pool and boot it

**What it accomplishes:** `AUTH_MODE=cognito` boots clean, which itself proves half the
integration: `AppState::build` fetched and parsed the pool's real JWKS over the network before
binding the port (the fail-fast boot from S5 — a wrong pool id or region dies *here*, loudly,
not silently on the first request).

**Steps:**

1. Add the Cognito block to your root `.env` (dotenvy reads it from the directory you run in —
   repo root for `cargo run -p er-server`). Keep the existing four base vars; they're required in
   every mode (audit #4):

   ```bash
   # .env — existing lines stay; add:
   COGNITO_REGION=us-east-2
   COGNITO_POOL_ID=us-east-2_XXXXXXXXX      # $POOL from C2
   COGNITO_CLIENT_ID=xxxxxxxxxxxxxxxxxxxxxxxxxx   # $CLIENT from C3
   # AUTH_MODE stays dev for daily work; override per-run to test cognito (next step)
   ```

   While you're in there, patch `.env.example` to stop lying by omission — add
   `DEV_JWKS_PATH=dev/keys/jwks.json` and the three commented-out Cognito lines (the S2 outline
   in the implementation-steps doc shows the exact block).

2. Boot in cognito mode by overriding just the mode (a `VAR=value command` prefix sets an
   environment variable for that one process — and beats editing `.env` back and forth):

   ```bash
   docker compose up -d postgres
   AUTH_MODE=cognito cargo run -p er-server
   ```

3. Read the boot as a test. Success = the normal startup, silently — which means the JWKS URL
   resolved, returned 200, and parsed as a `JwkSet`. Failure modes, each caught at boot by
   design: C0 unfixed → URL parse error; wrong `COGNITO_POOL_ID`/region → the JWKS fetch 404s
   → `error_for_status()` bubbles up through `KeySet::from_url`.

**Done when:** the server is listening, and `curl -s localhost:8080/healthz` returns
`{"status":"ok"}` (the open route needs no token — unchanged from S8).

---

## C8 — Mint real tokens and run the gate

**What it accomplishes:** gate line 2 of the Step 4 checklist (guide §4.4) plus S10's
"Done when" — the full positive proof and the negative proofs that show each check doing its job.
The complete path under test is:

```text
email + password → Cognito issues JWTs → access token reaches /v1/me
  → signature/issuer/expiry/token_use/client_id validation
  → token sub is resolved through clinicians.cognito_sub
  → clinician_id and org_id come back from Postgres
```

### C8.1 — Keep the server running in Cognito mode (terminal 1)

From the repository root, start the server exactly as in C7 and leave this terminal open. The
`RUST_LOG` setting makes the reason for every rejected request visible here while the HTTP caller
still receives only an opaque `401`:

```bash
cd /home/zach/code-personal/projects/er-note-app
AUTH_MODE=cognito RUST_LOG=er_server=debug,info cargo run -p er-server
```

### C8.2 — Restore and verify the shell variables (terminal 2)

Shell variables from C2–C6 disappear when a terminal closes. Reconstruct them instead of assuming
they are still populated. Set `REGION` to the region prefix of the pool created in C2 (`us-east-2`
for the current sandbox):

```bash
cd /home/zach/code-personal/projects/er-note-app
export AWS_PAGER=""

REGION=us-east-2
PW='CorrectHorse-Battery9-Staple'

POOL=$(aws cognito-idp list-user-pools \
  --region "$REGION" \
  --max-results 60 \
  --query "UserPools[?Name=='er-note-dev'] | [0].Id" \
  --output text)

CLIENT=$(aws cognito-idp list-user-pool-clients \
  --region "$REGION" \
  --user-pool-id "$POOL" \
  --max-results 60 \
  --query "UserPoolClients[?ClientName=='er-note-cli'] | [0].ClientId" \
  --output text)

SUB=$(aws cognito-idp admin-get-user \
  --region "$REGION" \
  --user-pool-id "$POOL" \
  --username drjoey@example.com \
  --query 'UserAttributes[?Name==`sub`].Value | [0]' \
  --output text)

echo "POOL=[$POOL]"
echo "CLIENT=[$CLIENT]"
echo "SUB=[$SUB]"
```

All three bracketed values must be nonempty and must not say `None`. `POOL` must begin with the
same value as `REGION` (for example, `us-east-2_…`). Also confirm that `.env` contains this exact
client id under `COGNITO_CLIENT_ID`; C7 can boot with a wrong client id because that value is not
checked until a token arrives.

### C8.3 — Confirm the Postgres identity bridge before logging in

Cognito can authenticate a user whose `sub` has no matching clinician row, but this server will
correctly reject that user as an unknown clinician. Check the C6 row first:

```bash
export DATABASE_URL='postgres://postgres:dev@localhost:5433/ernote'

psql "$DATABASE_URL" -c \
  "SELECT id, org_id, cognito_sub, display_name
   FROM clinicians
   WHERE cognito_sub = '$SUB';"
```

This must return exactly one row with clinician id `…0003` and organization id `…0001`. Zero rows
means C6 did not complete (or the user was recreated and received a new `sub`); repair the C6 row
before continuing.

### C8.4 — Log in and mint the tokens

This is the same password-authentication API the iPhone client will use in Phase 5. The public
client created in C3 has no client secret. `initiate-auth` sends the sandbox user's credentials to
Cognito, which returns an access token, ID token, and refresh token:

```bash
LOGIN_JSON=$(aws cognito-idp initiate-auth \
  --region "$REGION" \
  --auth-flow USER_PASSWORD_AUTH \
  --client-id "$CLIENT" \
  --auth-parameters "USERNAME=drjoey@example.com,PASSWORD=$PW")
```

Check that login succeeded without printing the credentials themselves:

```bash
echo "$LOGIN_JSON" | jq '{
  challenge: .ChallengeName,
  authenticated: (.AuthenticationResult != null),
  expires_in: .AuthenticationResult.ExpiresIn,
  token_type: .AuthenticationResult.TokenType
}'
```

Expected: `challenge` is `null`, `authenticated` is `true`, `expires_in` is `3600`, and
`token_type` is `Bearer`. A `NEW_PASSWORD_REQUIRED` challenge means C5's
`admin-set-user-password --permanent` command did not complete.

Extract the two tokens needed by the gate and verify only their lengths. Do not print or paste the
complete values elsewhere; they are temporary bearer credentials:

```bash
ACCESS=$(echo "$LOGIN_JSON" | jq -r '.AuthenticationResult.AccessToken // empty')
IDTOK=$(echo "$LOGIN_JSON" | jq -r '.AuthenticationResult.IdToken // empty')

echo "Access token length: ${#ACCESS}"
echo "ID token length: ${#IDTOK}"
```

Both lengths must be much greater than zero.

### C8.5 — Decode the access-token payload locally

This command only makes the claims readable; it does **not** validate the signature. The server
performs the real cryptographic validation:

```bash
echo "$ACCESS" | cut -d. -f2 | tr '_-' '/+' | base64 -d 2>/dev/null | jq .
```

Look for these values:

```json
{
  "sub": "the same UUID printed as SUB above",
  "iss": "https://cognito-idp.us-east-2.amazonaws.com/us-east-2_…",
  "token_use": "access",
  "client_id": "the same value printed as CLIENT above",
  "exp": 1234567890
}
```

Every field the validator checks is now visible: `iss` identifies the trusted pool, `token_use`
distinguishes an API credential from an ID token, `client_id` binds the token to this application,
`exp` limits its lifetime, and `sub` is the identity resolved through Postgres. The access token
normally has no `custom:org_id`, and the server would not trust that claim as the source of tenancy
anyway—the `clinicians` row is authoritative.

### C8.6 — Run the five gate checks

**1. Real Cognito access token → `200` and the database-backed identity:**

```bash
curl -sS -w '\nHTTP %{http_code}\n' \
  -H "Authorization: Bearer $ACCESS" \
  localhost:8080/v1/me
```

Expected:

```text
{"clinician_id":"00000000-0000-0000-0000-000000000003","org_id":"00000000-0000-0000-0000-000000000001"}
HTTP 200
```

This is the full positive proof: Cognito authentication, JWT validation, and `sub`-to-clinician
resolution all worked.

**2. Cognito ID token → `401`:**

```bash
curl -sS -o /dev/null -w '%{http_code}\n' \
  -H "Authorization: Bearer $IDTOK" \
  localhost:8080/v1/me
```

The ID token has a valid Cognito signature but `token_use: "id"`, so the server rejects it with
`WrongTokenUse`. An identity/profile card is not an API credential.

**3. Locally signed dev token while the server trusts Cognito → `401`:**

```bash
curl -sS -o /dev/null -w '%{http_code}\n' \
  -H "Authorization: Bearer $(./scripts/dev-token.sh)" \
  localhost:8080/v1/me
```

The token's `kid` is `dev-key-1`, which is absent from Cognito's JWKS. `KeySet` refreshes the
Cognito keys once, still cannot find that key, and rejects the token with `UnknownKid`.

**4. No token on a protected route → `401`:**

```bash
curl -sS -o /dev/null -w '%{http_code}\n' localhost:8080/v1/me
```

**5. No token on the public health route → `200`:**

```bash
curl -sS -o /dev/null -w '%{http_code}\n' localhost:8080/healthz
```

Watch the rejection reasons in terminal 1. The middleware intentionally leaves the `401` response
body empty, so the server log—not the caller—is the debugging oracle.

**Make it repeatable** — create `scripts/cognito-token.sh`, the Cognito twin of `dev-token.sh`, so
Step 5's curls can use either mode. The script expects `COGNITO_REGION`, `CLIENT`, and `PW` to be
exported:

```bash
#!/usr/bin/env bash
set -euo pipefail
: "${COGNITO_REGION:?export COGNITO_REGION (for example, us-east-2)}"
: "${CLIENT:?export CLIENT with the C3 app client id}"
: "${PW:?export PW with the C5 sandbox password}"

aws cognito-idp initiate-auth \
  --region "$COGNITO_REGION" \
  --auth-flow USER_PASSWORD_AUTH \
  --client-id "$CLIENT" \
  --auth-parameters "USERNAME=${1:-drjoey@example.com},PASSWORD=$PW" \
  --query 'AuthenticationResult.AccessToken' --output text
```

After creating that file:

```bash
chmod +x scripts/cognito-token.sh
export COGNITO_REGION="$REGION"
export CLIENT PW
ACCESS=$(./scripts/cognito-token.sh)
```

**Done when:** the five results are access token `200`, ID token `401`, dev token `401`, missing
token `401`, and health check `200`. That closes S10 and, with S9's tests, all three gate lines of
Step 4—the step is complete.

---

## Troubleshooting: symptom → cause

The server log is the oracle for every 401 (run with `RUST_LOG=er_server=debug,info` if you're
not seeing the `auth rejected` warnings) — the body never explains, by design.

| Symptom | Cause → fix |
|---|---|
| Server dies at boot with a URL/parse error | C0 not applied, or `builder error` from the malformed `https//` string |
| Boot dies with an HTTP 404 on the JWKS fetch | `COGNITO_POOL_ID` or `COGNITO_REGION` doesn't match the real pool — re-check against `echo $POOL` |
| `initiate-auth` → `InvalidParameterException: USER_PASSWORD_AUTH flow not enabled` | App client missing the flow → re-check C3's `--explicit-auth-flows` (console-wizard clients often lack it) |
| `initiate-auth` → `NotAuthorizedException: Incorrect username or password` | Typo'd `$PW`, or you're pointing at a different pool/client than the user lives in |
| `initiate-auth` returns a `ChallengeName: NEW_PASSWORD_REQUIRED` instead of tokens | `admin-set-user-password` ran without `--permanent` → re-run it with the flag |
| `initiate-auth` → `ResourceNotFoundException` | Region mismatch — the CLI call went to a region where `$CLIENT` doesn't exist (`aws configure get region`) |
| Valid-looking token, `/v1/me` → 401, log says `UnknownClinician` | The C5/C6 trap: `clinicians.cognito_sub` holds the email (or nothing) instead of `$SUB` — reseed with the UUID |
| Valid token, 401, log says `token_use is not 'access'` | You sent the IdToken — use `AuthenticationResult.AccessToken` |
| Valid token, 401, log says `client_id mismatch` | Token minted from a different app client than `COGNITO_CLIENT_ID` in `.env` (easy after creating a second client) |
| Everything worked an hour ago, now 401, log shows an expired-signature JWT error | Access tokens live 60 minutes (C3) — mint a fresh one (`scripts/cognito-token.sh`) |
| Edited the `clinicians` row but the server answers with stale ids | The resolver's 5-minute moka cache (S6) — restart the server or wait out the TTL |

---

## Costs, security posture, teardown, and the Terraform hand-off

**Cost: $0.** Cognito's free tier covers 10,000 monthly active users on the Essentials tier —
this sandbox has one, and the pilot's ten clinicians stay far inside it (`phase4.md` §6 budgets
Cognito at $0 up to 50k MAU on its terms). The paid add-ons (threat protection / advanced
security) are enterprise-tier concerns; don't enable them here.

**Security posture recap, mapped to the Step 4 doctrine:** the private key now lives where no
server compromise can reach it (deep dive §6.2); tokens are short-lived; the app client is
public *by design* (C3); `sub` is the only claim treated as identity, and the org still comes
from your database row (deep dive §7) — Cognito changed *who mints*, not *who decides tenancy*.
MFA and hospital SSO federation (SAML/OIDC) are Cognito settings the pilot/enterprise tiers turn
on later without touching your Rust code — that optionality is what D9 bought.

**Keep the sandbox disposable.** Nothing here is precious: no Terraform state references it, no
real users live in it. When Step 8's Terraform creates the managed pools (staging + prod), tear
this one down so there's exactly one source of truth:

```bash
# If deletion protection was ever enabled (console-created pools default to it):
aws cognito-idp update-user-pool --user-pool-id "$POOL" --deletion-protection INACTIVE
# Delete the pool (removes its app clients and users with it):
aws cognito-idp delete-user-pool --user-pool-id "$POOL"
```

**What Step 8 inherits from this exercise:** every value you hand-created maps to one Terraform
resource — `aws_cognito_user_pool` (C2), `aws_cognito_user_pool_client` (C3) — and the server
config contract (`AUTH_MODE=cognito` + three env vars) is already exactly what ECS task
definitions will inject. You'll have done by hand, once, precisely what the IaC then does
forever — which is the right order to learn it in, and the reason S10 said "don't polish it."

---

*End of the Cognito setup guide. With C8's five curls green, Step 4's contract holds under
production-grade tokens: Cognito authenticates, your database authorizes, and both failure modes
stay opaque to callers. Next: Phase 4 Step 5 (`phase4-step5-implementation-steps.md`) — the
protected surface behind this gate — where `scripts/cognito-token.sh` drops into every curl and
`ER_TOKEN` exactly where the dev token does.*
