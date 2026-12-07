# ACE Deep Dive — Interview Study Guide

A section-by-section walkthrough of the `ace/` crate family, mapping every claim in two
interview answers to the exact code that implements it.

The two questions this supports:

1. **IaC** — "Explain the principles of Infrastructure as Code and describe a project where
   you used tools like Terraform."
2. **Distributed systems** — "How would you design a scalable, reliable architecture that
   handles increasing load while maintaining high availability?"

--- 

# Part 1 — The IaC answer, section by section

## 1. "Operators declare resources in small TOML files" — the declarative layer

**The directory contract.** Everything starts with a working directory named
`<accountkey>@<region>` (e.g. `atyou@us-east-1`). At startup, `PathAccountKeyRegion::parse`
(`ace/core/ace-core/src/lib.rs:116`) splits the directory's basename on `@` to derive the AWS
account key and region — so *the identity of the environment is encoded in the filesystem*,
not in a flag you can pass wrong. `load_env()` then builds the `Application` struct
(`lib.rs:149`), which is essentially the directory layout promoted to typed fields:
`etc_path` (your declarations), `terraform_path` (generated output), `packer_path`,
`bin_path` (downloaded tools), `data_path` (facts read back from the cloud),
`ca_path`/`vpn_path` (PKI), and a `Repo` holding a `git2::Repository` behind a tokio mutex.
Every subsystem receives this struct, so nothing ever computes a path ad hoc.

**The TOML schema.** A declared EC2 instance is the `Instance` struct in
`ace/core/ace-db/src/etc/instance.rs:13`. Three details do a lot of work:

- `#[serde(deny_unknown_fields)]` — if you typo `volume_sise = 50`, deserialization *fails*
  instead of silently ignoring the key and giving you a 20 GB default. That's your first
  validation gate, at parse time.
- Defaults are functions: `default_instance_type() → "t3.micro"`, `default_volume_size() → 20`,
  `default_use_elastic_ip() → false`. Declarations stay minimal; policy lives in code.
- `#[serde(skip)] pub source: PathBuf` — every parsed record remembers which file it came
  from, so every downstream error (e.g. `DeserializeAmiGraphkey(String, PathBuf)` in
  ace-graph) can point at the offending file. This is the pattern that makes a homegrown IaC
  tool debuggable.

Note the naming: "ace-db" is not a database server — it's the **file-backed data access
layer**. `etc/` = what you declared, `data/` = what the cloud reported back. That split *is*
the desired-state/observed-state distinction that defines IaC.

## 2. "A typed resource graph" — ace-graph

**GraphKeys are typed addresses.** `GraphKey` (`ace/core/ace-graph/src/lib.rs:97`) is a giant
enum — `Ami`, `App`, `AwsElb`, `Bucket`, `Instance`, `IamRole`, … — where each variant may
nest further enums. A derive macro (`GraphKeyDerive`, from `ace-proc`) generates
serialization to a compact text form like `gk(ins(db(myserver)))` and parsing back
(`GraphKeyExt::deserialize`, `lib.rs:83`). Two consequences:

- In TOML you reference other resources by graphkey *string*
  (`ami = "ami(pkr(ubuntu-22-04-postgresql))"`), but the moment it's loaded, it becomes a
  typed enum — an invalid reference is a structured error naming the source file, not a
  Terraform failure 30 seconds into an apply.
- `serialize_dashed()` (`lib.rs:72`) squashes the serialized key through a
  `[^a-zA-Z0-9]+ → -` regex to make cloud-safe identifiers. **This is how Terraform resource
  names stay stable and collision-free**: they're derived mechanically from the typed
  identity, never invented at a call site.

**Instances come from three sources, merged.** `ins::select_result`
(`ace/core/ace-graph/src/ins.rs:199`) is the "compiler front end":

1. **Built-in instances synthesized from config.** If `etc/config.yaml` has an `[ace]`
   section, the function *pushes an Ace instance into the list* (`ins.rs:219-240`) with
   hardcoded policy: subnet `Ace`, AMI `Packer(Ubuntu2204Ace2)`, elastic IP `true`,
   `source: "built-in"`. Same for `Vpn` (forced `t3.micro`, OpenVPN AMI, UDP 1194 open to the
   world — `openvpn_ingress`, `ins.rs:588`), `Graylog`, and `Deploy` (which gets
   `IamRole::Deploy` attached). The presence of a config section *is* the declaration; the
   shape is policy in code.
2. **TOML instances** via `construct()` (`ins.rs:440`), which converts the serde struct into
   the domain struct and — critically — **injects default ingress**: SSH from the VPC CIDR
   and SSH from `config.my_ip` are appended to whatever you declared (`ins.rs:461-472`). You
   cannot forget to leave yourself a way in.
3. **Referential integrity checks at load time.** If the TOML names an `instance_profile`,
   `construct()` calls `iam_role::get` and fails with `VerifyIamRoleExists` if the role isn't
   declared (`ins.rs:499`, and again in the generator at `terraform/instance.rs:94`).
   Dangling references die before a single line of HCL exists.

Also note the `select_result → Vec<Result<T, E>>` convention used everywhere: parse errors
are *collected per record* rather than aborting at the first, so a listing command can show
you every broken file at once, while `select()` (the strict wrapper) bails on the first error
for build paths.

## 3. "ace build compiles that into Terraform files" — the generation pipeline

`terraform::build` (`ace/core/ace-core/src/terraform/mod.rs:116`) is the whole compiler back
end:

**The `Output` accumulator** (`mod.rs:57`) has two halves: `contentmap` (HCL text keyed by
optional file suffix — `save()` writes `prefix.tf` or `prefix.suffix.tf` into
`terraform_path`) and `outputs` (a list of `(name, terraform_expression)` pairs — note the
values are *expressions* like `aws_vpc.vpc_main.id`, not values; they're resolved by
Terraform at apply time).

**The string macros** (`ace/shared/garbage/src/lib.rs`) are the templating engine, and
they're smarter than they look:

- `JE!(x)` = `serde_json::to_string(&x).unwrap()` — every dynamic value is emitted as a
  **JSON-encoded string**, which is also a valid HCL string literal. This is the
  injection-safety mechanism: a hostname containing a quote can't break out of the generated
  HCL, for the same reason parameterized SQL beats string concatenation.
- `CNSL!` concatenates fragments, then dedents at runtime: it strips the common leading
  whitespace of the block and *panics* if the first/last lines aren't blank — enforcing that
  every template in the codebase is written as an indented raw string inside
  `#[rustfmt::skip]` blocks and still produces clean flush-left HCL. `STSL!` is the
  compile-time-string-only variant; `JN!` maps an iterator through a formatter and joins —
  used to splice lists into templates.

**Determinism.** `instance::generate` sorts all instances by serialized graphkey before
generating: *"This prevents undeterministic ordering to the output"*
(`instance.rs:32-33`). Without it, HashMap iteration order would shuffle resources between
runs, and every `ace build` would produce a giant meaningless git diff. Deterministic output
is what makes "review the diff, then apply" a workable workflow.

**Reconciliation of the file set itself.** After writing, `build` collects every filename it
just wrote into `names`, then walks `terraform_path` and **deletes any `*.tf` file not in
that list** (`mod.rs:273-286`). This closes a classic generator loophole: if you delete a
bucket from TOML, its old `.tf` file doesn't linger and keep the resource alive. The
generated tree is fully owned by the generator — the same "no orphans" property Terraform
itself provides for cloud resources, applied one level up.

## 4. "Outputs flow back instead of being hand-copied" — closing the loop

At the end of `build`, the `data_output` block (`mod.rs:214-244`) generates a Terraform
`local_file` resource whose `content = jsonencode({ ... })` splices in *every* output pair
from every generator — instance IPs, zone IDs, NS server lists, bucket ARNs — and whose
`filename` is `data/terraform.output.json` (with `file_permission = "0600"`).

So the flow is: **TOML → generated HCL → `terraform apply` → AWS assigns real values →
Terraform writes them into `terraform.output.json` as a side effect of the apply itself.**
Then `ace_db::data::terraform_output::get`
(`ace/core/ace-db/src/data/terraform_output.rs:36`) deserializes that file into a typed
`TerraformOutput` struct — every field an `Option`, and a missing file returns `Default`
rather than erroring, because before the first apply there legitimately are no facts yet.

Everything downstream consumes this: `ace ssh` resolves hosts, `ace vpn deploy-server` finds
the VPN box, and `ace check ns` gets its expected values from it. One source of truth,
machine-written, never copy-pasted.

## 5. "Immutable images with Packer, newest AMI automatically" — the image pipeline

**Generation side** (`ace/core/ace-core/src/packer.rs`): interestingly, this generator uses
the `hcl` crate's typed builder (`Block::builder("source").add_label("amazon-ebs")…`) instead
of string templates — building structured HCL for Packer, where the templates are more
uniform. The rebuild is scorched-earth: generate everything in memory first, save the plugin
config aside, `remove_dir_all` the packer directory, recreate it, write the new pairs,
restore the plugin config (`packer.rs:53-69`). Same philosophy as the `.tf` cleanup: the
generated directory has no history, only current desired state.

**Resolution side** (`ace/core/ace-graph/src/ami.rs`): the `Ami` graphkey has three variants
that encode *pinning policy in the type system*:

- `Ami::Packer(template)` — "latest build of this template." Resolved via
  `PackerManifestFilter::LatestOneByName` against `packer.manifest.json`, the file Packer's
  manifest post-processor appends to on every build.
- `Ami::PackerManifest(template, run_uuid)` — a *specific* historical build, pinned by
  Packer's run UUID.
- `Ami::Db(name)` — a raw AMI ID declared manually in `etc/`.

`extract_ami_id` (`ami.rs:210`) parses Packer's `artifact_id` format
(`"us-east-1:ami-0abc…"`) by splitting on `,` then `:`. And `ami::get` enforces **exactly
one** result (`NotOneAmiFound`) — an ambiguous AMI reference is an error, not a lucky pick.

So the interview line "new machines always launch from the newest baked image" is literally
`ami = "ami(pkr(…))"` in TOML plus `LatestOneByName` at build time.

## 6. "Safety rails" — how stateful servers are protected

In the generated `aws_instance` block (`terraform/instance.rs:259-262`):

```hcl
lifecycle {
    prevent_destroy = true
    ignore_changes = [ami, instance_type, key_name, subnet_id,
                      ebs_block_device, root_block_device, user_data, availability_zone]
}
```

Two distinct mechanisms: `prevent_destroy` makes Terraform *error out* on any plan that would
destroy the instance — a hard interlock. `ignore_changes` on `ami` is the subtle one: when a
new Packer build updates the manifest, `ace build` regenerates `instance.tf` with the new AMI
ID — which would normally make Terraform want to **replace** (destroy + recreate) every
instance. `ignore_changes = [ami]` means the new AMI applies only to instances created
*after* this point; running servers keep their disks. That's the deliberate policy choice:
immutable infrastructure for *new* capacity, no surprise recycling of live databases.

The volume-size logic (`instance.rs:127-156`) is validation-as-policy: `App`, `Db`, and
`Developer` instances **must** declare a size (`VolumeSizeNotSpecified` error) because they
hold data; `Vpn`/`Graylog` are allowed `VolumeSize::DeterminedByAws` because they're
disposable.

And the `user_data` script (`instance.rs:160-201`) is the bootstrap contract, generated
inline: set hostname to `name.region.private_domain`, create the `app` user with passwordless
sudo, install SSH keys (via a script generated from declared developers —
`gen_install_keys`), then **delete the default `ubuntu` user**. Every value spliced into it
goes through `shell_quote::Sh::quote_vec` — shell-injection safety, same idea as `JE!` for
HCL.

## 7. "Everything in git, pinned toolchain" — reproducibility

**Git**: `git::autocommit` (`ace/core/ace-core/src/git.rs:21`) uses the `git2` library
directly — no shelling out: take the repo mutex, list statuses (including untracked), print
them as a `#`-prefixed report, `add_all`, write the tree, commit with a `System Admin`
signature, handling the no-parent first-commit case. Even empty commits are made (prefixed
`(empty)`) so "an apply happened here" is always in history. Configs *and Terraform state*
live in this repo — state corruption is recoverable by `git log`.

**Toolchain**: `ace-core/src/lib.rs:60-81` pins everything as constants: Terraform `1.9.8`
and Packer `1.11.2` with **two SHA256 hashes each — one for the zip, one for the extracted
binary** (verifying both download integrity and extraction), easytls pinned to a *commit
hash* of its GitHub repo, nebula and gocryptfs likewise. `ace init` downloads these into the
environment's own `bin/`. Combined with `Application.terraform_bin_path`, every operator on
every machine runs byte-identical tools — the "works on my machine" class of Terraform bug
(version skew changing plan behavior) is eliminated structurally.

**Version drift check**: `check_ace_version` (`cli/check.rs:258`) runs `/bin/ace version` and
compares it to `data/version.txt` (written from the workspace's `.approck/version` at build
time) — detecting when the installed binary has drifted from the repo that manages it. The
tool checks *itself* for drift, not just the cloud.

## 8. "Drift detection" — ace check

The interesting one is `run_ns_check` (`cli/check.rs:68`), a genuine three-way
reconciliation:

1. **Canonical truth**: NS record lists for the public/private hosted zones, read from
   `terraform.output.json` — i.e., what Terraform created.
2. **Live truth**: `dig` the *parent domain* for its authoritative nameservers, then query
   **one of those authoritative servers directly** for the subdomain's NS records
   (`dig_authority_ns`, `check.rs:98`) — deliberately bypassing recursive-resolver caches,
   because the whole point is checking delegation, and a cached answer would lie.
3. **Diff**: convert both lists to `HashSet`s, take symmetric differences
   (`compare_ns_values`, `check.rs:193-194`), and print a color-coded table plus literal
   "Records to add / Records to remove" remediation lists.

This exists because subdomain delegation is the one link *outside* Terraform's control — the
NS records at the parent registrar are set by a human, so it's exactly where drift happens.

The `ace-check` crate itself defines the extensible framework: a `Check` graphkey enum and
`CheckTrait` (`execute`, `get_subject_string`, …) with cpu-usage, disk-space, server-load,
TLS-expiry, and version checks registered in `list_checks` (`ace-check/src/lib.rs:32`). One
honesty note for the interview: the `NsCheckInfo::execute` in the *framework* is still a
placeholder returning `Unexecuted` (`ns.rs:31-41`) — the real NS logic currently lives in the
CLI path described above. Frameworks migrate incrementally; know which parts are live.

## 9. "The chicken-and-egg problem" — why it's real in this code

The ace working directory — TOML, generated `.tf`, **and Terraform state** — is designed to
live *on the ace instance itself* (`ace move-to-ace` ships it there; `is_ace_instance` is in
the config). The instance's own `aws_instance.ace2_instance` is in that state, guarded by
`prevent_destroy`. So upgrading it via Terraform would destroy the machine holding the state
mid-operation. The fix — `ace tf state rm aws_instance.ace2_instance; ace tf apply`
(documented in `ace/README.md:88-99`) — makes Terraform *forget* (not destroy) the old box;
the next apply sees "no ace instance in state" and creates a fresh one, and because the Ace
instance's public identity is an **Elastic IP** (`use_elastic_ip: true` hardcoded for Ace,
`ins.rs:234`; the EIP + `aws_eip_association` generated at `instance.rs:299-316`), the apply
re-points the EIP to the new instance — DNS never changes, because the Ace instance's public
IP output is deliberately taken from `aws_eip`, not the instance (`instance.rs:347-351`).

---

# Part 2 — The distributed-systems answer, section by section

## 10. "Multi-AZ by construction" — the subnet math

`hard_coded_subnets` (`ace/core/ace-graph/src/sn.rs:78`) is a tiny fixed network plan. Given
the VPC's `/16` from config (say `10.42.0.0/16`), it carves deterministic `/22` blocks by
writing the third octet directly:

| Subnet | third octet | public IPs on launch? | AZ from config |
|---|---|---|---|
| PublicA/B/C | 0 / 4 / 8 | yes | `sn_public_{a,b,c}_az` |
| Ace | 12 | yes | `sn_ace_az` |
| PrivateA/B/C | 100 / 104 / 108 | no | `sn_private_{a,b,c}_az` |
| Temporal | 248 | yes | `sn_temporal_az` |
| Vpn | 252 | yes | `sn_vpn_az` |

Each is `Ipv4Network::new(Ipv4Addr::new(o0, o1, X, 0), 22)` (`sn.rs:114-167`). Because
addressing is a pure function of the VPC CIDR, every environment ace manages has the *same
shape* — an operator who knows one knows all, and there are no overlap accidents. The
public/private split is the `map_public_ip_on_launch` boolean; the A/B/C triples map to three
availability zones (chosen in config), which is what the RDS subnet groups (`aws_rds_sng`)
and load balancers span. Instances *choose* placement by graphkey: `subnet = "sn(private-a)"`
in TOML.

## 11. "Stateless compute behind load balancers" — ELB generation

`aws_elb_tg.rs` generates one `aws_lb_target_group` per declared target group — name, port,
protocol, wired to `aws_vpc.vpc_main.id` *by Terraform reference*, not by ID — and registers
its ARN as an output. The companion `aws_elb.rs` generates the `aws_lb` and listeners, and
`aws_elb_tg_attach` (in ace-graph) models instance→group attachments as first-class graph
objects. The architectural point: **membership in a target group is declared data**, so
"scale out" is a diff that adds an attachment, and the LB is the only public identity —
instances themselves are anonymous and replaceable.

Meanwhile every instance also gets Route53 A records generated for both the public and
private zones, plus optional wildcards (`instance.rs:204-296`) — the private zone
(`*.region.domain`) is what lets services find each other by stable name over the VPN/VPC
while the machines behind the names churn.

## 12. "Managed state tiers" — ElastiCache, RDS, S3 replication

`aws_ec_sls.rs` shows the composition style at its cleanest: for each declared serverless
cache it *queries the graph* for the cache's security groups and subnets, converts each to a
Terraform reference expression (`aws_security_group.X.id`, `aws_subnet.Y.id`), and emits an
`aws_elasticache_serverless_cache` with `engine = "valkey"`, a daily snapshot time, and the
standard tag set. No capacity parameters exist *because the resource type has none* — you
cannot mis-size what has no size.

The S3 replication pair is the DR story: `brsrc.rs` (source side) generates an
`aws_iam_policy` + `aws_iam_role_policy_attachment` (the permission for S3 to
read/replicate) + `aws_s3_bucket_replication_configuration`; `brdst.rs` (destination side)
generates the `aws_s3_bucket_policy` that *accepts* replication from the source account. The
README glossary ("brsrc — bucket replication source") confirms these are first-class nouns in
the model. Cross-account replication is genuinely fiddly IAM; encoding it as two declarable
objects means it's done correctly every time or not at all.

## 13. "Security by construction" — security groups from ingress data

Security groups aren't declared separately — `select_result_securitygroup` (`ins.rs:661`)
*derives* one per instance from its ingress list (the declared rules plus the injected SSH
defaults). `PortRange` (`ins.rs:120-142`) is a small but instructive type: `All` maps to
AWS's magic `-1` (needed for ICMP), `One(p)` sets from=to, `Range(a,b)` spreads.
`CidrBlocks::MainVpcCidrBlock` is a symbolic value resolved late against config — so "from
the VPC" stays correct even if the VPC CIDR changes. Every tag block everywhere includes
`Source = "Terraform"` and `AccountKey`, which is what makes "who created this and from which
environment" answerable in the AWS console during an incident.

## 14. "A self-upgrading fleet agent" — day-2 operations

`ace-agent` (`ace/agent/ace-agent/src/main.rs`) is a clap CLI whose subcommands *are* its
lifecycle: `Install` (copy binary to `/opt/ace-agent`, write systemd unit, start), `Upgrade`
(fetch new binary *from ace-server* — the control plane distributes its own agents),
`Uninstall`, `Run`. At run time it opens a WebSocket to the server —
`wss://…/ace-agent/websocket?gk=…` (`lib.rs:83-107`, using `tokio-tungstenite`) — identifying
itself **by graphkey**, the same typed identity used in Terraform generation. Message types
(`Message_a2s`, agent-to-server) live in the shared `ace-types` crate so both ends compile
against one protocol definition. Its `actions/` — `aws_instance_info` (instance metadata) and
`system_stats` — are the data feeding the fleet dashboard; on the server side,
`ace-server-agent` exposes `install_sh` (curl-able bootstrap script), `version`, `download`,
and `show_connected` (`ace/server/ace-server-agent/src/web/`). The pattern to name in the
interview: **outbound-only agents** — servers dial out to the control plane over wss, so no
inbound management ports need to exist on fleet machines.

## 15. Where the graphkey pays off one more time

Notice how many subsystems the same identity threads through: TOML reference → typed enum →
Terraform resource name (`serialize_dashed`) → DNS hostname (`get_name` + domain config) →
TLS cert common name (`select_result_tlscert`, `ins.rs:695`, which builds certs for each
instance's *private* hostname) → agent WebSocket identity (`?gk=`). One name, derived once,
used everywhere — that's the deepest single idea in ace, and the best one-sentence summary if
an interviewer asks "what did you learn from that codebase": *make identity a type, derive
every representation from it, and drift between systems becomes impossible to express.*

---

# The three mechanisms to internalize

1. **The etc/ → graph → generate → apply → data/ loop** (sections 1–4) is the whole IaC
   lifecycle in miniature: declare, compile, reconcile, observe.
2. **`ignore_changes` + latest-AMI-from-manifest** (sections 5–6) is how immutable images
   coexist with stateful servers.
3. **The graphkey** (section 15) is the unifying trick: typed identity, derived
   representations, no cross-system drift.

Those three answer nearly any follow-up an interviewer can ask about this system.
