# AWS Platform Operator Track

A hands-on track for someone who already runs AWS resources (ALB, ECS, scaling, ACM, WAF, CloudFront,
cross-account networking) and wants to understand them as one system. You grow **one stack** along the path
of a single request, predict what each hop will do, break each hop, find the break from evidence (logs,
metrics, CLI output), and finish by building and diagnosing a stack without notes.

It is the second track in `aws_devops_sre/`. The first (Days 0-5 and A1-A2, in [`../README.md`](../README.md))
is the **delivery track**: pipelines and artifacts. This track is about **operating** what the pipeline
deploys. Pipelines belong to a dedicated team at your work; this track gives you reading literacy only.

Written for: an intermediate, self-taught AWS user; Go backend engineer; zsh on an Apple-silicon Mac
(see [`../../LEARNER_PROFILE.md`](../../LEARNER_PROFILE.md)).

## Read this first: what has not been run

**The author never ran `terraform apply` and never called a real AWS account.** Everything here was checked
statically: `terraform validate` and `fmt`, `bash -n`, Go tests, and Terraform tests with
mocked providers or a local stub. The container image was never built (Docker was not running). AWS behaviour was taken from AWS documentation read through the AWS Knowledge MCP
server (see [`AWS-MCP-GUIDE.md`](AWS-MCP-GUIDE.md)), not observed. So a lab can contain an error that only a
real apply reveals.

**Please do Days 0, 1 and 2 first, then report back what broke** before relying on the later days. Those
days exercise the identity wrapper, the base layer, the service layer and teardown, which everything else
stands on.

Items the day files and the layer READMEs list as **check** or as inference (no AWS page settled them). The
first live run is where they get answered. Each day file repeats
the items it uses as "check":

| Where it bites | Open item | Brief |
|---|---|---|
| Day 0 | Polling flags for `aws organizations describe-create-account-status`; whether a learner-created account B is in "All features" mode; Budgets price in ap-southeast-1 (a blog says 60 free budget-days a month then $0.02 a day; not confirmed on a pricing page) | [01](../docs/superpowers/research/2026-11-29/01-identity-terraform.md) |
| Day 2 | Exact ECS service-event strings when a target deregisters; the gap between deregistration and SIGTERM at default settings; whether Terraform replaces an ALB when `internal` flips (expected from a local plan, confirmed on Day 6 in your own plan) | [02](../docs/superpowers/research/2026-11-29/02-alb-ecs.md) |
| Day 3 | CLI version that accepts `update-service --monitoring` (20-second metrics); whether the provider applies the high-resolution metric type; 20-second metrics under the native blue/green strategies; whether ECS rewrites the blue/green weights (and which weight form); circuit breaker with BLUE_GREEN; whether changing `strategy` on a live service interrupts traffic; `ALBRequestCountPerTarget` with LINEAR/CANARY; how many datapoints a target-tracking alarm evaluates; price of 20-second metrics | [03](../docs/superpowers/research/2026-11-29/03-scaling-deploy.md) |
| Day 4 | Whether the two certificates (`<domain>` in us-east-1, `origin.<domain>` in ap-southeast-1) need two validation records, one name per place, as inferred (check in `plan`); a few Terraform enum strings | [04](../docs/superpowers/research/2026-11-29/04-acm-cloudfront.md) |
| Day 5 | CLOUDFRONT-scope WAF price before 2027-02-01; provider value for `web_acl_id`; `retention_in_days = 1` on the WAF log group; need for a Terraform-managed log resource policy | [05](../docs/superpowers/research/2026-11-29/05-waf.md) |
| Day 6 | Deleting an ALB while a VPC origin references it; the error text when no internet gateway exists; whether the security-group rule quota behaves as the blog says | [06](../docs/superpowers/research/2026-11-29/06-origin-lockdown.md) |
| Day 7 | Security-group reference across accounts over Transit Gateway (a labelled experiment; default is CIDR rules); Terraform value sets for a few string flags; RAM share default for external principals | [07](../docs/superpowers/research/2026-11-29/07-routed-xacct.md) |
| Day 8 | Whether Lattice accepts an internal NLB DNS name as a target; whether provider 6.74.0 changes the resource-gateway DNS mode in place; endpoint-service and resource-gateway hourly rates | [08](../docs/superpowers/research/2026-11-29/08-service-xacct.md) |
| Day 9 / optional | Alarm, log and Logs Insights prices; Container Insights price; FIS quotas, sidecar image and sidecar behaviour in a public-subnet Fargate task; valid `retention_in_days` values and whether 1 is accepted | [09](../docs/superpowers/research/2026-11-29/09-observability-resilience.md) |

**From the layer READMEs** (written by the same author, equally unrun):

- *Service layer.* Whether AWS rejects a `test_listener_rule` and a strategy flip applied together; the expected 503 after BLUE_GREEN to ROLLING (inference); the order in which the test listener is destroyed; whether flipping `alb_internal` starts an ECS deployment (inference); and the whole table of expected 502, 504 and 200 results for the Day 2 port faults (all inference from the TCP reset and timeout rules, to be recorded when run).
- *Edge layer.* Whether CloudFront accepts the reserved placeholder origin `origin-not-configured.invalid` at create time; the `TLSv1.2_2021` policy string (inferred from the list of valid values); the provider's `hosted_zone_id` for a private zone; how the provider edits a live VPC origin; CloudFront, Route 53 and ACM prices (not read).
- *Cross-account layer.* Whether a security-group reference over **peering** admits traffic in the live account (the `<account>/<sg-id>` form is settled by AWS; the live effect is not); the RAM share of a Lattice resource configuration and `vpc_endpoint_type = "Resource"`; endpoint `pendingAcceptance` behaviour and whether `dns_entry` is empty until acceptance; acceptance windows for TGW attachments and endpoint connections (none found); security groups on Lattice ENIs; rates for peering, the resource gateway and private zones.
- *Fault drills.* The 14 drills run through `labs/fault.sh`: 13 are drawn by `random`, fault 04 only by number (`targets`, `random --days X-Y`, `restore`, `forget`, `reveal`). They have not been run against AWS either; the blind-fault steps of Days 2-5 and 7 (optional on Day 6) and capstone Part 2 use them, and reading `labs/faults/*.sh` spoils the drill. Drill 04 is never picked by `random`; run it by number (`labs/faults/04.sh inject`).

## Time budget (honest)

| Piece | Time |
|---|---|
| Day 0 pre-flight | about 1 h |
| Core: Days 1-9, 3 h each | 27 h |
| Optional Days 10-11, 3 h each | 6 h |
| **Required path (Day 0 + core)** | **about 28 h** |
| **Everything, optional days included** | **about 34 h** |

The design spec says "33 h" (27 h core plus 6 h optional, Day 0 not counted); with Day 0 it is about 34 h. Waiting for slow
CloudFront or VPC-origin operations is started before the reading block so it does not add on top.

A normal day: 15 min spaced review (from Day 2), 35 min concepts, 90 min build and break, 25 min blind
fault, 15 min self-check. On Day 6 and Day 8 a checkpoint replaces the last two; Day 9 is the capstone.

## How to start

```sh
cd aws_devops_sre/operator/labs
cp lab.env.example lab.env
```

Edit `lab.env`: account IDs, profile names, and your IP as a /32. Then run the preflight:

```sh
./doctor.sh
```

`doctor.sh` is read-only and prints PASS, FAIL or WARN, and each FAIL has a fix. Run the first block from the repository root. It leaves you in `aws_devops_sre/operator/labs`, where the second block runs.

Then read [`content/day00.md`](content/day00.md) and do Day 0. `doctor.sh` must be green before Day 1.
It checks, among other things, that the `aws` CLI runs and is arm64 (your installed one was known to be
x86_64 and unable to run on this Mac), that the profiles resolve to the accounts in `lab.env`, that the
caller is not root, that a budget exists, that Terraform is 1.11 or later, that Docker is running, and that `MY_IP_CIDR` is your current public IP
(it fails with the fix to apply for each problem). Account B is optional until Day 7.

Each day: read `content/dayNN.md`, run `./up.sh dayN` (it states the target state, shows every plan, asks before every apply, and refuses day 7 and day 8 when `ENABLE_ACCOUNT_B` is not `true`; rerun the same command to resume after an interruption), do the lab in
`labs/dayNN/`, then tear down.

- **Build the image before Day 2.** `./up.sh day2` to `day8` stop with "no image tag" until you have run `./build-push.sh` once
  (it needs the `base` layer from Day 1, because it pushes to ECR). Run it again after you change the app.
- **Where settings come from.** `up.sh` writes the current day to `labs/out/day`, and `tf.sh` applies that day's settings from `lib/days.sh`.
  Order of precedence, lowest to highest: `lab.env`, the day's table, `labs/out/<layer>.local.tfvars` (for example `labs/out/service.local.tfvars`; the folder is
  git-ignored and the file is yours), then any `-var` you pass on that one call. A `-var` is forgotten on the next call; a line in a `local.tfvars` file applies to every
  later call and every day. `tf.sh` prints which day and which file it used, and warns about a stray `terraform.tfvars` in a layer. Use `local.tfvars` only for settings you
  really want to keep (for example a probe toggle).
- **`up.sh` refuses some settings in those files.** If `labs/out/service.local.tfvars` or `labs/out/edge.local.tfvars` sets `alb_internal`, `ingress_mode`, `origin_mode` or `cert_arn`,
  `up.sh` stops before changing anything, because it decides the order of edge and service changes from the day table and such a line would replace the ALB behind its back.
  Remove the line, or change that value by hand with `./tf.sh` after `./up.sh`.
- **Day 6 is a hand-made step.** The day table for Day 6 still has a public ALB (`alb_internal=false`, `ingress_mode=cloudfront_prefix_list`) and a `public_alb` origin. Start with `./up.sh day6`. Then make the move
  through `./tf.sh`, in the order of the edge layer README: edge to `origin_mode=none`, then service with `-var alb_internal=true -var ingress_mode=vpc_origin`, then edge to `origin_mode=vpc_origin`.
  Pass those `-var` values on **every** `tf.sh` call for that layer while you stay on Day 6: a plain `./tf.sh service plan` would apply the day table again (public ALB) and plan to replace the ALB. Do not rerun
  `./up.sh day6` after the move. `./up.sh day7` (or any other day) sets that day's own state, and `./down.sh` ends it.

## Day table

| Day | Title | You are done when | Needs |
|---|---|---|---|
| 0 | [Pre-flight](content/day00.md) | `doctor.sh` is green: tool architecture, profiles, budget; account B optional | A |
| 1 | [Accounts, identity, the map](content/day01.md) | Cross-account (or same-account) read-only role works and fails when trust is wrong; `inventory.sh` written; one resource imported; plan-reading drill | A |
| 2 | [ALB + ECS under load](content/day02.md) | Rolling deploy with 0 failed requests in k6; 502, 503, 504 each reproduced and identified from access logs | A |
| 3 | [Scaling and safe deploy](content/day03.md) | Two policies compared on one load profile with a written decision; native blue/green deployed and rolled back | A |
| 4 | [DNS, ACM, CloudFront](content/day04.md) | Certificates in the right Regions (or the no-domain variant plus a local openssl TLS drill); cache HIT/MISS proven; cache-key fix and forwarded-header drill done | A (domain optional) |
| 5 | [WAF](content/day05.md) | Count, then block, with log evidence; rate rule; false positive fixed narrowly, rule group still on | A |
| 6 | [Origin lockdown](content/day06.md) | ALB moved private behind a VPC origin (plan read first); direct access fails from outside. [Checkpoint 1](content/checkpoint1.md), 40 min, no notes | A |
| 7 | [Cross-account I: routed](content/day07.md) | Peering, then Transit Gateway via RAM, both directions; one blind cross-account fault solved | A and B |
| 8 | [Cross-account II: service level](content/day08.md) | PrivateLink A to B and B to A; Lattice resource endpoint A to B on the overlapping-CIDR VPC; decision record. [Checkpoint 2](content/checkpoint2.md), 40 min closed-book test with a design defence | A and B |
| 9 | [Capstone](content/capstone.md) | 3 h, no notes: build (90 min), three injected faults (60 min), one-page design defence (30 min) | A and B |
| 10 (opt.) | [Kubernetes/GitOps and metrics](content/day10.md) | Argo CD sync and drift repair on a local cluster; Prometheus/Grafana dashboard and alert | local only |
| 11 (opt.) | [IaC, config, pipeline literacy](content/day11.md) | Idempotent Ansible playbook against a container; CDK synth compared with Terraform; annotate a Bitbucket-to-CodePipeline definition | local only |

Companion pages: [`STRATEGY-OPERATOR.md`](STRATEGY-OPERATOR.md) (why it is built this way, the 12 mistakes, AI
rules), [`ROADMAP-MAP.md`](ROADMAP-MAP.md) (the 22 roadmap topics and where each lives),
[`RECALL-OPERATOR.md`](RECALL-OPERATOR.md) (retrieval prompts at +3, +7, +21 days),
[`AWS-MCP-GUIDE.md`](AWS-MCP-GUIDE.md) (using the AWS Knowledge MCP server and when to use no AI at all).

## Cost

Hard cap **$15** across both accounts. Planning estimate **under $6**. Both are the author's judgment, not
observed bills. Prices below are ap-southeast-1, from the AWS public price list as recorded in the
[spec](../docs/superpowers/specs/2026-11-29-platform-operator-track-design.md) (published 2026-11-18 to 25).

| Resource | Price |
|---|---|
| ALB or NLB | $0.0252/h; LCU $0.008 (ALB), $0.006 (NLB) |
| Fargate arm64, 0.25 vCPU / 0.5 GB | $0.0123/h |
| Public IPv4 address | $0.005/h each |
| Transit Gateway VPC attachment | $0.07/h each + $0.02/GB |
| Interface endpoint | $0.013/h per AZ + $0.01/GB |
| Lattice resource endpoint | $0.026/h per resource |
| Lattice service / resource in a service network | $0.0325/h / $0.13/h |
| WAF | see the dated note below |

- **Arithmetic:** one ALB + 1 LCU + 2 Fargate tasks + 4 public IPs is about **$0.08 an hour**. 27 core hours is about $2.20.
  Transit Gateway with two attachments adds **$0.14 an hour**. Cross-account labs and WAF were budgeted at under $3 more.
- **Still missing (check):** peering, PrivateLink endpoint-service hourly rates (the table has endpoint and NLB rates only), the Lattice resource-gateway hourly rate, Route 53 hosted zones and private zones,
  the CloudFront-scope WAF rate before 2027, 20-second metrics, CloudFront request and transfer, ACM, Budgets.
- **Budget alerts:** ACTUAL spend at $10 and at $15. A forecast alert is optional: AWS needs about five weeks of
  usage data before a forecast means anything.
- **WAF price changes on a date.** Through **2027-01-31** the current model applies: $5 per web ACL per month and $1
  per rule per month, prorated hourly, plus $0.60 per million requests. From **2027-02-01** AWS charges
  **$0.01 per protected resource per hour** plus $0.60 per million requests, and the web ACL, rule and rule-group charges
  go away ([pricing page](https://aws.amazon.com/waf/pricing/);
  [announcement](https://aws.amazon.com/about-aws/whats-new/2026/11/aws-waf-introduces-simplified-pricing/)).
  Which one you pay depends on the day you run Day 5.
- **Days 7-9 add load balancers.** The partner service in account B sits behind an internal NLB, and PrivateLink B to A
  uses an NLB with an ALB target. The cross-account layer allows only one connection toggle at a time, so steady state is **at most two NLBs**
  (the partner one plus the team or overlap one, overlap NLB included): 2 x $0.0252 x 9 h = about $0.45 by the table above (my arithmetic).
  A third exists only briefly inside one swap apply. A Lattice resource endpoint ($0.026/h) or interface endpoints ($0.013/h per AZ) add
  while their toggle is on. The per-lab recompute, with these included, is in the operator section of [`../COST.md`](../COST.md#operator-track-days-0-11-in-operator) (Days 2-9 add up to about $3.67).
- The most expensive mistake is leaving things up. Tear down every session.

## Account B and a domain are optional

- **Account B** is needed from Day 7. Days 1-6 run on account A alone; Day 1's role drill runs same-account when B
  is absent and is repeated cross-account on Day 7. Account B is created through AWS Organizations from A.
  **Warning before you do it:** if your personal account is on the AWS Free plan, joining an organization moves it to
  the paid plan automatically ([plans page](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html)),
  and the [Free Tier Terms](https://aws.amazon.com/free/terms/) ("Last Updated: July 9, 2025", read 2026-11-29) say that a Free Plan account that enrolls
  in Organizations "will no longer be able to use or earn credits offered under the Free Tier". The sentence names Free Plan accounts; the page does not say
  management or member account, nor what happens to a Paid Plan account's remaining sign-up credits (check). Safe default: keep account B off (`ENABLE_ACCOUNT_B=false`),
  or use an account that is already on the paid plan or has no credits. Day 0 repeats this before the Organizations step and makes you type A's account ID.
  Closing a member account later is slow (about 90 days to disappear from the organization's quota), and the
  two AWS pages on the right way to do it differ in tone; Day 0 links both and never presents deletion as quick.
  **Stop conditions:** if account A is itself a member of someone else's organization, Day 0 stops and says so. An account B
  you already have is supported only if it is already in A's organization, or if you give an admin role in it that A may assume
  (then it needs its own budget, and `lab.env` takes that role).
- **A domain** (`DOMAIN_NAME` in `lab.env`) gives real ACM validation and HTTPS end to end. Without one you use the CloudFront
  default domain and a local `openssl` drill (Day 4: a self-signed certificate, `s_server` and `s_client`, name mismatch, expiry, chain) for TLS errors, because the Day 4 stack cannot serve TLS from the ALB without a domain; certificate validation is then a written
  exercise, not a live one. Days 7-9 run the ALB on HTTP:80
  either way, so a domain learner drops HTTPS on those days.

## Safety model

Your terminal may be logged into your company's AWS account. These labs must never touch it.

1. **One wrapper for Terraform:** [`labs/tf.sh`](labs/tf.sh). It checks that the profiles in `lab.env` really resolve
   to accounts A (and B when enabled) before anything runs. It **refuses** ambient `TF_VAR_*` variables (it stops and says which), removes `AWS_*` credential, profile and
   region variables (keeping only the two variables that say where your profile files are), `TF_CLI_ARGS*` and `TF_WORKSPACE`, and refuses `-var` overrides of the identity variables, `-var-file`,
   `-state` and `-backup`. Do not run bare `terraform apply` in a layer: the wrapper is the only supported way, because the guard lives there. Run it from `labs/`: `./tf.sh LAYER plan|apply|destroy|output`.
2. **Account guard in every script.** Every script, read-only ones included, loads `lab.env`, then checks the Region, then the account, before any AWS call. The `aws_a`, `aws_b`,
   `aws_use1` wrappers refuse every call until that check has passed, and reject `--profile`, `--region`,
   `--endpoint-url`. Every Terraform provider pins `allowed_account_ids`.
3. **Fault scripts** (`labs/fault.sh`) check the Region and the account before any change, refuse when the account recorded with an active change differs from `lab.env`, and refuse a target whose name does not carry your `NAME_PREFIX`.
4. **Root is refused:** `doctor.sh` fails when the caller ARN ends in `:root`.
5. **Limit of the guard, stated plainly:** it compares account IDs. If you put your company's account ID in `lab.env`,
   you have defeated it. Use only your personal accounts there.
6. **"Try at work" boxes** contain describe, get and list calls only, and tell you to follow company policy first.
   Nothing in this track mutates the company account.

## Teardown, every session

At the end of every session:

```sh
cd aws_devops_sre/operator/labs
./down.sh
./verify-teardown.sh --allow-edge
```

`./down.sh` asks once, then removes in order: xacct, the Day 9 partner stack if present, edge set to `origin_mode=none` with WAF off, then service.
`./verify-teardown.sh --allow-edge` is read-only and accepts only what base and edge legitimately keep.

Plain `./verify-teardown.sh` after a plain `./down.sh` reports LEFTOVER and exits 1, because base (VPC, ECR) and edge are kept on purpose.
`--allow-edge` accepts, in account A only, CloudFront distributions, ACM certificates, WAF log groups and the base items (ECR, VPCs); in account B it accepts **only** the two base VPCs named exactly `<prefix>-b` and `<prefix>-overlap` in ap-southeast-1. Anything else in B, and any WAF web ACL or CloudFront VPC origin anywhere, is still a LEFTOVER.

At the end of the track:

```sh
./down.sh --all
./verify-teardown.sh
```

`--all` also removes edge and base. The verify must exit 0 and end with a CLEAN line.
Old ECS task definition revisions stay `ACTIVE` (the service layer keeps them so a rollback has a target); they are free, and `verify-teardown.sh` lists the task definition families as INFO lines, never as leftovers.

`./down.sh --all` deletes `labs/out/day` when it destroyed something (if everything was already down it exits early and leaves it). Only one `up.sh` or `down.sh` runs at a time (a lock in `labs/out/run.lock`; after a crash that left it, `rm -rf out/run.lock`), and `tf.sh` refuses `-lock=...`. Plan files in `labs/out/` are removed by `up.sh` when it finishes or is interrupted.


Order inside `down.sh` is fixed: xacct, then the capstone partner stack, then edge to `origin_mode=none` with the WAF web ACL removed, then service, then (with `--all`)
edge and base. The VPC origin must go before the ALB and the certificates last; `down.sh` encodes that, and it destroys account B
resources while `ENABLE_ACCOUNT_B` is still true. Do not flip that setting first. A session interrupted between `up.sh` and `down.sh`
is finished by running the same command again.

`verify-teardown.sh` looks in account A, in B when enabled, in ap-southeast-1 **and** us-east-1, and in the global services
(CloudFront, Route 53, S3, WAF). If it cannot check something it fails rather than saying "clean". A clean run ends with a line starting
`CLEAN:` (with account B off, `CLEAN for account A:`); leftovers end with `NOT CLEAN: N item(s) found`. With account B off and no account B resources in any state it exits 0 but the line
reads "CLEAN for account A: ... account B was NOT checked (ENABLE_ACCOUNT_B=false)", which is not a claim about B; if any state still holds account B
resources it fails and tells you to turn B on and run `./down.sh --all` first.

## Moving this into the separate labs repo

Per [`../../LEARNER_PROFILE.md`](../../LEARNER_PROFILE.md), you run labs in
[`learning_path_labs`](https://github.com/redkyo017/learning_path_labs); this repo stays the source of truth for
content and lab sources.

1. Copy `aws_devops_sre/operator/` into the labs repo at the same path (it mirrors this layout).
2. Do the work there. A fix to a lab's **source** goes into this repo first, then is copied across, never the other way silently.
3. **Terraform state and `labs/lab.env` stay local.** `operator/.gitignore` already excludes `*.tfstate*`,
   `.terraform/`, `*.tfvars`, `labs/lab.env` and `labs/**/out/`. Do not commit any of them: state holds real
   resource IDs, and `lab.env` holds your account IDs. Only `*.example` files are committed.
4. Lock files (`.terraform.lock.hcl`) are owned by the labs repo.

## Prerequisites

Terraform 1.11 or later, AWS provider `~> 6.74.0` (researched against 6.74.0 on 2026-11-29), AWS CLI v2 arm64, Docker, Go, `jq`, `curl`, `dig`,
`openssl`, and `k6` in Docker. Optional Days 10-11 add Helm, Ansible and Node. Region is `ap-southeast-1`;
`us-east-1` is used only where AWS requires it (CloudFront certificates and CLOUDFRONT-scope WAF). No NAT
gateway and no EKS anywhere.
