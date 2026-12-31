# AWS setup and shift checklist for Dr. Joey

Updated **2026-12-30** for the Phase 4 cloud stack and the Phase 5 shift plan.
Start at step 1. Check a box only after observing the result in the intended
environment. **This is an operating procedure. Live acceptance is still open.**

| Milestone | What you can do next | Where to stop |
|---|---|---|
| [1–4. Prepare](#1-start-the-shift-approval-record) | Verify access, cost, DNS, GitHub and the existing Terraform backend | Before paying for the application stack |
| [5–9. Build staging](#5-create-the-closed-staging-foundation) | Create the durable resources, seed private PostgreSQL, onboard synthetic users and protect deployment | Before admitting traffic |
| [10–12. Accept staging](#10-open-only-the-test-path-and-deploy) | Deploy, exercise real providers, rehearse failures and measure recovery, load and cost | Synthetic data only, including on a phone |
| [13–14. Prepare and accept production](#13-close-the-production-engineering-gaps) | Complete the missing production work, then verify the promoted release using synthetic cases | **Blocked in this revision** |
| [15–16. Rehearse and decide](#15-run-the-shadow-shift-with-dr-joey) | Rehearse on Joey's iPhone and Watch, then hold the separate Real-Shift Gate after Phase 6 | No actual patient use without written clearance |

**Resume a task** · [Operator session](#2-set-up-one-trusted-staging-session) ·
[Prerequisites](#3-verify-costs-dns-providers-and-github-before-provisioning) ·
[State and IAM](#4-reuse-the-state-backend-and-establish-github-trust) ·
[Image](#6-publish-the-first-image-and-set-the-provider-key) ·
[Database](#7-bootstrap-the-four-db-logins-then-migrate) ·
[Users](#8-provision-synthetic-users-and-the-spoken-fixture) ·
[GitHub variables](#9-create-restricted-ci-roles-and-set-github-variables) ·
[Failed release](#if-a-deployment-fails-or-is-interrupted) ·
[Drills](#11-prove-staging-works-and-can-recover) ·
[Load](#12-measure-load-and-cost-then-sign-off-staging) ·
[Production setup](#14-provision-and-accept-production-after-approval) ·
[Shift decision](#16-make-and-document-the-real-shift-decision)

**Keep staging synthetic permanently.** Use invented cases, consented test speech and
test identities. Even a microphone running in the background in a treatment area
can capture real conversations. Deepgram receives the recording before text
de-identification. Run rehearsals in a controlled space. Never send patient
material to a smoke test, a support ticket or this repository.

The [October audit](step8-audit-2026-10-14.md) reported a working **state bootstrap**,
an unresolved domain and a successful administrator Bedrock request. The application,
the worker's own provider access and the hospital network all need separate proof.
If you are resuming, compare actual state, accepted release and open incidents first.
Skip creation steps for resources already verified. Never restart a password
rotation, re-create a pool or replay a migration just because a box is blank.

**Plan for three staging dependencies before spending.** The smoke jobs need
approved network access (step 3). Private database checks need a diagnostic
task and a reporting path (step 11). The measured cost and full load tests
need changes to rate configuration, polling and token refresh (step 12).
You can run the initial synthetic release while preparing those last tests.

## 1. Start the shift approval record

**Why now.** Hospital, provider and distribution approvals can take longer than the
AWS build. Start them while you prepare synthetic staging. Keep a restricted copy
of this table. For every line add a named owner, due date, reviewer, decision,
scope, expiration and evidence link. Example entry — `Hospital Wi-Fi | IT lead |
2027-01-12 | pending | ticket NET-042`. Example dates and figures here are illustrative.

| Check | Who to involve and what to obtain |
|---|---|
| [ ] Pilot scope | Ask Joey for the hospital, longest shift, scheduled hours, expected patient count and his actual phone, Watch and OS versions. Identify a private rehearsal space and an Epic training destination. |
| [ ] Clinical and legal | Have the hospital and counsel approve the pilot, applicable BAA/DUA, recording notice, consent script, handling of bystanders, refusals and withdrawal. Rehearse decline → stop ambient capture → permitted private solo dictation or normal documentation. |
| [ ] AWS and vendors | In AWS Artifact → Agreements, verify the applicable executed BAA covers the **production account**. Retain signature/scope evidence. Review each service, Bedrock model, processing Region and retention term. Obtain the Deepgram BAA, approved project/tier and evidence of its no-retention settings. Review all other processors. |
| [ ] Security and privacy | Document the risk analysis, patient assignment, minimum access, emergency access, MFA, session and revocation rules, audit review/export, local deletion, transcript compaction, audio versions, notes, logs, backups, incident reporting and legal holds. Assign retention periods and owners to each store. |
| [ ] Hospital IT | Get written BYOD/managed-device, distribution, network, inspection, cellular and clipboard decisions. Test the API, Cognito and **direct S3 uploads** separately using [hospital network paths](hospital-network-paths.md). |
| [ ] Operations | Name primary and backup responders for deployment, database recovery, privacy/security and clinical escalation. Agree on recovery point/time objectives, lost-device actions, downtime workflow and how Joey reaches Zach during the shift. Test the contact path. |
| [ ] Distribution and sign-off | Start Apple organization enrollment, signing and TestFlight access. Name separate privacy, security, legal, clinical and production release approvers. Record approvals against a specific build, site, date range and data flow. |

Use the [deployment contract](deployment-contract.md), [Phase 5 requirements](../planning/phase5/phase5.md),
[HHS cloud guidance](https://www.hhs.gov/hipaa/for-professionals/special-topics/health-information-technology/cloud-computing/index.html)
and [AWS eligible services list](https://aws.amazon.com/compliance/hipaa-eligible-services-reference/)
for the review. Service eligibility alone cannot establish approval for this deployment.

For technical checks, fill the [Step 8 evidence record](step8-verification.md),
[Step 9 checklist](step9-security-checklist.md) and [Step 10 acceptance list](../planning/phase4/phase4-step10-implementation.md).
Keep only sanitized references in Git. For example, record `UTC | environment |
source SHA | digest | manifest version | test | expected | observed | owner |
restricted evidence ID | pass/fail`. Never attach raw plans, state, task responses,
credentials, signed URLs, recordings, JWTs, query bodies or note text.

## 2. Set up one trusted staging session

1. [ ] Use a clean checkout of reviewed `master` on a private, encrypted workstation.
   Use **Bash 5** from the repository root for the shell blocks below. Run one block
   at a time and **stop on any unexpected result**. Keep this session open.
   For the image build use a trusted Linux x86_64 host with Docker BuildKit,
   GNU `timeout` and the same reviewed checkout. The simplest path is to run
   all cloud steps on that host and use the Mac for Xcode. The pinned installer
   is Linux-only. See [local CI setup](ci-verification.md) for prerequisites.

2. [ ] Install AWS CLI v2, Git, GitHub CLI, Terraform from [the version file](../../.terraform-version),
   Python 3.12+, jq, curl, OpenSSL, dig, Docker and the repository Rust toolchain.
   Later you will need k6 and a private PostgreSQL reporting path. On Linux you
   can install the pinned Terraform and scanner binaries with the following commands.

```bash
scripts/ci-install-tools.sh terraform
scripts/ci-install-tools.sh scanners
export PATH="$PWD/target/ci-tools:$PATH"
```

3. [ ] In IAM Identity Center, select the approved staging permission set. If the
   profile is missing run `aws configure sso --profile ernote-staging-admin` with
   the operator's portal URL and **Identity Center's** Region. Select the account
   and set the workload Region to Ohio. Use temporary credentials. Start a clean
   shell without the repository's development `.env` or endpoint overrides.

```bash
set +x
set -uo pipefail
umask 077
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_ENDPOINT_URL
export AWS_PROFILE=ernote-staging-admin AWS_REGION=us-east-2 AWS_DEFAULT_REGION=us-east-2
export AWS_PAGER="" AWS_CLI_AUTO_PROMPT=off AWS_DEFAULT_OUTPUT=json
ACCOUNT=657615279057
REPO=zaugust4891/er-clinician-app
B=infra/bootstrap
F=infra/envs/staging/foundation
R=infra/envs/staging/release
OPS="$HOME/ernote-private/staging"    # encrypted, access-controlled, outside Git/cloud sync
mkdir -p "$OPS"
chmod 700 "$OPS"
aws sso login --profile "$AWS_PROFILE"
aws sts get-caller-identity
check_staging() {
  [[ "$AWS_REGION" == us-east-2 && "$ACCOUNT" == 657615279057 &&
     "$(aws sts get-caller-identity --query Account --output text)" == "$ACCOUNT" ]]
}
check_staging || exit 1
gh auth status
git status --short
SHA=$(git rev-parse HEAD)
test "$SHA" = "$(gh api "repos/$REPO/git/ref/heads/master" --jq .object.sha)" || exit 1
terraform version
cat .terraform-version
```

   Require the expected SSO role ARN, account `657615279057`, clean source and
   Terraform `1.10.4`. Check `aws configure list` privately for profile and Region.
   Recheck before every write and after switching roles. Never replace `ACCOUNT`
   with whatever STS returns to make a check pass. On a new session restore the
   same protected directory, inputs and functions, refresh SSO and re-read outputs.
   Preserve the rotation record across machines and interruptions. Save only
   reviewed non-secret variables and function definitions in the private
   directory if you want to reuse them. Do not save the shell environment.

4. [ ] In IAM → Security recommendations and the credential report confirm root
   MFA, no active root keys and MFA for human operators. Verify operator access to
   state, provisioning, DNS, KMS, IAM/PassRole and private tasks with the security
   owner. State-reader roles alone cannot build the stack. Check Service Quotas
   for VPCs, EIPs/NAT, ALBs, Fargate vCPU during rollouts, RDS, Cognito and
   Bedrock. Record limits and request increases before deployment.

5. [ ] In GitHub Settings → Secrets and variables → Actions → Variables, confirm
   `STAGING_DEPLOY_ENABLED` and `STAGING_INFRA_ENABLED` are absent or `false`.
   If already active, coordinate a maintenance window before making any changes.
   Check Actions for running deployments. No local Terraform command participates
   in GitHub's concurrency group. Use one writer at a time.

## 3. Verify costs, DNS, providers and GitHub before provisioning

1. [ ] Reprice two API tasks, one worker, temporary jobs, NAT and IPv4, ALB/WAF,
   RDS and snapshots, S3 versions/requests, SQS, KMS, Secrets Manager, ECR, logs,
   Container Insights, alarms, CloudTrail, DNS, data transfer, CI runners and both
   providers. Use the [cost worksheet](staging-cost-review-2026-10-14.md) as an
   inventory. The historic $50 budget was below the old $166.32/month estimate
   even before usage. Get a new monthly amount, a separate test spend limit,
   alert recipients and a cleanup date approved. In Billing → Budgets verify
   the existing account alert. Foundation adds a separate account-wide budget
   at 80% actual and 100% forecast. Alerts do not cap charges. Enable billing
   metrics and activate `Project` and `Env` allocation tags when available.

2. [ ] Check Route 53 → Registered domains and the registrar. The old public
   zone `zamos.co` / `Z0831458W40X3W46HV0S` is a lead only. Verify present
   ownership, renewal, and authoritative delegation. If necessary register a
   domain you control, create or reuse a public hosted zone and delegate it at
   the registrar. For an existing domain preserve all records and coordinate
   DNSSEC and cutover with its owner. Select an unused hostname. Substitute
   actual values below. `example.com` and documentation IPs will not work.

```bash
DOMAIN=example.com
ZONE=Z0123456789EXAMPLE
HOST="api-staging.$DOMAIN"
aws route53 get-hosted-zone --id "$ZONE" \
  --query '{zone:HostedZone.Name,private:HostedZone.Config.PrivateZone,ns:DelegationSet.NameServers}'
dig +short NS "$DOMAIN"
dig +trace "$DOMAIN" NS
dig +short "$HOST" A
```

   The zone must be public and the delegated NS set must match Route 53.
   Check for existing A/AAAA/CNAME records or wildcard collisions. Leave
   certificate validation and the API alias to Terraform. Keep ACM's CNAME for renewal.

3. [ ] Check available AZs and CIDR overlap with current, peered, VPN and
   hospital networks. Select two AZs and an orderable PostgreSQL 16 minor.
   The example chooses `16.15` only if still available. Record the approved
   single-NAT and single-AZ database outage tradeoff for synthetic staging.

```bash
aws ec2 describe-availability-zones --filters Name=state,Values=available \
  --query 'AvailabilityZones[].ZoneName'
aws ec2 describe-vpcs --query 'Vpcs[].CidrBlockAssociationSet[].CidrBlock'
PG_MINOR=16.15
aws rds describe-orderable-db-instance-options --engine postgres \
  --engine-version "$PG_MINOR" --db-instance-class db.t4g.small \
  --query 'OrderableDBInstanceOptions[?StorageType==`gp3`].{min:MinStorageSize,max:MaxStorageSize,az:AvailabilityZones[].Name}'
aws cloudtrail describe-trails --include-shadow-trails --query 'trailList[].Name'
aws cognito-idp list-user-pools --max-results 60 --query 'UserPools[].[Name,Id]'
aws bedrock get-inference-profile --inference-profile-identifier us.anthropic.claude-sonnet-4-6 \
  --query '{status:status,models:models[].modelArn}'
```

   Require gp3 covering 50–100 GiB in the selected AZs. Resolve duplicate trail
   coverage before creating a trail. Inventory the sandbox pool and clients with
   [Cognito step 1](auth-onboarding.md). This run creates a **new** synthetic
   pool and leaves the sandbox alone. If existing subjects must survive, stop
   and review import of pool and client with a no-replacement plan first.

4. [ ] In Bedrock verify provider terms, account entitlement, quotas and
   `ACTIVE` profile. Compare the returned model ARNs with the approved Ohio
   route to `us-east-1`, `us-east-2` and `us-west-2`. Review IAM and organization
   policies for all destinations. Both summary and MDM use this US profile.
   Stop on a mismatch. See the [Sonnet model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-anthropic-claude-sonnet-4-6.html).
   In Deepgram create a separate synthetic project, verify `nova-3-medical`,
   limits, retention settings and the contracted rate. Reserve an owner for
   rotation. Use real provider keys only in their designated secret stores.

5. [ ] In GitHub Settings → Rules → Rulesets protect `master`, require PR
   review, [code owners](../../.github/CODEOWNERS), `Required CI` and no
   unauthorized bypass. Ensure owners can actually obtain independent review.
   Create `staging`, `staging-smoke` and `staging-infrastructure` in Settings →
   Environments. Restrict all three to `master` only, require infrastructure
   reviewers and leave ordinary staging releases automatic after CI. Confirm
   these protections are enforced on this repository's plan.

6. [ ] Arrange a stable approved outbound IP range for **both** smoke and
   rollback-smoke plus the operator test network. The [workflow](../../.github/workflows/deploy.yml)
   currently selects `ubuntu-24.04`. A laptop IP won't admit a hosted runner.
   For example, configure a GitHub larger Linux runner with static egress,
   restrict it to trusted workflows and review a PR selecting its actual label
   for **both** jobs. Verify outbound HTTPS to AWS and the API. Use the updated
   reviewed SHA for subsequent steps. If a reviewed route is unavailable,
   keep ingress closed. Avoid broad cloud IP allowlists. See [GitHub runner networking](https://docs.github.com/en/actions/reference/runners/github-hosted-runners#ip-addresses).

7. [ ] Dispatch **Actions → CI → Run workflow → master** with deployment off.
   Verify all jobs and `Required CI` pass for that SHA. Resolve image scan,
   migration, binding or test failures before spending on the stack.

## 4. Reuse the state backend and establish GitHub trust

**Why.** Bootstrap owns the encrypted state and release buckets. Foundation owns
the network and durable services. Release owns the API/worker services and task
definitions. Each root has a different lock and state key. Avoid a second bootstrap.

1. [ ] Locate the existing state and compare it with the [recorded outputs](deployment-contract.md).

```bash
STATE="ernote-tfstate-$ACCOUNT-$AWS_REGION"
DEPLOY="ernote-deploy-$ACCOUNT-$AWS_REGION"
KEY=$(aws kms describe-key --key-id alias/ernote-tfstate \
  --query 'KeyMetadata.Arn' --output text)
aws s3api head-object --bucket "$STATE" --key bootstrap/terraform.tfstate \
  --query '{version:VersionId,kms:SSEKMSKeyId,encryption:ServerSideEncryption}'
for bucket in "$STATE" "$DEPLOY"; do
  aws s3api get-bucket-versioning --bucket "$bucket"
  aws s3api get-public-access-block --bucket "$bucket"
  aws s3api get-bucket-encryption --bucket "$bucket"
done
aws kms get-key-rotation-status --key-id "$KEY"
```

   Expect a real version, `aws:kms` with the actual key ARN, versioning Enabled,
   all four public blocks and rotation enabled. A 403 or missing bootstrap object
   needs investigation. Do not initialize empty state over existing resources.
   Only for an independently approved **new account** use the local-first
   [bootstrap and state migration procedure](staging-deploy.md) in an isolated
   checkout. Never do that for the recorded staging account.

2. [ ] Ensure there are no stray `terraform.tfvars`, auto-loaded variables,
   `TF_VAR_*`, workspace overrides or local state. Use the default workspace.
   These examples keep explicit input files outside the checkout. Use the
   per-root state roles from the audit. The [S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3)
   assumes the selected role while the provider uses the approved SSO session.
   Verify these role ARNs in IAM first.

```bash
init_root() {
  local scope
  case "$1" in
    "$B") scope=bootstrap ;;
    "$F") scope=staging-foundation ;;
    "$R") scope=staging-release ;;
    *) return 1 ;;
  esac
  check_staging || return 1
  local role="arn:aws:iam::$ACCOUNT:role/ernote-tfstate-$scope-operator"
  printf 'bucket = "%s"\nkms_key_id = "%s"\nassume_role = { role_arn = "%s" }\n' \
    "$STATE" "$KEY" "$role" > "$OPS/$scope.backend.hcl" || return 1
  terraform -chdir="$1" init -input=false -lockfile=readonly \
    -reconfigure -backend-config="$OPS/$scope.backend.hcl"
}
init_root "$B" || exit 1
terraform -chdir="$B" state list
terraform -chdir="$B" output -json state_operator_role_arns
test "$(terraform -chdir="$B" output -raw state_bucket)" = "$STATE" || exit 1
test "$(terraform -chdir="$B" output -raw state_kms_key_arn)" = "$KEY" || exit 1
test "$(terraform -chdir="$B" output -raw deploy_artifacts_bucket)" = "$DEPLOY" || exit 1
aws iam list-open-id-connect-providers
aws iam list-roles --path-prefix /aws-reserved/sso.amazonaws.com/ --query 'Roles[].Arn'
```

   Match the three outputs to `STATE`, `KEY` and `DEPLOY`. In IAM inspect the
   trust relationships on all five `ernote-tfstate-*-operator` roles. Preserve
   the exact approved IAM permission-set role ARN including its path. An STS
   session ARN is unsuitable. Do not accept the example's empty trust list.

3. [ ] Reconstruct the current inputs from the restricted operator record and
   [bootstrap example](../../infra/bootstrap/terraform.tfvars.example).
   For the following example set `PRINCIPAL` to the **verified** existing trust.
   Preserve any other existing approved inputs. If OIDC is already managed, use
   `true` from the outset.

```bash
PRINCIPAL='arn:aws:iam::657615279057:role/aws-reserved/sso.amazonaws.com/us-east-2/AWSReservedSSO_AdministratorAccess_REPLACE'
jq -n --arg id "$ACCOUNT" --arg p "$PRINCIPAL" \
  '{aws_account_id:$id,aws_region:"us-east-2",project:"ernote",
    state_operator_principals:[$p],github_oidc_enabled:false}' > "$OPS/bootstrap.tfvars.json"
terraform -chdir="$B" plan -input=false -var-file="$OPS/bootstrap.tfvars.json"
```

   Reconcile any unexpected drift first. Set `github_oidc_enabled` to `true` in
   the JSON file. In IAM → Identity providers inspect `token.actions.githubusercontent.com`.
   Verify GitHub URL, audience `sts.amazonaws.com` and ownership. If already
   managed in this state skip import. If absent skip import and plan creation.
   If owned elsewhere coordinate transfer first. **Only for an existing,
   approved, unmanaged provider** import it with the flag set.

```bash
terraform -chdir="$B" import -var-file="$OPS/bootstrap.tfvars.json" \
  'aws_iam_openid_connect_provider.github[0]' \
  "arn:aws:iam::$ACCOUNT:oidc-provider/token.actions.githubusercontent.com"
```

4. [ ] Use this **plan → review → apply** procedure for each named pass below.
   Review the full diff in private, including deletes, replacements, permissions,
   exposed routes, cost and target account. Use a new plan after any change,
   interruption, stale state or expired review. Never force-unlock a live writer.
   Keep saved plans in restricted storage only until the change review is closed.

```bash
review_plan() {
  check_staging && terraform -chdir="$1" plan -input=false -lock-timeout=5m \
    -var-file="$OPS/$2.tfvars.json" -out="$OPS/$3.tfplan" &&
    terraform -chdir="$1" show -no-color "$OPS/$3.tfplan"
}
apply_reviewed() {
  check_staging && terraform -chdir="$1" apply -input=false -lock-timeout=5m "$OPS/$2.tfplan"
}
review_plan "$B" bootstrap trust
```

   Expect just the reviewed provider/ownership and state-policy updates. Stop
   on any unexpected bucket, key, role trust or state change. Run the next
   block only after approval.

```bash
apply_reviewed "$B" trust || exit 1
terraform -chdir="$B" output -raw github_oidc_provider_arn
init_root "$F" || exit 1
init_root "$R" || exit 1
```

   The environment keys are `staging/foundation/terraform.tfstate` and
   `staging/release/terraform.tfstate`. Check for existing resources with
   `terraform -chdir="$F" state list` and the equivalent for `"$R"`. A new
   environment may have no state yet. Confirm absence in S3. Do the lock,
   cross-root denial and wrong-account plan checks in [backend verification](staging-deploy.md)
   on disposable keys or scoped identities. Never test contention on active state.

5. [ ] Determine each protected environment's **exact** OIDC subject. For
   example, in a reviewed temporary manual-only workflow on `master` run the
   following Python in a job with `environment: staging`, `permissions: {id-token: write}`
   and no checkout or secrets. Repeat for the other two environments. It prints
   only the subject. Remove the diagnostic job through review and refresh `SHA`
   and CI before building. Never print the token or request headers.

```python
import base64, json, os, urllib.request
req = urllib.request.Request(os.environ["ACTIONS_ID_TOKEN_REQUEST_URL"] + "&audience=sts.amazonaws.com",
    headers={"Authorization": "bearer " + os.environ["ACTIONS_ID_TOKEN_REQUEST_TOKEN"]})
with urllib.request.urlopen(req, timeout=15) as response:
    payload = json.load(response)["value"].split(".")[1]
print(json.loads(base64.urlsafe_b64decode(payload + "==="))["sub"])
```

   Example `repo:zaugust4891/er-clinician-app:environment:staging`. If your
   subjects include immutable IDs preserve those exact strings in step 9.
   [GitHub's AWS OIDC guidance](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws)
   explains the formats. Stop on an incompatible custom format. Never use wildcards.

## 5. Create the closed staging foundation

1. [ ] Review the [foundation inputs](../../infra/envs/staging/foundation/variables.tf)
   with the owner. This **billable** first pass creates the pool, empty secrets,
   ECR, ECS, database, queues, storage, telemetry and edge together. It needs
   neither an image nor CI roles. Replace the sample email, `250` budget, DNS,
   IAM principal and network selections with approved values. For a pre-existing
   foundation edit its full current input file instead of replacing it.

```bash
FV="$OPS/foundation.tfvars.json"
ALERT=operations@example.com
jq -n --arg id "$ACCOUNT" --arg bucket "$DEPLOY" --arg key "$KEY" --arg sha "$SHA" \
  --arg host "$HOST" --arg zone "$ZONE" --arg email "$ALERT" --arg op "$PRINCIPAL" \
  --arg pg "$PG_MINOR" '{
  aws_account_id:$id,aws_region:"us-east-2",project:"ernote",
  deploy_artifacts_bucket:$bucket,deploy_kms_key_arn:$key,generated_by:$sha,
  network:{availability_zones:["us-east-2a","us-east-2b"],vpc_cidr:"10.40.0.0/16",
           nat_per_az:false,client_ipv4_cidrs:[],http_redirect_enabled:false},
  data:{postgres_version:$pg,db_instance_class:"db.t4g.small",
        db_allocated_storage:50,db_max_allocated_storage:100,db_multi_az:false,
        db_backup_retention_days:7,db_deletion_protection:true,
        audio_retention_days:7,audio_noncurrent_version_retention_days:7,
        queue_visibility_timeout_seconds:300,queue_max_receive_count:3,
        queue_retention_days:4,dlq_retention_days:14},
  auth:{enabled:true,synthetic_smoke_exception:true},
  cluster:{container_insights:"enabled"},
  edge:{hostname:$host,hosted_zone_id:$zone,ingress_enabled:false},
  telemetry:{alarm_emails:[$email],operator_principal_arns:[$op],
             alarms_enabled:false,monthly_budget_usd:250,
             log_retention_days:30,audit_retention_days:365,audio_data_events:false}
}' > "$FV"
review_plan "$F" foundation closed
```

   Check that `ci` and `operator_image_digest` are unset, WAF blocks all ingress,
   CIDRs are empty and no service starts. Verify deletion protection, final
   snapshot naming, chosen retention and no unexpected IAM grants. Define a
   cleanup/rebuild schedule for synthetic database rows and backups. Audio
   lifecycle alone leaves the transcript and events. Apply after cost and plan approval.

```bash
apply_reviewed "$F" closed
```

2. [ ] Save outputs and fetch the exact version of the non-secret **manifest**,
   the file that tells the release which resources to use. Repeat this block's
   function call after **every** foundation change. If an apply partially fails,
   inspect actual state and AWS, correct the cause, and review a fresh plan.

```bash
refresh_foundation() {
  local name
  check_staging || return 1
  for name in data network identity auth edge telemetry operator_task_templates operator_task_networks; do
    terraform -chdir="$F" output -json "$name" > "$OPS/$name.json" || return 1
  done
  VERSION=$(terraform -chdir="$F" output -raw manifest_version_id) || return 1
  M="$OPS/manifest.json"
  aws s3api get-object --bucket "$DEPLOY" --key envs/staging/foundation-manifest.json \
    --version-id "$VERSION" "$M" --query VersionId || return 1
  jq -e --arg id "$ACCOUNT" --arg url "https://$HOST" '
    .account_id==$id and .environment=="staging" and .region=="us-east-2" and
    .project=="ernote" and .resources.api_base_url==$url and
    (.secret_refs|keys)==["api_db","deepgram","migration_db","worker_db"] and
    all(.secret_refs[]; startswith("arn:aws:secretsmanager:"))' "$M" || return 1
  CLUSTER=$(jq -er .resources.ecs_cluster_arn "$M") || return 1
  API=$(jq -er .resources.api_base_url "$M") || return 1
  POOL=$(jq -er .user_pool_id "$OPS/auth.json") || return 1
  CLIENT=$(jq -er .client_id "$OPS/auth.json") || return 1
  SMOKE=$(jq -er .synthetic_smoke_secret_arn "$OPS/auth.json") || return 1
}
refresh_foundation || exit 1
jq '.resources | keys' "$M"
```

3. [ ] Work down this inspection list in Ohio. Record each actual result.

| Console path | Inspect and pass only when |
|---|---|
| [VPC](network-verification.md) → Subnets, route tables, endpoints, security groups | Two public, two private task and two isolated DB subnets across the chosen AZs. Tasks use NAT and the S3 gateway including ECR layers. No auto public IP or default DB route. No client ingress. API 8443 only from the ALB. DB 5432 only from approved task groups. |
| [RDS](data-verification.md) → Databases → Connectivity, Configuration, Maintenance & backups | Private, encrypted, expected CA and minor, deletion protection, backups and advancing latest restorable time. Parameter group in sync, forced SSL, privacy-safe logging and capacity for 35 app/reserve connections. Resolve pending reboot before testing. |
| S3 → audio bucket → Properties, Permissions, Management | Versioning, data-key encryption, public blocks, no public ACLs, current and noncurrent expiry and incomplete upload cleanup. Inspect actual object encryption again after smoke. |
| SQS → jobs / DLQ → Configuration | Both encrypted. Main queue has 300 s visibility, 20 s long polling, 4-day retention and the correct DLQ after 3 receives. DLQ retains 14 days and admits the intended source only. |
| [IAM and Secrets Manager](identity-verification.md) | Distinct runtime/execution roles. Bootstrap execution alone can inject master. Five empty app containers for four DB users and Deepgram, plus separate synthetic credential secret/key. No secret values in state. |
| Cognito → User pools → sign-in and app client | Admin creation only, no org claim, secretless client, access 60 min, refresh 12 h, optional MFA and password flow strictly for synthetic smoke. |
| [ECR, ECS, ACM, EC2 Load Balancers, WAF](compute-edge-verification.md) | Immutable `ernote-staging` repo with scan-on-push, only untagged expiry. Container Insights on. Certificate issued in Ohio, DNS alias exists, HTTPS 443 → HTTPS target group 8443, `/readyz` health path, WAF associated and `IngressClosed` active. No healthy targets expected yet. |
| [CloudWatch and CloudTrail](telemetry-verification.md) | Five encrypted `/ecs/ernote-staging/` groups for api, worker, migration, db-bootstrap and onboarding. Verify protected audit bucket, trail delivery/digests, no unapproved exports, WAF sampling and raw edge logging off. Check the operations and cost dashboards. |

4. [ ] Have every recipient confirm the SNS subscription email. Compare the
   subscriptions with the intended roster. Check the budget destination.
   Keep ingress closed, set `telemetry.alarms_enabled` to `true` and review
   **only** this change. This permits a real test of delivery before services.

```bash
TOPIC=$(jq -er .alarm_topic_arn "$OPS/telemetry.json")
aws sns list-subscriptions-by-topic --topic-arn "$TOPIC" --query 'Subscriptions[].SubscriptionArn'
edit_foundation() {
  jq -e "$@" "$FV" > "$FV.new" && mv "$FV.new" "$FV"
}
edit_foundation '.telemetry.alarms_enabled=true'
review_plan "$F" foundation alarms
```

   After review run `apply_reviewed "$F" alarms` then `refresh_foundation`.
   Warn the on-call operator about expected pre-service alarms. Check that the
   chosen alarm is OK, has only the reviewed SNS actions and no remediation
   hooks. Under operator approval simulate one transition and wait for evaluation
   to resume. See [CloudWatch test transitions](https://docs.aws.amazon.com/cli/latest/reference/cloudwatch/set-alarm-state.html).

```bash
ALARM=$(jq -er .alarm_names.usage_write_failed "$OPS/telemetry.json")
aws cloudwatch describe-alarms --alarm-names "$ALARM" \
  --query 'MetricAlarms[].[StateValue,ActionsEnabled,AlarmActions,OKActions]'
```

```bash
aws cloudwatch set-alarm-state --alarm-name "$ALARM" --state-value ALARM \
  --state-reason 'Scheduled synthetic staging delivery drill'
```

   Require received email, acknowledgement time and a return to the correct
   state. Investigate SNS confirmation, source policy, KMS and delivery if
   missing. A simulated transition tests notification only. Test a real DLQ
   signal in step 11.

## 6. Publish the first image and set the provider key

**Why.** Private bootstrap needs a tested image before the first automated release
can succeed. Use the reviewed commit as the immutable ECR tag so the deployment
can reuse it. Use the ECR manifest digest for ECS.

1. [ ] On the trusted Linux build host from step 2, confirm `SHA` still matches
   clean, green `master`. Inspect any existing tag first.

```bash
REGISTRY="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com"
IMAGE="$REGISTRY/ernote-staging"
test "$IMAGE" = "$(jq -er .resources.ecr_repository_url "$M")" || exit 1
aws ecr list-images --repository-name ernote-staging --filter tagStatus=TAGGED \
  --query "imageIds[?imageTag=='$SHA']"
```

   If present, verify provenance and skip the build/push. Never overwrite a tag.
   For a **new** tag run the image tests and scan before logging into ECR.

```bash
test -z "$(git status --porcelain)" && test "$SHA" = "$(git rev-parse HEAD)" || exit 1
CI_IMAGE_ID_FILE="$OPS/image.id" scripts/ci-image.sh || exit 1
docker tag "$(cat "$OPS/image.id")" "$IMAGE:$SHA"
check_staging && aws ecr get-login-password | docker login --username AWS \
  --password-stdin "$REGISTRY" && docker push "$IMAGE:$SHA"
docker logout "$REGISTRY"
```

2. [ ] Verify both new and existing tags. Expect one Linux amd64 image manifest,
   not a multi-platform index. Investigate any ECR or Trivy finding under the
   [CI policy](ci-verification.md). Keep running and rollback tags.

```bash
aws ecr describe-images --repository-name ernote-staging --image-ids imageTag="$SHA" \
  --query 'imageDetails[0].[imageManifestMediaType,imageDigest]'
DIGEST=$(aws ecr describe-images --repository-name ernote-staging --image-ids imageTag="$SHA" \
  --query 'imageDetails[0].imageDigest' --output text)
[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || exit 1
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY" || exit 1
docker pull "$IMAGE@$DIGEST" && docker image inspect --format '{{.Os}}/{{.Architecture}}' "$IMAGE@$DIGEST"
python3 scripts/ci-image-scan.py "$IMAGE@$DIGEST" || exit 1
docker logout "$REGISTRY"
edit_foundation --arg digest "$DIGEST" '.operator_image_digest=$digest'
review_plan "$F" foundation operators
```

   Expect private templates only. After approval run `apply_reviewed "$F" operators`
   and `refresh_foundation`. Inspect template names, images and entrypoints with
   `jq '.[].containerDefinitions[] | {name,image,entryPoint}' "$OPS/operator_task_templates.json"`.
   Expect `er-db-bootstrap` and `er-onboard` pinned to that digest.

3. [ ] Create a scoped staging Deepgram key in the approved project. Check the
   target ARN and version metadata via Secrets Manager → `ernote-staging/deepgram`.
   For an **empty** secret write JSON with the single field `api_key`. Use a
   private terminal with an interactive TTY and history/tracing of AWS CLI
   requests disabled. This example sends the value over stdin. No read-back
   permission is needed. Existing keys follow step 11 rotation instead.

```bash
DG=$(jq -er .secret_arns.deepgram "$OPS/identity.json")
aws secretsmanager describe-secret --secret-id "$DG" --query VersionIdsToStages
```

```bash
check_staging || exit 1
python3 - "$DG" <<'PY'
import getpass, json, subprocess, sys
key = getpass.getpass("Staging Deepgram key: ").strip()
if not key:
    sys.exit("Empty key")
p = subprocess.run(["aws","secretsmanager","put-secret-value","--cli-input-json",
                    "file:///dev/stdin","--query","VersionId","--output","text"],
                   input=json.dumps({"SecretId":sys.argv[1],"SecretString":json.dumps({"api_key":key})}),
                   text=True, capture_output=True)
if p.returncode:
    sys.exit("Write failed. Check permission, KMS and version metadata privately.")
print(p.stdout.strip())
PY
```

   Verify the returned version carries `AWSCURRENT` using `describe-secret`.
   The worker receives it at startup. Bedrock uses its task role. No Anthropic key,
   provider mocks or endpoint overrides belong in staging or production.

## 7. Bootstrap the four DB logins, then migrate

**Why this order.** First create PostgreSQL roles with the master credential in
one private task. Promote the exact versions it tested. Then run the schema owner
migration to create tables, policies and grants. Only then can onboarding write rows.

1. [ ] Check all four login secrets with `describe-secret`. For a fresh install
   they have no current versions. If already populated use [maintenance rotation](identity-verification.md)
   with services stopped. If pending, recover the original record. Use a new
   unique record name per rotation and keep it through any recovery.

```bash
ROT="$OPS/initial-db-rotation.json"
db_login_versions() {
  python3 scripts/db-secrets.py "$@" --identity-file "$OPS/identity.json" \
    --record "$ROT" --account-id "$ACCOUNT" --region "$AWS_REGION" --profile "$AWS_PROFILE"
}
check_staging && db_login_versions stage
jq -e '.["db-bootstrap"]' "$OPS/operator_task_templates.json" > "$OPS/bootstrap-template.json"
db_login_versions render --task-definition-template "$OPS/bootstrap-template.json" \
  > "$OPS/db-bootstrap.json"
jq -e '.["db-bootstrap"]' "$OPS/operator_task_networks.json" > "$OPS/db-bootstrap-net.json"
```

   Expect `status=staged` and four distinct version IDs. Back up `ROT` in
   restricted durable storage. Check the rendered task has no task role, the
   bootstrap execution role, one container and eight username/password references
   pinned to those IDs plus two master references. Never run the unrendered template.

2. [ ] Define this helper once for all three one-shot tasks. It reads the actual
   private subnet and security group outputs. Bootstrap uses the **migration**
   security group in this revision. Onboarding has its own. Fargate platform
   [1.4.0 supports secret JSON keys and version IDs](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/secrets-envvar-secrets-manager.html).
   Never add bootstrap overrides. Inspect each definition and network before use.

```bash
run_private_task() {
  local part="$1" label="$2" def family active task
  local file="$OPS/$part.json" net="$OPS/$part-net.json"
  local record="$OPS/$label.task"
  local -a extra=()
  [[ "$part" == db-bootstrap || "$part" == migration || "$part" == onboarding ]] || return 1
  check_staging || return 1
  [[ ! -e "$record" ]] || { echo "Inspect prior $label submission"; return 1; }
  jq -e '.awsvpcConfiguration | .assignPublicIp=="DISABLED" and
    (.subnets|length)>0 and (.securityGroups|length)==1' "$net" >/dev/null || return 1
  jq -e --arg n "$part" --arg img "$IMAGE@$DIGEST" '
    (.containerDefinitions|length)==1 and .containerDefinitions[0].name==$n and
    .containerDefinitions[0].image==$img' "$file" >/dev/null || return 1
  family=$(jq -er .family "$file") || return 1
  active=$(aws ecs list-tasks --cluster "$CLUSTER" --family "$family" \
    --desired-status RUNNING --query 'taskArns' --output json) || return 1
  jq -e 'length==0' <<< "$active" >/dev/null || { echo "Task already active"; return 1; }
  if [[ "$part" == onboarding ]]; then
    extra=(--overrides "file://$OPS/onboarding-overrides.json")
  fi
  def=$(aws ecs register-task-definition --cli-input-json "file://$file" \
    --query 'taskDefinition.taskDefinitionArn' --output text) || return 1
  printf '%s\n' "$def" > "$record"
  task=$(aws ecs run-task --cluster "$CLUSTER" --launch-type FARGATE --platform-version 1.4.0 \
    --task-definition "$def" --network-configuration "file://$net" --count 1 \
    --started-by "$label" "${extra[@]}" |
    jq -er 'select((.failures|length)==0 and (.tasks|length)==1) | .tasks[0].taskArn') || return 1
  printf '%s\n' "$task" >> "$record"
  aws ecs wait tasks-stopped --cluster "$CLUSTER" --tasks "$task" || return 1
  aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$task" |
    jq -e --arg d "$def" --arg t "$task" --arg n "$part" --arg hash "$DIGEST" '
      (.failures|length)==0 and (.tasks|length)==1 and (.tasks[0] |
      .taskArn==$t and .taskDefinitionArn==$d and .lastStatus=="STOPPED" and
      .stopCode=="EssentialContainerExited" and (.containers|length)==1 and
      (.containers[0] | .name==$n and .exitCode==0 and .imageDigest==$hash))'
}
run_private_task db-bootstrap initial-bootstrap || exit 1
```

   Require `true`. A timeout, missing ARN, launch failure or missing exit code
   is unresolved. Use ECS → Cluster → Tasks → Running **and** Stopped, filter
   by family and correlate the definition and `startedBy` with the `.task` file.
   Inspect the restricted process log, networking, ECR pull, KMS, secrets and TLS.
   Resolve the exact attempt before any retry. Preserve the same rotation record
   even if the task committed DB changes before failing. A new label is for a
   verified new attempt only. If you restart the shell, restore `DIGEST` from
   the approved operator image in `$FV`, match it against the task and ECR,
   and reload `db_login_versions` with the original `ROT` path. Use the same
   verified task for promotion. Never run the master task again just to obtain
   another task ARN.

3. [ ] Promote only after that successful task. The helper independently
   rechecks the definition, injected versions, digest, overrides and exit code.

```bash
BOOT_TASK=$(sed -n '2p' "$OPS/initial-bootstrap.task")
db_login_versions promote --cluster "$CLUSTER" --task "$BOOT_TASK" --digest "$DIGEST" || exit 1
jq -r '.logins[].arn' "$ROT" | while read -r arn; do
  aws secretsmanager describe-secret --secret-id "$arn" --query VersionIdsToStages
done
```

   All four recorded IDs must be `AWSCURRENT` with no pending labels. A partial
   promotion needs the same record and verified task. Do not generate fresh passwords.

4. [ ] Render the migration from a **plan only** with services off. Never
   apply this plan to a running environment. It is solely a source of the
   private task definition and network. This initial migration enables onboarding.
   The deployment runs migrations again idempotently for its actual candidate.

```bash
jq -n --arg id "$ACCOUNT" --arg bucket "$DEPLOY" --arg v "$VERSION" --arg hash "$DIGEST" \
  '{aws_account_id:$id,aws_region:"us-east-2",project:"ernote",deploy_artifacts_bucket:$bucket,
    manifest_version_id:$v,image_digest:$hash,services_enabled:false}' > "$OPS/render.tfvars.json"
terraform -chdir="$R" plan -input=false -var-file="$OPS/render.tfvars.json" \
  -out="$OPS/render-only.tfplan" || exit 1
terraform -chdir="$R" show -json "$OPS/render-only.tfplan" |
  jq -e '.planned_values.outputs.deployment.value' > "$OPS/deployment.json" || exit 1
jq -e .migration "$OPS/deployment.json" > "$OPS/migration.json"
jq -e .network "$OPS/deployment.json" > "$OPS/migration-net.json"
run_private_task migration initial-migration || exit 1
```

   Check the migration log for completion and grant convergence. Verify the
   schema owner is separate from API, worker and onboarding logins. Test the
   runtime grants and tenant policies with non-owner sessions in step 11.
   On an upgrade inventory any legacy completed audio lacking a version/ETag
   and resolve it before the new worker runs.

## 8. Provision synthetic users and the spoken fixture

1. [ ] In Cognito confirm the three names below are unused in `POOL`. In Secrets
   Manager check `SMOKE` is the empty **synthetic** secret. Use an approved
   staging operator allowed to provision users and read/write this one secret.
   This block creates three distinct random credentials in memory and saves them
   before setting passwords. Never run it as a reset on an existing pool.
   The stored JSON has `clinician_a`, `clinician_b` and `unprovisioned`, each with
   `username` and `password`. See [permanent synthetic passwords](https://docs.aws.amazon.com/cli/latest/reference/cognito-idp/admin-set-user-password.html).

```bash
check_staging || exit 1
python3 - "$POOL" "$SMOKE" <<'PY'
import json, secrets, subprocess, sys
pool, arn = sys.argv[1:]
def call(service, op, **data):
    p = subprocess.run(["aws",service,op,"--cli-input-json","file:///dev/stdin","--output","json"],
                       input=json.dumps(data), text=True, capture_output=True)
    if p.returncode:
        sys.exit(f"{op} failed. Inspect the pool and version metadata before resuming.")
    return json.loads(p.stdout or "{}")
if call("secretsmanager","describe-secret",SecretId=arn).get("VersionIdsToStages"):
    sys.exit("Existing credentials. Stop and inspect.")
users = {k: {"username":"synthetic-"+k.replace("_","-"), "password":secrets.token_urlsafe(32)+"Aa1"}
         for k in ("clinician_a","clinician_b","unprovisioned")}
print(call("secretsmanager","put-secret-value",SecretId=arn,SecretString=json.dumps(users))["VersionId"])
for user in users.values():
    who = dict(UserPoolId=pool, Username=user["username"])
    call("cognito-idp","admin-create-user",**who,MessageAction="SUPPRESS",
         TemporaryPassword=secrets.token_urlsafe(32)+"Aa1")
    call("cognito-idp","admin-set-user-password",**who,Password=user["password"],Permanent=True)
    print(user["username"], call("cognito-idp","admin-get-user",**who)["UserStatus"])
PY
```

   Expect three `CONFIRMED` users with no invitations. If interrupted, inspect
   each status. Recover the saved version with the authorized provisioning
   identity in memory, create only missing users, then finish pending permanent
   passwords from that version. Never display or paste the secret.

2. [ ] Bind the real **sub** values of A and B to different synthetic organizations.
   Use fresh org UUIDs once and retain the request. No clinician row for the
   third user. The onboarding task trusts your input, so check both users against
   the right pool. ECS overrides are visible to privileged operators. This
   request is strictly for synthetic identifiers.

```bash
subject_for() {
  aws cognito-idp admin-get-user --user-pool-id "$POOL" --username "$1" |
    jq -er 'select(.Enabled and .UserStatus=="CONFIRMED") |
      .UserAttributes[] | select(.Name=="sub") | .Value'
}
SUB_A=$(subject_for synthetic-clinician-a) || exit 1
SUB_B=$(subject_for synthetic-clinician-b) || exit 1
[[ "$SUB_A" != "$SUB_B" && ! -e "$OPS/members.json" ]] || exit 1
jq -n --arg a "$SUB_A" --arg b "$SUB_B" \
  --arg x "$(python3 -c 'import uuid; print(uuid.uuid4())')" \
  --arg y "$(python3 -c 'import uuid; print(uuid.uuid4())')" \
  '[{org_id:$x,org_name:"Synthetic Org A",cognito_sub:$a,display_name:"Synthetic Clinician A"},
    {org_id:$y,org_name:"Synthetic Org B",cognito_sub:$b,display_name:"Synthetic Clinician B"}]' \
  > "$OPS/members.json"
jq -e .onboarding "$OPS/operator_task_templates.json" > "$OPS/onboarding.json"
jq -e .onboarding "$OPS/operator_task_networks.json" > "$OPS/onboarding-net.json"
prepare_membership() {
  jq -c --arg action "$1" '{containerOverrides:[{name:"onboarding",environment:[
    {name:"ONBOARDING_ACTION",value:$action},{name:"ONBOARDING_REQUEST",value:tojson}]}]}' \
    "$2" > "$OPS/onboarding-overrides.json"
}
prepare_membership apply "$OPS/members.json"
run_private_task onboarding seed-users || exit 1
run_private_task onboarding verify-users || exit 1
```

   Check the onboarding log for two `created` then two `unchanged` outcomes.
   Stop on a conflict or revoked subject. Never rebind an existing subject to
   work around a mismatch.

3. [ ] Create separate users for manual, revocation and load tests so the
   drills cannot interrupt CI. Generate and save one unique password per user
   in the approved vault, at least 16 characters with upper and lowercase letters
   and digits. Confirm these names are unused. Run each call separately and
   enter the corresponding password when prompted. A failed call needs inspection
   before retry. Never regenerate an existing user's org ID.

```bash
new_drill_user() {
  local user="$1" label="$2" file="$OPS/$2-member.json" sub
  check_staging && [[ "$user" == synthetic-* && ! -e "$file" ]] || return 1
  python3 - "$POOL" "$user" <<'PY' || return 1
import getpass, json, secrets, subprocess, sys
who = {"UserPoolId":sys.argv[1], "Username":sys.argv[2]}
password = getpass.getpass("Vault password for " + sys.argv[2] + ": ")
if len(password)<16 or not all(any(f(c) for c in password) for f in (str.islower,str.isupper,str.isdigit)):
    sys.exit("Check the pool password policy")
for op, fields in [("admin-create-user",dict(MessageAction="SUPPRESS",TemporaryPassword=secrets.token_urlsafe(32)+"Aa1")),
                   ("admin-set-user-password",dict(Password=password,Permanent=True))]:
    r = subprocess.run(["aws","cognito-idp",op,"--cli-input-json","file:///dev/stdin"],
                       input=json.dumps(who | fields),text=True,capture_output=True)
    if r.returncode:
        sys.exit(op + " failed. Inspect user status privately.")
PY
  sub=$(subject_for "$user") || return 1
  jq -n --arg sub "$sub" --arg label "$label" --arg org "$(python3 -c 'import uuid; print(uuid.uuid4())')" \
    '[{org_id:$org,org_name:("Synthetic Org "+$label),cognito_sub:$sub,
       display_name:("Synthetic Clinician "+$label)}]' > "$file" || return 1
  prepare_membership apply "$file" && run_private_task onboarding "seed-$label"
}
new_drill_user synthetic-manual manual
new_drill_user synthetic-revoke-drill disposable
new_drill_user synthetic-load-1 load-1
```

   Expect one `created` per user. Use the same pattern with a distinct username
   and label for the staging phone and each additional load clinician. Keep
   these credentials out of the three-user smoke secret.

4. [ ] Record a short, consented, synthetic WAV in a private room, for example
   “Synthetic visit. Left ankle pain after a twist. The left ankle is swollen.”
   Export PCM mono WAV to `$OPS/smoke.wav`. Listen and check there are no real
   names or background conversations. Record consent, provenance, allowed
   distribution, retention and checksum. No fixture is bundled.

```bash
WAV="$OPS/smoke.wav"
size=$(wc -c < "$WAV")
(( size > 44 && size <= 10485760 )) || exit 1
WAV_SHA=$(openssl dgst -sha256 "$WAV" | awk '{print $NF}')
TERMS='["ankle"]'
check_staging && aws s3api put-object --bucket "$DEPLOY" \
  --key envs/staging/fixtures/smoke.wav --body "$WAV" --content-type audio/wav \
  --server-side-encryption aws:kms --ssekms-key-id "$KEY" \
  --query '{version:VersionId,key:SSEKMSKeyId}'
```

   Use at least one stable term actually spoken and expected in both transcript
   and export. Record the object version. Upload to the deployment bucket, outside
   the clinical audio bucket. A fixture change requires re-review and a new hash.

## 9. Create restricted CI roles and set GitHub variables

1. [ ] Now the smoke secret and its KMS key exist. Supply their **ARNs** to
   foundation. The following uses the default environment subjects. If step 4
   found immutable IDs, add a `ci.subjects` JSON object keyed by `release`,
   `smoke` and `infrastructure` with the **observed** strings before planning.

```bash
SMOKE_KEY=$(jq -er .synthetic_smoke_kms_key_arn "$OPS/auth.json")
edit_foundation --arg repo "$REPO" --arg secret "$SMOKE" --arg key "$SMOKE_KEY" \
  '.ci={repository:$repo,environment:"staging",smoke_secret_arn:$secret,smoke_kms_key_arn:$key}'
review_plan "$F" foundation ci-roles
```

   Read all three trust policies. Require exact repository, environment and
   audience, two-hour maximum sessions and no wildcard subjects. After approval
   run `apply_reviewed "$F" ci-roles` and `refresh_foundation`.

2. [ ] Inspect `jq .ci_role_arns "$OPS/identity.json"`. Verify each environment
   can assume only its assigned role. Use reviewed, protected diagnostic jobs
   with [the OIDC helper](../../scripts/aws-oidc.py), setting `DEPLOY_ROLE_ARN`
   to the corresponding ARN for this test. In a subsequent step check
   `aws sts get-caller-identity`.
   Review CloudTrail and denied calls using the actual short-lived identities.
   Test fork, PR, wrong repo and branch exclusion through environment protections
   and controlled negative trust tests. Never execute untrusted code with OIDC.
   Require explicit denial, not an empty result or a missing resource.

   | Role | Positive check | Denial check |
   |---|---|---|
   | Release | Read a version of the staging manifest, list ECR images and access release state | Foundation/prod state, DB and Deepgram secret values, bootstrap PassRole, clinical audio and production roles |
   | Smoke | Read the one synthetic secret and approved WAV using the restricted client | All other secrets, application audio, state and provider invocation |
   | Infrastructure | Read foundation state and approved plan prefix | Release/prod state, application secret values and clinical audio content |

   Use policy simulation first, then non-mutating live probes with output
   suppressed for any secret/object values. Test the matching positive action in
   the same session. Keep only pass/fail and restricted audit references. Resolve
   overbroad access or missing operations before enabling deployment.

3. [ ] Generate the exact six-key release config and review it. In GitHub →
   Settings → Secrets and variables → Actions → **Variables**, create the
   repository values below. For environment values go to Settings →
   Environments → the named environment → Environment variables. No long-lived
   AWS credentials, application passwords or tokens go into GitHub.

```bash
jq -n --arg id "$ACCOUNT" --arg deploy "$DEPLOY" --arg state "$STATE" --arg key "$KEY" \
  '{aws_account_id:$id,aws_region:"us-east-2",project:"ernote",
    deploy_artifacts_bucket:$deploy,state_bucket:$state,state_kms_key_arn:$key}' \
  > "$OPS/release-config.json"
jq -c . "$OPS/release-config.json"
jq .ci_role_arns "$OPS/identity.json"
printf '%s\n' "$SMOKE" "$DEPLOY" "$WAV_SHA" "$TERMS"
```

| Scope | Variable | Enter |
|---|---|---|
| Repository | `STAGING_RELEASE_CONFIG` | The compact JSON above, including the real KMS key ARN |
| Repository | `STAGING_DEPLOY_ENABLED` | `false` until step 10 |
| Repository | `STAGING_INFRA_ENABLED` | `false` for the SSO path |
| `staging` | `AWS_RELEASE_ROLE_ARN` | `ci_role_arns.release` |
| `staging-smoke` | `AWS_SMOKE_ROLE_ARN` | `ci_role_arns.smoke` |
| `staging-smoke` | `SMOKE_SECRET_ARN` | `$SMOKE` value |
| `staging-smoke` | `DEPLOY_ARTIFACTS_BUCKET` | `$DEPLOY` value |
| `staging-smoke` | `SMOKE_WAV_SHA256` | `$WAV_SHA`, 64 lowercase hex characters |
| `staging-smoke` | `SMOKE_EXPECTED_TERMS` | `$TERMS`, e.g. `["ankle"]` with no extra quoting |
| `staging-infrastructure` | `AWS_INFRA_ROLE_ARN` | `ci_role_arns.infrastructure` if using the optional path |
| `staging-infrastructure` | `STAGING_FOUNDATION_TFVARS` | Full current `jq -c . "$FV"` after the last edit, references only, if using the optional path |

4. [ ] **Choose one foundation owner.** This runbook uses SSO throughout.
   The infrastructure role has state, manifest and plan access only. Its separate
   provisioning policy was not approved or shipped. Leave the workflow off
   unless security has reviewed and attached the required scoped grants for
   inventory, provisioning, tagging, DNS, IAM, KMS grants, service-linked roles
   and destructive actions. Do not substitute administrator permissions.

   For later [automated foundation changes](../../.github/workflows/infra.yml),
   update the two environment variables, enable `STAGING_INFRA_ENABLED`, then
   dispatch **Staging foundation** on `master` with `action=plan` and current
   40-character `source_sha`. Approve the protected job. Copy its `plan_id`,
   `version_id` and `sha256` to `PLAN_ID`, `PLAN_VERSION` and `PLAN_HASH`.

```bash
aws s3api get-object --bucket "$DEPLOY" --key "envs/staging/foundation-plans/$PLAN_ID.tfplan" \
  --version-id "$PLAN_VERSION" "$OPS/hosted.tfplan" --query Metadata
test "$(openssl dgst -sha256 "$OPS/hosted.tfplan" | awk '{print $NF}')" = "$PLAN_HASH" || exit 1
terraform -chdir="$F" show "$OPS/hosted.tfplan"
```

   Check source metadata, plan bytes and scope privately at the same commit and
   tool versions. Dispatch `action=apply` with the identical `source_sha`,
   `plan_id`, `plan_version_id` and `plan_sha256`. Have the reviewer approve that
   exact version. On stale source, state or checksum, start at plan again. Keep
   plans out of GitHub comments and artifacts. Refresh the actual outputs.

## 10. Open only the test path and deploy

1. [ ] Verify both smoke jobs have approved reachability, the alarm arrived,
   migrations succeeded and CI is green on current `master`. Confirm the
   closed edge currently denies access. Edit **both** settings in one change.
   Substitute actual public egress CIDRs for these reserved examples.

```bash
edit_foundation '.network.client_ipv4_cidrs=["192.0.2.44/32","198.51.100.16/29"] |
                 .edge.ingress_enabled=true'
review_plan "$F" foundation test-ingress
```

   Confirm only authorized clients can reach 443 and the managed WAF rules
   stay in place. After approval run `apply_reviewed "$F" test-ingress` and
   `refresh_foundation`. Recheck the manifest before allowing any release.

```bash
jq -e '.resources | .telemetry_notifications_enabled=="true" and
  ([.cognito_pool_id,.cognito_client_id,.cognito_region,.api_base_url,.api_target_group_arn,
    .ecs_cluster_arn,.ecr_repository_url,.alarm_topic_arn,.api_log_group,.worker_log_group,
    .migration_log_group,.worker_task_role_arn,.api_task_role_arn] | all(length>0))' "$M"
curl --connect-timeout 10 --max-time 20 -sS -o /dev/null -w '%{http_code}\n' "$API/readyz"
```

   Before services, a load balancer 503 with a valid certificate can be expected.
   A DNS, TLS, WAF or connection failure from an allowed network needs investigation.
   An unapproved network must remain blocked.

2. [ ] If this is the **first ever** release, schedule the no-predecessor drill
   now. In isolated synthetic staging with the operator present, use a reviewed
   deliberately failing smoke expectation, e.g. temporarily set
   `SMOKE_EXPECTED_TERMS` to `["absent-fixture-marker-9472"]`. Follow the next
   step once. Require a post-rollout smoke failure, `stopped_failed_bootstrap`,
   no serving tasks and no accepted pointer. Restore the actual terms and repeat
   the entire CI sequence. This costs provider calls. If a predecessor already
   exists use a separate disposable environment for this test. Never delete
   accepted history to manufacture a first run.

3. [ ] Set repository variable `STAGING_DEPLOY_ENABLED=true`. Freeze unrelated
   pushes. Choose **Actions → CI → Run workflow → master**. Observe **Deploy
   staging** after success. This workflow follows successful same-repo push
   or manual CI for current `master`. A PR check alone cannot deploy. Verify
   the run's source SHA. If a newer commit supersedes it, review that commit
   and restart. Watch these phases in order.

   1. **Deploy** reuses or publishes the commit image, scans the registry digest,
      pins the manifest version, saves a candidate plan and runs a private
      migration. Require the exact migration task to stop with exit 0 within
      15 minutes before service changes.
   2. **Health** requires two running API tasks, one worker, zero pending, one
      completed deployment per service, exact definitions and image digests,
      plus healthy targets at both API private IPs. Check placement in both AZs.
   3. **Smoke** authenticates A/B, rejects invalid, ID and unprovisioned tokens,
      tests foreign 404s, uploads the WAV directly to S3, waits for transcript,
      summary and MDM, then checks retries, replay, signing, snapshot, export
      and shift close. Expect `transcription_summary_passed` and
      `auth_tenancy_replay_snapshot_sign_export_passed`. Summary and MDM each
      have five minutes, the whole client 15. On timeout inspect the printed
      synthetic UUIDs before retrying.
   4. **Accept** must print `release_accepted_after_smoke`. Inspect the S3
      record using the **Deploy staging** run ID and attempt. The CI run has
      a different ID. On an intentional failure inspect just the attempt,
      skip the acceptance checks and follow the failure procedure below.

```bash
RELEASE_ID=12345678901-1   # replace with actual run-attempt
aws s3api get-object --bucket "$DEPLOY" --key "envs/staging/releases/$RELEASE_ID.json" \
  "$OPS/attempt.json" --query VersionId
aws s3api get-object --bucket "$DEPLOY" --key envs/staging/accepted-release.json \
  "$OPS/accepted.json" --query VersionId
jq -e --arg run "$RELEASE_ID" --arg sha "$SHA" --arg version "$VERSION" '
  .phase=="accepted" and .release_id==$run and .commit==$sha and .architecture=="linux/amd64"
  and .migration.exit_code==0 and .inputs.manifest_version_id==$version and
  .inputs.image_digest==.digest and .inputs.services_enabled==true' "$OPS/accepted.json"
jq '{release_id,commit,digest,migration,task_definitions,accepted_at}' "$OPS/accepted.json"
aws ecs describe-services --cluster "$CLUSTER" --services ernote-staging-api ernote-staging-worker \
  --query 'services[].[serviceName,desiredCount,runningCount,pendingCount,taskDefinition]'
aws elbv2 describe-target-health --target-group-arn "$(jq -er .resources.api_target_group_arn "$M")" \
  --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]'
for path in healthz readyz v1/me; do
  curl -sS --max-time 15 -o /dev/null -w "$path %{http_code}\n" "$API/$path"
done
```

   Expect `200 / 200 / 401` without a bearer. Compare the registry digest,
   running tasks, attempt, accepted pointer and reviewed source. Save the S3
   version IDs. Record two **distinct** accepted commits before the normal
   rollback drill. On a new commit update the clean checkout and `SHA`, record
   the new digest and retain the predecessor.

### If a deployment fails or is interrupted

1. [ ] Pause new releases with `STAGING_DEPLOY_ENABLED=false`. This does not
   stop active jobs. Inspect Actions, the attempt record, the accepted pointer,
   ECS services, target health and the migration family. If no record was created,
   inspect CI, OIDC, registry and state access before retry. Protect data first.
   To isolate the edge, when the writer is idle run the following foundation
   change, review it, then `apply_reviewed "$F" isolate` and `refresh_foundation`.

```bash
edit_foundation '.edge.ingress_enabled=false | .network.client_ipv4_cidrs=[]'
review_plan "$F" foundation isolate
```

2. [ ] Inspect ECS running and stopped migration tasks and SQLx migration
   status privately. A cancelled runner can leave work running. Never submit
   a second migration until the first is reconciled. Use this decision table.

| Attempt phase | Action |
|---|---|
| `prepared` | Verify no service rollout. Check whether a migration completed despite the lost response. Repair forward. |
| `rollout_started` or `awaiting_smoke` with failed deploy/smoke | Watch `recover`. Matching migration maps or an explicitly reviewed complete pair in [release policy](../../ci/release-policy.json) permit restoring the previous commit, config, manifest and digest. Require rollback smoke and `rolled_back`. The candidate still failed. |
| Acceptance interrupted | Inspect both S3 versions. If smoke passed and the pointer advanced, reconcile attempt bookkeeping with the operator. Verify smoke evidence and unchanged pointer before retrying `accept`. Never certify a failed smoke. |
| `stopped_failed_bootstrap` or `stopped_forward_repair_required` | Verify services really stopped. Repair the candidate and deliver a new reviewed release. Never run a down migration or restore a pre-RLS binary. |
| Recovery interrupted or failed | Keep traffic isolated, inspect state and exact running definitions, then use the restricted procedure below. If restoration requires smoke, re-admit only the approved test route once safe. |

3. [ ] For an abandoned rollout requiring manual recovery, use a clean checkout
   of the **failed** commit with prior history, no local auto-loaded variables,
   and approved release-equivalent SSO. Set `RELEASE_ID` to the original
   run-attempt, then run the following only for a recoverable rollout phase.

```bash
export RELEASE_ID
export STAGING_RELEASE_CONFIG="$(jq -c . "$OPS/release-config.json")"
scripts/deploy-staging.sh recover
```

   If the record reaches `rollback_awaiting_smoke`, switch to the separate
   authorized smoke session. Set `API_BASE_URL` and `COGNITO_CLIENT_ID` from
   the restored record's `resources.api_base_url` and `resources.cognito_client_id`.
   Export those plus `AWS_REGION`, `SMOKE_SECRET_ARN`, `DEPLOY_ARTIFACTS_BUCKET`,
   `SMOKE_WAV_SHA256` and `SMOKE_EXPECTED_TERMS` from step 9. Run
   `scripts/demo-remote.sh`. Only after success switch back to release authority
   and run `scripts/deploy-staging.sh recovery-verified`. Never reuse an attempt
   ID for `deploy`. Re-enable and rerun the entire CI sequence after repair.
   See [recovery details](staging-deploy.md) for reconciliation.

## 11. Prove staging works and can recover

Use only authorized synthetic staging. Schedule fault tests with the operator,
pause automatic changes when appropriate and log the baseline and recovery
after each. Some checks need a separately approved diagnostic task, reporting
login or test client. The stack supplies no general-purpose shell on ECS or
public DB connection. Arrange those paths with the security owner. If absent,
keep the check open. Do not give an operator a runtime password to compensate.

### A. Sign in and follow one note

1. [ ] Use the manual synthetic user from step 8. With tracing off, capture
   a Cognito access token in memory. The following helper accepts a username,
   prompts privately and returns the token **only to a command substitution**.
   Never call it bare. Build the CLI before supplying credentials.

```bash
cargo build --locked -p er-cli --bin er-cli
synthetic_token() {
  python3 - "$CLIENT" "$1" <<'PY'
import getpass, json, subprocess, sys
data = {"ClientId":sys.argv[1],"AuthFlow":"USER_PASSWORD_AUTH",
        "AuthParameters":{"USERNAME":sys.argv[2],"PASSWORD":getpass.getpass("Synthetic password: ")}}
p = subprocess.run(["aws","cognito-idp","initiate-auth","--cli-input-json","file:///dev/stdin",
                    "--output","json"],input=json.dumps(data),text=True,capture_output=True)
if p.returncode:
    sys.exit("Synthetic sign-in failed")
token = json.loads(p.stdout).get("AuthenticationResult",{}).get("AccessToken")
if not token:
    sys.exit("Missing access token or additional challenge")
print(token)
PY
}
TOKEN=$(synthetic_token synthetic-manual) || exit 1
get_private() {
  printf 'Authorization: Bearer %s\n' "$TOKEN" |
    curl --silent --show-error --max-time 30 --header @- --output "$2" \
      --write-out '%{http_code}\n' "$API/$1"
}
get_private v1/me "$OPS/me.json"
jq '{org_id,clinician_id}' "$OPS/me.json"
get_private api-docs/openapi.json "$OPS/openapi.json"
cmp docs/api/openapi.json "$OPS/openapi.json"
get_private api-docs /dev/null
```

   Require 200, the expected organization and clinician, a matching
   [API snapshot](../api/openapi.json) and an authenticated UI. Verify both
   documentation paths reject unauthenticated requests. Confirm the intended
   mobile client handles the current schemas.

2. [ ] On an isolated single-user machine, launch
   `ER_SERVER_URL="$API" ER_TOKEN="$TOKEN" ./target/debug/er-cli`. Verify
   remote mode. Enter these commands **inside the CLI** one at a time. Replace
   the example file path with the absolute path to the approved WAV.

```text
new Synthetic ankle pain
start dictation
audio /secure/staging/smoke.wav
stop
reload
transcript
note
lab SyntheticMarker 2 units
mdm
reload
note
review
sign
export
quit
```

   Wait for a completed upload, a merged HPI before `mdm` and a nonempty MDM
   before review. Repeat `reload` after delayed work. A 30-second CLI timeout
   ends observation only. In a controlled delay test, verify completion after
   relaunch without a duplicate chunk or job. Reopen on a fresh client to
   verify the same signed chart. Quitting leaves the shift open. After confirming
   the expected synthetic account and shift, end it explicitly. Expect 200
   for the active shift, 200 on close and then 404 for no active shift. Keep
   terminal output private.

```bash
test "$(get_private v1/shifts/active "$OPS/active.json")" = 200 || exit 1
SHIFT_ID=$(jq -er '.shift_id | select(test("^[0-9a-f-]{36}$"))' "$OPS/active.json") || exit 1
printf 'Authorization: Bearer %s\n' "$TOKEN" |
  curl -sS --max-time 30 --header @- --request POST -o /dev/null -w '%{http_code}\n' \
    "$API/v1/shifts/$SHIFT_ID/end"
get_private v1/shifts/active /dev/null
unset TOKEN
```

### B. Verify boundaries and monitoring

1. [ ] **Private connectivity.** Run the [per-subnet probe procedure](network-verification.md)
   separately in each task subnet with the relevant process identity. Check
   actual ENIs, DNS, ECR pull, logs, own-secret injection, Cognito JWKS, S3,
   queue URL resolution, Deepgram and Bedrock TLS. Check `pg_stat_ssl` over the
   real RDS hostname and bundled CA. Require wrong hostname/CA failures. Verify
   unrelated secrets, buckets and queues are denied. Use queue operator access
   for attributes. Record successful worker invocations, not just an admin test.

2. [ ] **Tenant access.** From the synthetic client use A and B to compare
   `/v1/me`. Confirm different orgs and 404 for foreign events, notes, exports,
   snapshots, capture audit, jobs, shifts and audio. Test missing, expired,
   dev, ID, wrong-pool, wrong-client and unprovisioned credentials for 401.
   In approved private non-owner tests run reads without an org filter, attempt
   a foreign insert inside a rolled-back transaction and reuse the connection.
   Require tenant-only results, denied writes and no leaked session context.
   Confirm read/export attempts appear in `access_audit` and the API role cannot
   read or change that history. On a disposable clone verify audit failure
   blocks reads with 503.

3. [ ] **Offboarding.** Use a disposable user created specifically for this test.
   Match the user's subject and single-row membership file. Keep an unexpired
   token and verify 200 before disabling sign-in and globally signing out in
   Cognito. Never revoke CI users for this test.

```bash
DISPOSABLE=synthetic-revoke-drill
SUBJECT=$(subject_for "$DISPOSABLE") || exit 1
jq -e --arg sub "$SUBJECT" 'length==1 and .[0].cognito_sub==$sub' \
  "$OPS/disposable-member.json" || exit 1
TOKEN=$(synthetic_token "$DISPOSABLE") || exit 1
test "$(get_private v1/me /dev/null)" = 200 || exit 1
check_staging || exit 1
aws cognito-idp admin-disable-user --user-pool-id "$POOL" --username "$DISPOSABLE"
aws cognito-idp admin-user-global-sign-out --user-pool-id "$POOL" --username "$DISPOSABLE"
jq 'map({org_id,cognito_sub})' "$OPS/disposable-member.json" > "$OPS/revoke.json"
prepare_membership revoke "$OPS/revoke.json"
run_private_task onboarding revoke-drill || exit 1
get_private v1/me /dev/null
unset TOKEN
```

   Require `revoked` and 401 with the same token at the next auth check across
   both tasks. Confirm no refresh. Disabling Cognito alone leaves offline JWT
   validation possible. Already admitted work may finish. See [offboarding](auth-onboarding.md).

4. [ ] **Shared quotas.** With fresh synthetic identities, pace requests through
   both replicas in a single UTC minute per test. Expect request 61 general,
   6 MDM or 31 audio intents to get 429 with `Retry-After: 60`. Confirm admission
   resumes in the next window. Count all setup and retry calls. MDM and audio
   also consume general quota. Do not repeatedly submit chargeable jobs.

5. [ ] **Edge and uploads.** From an allowed external client verify TLS 1.2/1.3
   with hostname validation, no older TLS and no plaintext access. Follow the
   [edge test matrix](compute-edge-verification.md) for small and >8 KiB valid
   event/snapshot bodies, >2 MiB rejection, wrong content types, WAF blocks and
   readiness failure on isolated DB loss. Under a new synthetic encounter,
   request a signed PUT, upload with the exact key and type, then complete.
   Test changed key, changed type, anonymous GET and natural 15-minute expiry
   for denial. Never send the API bearer to S3. In a controlled replay overwrite
   the same key before expiry after completion. Verify the worker uses the
   original bound version/ETag, recompletion cannot change it and both versions
   are encrypted. Follow [storage tests](data-verification.md).

6. [ ] **Privacy canary.** Send distinctive fabricated markers such as
   `SYN-CANARY-042` in synthetic bodies, headers, query strings, invalid tokens
   and controlled errors. Search all five log groups, RDS engine logs, ECS
   failure reasons, deployment artifacts and dashboards in the test window.
   Verify no canary, provider body, clinical URL or credential leakage. Inspect
   ALB/WAF logging settings, CloudTrail delivery, digest validation and denied
   audit reads separately. AWS metadata in restricted audit storage needs its
   own review. Follow [telemetry verification](telemetry-verification.md).

### C. Rehearse failures, restore and rotation

1. [ ] **Worker replacement.** Start a known synthetic job. In ECS → cluster →
   worker service → Tasks select the one running worker and stop it with a
   drill reason. Observe replacement, lease expiry/retry, event counts after
   fresh replay and any extra provider charges. Verify one durable result
   or an explicit failure. Test the dispatch outbox by interrupting dispatch
   after acceptance on a controlled test path. Require eventual queue delivery
   without a returning client. Check an abandoned pending upload becomes
   `failed/upload_expired` after 24 hours.

2. [ ] **Dead-letter queue (DLQ).** In an isolated synthetic window first
   record zero visible and in-flight messages. With the scoped operator send
   one approved harmless, undecodable test message, e.g. `{"kind":"SyntheticDrill"}`,
   to the staging jobs queue. Track its ID only. Verify redelivery, DLQ after
   the configured receive limit, actual email and acknowledgement. Identify
   the known drill message and reconcile it with the queue owner. Never
   blindly redrive poison input, purge queues or discard unexplained messages.
   Test a repairable case separately, one message first. See [queue recovery](runbook.md).

3. [ ] **Private restore.** Freeze one completed synthetic patient, record
   its org, patient UUID and UTC time, and wait for `LatestRestorableTime`
   to cover that time. Follow [PITR rehearsal](runbook.md#pitr-rehearsal)
   for exact restore arguments and verifier environment. Use a new encrypted,
   isolated `-drill` database, subnet group and verifier-only security group.
   From the approved private verifier host run
   `cargo run --locked -p er-server --bin er-restore-verify` using securely
   injected non-owner read access. Require matching event counts, ordering
   and replay digests. Never attach a worker or live queue. Measure data-loss
   window and elapsed restore time against agreed targets (proposed staging
   RPO 5 minutes and RTO 60 minutes). Verify the disposable ID before cleanup.
   Account for newer jobs, outbox entries, audio and provider work separately.

4. [ ] **Migration and rollout.** After two accepted commits, snapshot service
   revisions and counts. Exercise a reviewed, deliberately failing pre-rollout
   migration on isolated synthetic staging. Require exit failure and unchanged
   services. Never edit live migration checksums. Separately run an approved
   staging candidate with identical migrations and an API startup failure.
   Require previous source, config, manifest and digest restored, rollback
   smoke passed, accepted pointer unchanged and failed candidate still red.
   Rehearse runner interruption and step 10 reconciliation. Remove all fault
   changes and accept a clean release. See [failure exercises](staging-deploy.md#rollback-interruption-and-failure-exercises).

5. [ ] **Maintenance rotation.** Check RDS-managed master last/next rotation
   dates. Verify bootstrap after a managed rotation. For runtime credentials,
   pause deployment, close ingress as in step 10, drain work and use the
   reviewed release root with accepted inputs and `services_enabled=false`
   to stop services. This removes release-managed services. Verify no old
   tasks/connections remain. Repeat steps 6–7 with the accepted operator image,
   a **new** rotation record and unique task labels. Promote, migrate and
   verify old logins fail in restricted tests. Reopen the test path and run
   the full deployment and smoke. For Deepgram issue a replacement, write
   the new version, replace worker tasks, prove transcription, revoke the
   old key and confirm denial. Assign quarterly and compromise rotation.
   Updating a secret alone leaves existing tasks using the old value.
   Record dates and version IDs in [rotation evidence](runbook.md#rotation).

6. [ ] **Disabled production control.** Inspect [the inactive workflow](../../.github/workflows/promote-production.yml)
   first. Only while it still has no environment, no OIDC and exits explicitly,
   dispatch it with the accepted staging record reference. Expect deliberate
   failure and no AWS activity. Confirm both production examples are disabled.
   This test ends when a real promotion workflow replaces it.

## 12. Measure load and cost, then sign off staging

1. [ ] Check the deployed worker definition's `DEEPGRAM_MICROS_PER_MINUTE`.
   Example conversion only — $0.009/min would be `9000`. The current
   [deployment script](../../scripts/deploy.py) accepts exactly six config
   keys and omits `deepgram_micros_per_minute` from its release inputs.
   The default is zero and receipts are **unpriced**. Before measured cost
   acceptance, implement and review forwarding the contracted rate into
   recorded candidate and rollback inputs, test it and redeploy. Adding a
   seventh GitHub JSON field alone fails validation. Never treat zero as free.

2. [ ] Obtain approval for a bounded paid test. Start with one dedicated
   clinician, no open shift and one approved synthetic WAV. This **short**
   example keeps the test inside the access-token lifetime. Use an encrypted,
   private temporary location for the token file. Do not enable HTTP debugging.

```bash
(
  set -e
  creds=$(mktemp "$OPS/k6.XXXXXX")
  trap 'rm -f "$creds"' EXIT
  TOKEN=$(synthetic_token synthetic-load-1)
  printf '%s' "$TOKEN" | jq -Rs '[{token:.}]' > "$creds"
  unset TOKEN
  date -u
  BASE_URL="$API" ACK_SYNTHETIC_LOAD=yes PROVIDERS=real CLINICIANS=1 PATIENTS=3 \
    ENCOUNTERS=8 SHIFT_SECONDS=1200 POLL_SECONDS=10 CREDENTIALS_FILE="$creds" \
    AUDIO_FILE="$WAV" SUMMARY_FILE="$OPS/mini-summary.json" k6 run load/shift.js
  date -u
)
```

   Record start and end even on failure. Wait for jobs to settle, then close
   synthetic shifts explicitly. Check for stale files after an interrupted test.
   Verify [the load guide](../../load/README.md) thresholds. Require API p95
   below 300 ms, real MDM p95 below 30 seconds, all patients complete, no
   errors, throttles, duplicate acknowledgements with changed sequence IDs
   or outstanding work.

3. [ ] **Full profile remains blocked.** Eighteen patients polled every ten
   seconds require 108 reads/minute per clinician before writes, above 60.
   The hour-long run also needs authentication through drain and MDM after
   the 60-minute access token expires. Review a multiplexed sync or capacity
   change and implement an approved token-refresh path. Confirm provider quotas,
   shared egress/WAF limits and budget. After resolving these, rerun the same
   real harness with ten distinct credentials, `CLINICIANS=10 PATIENTS=18
   ENCOUNTERS=8 SHIFT_SECONDS=3600 POLL_SECONDS=10`. Require 180 patients,
   1,440 encounters and 2,160 chunks. Keep the smaller run labelled separately.

4. [ ] From the scoped queue session inspect **both** queues until visible and
   in-flight counts are zero. In a private reporting session set `ORG_ID`,
   `FROM_UTC` and `TO_UTC` to the exact isolated organization and half-open
   window covering submission through drain. Use a reviewed read-only reporting
   connection with verified TLS. The API login lacks the required access.

```bash
for queue in stt_queue_url stt_dlq_url; do
  aws sqs get-queue-attributes --queue-url "$(jq -er ".$queue" "$OPS/data.json")" \
    --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible
done
```

```bash
psql -X -v ON_ERROR_STOP=1 -v org_id="$ORG_ID" -v from_utc="$FROM_UTC" -v to_utc="$TO_UTC" \
  -f load/verify.sql -f docs/ops/cogs.sql
```

   Require zero duplicate events and undispatched rows, expected completed
   job/chunk counts, no unexplained failures, attributed STT seconds and nonzero
   provider costs. Repeat eligible synthetic MDM work on a fresh case and inspect
   `cache_read_tokens`. Record misses honestly. Compare actual worker calls,
   retries and receipts with settled provider exports for that same window.
   Use this example format for `$OPS/costs.json`. Replace **all** figures with evidence.

```json
{"bedrock":{"ledger_micros":120000,"invoice_micros":121000},
 "deepgram":{"ledger_micros":90000,"invoice_micros":92000}}
```

   Run `python3 scripts/reconcile-costs.py "$OPS/costs.json"`. Both providers
   must be within 5%. Include idle/shared infrastructure, provider minimums,
   resource counts, peak DB connections and memory in the monthly estimate.
   Unsettled invoices leave the gate pending.

5. [ ] From a clean checkout at accepted source, reinitialize both staging
   roots with the same backend. Use the exact foundation file that generated
   the accepted manifest, including the original `generated_by`, and read the
   current accepted record again using step 10. Run both plans separately.

```bash
jq -e .inputs "$OPS/accepted.json" > "$OPS/accepted.tfvars.json"
terraform -chdir="$F" plan -input=false -detailed-exitcode -var-file="$FV"
echo "Foundation exit code $?"
terraform -chdir="$R" plan -input=false -detailed-exitcode -var-file="$OPS/accepted.tfvars.json"
echo "Release exit code $?"
```

   Require both exit codes to be 0. Code 1 means error and 2 means changes.
   Investigate drift before applying anything.
   Complete the evidence records in step 1, including version IDs, alarm owner,
   rollback and recovery results. **A passing smoke alone leaves staging acceptance open.**

6. [ ] After testing, remove temporary grants, runner exceptions and drill
   resources. Close ingress and pause automatic staging deployment during
   extended idle periods. If stopping services use the reviewed maintenance
   procedure in step 11. NAT, ALB, RDS, storage and other resources can still
   accrue charges. Assign a date to check billing and synthetic-data expiry.
   Reopen through review and re-verify the accepted state before subsequent use.

## 13. Close the production engineering gaps

**Stop here for production on this checkout.** The [promotion contract](production-promotion.md)
is inactive. The following are deliverables for reviewed changes. No switch,
GitHub variable or console-only setup can complete them today. Start design and
approvals in parallel with staging. Require live staging acceptance and the
production contract before activating resources.

1. [ ] **Choose the production boundary.** Record a separately approved AWS
   account, Region, SSO principals, budget, on-call contacts, DNS zone and
   processing locations. Example design values only — account `111122223333`,
   profile `ernote-prod-operator`, `us-east-2`, `api.example.com`, VPC
   `10.50.0.0/16`. Check network overlap and approve per-AZ NAT, database
   availability, failover, backup and restore targets. Existing `prod/` keys in
   the staging bootstrap establish no production ownership. Decide on an
   isolated backend or explicitly reviewed cross-account trust, KMS, state
   recovery and MFA-delete policy. The committed backends specify Ohio.

2. [ ] **Wire production authentication.** The [production foundation](../../infra/envs/prod/foundation/locals.tf)
   currently publishes no Cognito IDs. [Compute](../../infra/modules/compute/main.tf)
   requires `cognito_pool_id`, `cognito_client_id` and `cognito_region`. Add
   a production pool/client using [the auth module](../../infra/modules/auth/main.tf)
   with `synthetic_smoke_exception=false`, mandatory MFA, no self-registration
   and no client secret. Review session/refresh lifetimes for a full shift,
   recovery, exact redirects and hosted domain if needed. Wire the pool ARN
   to onboarding, publish the three identifiers, validate them in release and
   test missing, wrong-Region, wrong-client and staging values fail closed.

3. [ ] **Build production authorization.** [CI role templates](../../infra/modules/identity/ci.tf)
   require staging and a synthetic smoke secret. Implement independent
   production infrastructure, release and test permissions. Protect the
   `prod` GitHub environment with required reviewers, branch restrictions
   and prevention of self-approval where supported. Verify exact OIDC subjects
   and negative trust tests before granting deployment permissions. Define an
   approved MFA-compatible synthetic validation path. Never copy staging
   passwords, the password grant, tenants, fixtures with real identities,
   provisioning grants or cleanup routines.

4. [ ] **Implement promotion and recovery.** Replace the deliberate failure
   workflow only after review. It must read the exact accepted staging record
   version, validate digest, architecture, commit, migration hashes, current
   scan exceptions and evidence, then preserve image bytes across accounts.
   Verify destination manifest, layers and digest. Require a reviewed config
   diff, immutable production manifest pin, private migration, target and task
   verification, independent smoke, accepted-record update and tested recovery
   on interruption. [deploy.py](../../scripts/deploy.py) hard-codes staging.
   Never point it at the production account. Require tests showing rejection
   of substituted digests, staging credentials and incompatible rollback.

5. [ ] **Complete the phone's Release path.** The [Debug connection](../../ios/ErNote/Debug/DevelopmentConnectionView.swift)
   accepts an in-memory pasted token. Release excludes it. Implement real
   Cognito login and MFA against the existing pool, refresh and revocation,
   `/v1/me` account binding, account-scoped local storage, sign-out with queued
   work, and environment-specific HTTPS config. Verify no dev keys or provider
   keys ship. Finish [Phase 5 requirements](../planning/phase5/phase5.md)
   including Watch controls, consent, document generation, reviewed updates,
   reassignment and device protection. An unfinished capability stays open.

6. [ ] **Run the connected staging build first.** Take the exact staging
   origin, Region, pool and client IDs from the accepted release's `resources`.
   Use a dedicated synthetic account. Sign in, create a shift and two visits,
   record speech, verify direct PUT, switch, resume and sync. Confirm the server
   merged the right visits, MDM and export survive relaunch, and offline retries
   drain once. Compare with [iOS setup](ios-development.md) and the
   [phone drill](phase5-step5-3-phone-test.md). Fixture previews and the
   local-only board cannot close this test. Close step 1's pre-PHI decisions
   with the designated reviewers before production activation.

## 14. Provision and accept production after approval

**Future execution order.** Use the reviewed production tooling from step 13.
Do not run any staging helper in this section. Keep clinical use disabled.
Record the deployed values in a separate production evidence file.

1. [ ] **Confirm identity in a fresh session.** Do not reuse staging shell
   variables, work directories, backend files or cached Terraform data. Replace
   both examples from the independently approved production inventory.

```bash
set +x
umask 077
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_ENDPOINT_URL
export AWS_PROFILE=ernote-prod-operator AWS_REGION=us-east-2 AWS_DEFAULT_REGION=us-east-2
export AWS_PAGER=""
PROD_ACCOUNT=111122223333
aws sso login --profile "$AWS_PROFILE"
aws sts get-caller-identity
test "$PROD_ACCOUNT" != 657615279057 &&
  test "$(aws sts get-caller-identity --query Account --output text)" = "$PROD_ACCOUNT" || exit 1
```

2. [ ] **Establish protected state.** Inventory account buckets, KMS keys, OIDC
   and existing state first. For a new dedicated Ohio account, in an isolated
   bootstrap checkout follow [first creation and migration](staging-deploy.md).
   Use exact production trust principals, review the local plan, create the
   buckets, restore the S3 backend block and migrate with `init -migrate-state`.
   Verify object version/encryption, resource addresses, backup recovery, native
   locking, denied cross-environment reads and two clean plans before retiring
   local copies. Reuse the verified backend on subsequent runs.

3. [ ] **Prepare disabled inputs.** In a clean production checkout use
   [foundation](../../infra/envs/prod/foundation/terraform.tfvars.example)
   and [release](../../infra/envs/prod/release/terraform.tfvars.example)
   examples with the approved account, project, region and production deployment
   bucket. Set the production deployment key ARN on foundation. Set `PROD_OPS`
   to an absolute protected directory. Build `prod-foundation.backend.hcl` and
   `prod-release.backend.hcl` there using step 4's file format with the verified
   production state bucket, key ARN and respective production state roles
   from the production bootstrap output. Save the inputs there as
   `foundation.tfvars` and `release.tfvars`. Keep `enabled=false` in both and
   `services_enabled=false` in release for the first inspection.

```bash
for root in foundation release; do
  terraform -chdir="infra/envs/prod/$root" init -reconfigure -input=false \
    -lockfile=readonly -backend-config="$PROD_OPS/prod-$root.backend.hcl" || exit 1
  terraform -chdir="infra/envs/prod/$root" plan -input=false \
    -var-file="$PROD_OPS/$root.tfvars" || exit 1
done
```

   Expect no production workload creation or destruction. Confirm state keys
   `prod/foundation/terraform.tfstate` and `prod/release/terraform.tfstate`.
   Stop on any existing workload before using disabled inputs.

4. [ ] **Review and create the closed foundation.** Supply explicit
   `db_multi_az`, `db_backup_retention_days`, `audio_retention_days` and
   `audio_noncurrent_version_retention_days`. The sample `true` and 35 backup
   days require approval. The two null audio periods must be replaced by the
   signed policy. Verify holds and deletion across versions, replicas, exports
   and backups before expiry can run. Include production auth, private network,
   KMS, DNS/ACM, WAF, audit, operator roles, alarms, capacity and budget.
   Only after approval set foundation `enabled=true` in the reviewed change.
   Apply the exact protected plan with ingress closed. Repeat step 5's console
   checks, verify real alert delivery and save the production manifest version.

5. [ ] **Promote the candidate.** Supply the accepted staging object key and
   version, e.g. `envs/staging/releases/12345678901-1.json` plus its exact
   VersionId. Compare the accepted pointer and evidence. Authorize transfer
   of the same digest to production ECR through the reviewed workflow.
   Compare `imageDigest` in both registries. Never rebuild. Pin the verified
   digest for production operator templates.

6. [ ] **Seed private dependencies.** Write the separate contracted production
   Deepgram secret using the write-only path. Verify the approved worker
   Bedrock profile, destination IAM and reviewed pricing. With production
   operator outputs repeat the stage → render → private bootstrap → exit
   verification → promote sequence from step 7 using new account-specific
   ARNs and a new rotation record. Enable rendering in the production release
   root with `enabled=true`, exact manifest version and image digest, keeping
   services off. Verify owner migration, grants, RLS, versioned audio access
   and outbox dispatch before promotion can start services.

7. [ ] **Test before clinician access.** Enable verified notifications, admit
   only approved validation traffic, pin the resulting manifest and approve
   the protected service rollout. Verify two healthy API targets and the
   worker on the promoted digest. Complete the production-specific synthetic
   end-to-end flow with MFA and a segregated test tenant. Check tenant denial,
   real provider receipts, latency, logs, notification, restore, rollback and
   forward repair evidence. Conduct failure injection only in an isolated
   rehearsal. Verify both production roots converge, remove temporary access
   and record the production accepted version, digest and prior rollback.

8. [ ] **Enroll Joey.** Verify his identity through hospital-approved channels.
   Create his individual production user, complete MFA and recovery setup,
   retrieve the actual pool `sub` and match it to the approved hospital org UUID
   with a second reviewer. Through the approved private onboarding path apply
   the mapping once and verify an unchanged repeat. Protect identity details
   from task metadata and logs. Have him sign in on his device, verify `/v1/me`
   and test only approved synthetic records. Check a different org is invisible.
   Record a tested revocation path using a disposable account.

## 15. Run the shadow shift with Dr. Joey

**Synthetic only, on the signed production build.** Book his longest scheduled
shift length and a private space. No live Epic chart or nearby patient audio.
Use [Phase 5's acceptance criteria](../planning/phase5/phase5.md#what-shift-ready-means)
and retain a run sheet with timings, results and deviations.

1. [ ] Archive with the organization signing team, review privacy manifests,
   distribute via TestFlight and verify Joey's installed build number,
   production API origin, accepted digest, iPhone, paired Watch and OS versions.
   Confirm the operator can see health, alarms and queue depth and can be reached.

2. [ ] Test sign-in, MFA, expiry/refresh, protected storage, app lock, privacy
   shield, backup exclusion, deletion and lost-device response. On hospital
   Wi-Fi and approved cellular, verify an authenticated sync **and** a chunk
   upload. Rehearse captive-portal expiry, blocked TLS and an offline interval.
   Require visible queued work and one successful drain after recovery. Resolve
   inspection with IT. Never disable certificate validation.

3. [ ] Start one shift, create all six invented visits and interleave them.
   Use the Watch to switch where indicated. Confirm the active recording
   patient before every recording, even while viewing another chart.

| Visit | What Joey does | What the observer checks |
|---|---|---|
| RM 1, ankle | Simulate consent, record, pause for results, switch away and return twice | Three ordered snippets, no recording of the wait, one merged HPI |
| RM 2, headache | Simulate decline, use approved private solo dictation, try to resume ambient | No ambient capture or inherited consent |
| RM 3, cough | Switch from the Watch, go offline, save, relaunch and reconnect | Correct patient, visible pending work, recovery without duplicates |
| RM 4, nausea | Generate MDM, add then correct a synthetic result | Each refresh offered for review, edits preserved and no silent replacement |
| RM 5, wrist | Use a saved template and generate separate admission, discharge and custom drafts | Correct version and attribution, independent review, source unchanged |
| RM 6, back pain | Deliberately misassign one synthetic snippet and correct it before signing | Both charts reconciled, history intact, signed records immutable |

4. [ ] Review every draft against its scripted facts, correct it, sign and
   export only to the approved training destination. Check clipboard policy,
   lock/relaunch and sign-out with pending work. Close the shift and reconcile
   all six charts on the phone and server. No unexplained unsigned notes,
   missing chunks, stuck jobs or duplicate derived events.

5. [ ] Record control, transcription and MDM latency, battery, memory, thermal
   behavior, edits, attribution issues, interruptions and unprompted feedback.
   The project target is at most 50% phone battery drain per eight hours and
   at least 25% remaining after twelve. Rehearse one forced termination and
   a consent withdrawal. Fix failures and repeat affected tests on the exact
   candidate, including a fresh rehearsal after material changes.

## 16. Make and document the real-shift decision

**Default decision — no patient use.** Phase 5 and the shadow shift use invented
cases. Hold the separate Real-Shift Gate **after Phase 6**. Record the following
in the restricted go/no-go sheet before the first patient.

- [ ] **Before the shift** — the named approvers confirm every step 1 decision,
  site permission, provider term and live gate covers this precise release.
  Verify production health, backups, alarms, capacity, on-call coverage and
  the absence of active incidents or unreviewed changes. Confirm Joey's phone
  and Watch are charged, signed in, synced and pointed at production.
- [ ] **At handoff** — record `site | UTC window | TestFlight build | backend
  digest | rehearsal evidence | approvers and times | on-call/backup | GO or
  NO-GO`. A missing approval, failed drill or uncertain identity means NO-GO.
  Agree that Joey's normal Epic workflow remains available throughout.
- [ ] **For every encounter** — follow the approved notice and consent process,
  verify patient and mode, stop on refusal or withdrawal and review and sign
  every note before transfer. Verify the destination chart. Epic remains the
  record of care.
- [ ] **Stop immediately** on wrong-patient attribution, unexpected recording,
  potential PHI exposure, lost/corrupt notes or unreliable recovery. Stop capture
  and export, revert to normal documentation, reach Zach and the hospital's
  incident contact, and follow [incident response](runbook.md). Preserve
  restricted evidence, contain access and reconcile pending work. No patient
  details in ordinary alerts. Resume only after authorized clearance.
- [ ] **After the shift** — reconcile the roster, exports, unsynced work,
  provider usage and alerts with Joey. Document exceptions, follow-up owners
  and the decision about the next shift. Keep the pilot limited to its approved
  scope.
