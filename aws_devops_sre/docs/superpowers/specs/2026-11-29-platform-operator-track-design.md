# AWS Platform Operator Track — Design Spec

**Date:** 2026-11-29
**Location:** `aws_devops_sre/` (second track; the existing Days 0–5, A1–A2 become the *delivery track*)
**Duration:** Day 0 pre-flight (~60 min) + 9 core days + 2 optional days, 3 h/day (27h core, 33h total)
**Path type:** Applied / engineering → ships Terraform, Go and shell labs
**Learner:** see `LEARNER_PROFILE.md`; plus: intermediate, self-taught AWS, never learned it systematically.

Provenance labels used below: **[L]** = the learner said it. **[Call]** = author's decision. The learner
delegated the remaining choices ("go with what you think is most reasonable"), so every [Call] is open to
correction at review.

## Purpose & Goals

[L] The learner manages their team's AWS resources — ALB, ECS, scaling policies, ACM, WAF, CloudFront, and
network connectivity from the team account to another account and the reverse. [L] They want the roadmap.sh
DevOps roadmap as syllabus, the fastest real route, and the AWS skill their job needs. [L] Pipelines
(Bitbucket + CodePipeline) belong to a dedicated team; literacy is enough.

The same services are already taught in this repo, but across three paths with disconnected stacks. The
job is the *composition*: one request crossing DNS, CloudFront, WAF, ALB, ECS and an account boundary. This
track grows one stack along that path, breaks every hop, and ends with an unaided build and diagnosis.

## Goals, non-goals, anti-goals

- **Goal:** operate, change, secure, scale and diagnose this stack unaided, in Terraform and the CLI.
- **Non-goals:** writing pipelines; EKS depth; AWS certification; Azure/GCP; multi-Region DR; Direct Connect/VPN.
- **Anti-goals (failure even if it works):** a tour of services with no shared stack; a lab that only follows
  a happy path; duplicated explanations of things existing days already teach well; bills that surprise.

## Success Criteria

Without notes, AI or existing code open, the learner can:

1. Draw a request's path through this stack and name, per hop, the log or metric proving it got there.
2. Map an unfamiliar account's public entry points and their targets using read-only CLI calls.
3. From ALB access-log fields, tell a load-balancer error from a target error, and name the likely cause of a 502, 503 and 504.
4. Set health check, grace period, deregistration delay and stop timeout so a deploy drops zero requests under load.
5. Choose and tune a scaling policy from a load test, and explain its metric, cooldowns, min/max and failure mode.
6. Run an ECS-native blue/green deploy and roll it back.
7. Issue and attach certificates in the correct Region for CloudFront and for the ALB, and diagnose a stuck validation.
8. Design cache behaviours and cache keys; prove HIT/MISS; make the ALB unreachable except through CloudFront.
9. Roll out a WAF rule count → analyse → block, and fix a false positive without disabling the rule group.
10. Connect A→B and B→A by peering, Transit Gateway, PrivateLink and VPC Lattice (service and resource), and defend a choice by direction, CIDR overlap, protocol, ownership, scale and cost.
11. Diagnose a cross-account failure by layer: identity, sharing/acceptance, DNS, route, return route, security group/NACL, TLS, application.
12. Review a Terraform plan and name replacements, outages and drift before applying; import an existing resource.

## Constraints & Environment

- [L] Personal account, **ap-southeast-1**. us-east-1 is used only where AWS requires it (CloudFront ACM and
  CLOUDFRONT-scope WAF). Both Regions are wired in Terraform as provider aliases.
- [Call] **Second account ("partner") created on Day 0 via AWS Organizations.** One account cannot reproduce RAM
  acceptance, cross-account roles or two-sided approval. Day 0 must warn *before* the step: if the personal account
  is on the AWS Free plan, joining an organization moves it to the paid plan automatically
  ([source](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html)); a closed member account is not removed instantly.
  The learner creates the account themselves. An existing second account is supported only if it is
  already in A's organization, or the learner supplies an admin role in it that A may assume (then it needs its own budget);
  `lab.env` takes that role ARN. If A is itself a member of someone else's organization, Day 0 stops and says so.
  Days 1–6 must run with account A alone; Days 7–9 require B. Day 1's role drill runs same-account when B is absent
  (role trusting a named principal) and is repeated cross-account on Day 7. Account A ("team") doubles as the Organizations
  management account. That is a lab simplification and the content says production should not do this.
- [Call] Account B is reached by the role Organizations creates (`OrganizationAccountAccessRole`) for provisioning,
  and by a narrow read-only role the learner writes on Day 1 for diagnosis. A named CLI profile per role; no keys in files.
  Source credential for A: whatever working **non-root** profile the learner has (known: long-lived IAM-user keys on the personal
  account, SSO at work). Day 0 uses it as `source_profile`; moving to Identity Center is recommended, not required. Doctor rejects root.
  RAM resource sharing with Organizations stays **off**, so the learner sees the invitation/accept step.
- [Call] **Domain optional.** With `domain_name` set: public Route 53 zone, ACM DNS validation, HTTPS end to end. Without:
  CloudFront default domain, a local `openssl s_server` / `s_client` TLS drill (no certificate is put on the ALB), HTTP from CloudFront to ALB, and a written
  (not live) ACM validation exercise. Each lab README marks the difference. (Amended 2026-11-30, ruling R49: the self-signed cert on the ALB was dropped.)
- [Call] **$15 cap** across both accounts, Budget alerts at $10 and $15, both on ACTUAL spend. (Amended 2026-11-30, ruling R10: a forecast alert is optional, since AWS needs about 5 weeks of data.) **No NAT gateway, no EKS.** Tasks run in public
  subnets with public IPs and locked security groups; the ALB moves to private subnets on Day 6.
- [Call] Terraform `>= 1.11`, AWS provider `~> 6.0`, local state for labs, committed lock files excluded (labs repo owns them).
  Existing delivery-track labs stay on `~> 5.0`.
- [Call] Tools: Terraform, AWS CLI v2 **arm64**, Docker, Go, `jq`, `curl`, `dig`, `openssl`, `k6` in Docker. Optional days 10–11 add Helm, Ansible, Node.
  Day 0 must detect the learner's current breakage: the installed `aws` is x86_64 and cannot execute on this Mac.
- Authoring only: no `terraform apply`, no calls to the learner's accounts. `terraform validate`, `fmt -check`, `bash -n`,
  `go vet/test` and local Docker builds are run, in a scratch copy so nothing lands in the repo.
- Standing rules from `skill.md`: no secrets or account IDs; exercises ship hints and solution sketches; labs ship README, SOLUTION, teardown;
  nothing pushed; delivered uncommitted on `master`. Labs are run in the labs repo.
- The learner's company account is **read-only** territory: "try this at work" prompts contain describe/get/list calls only,
  and ask the learner to follow company policy.

## Target Versions & Sources (as of 2026-11-29)

| Item | Target | Source |
|---|---|---|
| Syllabus | learner's `devops.pdf`, generated 2025-09-06, 22 main topics; text and legend parsed. The live page's topic tree could not be read, so differences are unknown | [roadmap.sh/devops](https://roadmap.sh/devops) |
| Terraform | 1.17.2 current; 1.16.1 installed | HashiCorp checkpoint API |
| AWS provider | 6.74.0 (2026-11-23) | [registry](https://registry.terraform.io/providers/hashicorp/aws) |
| S3 state locking | `use_lockfile`; DynamoDB locking deprecated | [docs](https://developer.hashicorp.com/terraform/language/backend/s3) |
| ECS deployments | native blue/green, linear, canary; CodeDeploy is the older route | [migration guide](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/migrate-codedeploy-to-ecs-bluegreen.html), [ALB setup](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/alb-resources-for-blue-green.html) |
| ECS scaling | target tracking, step, scheduled, predictive; opt-in 20-second CPU/memory metrics | [docs](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/target-tracking-faster-auto-scaling.html) |
| ACM | public certs 198 days since 2026-02-18, auto-renew; CloudFront certs in us-east-1 | [validity](https://aws.amazon.com/about-aws/whats-new/2026/02/aws-certificate-manager-updates-default/), [Region](https://repost.aws/knowledge-center/elb-ssl-tls-certificate-https) |
| CloudFront | VPC origins, cross-account via RAM; flat-rate plans exist but labs use pay-as-you-go, because a plan forbids removing the web ACL | [VPC origins](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html), [cross-account](https://aws.amazon.com/about-aws/whats-new/2025/11/amazon-cloudfront-cross-account-vpc-origins/), [plans](https://docs.aws.amazon.com/waf/latest/developerguide/cloudfront-features.html) |
| ALB timeouts | idle timeout default 60s; app keep-alive must exceed it | [docs](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html) |
| TGW | security-group referencing is off by default, needed on gateway *and* attachment | [blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/) |
| Lattice resources | resource gateway/configuration over TCP, shared by RAM; works with overlapping CIDRs | [patterns](https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-resource-gateways-implementation-patterns-and-use-cases/), [limits](https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-gateway.html) |
| CodeCommit | open to new customers again since Nov 2025 | [history](https://docs.aws.amazon.com/codecommit/latest/userguide/history.html) |

Anything not in this table that can change (quotas, defaults, limits) must be checked in AWS docs by the author of that day
and linked inline. Unverified claims are written as "check".

### Prices: ap-southeast-1, AWS public price list published 2026-11-18…25

| Resource | Price |
|---|---|
| ALB or NLB | $0.0252/h; LCU $0.008 (ALB), $0.006 (NLB) |
| Fargate arm64 0.25 vCPU / 0.5 GB | $0.0123/h (0.04045/vCPU-h, 0.00442/GB-h) |
| Public IPv4 | $0.005/h each |
| Transit Gateway VPC attachment | $0.07/h each + $0.02/GB |
| Interface endpoint | $0.013/h per AZ + $0.01/GB |
| Resource endpoint | $0.026/h per resource |
| Lattice service | $0.0325/h; resource in a service network $0.13/h |
| WAF | $1/rule-month prorated hourly, $0.60/M requests; $5/web-ACL-month prorated hourly (Regional; confirm the CloudFront-scope rate) |

Arithmetic: ALB + 1 LCU + 2 tasks + 4 public IPs ≈ **$0.08/h**; Transit Gateway with 2 attachments adds **$0.14/h**.
[Call] Planning ceiling: 27h core at $0.08 ≈ $2.20, plus under $3 for cross-account labs and WAF → **under $6**, leaving margin in the $15 cap.
The plan's `COST.md` update must recompute this per lab.

## Strategy

**One sentence:** follow one request through one growing stack, predict each hop, break it, find the break from evidence, then rebuild without notes.

Why (evidence, not slogans): practice testing and distributed practice are the two techniques rated high-utility in
[Dunlosky et al.'s review](https://www.aft.org/ae/fall2013/dunlosky); hence prediction-before-command, no-notes checks and
spaced review. That fault-first labs suit *operations* is the author's judgment.

**Load-bearing fundamentals kept (and why):**
1. IAM evaluation and role trust: every cross-account action needs both sides to say yes.
2. Routing, return path, longest prefix: most "timeout" faults are here or in security groups.
3. Security group (stateful) vs NACL (stateless): both drops show as timeouts, so the type of drop cannot be told from the client; a refusal means the packet reached the host. Telling the two apart needs evidence (Reachability Analyzer, flow logs, the rule sets).
4. DNS resolution scope: which resolver answers which name in which VPC.
5. TLS: chain, SNI, name match, where it terminates.
6. HTTP: status, headers, keep-alive, timeouts, caching.
7. Feedback control: metric, delay, cooldown, saturation — scaling is this.
8. Terraform state and replacement semantics: how a small diff becomes an outage.

**Highest-use ~20%, dependency order:** identity/accounts → VPC path → ALB+ECS → observability at each hop → scaling/deploy safety →
certificates+DNS → CloudFront → WAF/origin lockdown → cross-account connectivity → unaided diagnosis. (Ranking is judgment, from [L] job list.)

**Deferred or skipped:** the roadmap's alternatives (Chef, Puppet, TeamCity, Zabbix…), email protocols, other clouds, non-Linux OSes. `ROADMAP-MAP.md` records every one of the 22 topics as *covered here / covered by existing path (link) / literacy / skipped (reason)*.

**Mistakes (each with: how you notice → what to do instead), at least these ten, in `STRATEGY-OPERATOR.md`:** studying services one by one; changing several things while debugging; reading the console instead of evidence; opening SGs to 0.0.0.0/0 to "test"; forgetting the return route; wrong-Region certificate/WAF; scaling on CPU when the bottleneck is elsewhere; WAF straight to block; protecting CloudFront but leaving the ALB public; picking Transit Gateway by default; running apply without reading replacements; letting AI diagnose first.

**AI use.** With: quizzing after recall, reviewing Terraform/plans after a first attempt, explaining an error *after* a written hypothesis, AWS docs lookup through the AWS Knowledge MCP server, interviewing in design defence. Without: predictions, the first 20 minutes of every fault, all checkpoints, the capstone.

## Approaches considered

- **A (chosen; learner delegated):** operator track inside `aws_devops_sre`, one growing stack; existing days kept with targeted drift fixes. Cost: two tracks in one folder, so the README must route.
- **B:** rewrite into one 10-day course. Cleanest order; discards working labs to teach pipelines less.
- **C:** guide plus fault drills over existing paths. Cheapest; stacks don't connect, which is the stated problem.

## AWS Knowledge MCP as a first-class source [L]

The learner asked that the AWS Knowledge MCP server supply deep, comprehensive guidance, use cases and practice. So each day is written from a
research brief built with it (documentation search, full-page reads, AWS skills), and each day carries an **AWS guidance** section:
official recommendation → real use case → known limits/quotas → AWS's own tutorial, workshop or knowledge-centre drill. Where AWS pages
disagree, the brief records both, dates them, and prefers the newer service documentation (known case: the multi-VPC whitepaper table still
says Transit Gateway has no security-group referencing). The learner also gets MCP query prompts for self-study, used after their own attempt.

## Curriculum

Every day: 15 min spaced review (from Day 2) → 35 min concepts → 90 min build+break → 25 min blind fault → 15 min self-check. Teardown within the lab.

| Day | Title | Done (artifact or observable proof) |
|---|---|---|
| 0 | Pre-flight | `doctor.sh` green: tool architecture, profiles, budget, account B optional |
| 1 | Accounts, identity, the map | Cross-account read-only role works and fails when trust is wrong; read-only `inventory.sh` written; one resource imported; plan-reading drill |
| 2 | ALB + ECS under load | Rolling deploy with 0 failed requests in k6; 502/503/504 each reproduced and identified from access logs |
| 3 | Scaling + safe deploy | Two policies compared on one load profile with a written decision; native blue/green deployed and rolled back |
| 4 | DNS, ACM, CloudFront | Two-Region certs (or no-domain variant); cache HIT/MISS proven; forwarded-header and cache-key bug fixed |
| 5 | WAF | Count→block with log evidence; rate rule; false positive fixed narrowly, rule group still on |
| 6 | Origin lockdown | ALB moved private behind a VPC origin (plan read first: scheme change replaces the ALB); direct access fails from outside. **Checkpoint 1** (40 min, no notes, Days 1–6) |
| 7 | Cross-account I: routed | Cross-account role; peering, then TGW via RAM, both directions; asymmetric-route, SG and DNS faults solved |
| 8 | Cross-account II: service-level | PrivateLink A→B and B→A; Lattice *resource* endpoint A→B to the overlapping-CIDR VPC; decision record. Lattice *service* is a stretch. **Checkpoint 2** (40 min design defence) |
| 9 | Capstone | 3h no-notes: see below |
| 10 (opt.) | Kubernetes/GitOps + metrics | On local cluster: Argo CD sync and drift repair; Prometheus/Grafana dashboard + alert for the same app. Links to `k8s_docker_mastery` rather than re-teaching |
| 11 (opt.) | IaC/config/pipeline literacy | Ansible playbook idempotent against a container; CDK synth vs the Terraform equivalent; annotate a Bitbucket→CodePipeline definition. No AWS deploy |

Checkpoints replace that day's blind fault and self-check (25 + 15 min), so no day exceeds 3h. Criterion 10 is proven by building
peering, TGW and PrivateLink both ways and the Lattice resource one way; other directions are defended in Checkpoint 2.

TGW, PrivateLink and Lattice are never up together; each is a Terraform toggle, default off.
Overlapping CIDR is demonstrated by a second small VPC in B that reuses A's range (no peering/TGW attachment to it). A plain route cannot reach it, but that is not the whole story (amended 2026-11-30, ruling R56): Transit Gateway managed 1:1 NAT (October 2026, a paid add-on) can route overlapping attachments ([how it works](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat-how-it-works.html)). The decision matrix lists it and rejects it here on cost and complexity.

**Capstone.** Part 1 (90 min): with `base` already applied (VPCs, ECR, roles, partner service in B), from otherwise empty files plus only provider/resource reference docs, build an ALB+ECS service with scaling behind CloudFront+WAF, reachable from B by a connection type chosen from a given brief. Part 2 (60 min): three random injected faults, at least one cross-account; each needs evidence, cause, fix, prevention. Part 3 (30 min): one-page design defence. Part 2 runs on the learner's own stack: the brief fixes a list of required Terraform output names, and fault scripts and `check.sh` find resources only through those outputs (the `layers/` stack emits the same ones). `check.sh` verifies Part 1 objectively; a rubric scores 2 and 3. Pass = all Part 1 checks, 2 of 3 faults, rubric ≥ 70%. [Call] If Part 1 overruns, the learner destroys their own stack first, confirms the destroy finished (empty state list in each own root), then builds the reference layers under the same name prefix and uses them for Part 2 (amended 2026-11-30, ruling R58: `base` cannot be rebuilt under another prefix, and destroy-first removes the collision a separate prefix was meant to prevent; switch time does not count), recorded as a partial pass with a list of days to repeat.

Spaced follow-up: `RECALL-OPERATOR.md` with prompts at +3, +7, +21 days.

## Labs design

Four Terraform layers, reading each other by `terraform_remote_state` (local backend), not a copy per day:

- `base` — VPC A (2 AZ public + private), VPC B and overlap VPC (when `enable_account_b`), ECR, IAM. ~$0, stays up.
- `service` — ALB, ECS, scaling, logs, alarms. Up/down each session. Same layer's module deploys the small partner service in B.
- `edge` — ACM, CloudFront, VPC origin, WAF. us-east-1 alias. From Day 4; not needed on Days 7–8.
  `origin_mode = none | public_alb | vpc_origin`: the distribution stays (no idle charge on pay-as-you-go) while origins attach and detach.
  `up.sh`/`down.sh` enforce order: service → edge up; edge to `none` (VPC origin deleted) → service down. WAF is a toggle.
  Slow CloudFront/VPC-origin operations are started before the reading block.
- `xacct` — `enable_peering`, `enable_tgw`, `enable_privatelink`, `enable_lattice_service`, `enable_lattice_resource`, all default false.

**App:** new small Go service `operator/app/` (does not alter the existing `app/`): health/readiness, version, request echo (client IP and forwarded headers), CPU burn, latency, configurable keep-alive timeout, graceful SIGTERM with adjustable drain, cacheable and uncacheable routes, and an outbound call to a partner URL. Unit-tested. Image is built and pushed locally; no pipeline.

**Faults:** `faults/NN.sh` with `inject` and `restore`, chosen blind by `fault.sh random --days 2-6`. The choice is recorded outside the working tree; explanations live only in SOLUTION. Each fault changes one thing, is safe to repeat, prints the account it targets, and refuses to run unless the caller's account ID equals the one in `lab.env`. At least 12 across Days 2–8. Targets come from the output contract above, written to `fault-targets.json`.

**Safety:** every script checks account ID and Region before mutating. `verify-teardown.sh` is read-only and covers both accounts, both Regions and CloudFront.

## Edits to existing files (targeted only)

- `README.md`: route between the two tracks, day index. `COST.md`: operator section with Singapore prices. `content/GLOSSARY.md`: new terms.
- CodeCommit claim corrected in `STRATEGY.md`, `content/day02.md`, `labs/day00/README.md`.
- `content/day03.md`: short section on native ECS blue/green, pointing to operator Day 3; CodeDeploy lab unchanged.
- Region note: delivery labs accept `aws_region`; what to change for ap-southeast-1.
- `REFRESH_LOG.md`: created, dated entry. Other paths are linked, not edited.

## Directory Layout

```
aws_devops_sre/
├── README.md, STRATEGY.md, COST.md, CLI-MASTERY.md      # existing, edited as above
├── REFRESH_LOG.md
├── content/…                                            # existing delivery track
├── labs/…                                               # existing
└── operator/
    ├── README.md               # quickstart, day index, how to use
    ├── STRATEGY-OPERATOR.md    # deliverables 1 and 2, AI use
    ├── ROADMAP-MAP.md          # 22 roadmap topics → where/why
    ├── RECALL-OPERATOR.md
    ├── content/day00.md … day11.md, checkpoint1.md, checkpoint2.md, capstone.md
    ├── app/
    └── labs/
        ├── layers/{base,service,edge,xacct}/
        ├── day00/ … day11/     # README, SOLUTION, teardown; scripts
        ├── faults/  load/  capstone/
        └── lib/common.sh  doctor.sh  fault.sh  up.sh  down.sh  verify-teardown.sh  lab.env.example
```

## Content Day Skeleton

`skill.md`'s skeleton: Why this matters · Core concepts · Exercises (hint + solution sketch) · Anti-patterns · Lab · Done when · Spaced review (Day 2+) · Teardown.
Added per day: **Predict first** (write expected result before commands), **Evidence map** (hop → log/metric/CLI), **Try at work (read-only)**, **With / without AI**. Target 250–450 lines.

## Left to the builder

Resource naming, CIDRs, k6 profiles, exact fault list beyond the named ones, WAF rule set, script structure, task splitting. Quality bar: an intermediate engineer can run each lab from its README alone.

## Verification & limits

Static checks and local builds run during authoring. **AWS behaviour is not live-tested before handoff**, so a lab may contain errors that only a real apply reveals; the handoff must say which labs, and Day 0–2 should be run by the learner first and reported back.
