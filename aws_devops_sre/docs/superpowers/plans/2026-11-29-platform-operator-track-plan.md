# AWS Platform Operator Track Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> This plan authors a learning path: Markdown, Terraform, Go and shell the *learner* runs later.

**Goal:** Author `aws_devops_sre/operator/`: 9 core + 2 optional days that make the learner able to run a team's ALB/ECS/CloudFront/WAF/ACM platform and its cross-account connectivity unaided.

**Architecture:** One Go service and four Terraform layers (`base`, `service`, `edge`, `xacct`) are toggled and broken across the days. Fault and check scripts find resources only through a fixed output contract. Every day is written from a research brief made with the AWS Knowledge MCP server.

**Tech Stack:** Terraform >= 1.11 with AWS provider ~> 6.0, Go 1.27 (arm64, scratch image), bash, jq, k6 in Docker, AWS CLI v2.

**Spec:** `aws_devops_sre/docs/superpowers/specs/2026-11-29-platform-operator-track-design.md`

## Global Constraints

- Paths below are relative to `aws_devops_sre/operator/` unless they start with `aws_devops_sre/`. Write only the files a task lists.
- **No git commands in subagents.** The controller commits on `authoring/aws_platform_operator`. Never push.
- **No calls to a real AWS account; no `terraform plan/apply/import`.** Allowed: `terraform fmt -check`, `init -backend=false` + `validate` in a scratchpad copy, `bash -n`, `shellcheck` if installed, `go vet/test`, local Docker build/run. Say so if Docker is not running.
- No secrets, keys, real account IDs or domains. Placeholders `111111111111` (A) and `222222222222` (B). Ship `*.example`.
- Region `ap-southeast-1`; `us-east-1` only for CloudFront ACM and CLOUDFRONT-scope WAF, via provider alias `aws.use1`. Account B is alias `aws.partner`.
- **No NAT gateway, no EKS.** Log retention 1 day. Fargate arm64 256/512. Total cap $15.
- Days 0–6 work with account A only; 7–9 need B. `domain_name` is optional (default `""`).
- Every mutating script calls `require_account` and `require_region` first. Read-only scripts use only describe/get/list.
- Every exercise has **Hint** and **Solution sketch**. Every lab has `README.md`, `SOLUTION.md`, `teardown.md`. No fault explanation outside SOLUTION.
- "Try at work" contains describe/get/list calls only and tells the learner to follow company policy.
- **AWS facts come from the day's research brief, with the URL inline.** A fact not in the brief is looked up with `mcp__aws-knowledge__aws___search_documentation` / `read_documentation` and added to the brief. Unresolved = written "check", never guessed. Memory is not a source.
- Day sections, in order: Why this matters · Predict first · Core concepts · AWS guidance · Evidence map · Lab · Exercises (4) · Anti-patterns · Try at work (read-only) · With / without AI · Done when · Spaced review (Day 2+) · Teardown. 250–450 lines.
- Daily time: 15 review, 35 concepts, 90 build+break, 25 blind fault, 15 self-check; a checkpoint replaces the last two.
- Learner shell is zsh on macOS arm64: no bashisms or GNU-only flags in copy-paste blocks; scripts are `#!/usr/bin/env bash`. Use `/usr/bin/grep` in checks.

## Review Focus

1. Learner's terminal is logged into the company account: every mutating script must refuse before any AWS call that changes state (Tasks 3, 8, 9).
2. No domain and no account B: all layers must validate and Days 0–6 read coherently (Tasks 4–6, 11–14).
3. Session interrupted between `up` and `down`, then rerun: both must be safe to repeat and teardown order kept (Task 8).
4. A fault injected twice, or restored without injection: no damage and a clear message (Task 9).
5. Teardown passes while something billable survives in B or us-east-1: verify must check both and fail if it *cannot* check (Task 8).

## Shared interfaces

**`labs/lib/common.sh`** (sourced): `load_env` (reads `labs/lab.env`), `require_account A|B`, `require_region`, `aws_a …`, `aws_b …`, `aws_use1 …`, `tf_out LAYER NAME`, `target KEY` (reads `fault-targets.json`), `die MSG`, `ok MSG`, `confirm MSG`.

**`lab.env`:** `ACCOUNT_A_ID ACCOUNT_B_ID PROFILE_A PROFILE_B REGION=ap-southeast-1 NAME_PREFIX=opslab MY_IP_CIDR DOMAIN_NAME= ENABLE_ACCOUNT_B=false STATE_DIR` — `STATE_DIR` defaults to `$HOME/.opslab` (blind fault record lives there).

**Terraform variables in every layer:** `name_prefix` ("opslab"), `region`, `profile_a`, `profile_b`, `account_a_id`, `account_b_id`, `enable_account_b` (false). Providers pin `allowed_account_ids`. State read by `terraform_remote_state` local `../<layer>/terraform.tfstate`.

**Output contract** (capstone stacks must emit it; scripts use nothing else):
- `base`: `vpc_a_id vpc_a_cidr public_subnet_ids private_subnet_ids rt_public_a_id rt_private_a_ids ecr_repo_url vpc_b_id vpc_b_cidr subnets_b rt_b_id vpc_overlap_id subnets_overlap diag_role_arn_a diag_role_arn_b`
- `service`: `alb_arn alb_dns_name alb_sg_id listener_arn prod_rule_arn test_rule_arn tg_blue_arn tg_green_arn cluster_name service_name task_family task_sg_id app_log_group alb_logs_bucket scalable_resource_id partner_cluster partner_service partner_sg_id`
- `edge`: `distribution_id distribution_domain web_acl_arn web_acl_name web_acl_id vpc_origin_id cert_arn_use1 cert_arn_regional`
- `xacct`: `connection_type connection_id a_to_b_url b_to_a_url`

Absent resources output `null`, never an error.

**App endpoints:** `GET /` (version JSON), `/healthz`, `/readyz`, `/echo` (client IP, headers, host), `/burn?ms=`, `/slow?ms=`, `/cache/{id}` (`Cache-Control: public, max-age=60`), `/nocache`, `/status/{code}`, `/call/{name}` (only names in `TARGETS`, format `name=url,name=url`; never an arbitrary URL). **Env:** `PORT=8080 VERSION KEEPALIVE_SECONDS=75 DRAIN_SECONDS=20 READY=true TARGETS`.

## Tasks

### Task 1: Research briefs from AWS Knowledge MCP

**Files:** Create `aws_devops_sre/docs/superpowers/research/2026-11-29/{01-identity-terraform,02-alb-ecs,03-scaling-deploy,04-acm-cloudfront,05-waf,06-origin-lockdown,07-routed-xacct,08-service-xacct,09-observability-resilience}.md`

**Produces:** the only approved fact source for later tasks. Brief sections: Recommendations · Real use cases · Mechanics and defaults · Quotas/limits · Failure modes → evidence → fix · Practice (AWS tutorial/workshop/knowledge-centre drill, with fit and cost note) · Terraform notes (argument names, checked against provider 6.74 schema) · Conflicts/unknown · Query log. Each row has URL.

Required AWS skills (`retrieve_skill`, plus referenced files that match): 01 `aws-iam`; 02/03 `aws-containers`; 04/06 `cloudfront`, `route53`; 05 `waf`; 07 `transitgateway`, `connecting-vpcs-with-peering`; 08 `aws-networking`, `configuring-vpc-endpoints-for-private-aws-service-access`; 09 `aws-observability`, `aws-investigation`, `troubleshooting-application-failures`.

Required reads (full page): ECS connection draining and graceful shutdown; ECS ALB blue/green resources; target-tracking high resolution; ALB troubleshooting, access-log fields; CloudFront cache/origin-request policy interaction, VPC origins, custom-origin TLS/Host; ACM DNS validation + troubleshooting; WAF testing and tuning, count→block, label exceptions, pricing; VPC connectivity whitepaper + SRA network account; TGW SG referencing, RAM sharing without Organizations; PrivateLink endpoint-service permissions, AZ alignment, ALB behind NLB; Lattice resource gateway/configuration (domain-target rules); Reachability Analyzer; FIS ECS actions; ECS Immersion Day.

Questions each brief must settle: **02** do tasks stay in public subnets when the ALB is private; keep-alive vs 60s idle. **03** Terraform arguments for native blue/green and 20-second metrics — if the provider lacks one, record the CLI fallback. **04** Host header/cert requirement to an HTTPS custom origin. **06** how a private ALB is reached without `0.0.0.0/0`, which SG/prefix list, delete order. **07** does RAM share need an accept step for non-org sharing, plus its Terraform resource. **08** Lattice domain target over an internal NLB DNS name; overlapping CIDR rules; PrivateLink zone matching.

- [ ] Dispatch research agents in parallel: {01,09}, {02,03}, {04,05,06}, {07,08}
- [ ] Check: `for f in aws_devops_sre/docs/superpowers/research/2026-11-29/*.md; do /usr/bin/grep -c 'https://' $f; done` — each ≥ 15; every brief has all sections and answers its listed questions
- [ ] Controller spot-checks 3 claims per brief against its URL through MCP, then commits

### Task 2: Lab app

**Files:** Create `app/{go.mod,main.go,main_test.go,Dockerfile,README.md}`. **Produces:** endpoints/env above; image `linux/arm64`, scratch, CA certs included, non-root.

- [ ] Write tests first: `TestCallRejectsUnknownName` (404, no outbound request); `TestCallReachesNamedTarget` (200, upstream status reported); `TestReadyFalseIs503WhileHealthIs200`; `TestCacheHeaders` (`/cache/1` public max-age=60, `/nocache` no-store); `TestSlowCapped` (ms > 120000 → 400); `TestEchoShowsXFF`; `TestShutdownCompletesInflight` (a 500 ms request finishes after SIGTERM; readiness turns 503 first); `TestBadStatusIs400`
- [ ] Run `go test ./...` → FAIL; implement (stdlib only, `http.Server.IdleTimeout` from env); run `go vet ./... && go test -race ./...` → PASS
- [ ] `docker build --platform linux/arm64` and run; `curl /echo` returns JSON; commit

### Task 3: Script library and doctor

**Files:** Create `labs/lib/common.sh labs/lab.env.example labs/doctor.sh labs/tests/{run.sh,stub/aws}`. **Consumes/Produces:** interface above.

`doctor.sh` checks and prints a fix for each: `aws` executable *and* arm64, caller not root, A (and B if enabled) match IDs, Region, Terraform ≥ 1.11, Docker up, jq/dig/openssl, budget exists, `MY_IP_CIDR` is the current IP. Exit 1 on any failure; warnings for absent B or domain.

- [ ] Tests with a stub `aws` on PATH that logs calls: wrong account → non-zero and **no mutating call logged**; root ARN → fail; missing `lab.env` → clear message; B disabled → warning, exit 0; `aws` that cannot execute → "install arm64 CLI"
- [ ] `bash labs/tests/run.sh` FAIL → implement → PASS; `bash -n` all; commit

### Task 4: `base` layer

**Files:** Create `labs/layers/base/{versions,variables,network_a,network_b,iam,ecr,outputs}.tf`, `terraform.tfvars.example`, `README.md`

VPC A `10.60.0.0/16`, VPC B `10.61.0.0/16`, overlap VPC in B `10.60.0.0/16`; A has 2 public + 2 private subnets, B 2 public, overlap 2 private; IGW on A and B. Private subnets have no default route. ECR immutable tags and repository policy allowing B pull when enabled. ECS execution, task and infrastructure roles. `diag` read-only role in A (and B trusting A, with an external ID variable). Same AZ **IDs** used across accounts.

- [ ] Write; `fmt -check`, `validate` in scratch copy with `enable_account_b` false and true
- [ ] `/usr/bin/grep -rn 'aws_nat_gateway' labs/layers` → none; commit

### Task 5: `service` layer

**Files:** Create `labs/layers/service/{versions,variables,alb,ecs,scaling,observability,partner,outputs}.tf`, `modules/ecs_service/*.tf`, `terraform.tfvars.example`, `README.md`

Variables: `image_tag`, `alb_internal` (false), `allow_cidrs` ([MY_IP_CIDR]), `ingress_mode` (`public|cloudfront_prefix_list|vpc_origin`), `desired_count` 2, `deployment_strategy` (`ROLLING|BLUE_GREEN`), `bake_minutes` 2, `scaling_mode` (`none|cpu|cpu_highres|requests|step`), `min/max` 2/6, `dereg_delay` 30, `grace` 30, `stop_timeout` 30, `app_keepalive` 75, `enable_probe` (false: my IP → task 8080 in A and B), `cert_arn` ("").

ALB access logs to a bucket with 1-day expiry and `force_destroy`. Alarms: ELB 5xx, target 5xx, unhealthy hosts, p95 latency. Deployment circuit breaker and alarms on. Partner service in B via the same module, internal SG, when enabled. ALB changes that replace it are commented in `alb.tf`.

- [ ] Write against briefs 02/03; validate with each `scaling_mode` and `deployment_strategy`; all contract outputs present (`labs/tests/contract.sh service`); commit

### Task 6: `edge` layer

**Files:** Create `labs/layers/edge/{versions,variables,acm,cloudfront,waf,dns,outputs}.tf`, `terraform.tfvars.example`, `README.md`

`origin_mode` `none|public_alb|vpc_origin`; `enable_waf` (false), `waf_mode` `count|block`, `rate_limit`, `exception_enabled`. Behaviours: `/cache/*` cached, default disabled. With domain: us-east-1 + regional certs, Route 53 records, HTTPS origin. Without: default CloudFront cert, HTTP origin. `none` uses a placeholder origin. WAF logs to CloudWatch in us-east-1, sampled requests on.

- [ ] Write from 04–06; validate all 3 origin modes × domain on/off; contract check; `/usr/bin/grep -n 'provider *= *aws.use1'` on cert and web ACL; commit

### Task 7: `xacct` layer

**Files:** Create `labs/layers/xacct/{versions,variables,peering,tgw,privatelink,lattice,dns,outputs}.tf`, `terraform.tfvars.example`, `README.md`

Five toggles from the spec plus `sg_mode` (`cidr|reference`). Precondition: at most one of peering/tgw/privatelink/lattice_* is on (lattice pair may combine). Both directions for routed and PrivateLink; resource endpoint A→overlap VPC in B through an internal NLB. RAM share + explicit accept. Private hosted zone per VPC for friendly names.

- [ ] Write from 07/08; validate each toggle alone and one illegal combination (precondition present); contract check; commit

### Task 8: Lifecycle and teardown scripts

**Files:** Create `labs/{up.sh,down.sh,verify-teardown.sh,build-push.sh,probe.sh}`; modify `labs/tests/run.sh`

`up.sh dayN`, `down.sh [--all]` (`--all` removes base and edge too), `probe.sh a|b NAME`. `down` order: xacct → edge `none` → service. `verify-teardown.sh` covers A and B in ap-southeast-1 and us-east-1 plus CloudFront: ALB/NLB, ECS tasks, public IPs, TGW, endpoints, Lattice, WAF, zones, NAT, log groups; unreadable = FAIL not pass; `--allow-edge` for mid-course.

- [ ] Stub tests first: teardown order; rerun of up/down; wrong account refuses; AccessDenied in B → exit 1; leftover in us-east-1 → exit 1; `verify-teardown` logs no mutating verb
- [ ] Implement → PASS; commit

### Task 9: Faults

**Files:** Create `labs/fault.sh labs/faults/NN.sh` (14), `labs/faults/SOLUTION.md`, `labs/tests/faults.sh`

`fault.sh targets|random --days X-Y|restore|reveal`. Each script: `# DAYS:` header, `inject`, `restore`, saving prior value to `STATE_DIR`. Names are numbers only. Set: 01 task SG closes 8080; 02 health path wrong; 03 readiness false; 04 keep-alive < idle timeout; 05 slow dependency beyond timeout; 06 execution role loses ECR pull; 07 scaling max = min; 08 CloudFront forwards wrong Host; 09 query string missing from cache key; 10 WAF rule blocks legitimate path; 11 ALB SG drops the CloudFront source; 12 return route removed (B); 13 cross-account SG reference removed; 14 private zone association/endpoint acceptance removed.

- [ ] Stub tests first for every script: wrong account → no mutation; inject twice = one saved original; restore without inject → message, exit 0; restore returns the saved value; `random` prints no number
- [ ] Implement → PASS; commit

### Task 10: Strategy and reference pages

**Files:** Create `README.md STRATEGY-OPERATOR.md ROADMAP-MAP.md RECALL-OPERATOR.md`, `AWS-MCP-GUIDE.md`

STRATEGY: deliverables 1–2 from the spec (fundamentals + why, dependency order, all 12 mistakes as notice→instead, AI rules, evidence links, judgment labelled). ROADMAP-MAP: all 22 yellow topics, one status each, links that exist. RECALL: +3/+7/+21. AWS-MCP-GUIDE: per day, 3–5 tested MCP queries, the AWS skill to load, what to ask *after* an attempt, and how to judge conflicting pages.

- [ ] Write; relative links resolve; map has 22 rows; commit

### Task 11: Days 0–1
**Files:** `content/day00.md day01.md`, `labs/day00/*`, `labs/day01/*`. Brief 01. Day 0 (~60 min): arm64 CLI, profiles, budget, optional Organization with Free-plan warning *before* the step, domain choice. Day 1: role trust + external ID (same-account variant), `inventory.sh` exercise, import, 6 plan-reading cards, S3 `use_lockfile` drill.

### Task 12: Days 2–3
**Files:** `content/day02.md day03.md`, `labs/day02/* day03/*`, `labs/load/{deploy,ramp,spike}.js`. Briefs 02, 03, 09. Day 2: timers diagram, reproduce 502/503/504, log-field decision table, 0-failure deploy. Day 3: cpu vs requests vs high-res on one ramp, decision template, native blue/green + rollback, contrast with delivery-track CodeDeploy.

### Task 13: Day 4
**Files:** `content/day04.md`, `labs/day04/*`. Brief 04. Cert Region/validation drills, HIT/MISS, cache-key bug, Host/XFF, no-domain variant.

### Task 14: Days 5–6 and Checkpoint 1
**Files:** `content/day05.md day06.md checkpoint1.md`, `labs/day05/* day06/*`. Briefs 05, 06. Day 6 begins by reading the plan that replaces the ALB. Checkpoint: 40 min, questions + answer key in `labs/day06/SOLUTION.md`, pass mark 70%.

### Task 15: Days 7–8 and Checkpoint 2
**Files:** `content/day07.md day08.md checkpoint2.md`, `labs/day07/* day08/*`. Briefs 07, 08. Layered cross-account debugging ladder; decision matrix by direction, overlap, protocol, ownership, scale, cost (Singapore prices); ADR template; AWS use cases for each option; the outdated-whitepaper conflict as an exercise.

### Task 16: Capstone
**Files:** `content/capstone.md`, `labs/capstone/{README,SOLUTION,teardown,RUBRIC}.md`, `labs/capstone/check.sh`, `labs/day09/README.md`. **Consumes:** output contract, `fault.sh random --days 2-8`. `check.sh` tests contract outputs, healthy targets, scaling target, direct ALB access refused, WAF attached and blocking a test request, B reaches A. Stub test: each missing item fails with its own message.

### Task 17: Days 10–11 (optional)
**Files:** `content/day10.md day11.md`, `labs/day10/* day11/*`. Local only. Check current Argo CD, Prometheus, Ansible, CDK versions by web and link. Reuse `k8s_docker_mastery` by link.

**Steps for each of Tasks 11–17:**
- [ ] Read its briefs; list which rows the day uses; run MCP lookups for gaps and append them to the brief
- [ ] Write content and labs to the Global Constraints; AWS guidance has ≥ 3 recommendations, ≥ 2 use cases, ≥ 2 practice links, each with URL
- [ ] `bash labs/tests/day.sh NN` (Task 19's checker; created in Task 11) passes: sections in order, 4 exercises with hint+solution, lab trio, spaced review, no account-like 12-digit IDs other than placeholders
- [ ] Cold read: every command's variables, files and toggles exist; timing adds to ≤ 180 min
- [ ] Controller commits

### Task 18: Existing files
**Files:** Modify `aws_devops_sre/{README.md,STRATEGY.md,COST.md}`, `aws_devops_sre/content/{day02.md,day03.md,GLOSSARY.md}`, `aws_devops_sre/labs/day00/README.md`; create `aws_devops_sre/REFRESH_LOG.md`. Scope exactly as spec "Edits to existing files". COST recomputes every lab from the spec's Singapore prices.
- [ ] Edit; `/usr/bin/grep -rniE 'CodeCommit' aws_devops_sre --include='*.md' --exclude-dir=superpowers` shows no "closed to new" claim; diff touches only these files; commit

### Task 19: Whole-track verification
**Files:** Create `labs/tests/{track.sh}` (runs run, contract, faults, every day check, fmt, validate, link check, secret/ID scan over the whole tree).
- [ ] Run `bash labs/tests/track.sh` → all PASS; run app + k6 scripts locally against Docker
- [ ] Fresh-eyes review per layer by the strongest model: AWS correctness against briefs, not memory
- [ ] Fix, rerun, then the `skill.md` teardown (soft reset, uncommitted on master, branch deleted) and a handoff listing everything not run on AWS

## Execution order

1 → {2,3} → 4 → 5 → 6 → 7 → 8 → 9 → 10 → 11…17 (12–15 in parallel after 11) → 18 → 19. Implementers: Sonnet 5.5. Reviewers: Opus 5.5.
