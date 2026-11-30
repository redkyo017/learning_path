# Cost Safety Net

This path is designed to be cheap, but "designed to be cheap" only holds if
you do two things: set the budget alarm on Day 0, and actually run teardown
after every session. This file is the reference for both.

## Read this before Day 1

**Set the $10/month AWS Budget alarm in Day 0 before you touch anything
else.** It is non-negotiable, not because this path expects you to blow past
$10 — it doesn't, the target is ~$0.79 for the whole week if you tear down
after each session (up to ~$2.40 if you leave the Day 3 and Day 5 stacks up
overnight instead) — but because the
alarm is what makes the rest of the path *safe to experiment in*. Every lab
in this path asks you to break things on purpose: flip a poison switch,
widen a trust policy, kill a readiness probe. The budget alarm is the
backstop that means a mistake you don't notice for a day or two costs you an
email, not a surprise bill. If you haven't done Day 0 yet, stop and do it —
see [`labs/day00/README.md`](labs/day00/README.md).

## The three traps

Three resources are responsible for nearly every "why is my AWS bill higher
than expected" story in a CI/CD path like this one. Each has a binding
design rule this path adopts specifically to avoid it.

| Trap | Hourly cost | Design rule this path adopts |
|---|---|---|
| NAT gateway | ~$0.045/h (~$32/mo) plus per-GB processed | **Zero NAT gateways, path-wide.** Every Fargate task runs in a public subnet with `assign_public_ip = true`. No lab attaches CodeBuild to a VPC. If you ever see a NAT gateway in `terraform plan` output for this path, that's a bug — stop and re-read the lab. |
| Idle ALB | ~$0.0225/h plus LCU | **The ALB exists only in the Day 3 and Day 5 labs**, and only for the duration of those sessions. It is destroyed in Day 3's teardown and re-applied at the start of Day 5 (Day 5's alarms and canary need to observe a live stack) — it is never left running "just in case" between sessions. |
| EKS control plane | ~$0.10/h (~$73/mo) before nodes or networking | **No EKS control plane is ever applied.** Day 4 uses a free local `kind` cluster. The `labs/day04/eks/` Terraform is authored, for when a future dedicated EKS path needs it, but is explicitly marked never-applied. |

## Reference prices

Prices below are for **us-east-1** and are what this path's cost estimates
are built on. **Prices change — sanity-check current pricing at Day 0**
(AWS Pricing Calculator or the relevant service's pricing page) before you
assume these numbers still hold.

| Resource | Price | Notes for this path |
|---|---|---|
| CodeBuild `ARM_SMALL` | ~$0.0034/build-min | ~30% cheaper than x86 small; Go cross-compiles cleanly to arm64 |
| CodeBuild Lambda compute | cheaper still, faster cold start | Introduced on Day 1 as the default-beating choice |
| CodePipeline V2 | ~$0.002/action-min, 100 free action-min/month | The whole path likely lands inside the free allowance |
| ECR storage | ~$0.10/GB-month | `scratch`-based Go image ≈ 15 MB → effectively free |
| ECR basic scanning | free | Enhanced (Inspector) scanning is named but not enabled |
| Fargate 0.25 vCPU / 0.5 GB (arm64/Graviton) | ~$0.0099/h | One task; blue/green briefly doubles it. This path runs arm64 throughout — arm64 Fargate is ~20% cheaper than the x86 rate ($0.0123/h), which this file previously (and incorrectly) used |
| ALB | ~$0.0225/h + LCU | Days 3 and 5 only |
| CloudWatch alarms | 10 free, then ~$0.10/alarm-month | Path stays under 10 |
| CloudWatch Logs | ~$0.50/GB ingested | All log groups set to 1-day retention |
| CloudWatch Synthetics canary | ~$0.0012/run | Day 5, short window only |
| `kind` cluster | $0 | Day 4 |

## Cost per lab

"Cost while running" is what a normal ~3–4h session costs in metered usage.
"Cost if left overnight" only differs from that when the lab has a resource
billed by the hour (Fargate, ALB) that keeps accruing after you close your
laptop — CodeBuild and CodePipeline bill per build-minute / action-minute,
not per hour standing, so leaving Day 1 or Day 2 open overnight adds
essentially nothing. "Cost after teardown" excludes the foundation stack
(see below), which is meant to stay up all week at ~$0.

| Day | Billable resources | Cost while running | Cost if left overnight | Cost after teardown |
|---|---|---|---|---|
| 1 | CodeBuild (`ARM_SMALL`, ~15 build-min), ECR image storage | ~$0.20 | ~$0.20 (no hourly meter) | $0.00 |
| 2 | CodePipeline V2 (action-min), CodeBuild, GitHub Actions OIDC role (free) | ~$0.30 | ~$0.30 (no hourly meter) | $0.00 |
| 3 | Fargate tasks (blue/green briefly doubled), ALB, CodeDeploy (free), CloudWatch alarms | ~$0.13 | ~$0.78 (a full 24h of ALB + one Fargate task accruing hourly, not just the ~4h session) | $0.00 |
| 4 | `kind` cluster (local, $0) | $0.00 | $0.00 | $0.00 |
| 5 | Fargate + ALB (re-applied from Day 3), capstone CodeBuild/CodePipeline, Synthetics canary, composite alarm, CloudWatch alarms | ~$0.11 | ~$1.12 (same 24h ALB + Fargate as Day 3, plus a canary still firing every 5 min all night) | $0.00 |
| A1 | CodeBuild reruns (`ARM_SMALL`, ~6 build-min), existing ECR storage | ~$0.02 | ~$0.02 (no hourly meter) | $0.00 |
| A2 | One Fargate task (0.25 vCPU / 0.5 GB, arm64), CloudWatch alarms (under the 10 free), 1-day-retention logs | ~$0.03 | ~$0.24 (24h × $0.0099/h) | $0.00 |

**Worked math (Day 3, at this file's reference prices, arm64 Fargate):** a realistic ~4h session is ALB
`4h × $0.0225/h ≈ $0.09` plus Fargate `4h × $0.0099/h ≈ $0.04` ≈ **$0.13**.
Left running a full 24h instead (forgot teardown): ALB `24h × $0.0225 ≈ $0.54` plus Fargate
`24h × $0.0099 ≈ $0.24` ≈ **$0.78** — correctly *higher* than the while-running figure, since
"left overnight" means the meter kept running for hours nobody was watching, not fewer.

Day 5 adds the same Day-3-reapplied ALB/Fargate for a shorter, ~2h window (ALB `2h × $0.0225 ≈
$0.05` plus Fargate `2h × $0.0099 ≈ $0.02`, together ~$0.06), the capstone CodeBuild/CodePipeline
(~$0.02, mostly inside CodePipeline's 100 free action-min/month), and the Synthetics canary
(`$0.0012/run × 12 runs/h × 2h ≈ $0.03`) — **~$0.11** while running. Left overnight, the same 24h
ALB + Fargate math as Day 3 (~$0.78) plus a canary firing all night
(`24h × 12 runs/h × $0.0012 ≈ $0.35`) ≈ **~$1.12**.

The two appendix days are the cheapest in the path. Day A1 creates nothing at all — it only reads
the stacks already standing — so its ~$0.02 is a handful of CodeBuild reruns against Day 1's
project and the ECR storage you were already paying for. Day A2 stands up one arm64 Fargate task
for a ~2h working window: `2h × $0.0099/h ≈ $0.02`, plus those same few build-minutes and its
CloudWatch alarms (inside the 10 free) and 1-day-retention logs, which together round to nothing —
**~$0.03**. Left a full 24h it is `24h × $0.0099 ≈ $0.24`. That overnight figure is a fraction of
Day 3's for one reason: **Day A2 has no ALB.** The ALB, not the task, is what makes forgetting
teardown expensive.

Day 3 and Day 5 are the two days where forgetting teardown has a real
consequence — the ALB and its Fargate task don't stop billing just because
you stopped looking at them, and Day 5's canary keeps generating its own
traffic on schedule regardless of whether you're watching. Those overnight
figures are small in absolute terms, but they're also the exact numbers
that turn into "why is my bill ~$1.66 higher" — the sum of the two overnight
deltas above (Day 3's $0.78 − $0.13 = $0.65 plus Day 5's $1.12 − $0.11 =
$1.01) — if you forget teardown on both of those days during the week.

## What stays up all week

`labs/foundation/` — a VPC with an internet gateway and public subnets, plus
one ECR repository — is created once on Day 1 and left running until after
Day 5. It costs effectively **$0/month**: the VPC, IGW, subnets, and route
tables are free, and ECR storage for a ~15 MB image is around $0.002/month.

This is the one thing in the whole path that is explicitly safe to leave
running unattended. Everything else — every day lab's Fargate tasks, ALB,
CodePipeline resources, and CloudWatch alarms — is not, and should be torn
down at the end of each session per that day's `teardown.md`.

## Teardown discipline

The rule, every session, no exceptions:

1. Run `terraform destroy` in the lab directory.
2. Then run `labs/verify-teardown.sh` (see its `--help` for `--region` and
   `--prefix` flags).
3. **Never trust `terraform destroy`'s exit code alone.** A clean exit code
   only means Terraform successfully destroyed the resources *it knows
   about*. It says nothing about resources created outside Terraform's view
   — CodeDeploy-managed task sets and replacement target groups from a
   blue/green deployment, or a log group CodeBuild auto-creates on first
   run that was never imported into state. Those survive a "successful"
   destroy and keep billing. `verify-teardown.sh` is a read-only AWS API
   audit that catches exactly this class of leak.

## If you see an unexpected charge

1. Open **Cost Explorer**, group by **Service** for the last 7 days. This
   tells you which service is responsible.
2. Drill into that service and group by **Usage Type** — this distinguishes,
   for example, "ALB hours" from "ALB LCU-hours" from "data transfer."
3. Check the three usual culprits, in order, since they account for nearly
   every surprise in a path like this: **(1) a NAT gateway that shouldn't
   exist, (2) an ALB from Day 3 or Day 5 that didn't get destroyed, (3) a
   CloudWatch log group with no retention limit quietly accumulating GB-months.**
   All three are things `verify-teardown.sh` checks for directly.

## Operator track (Days 0-11 in `operator/`)

The operator track runs in **ap-southeast-1** and has its own cap: **$15 across both accounts**, with ACTUAL budget alerts
at $10 and $15 (see [`operator/README.md`](operator/README.md#cost)). The numbers below are my arithmetic from the
price table in the
[design spec](docs/superpowers/specs/2026-11-29-platform-operator-track-design.md) (AWS public price list for
ap-southeast-1, published 2026-11-18 to 25). They are estimates, not observed bills: the track has not been run against AWS.
The us-east-1 reference prices above belong to the delivery track and must not be mixed with these.

**Building blocks (per hour):**

| Block | Arithmetic | Per hour |
|---|---|---|
| Service stack, 2 tasks | ALB 0.0252 + 1 LCU 0.008 + 2 tasks x 0.0123 + 4 public IPv4 x 0.005 | **$0.0778** |
| Service stack, 6 tasks (Day 3 peak) | 0.0252 + 0.008 + 6 x 0.0123 + 8 x 0.005 | **$0.1470** |
| Partner service in B | internal NLB 0.0252 + 1 task 0.0123 + 1 public IPv4 0.005 | **$0.0425** |
| Transit Gateway, 2 attachments | 2 x 0.07 (plus $0.02/GB) | **$0.14** |
| PrivateLink both directions, extra over the partner NLB | 2 endpoints x 2 AZ x 0.013 = 0.052, plus an NLB in A 0.0252 (`labs/day07/cost.sh` prints 0.1024 because it also counts the partner NLB: 0.0772 + 0.0252) | **$0.0772** |
| Lattice resource (A to B) | endpoint 0.026 + overlap NLB 0.0252 + task 0.0123 + public IPv4 0.005 (gateway rate: check) | **$0.0685** |
| WAF until 2027-01-31 | ($5 web ACL + 3 rules x $1) / 730 h | **$0.0110** |
| WAF from 2027-02-01 | $0.01 per protected resource-hour | **$0.0100** |

**Per lab** (a 3-hour session, torn down by `./down.sh` at the end; estimates from the priced items only: no NLB capacity units, data transfer or the check items, and the ALB is counted with 4 public
IPs even on days it is internal):

| Day | What bills | Arithmetic | Cost |
|---|---|---|---|
| 0, 1 | Base layer (VPCs, ECR, roles), Budgets | no hourly meter (Budgets rate: check) | about $0 |
| 2 | Service stack, 2 tasks | 3 x 0.0778 | about **$0.23** |
| 3 | Service stack growing to 6 tasks, blue/green runs two revisions | 3 x 0.0778 = 0.23 (low) to 3 x 0.1470 = 0.44 (6 tasks). While blue/green holds 12 tasks and 14 IPs the rate is 0.0252 + 0.008 + 12 x 0.0123 + 14 x 0.005 = 0.2508 an hour, so a bake of 30 minutes adds about 0.05 over the 6-task rate. 20-second metrics rate: check. The day file budgets $0.60 | about **$0.44** |
| 4 | Service stack plus CloudFront, ACM, Route 53 | 3 x 0.0778 = 0.23; CloudFront, Route 53 rates: check | about **$0.23** + checks |
| 5 | Service stack plus WAF | 0.23 + 3 x 0.0110 = 0.26 (before 2027-02-01); 0.23 + 3 x 0.0100 = 0.26 after; $0.60 per million requests | about **$0.26** |
| 6 | Service stack (internal ALB) plus VPC origin | 3 x 0.0778 = 0.23; VPC origin has no extra charge | about **$0.23** |
| 7 | Service + partner in B + one routed connection, worst case Transit Gateway (the overlap workload exists only with the Lattice toggle, and the layer allows one connection toggle at a time) | 3 x (0.0778 + 0.0425 + 0.14) = 0.78; peering has no charge to create (see below) | about **$0.78** |
| 8 | Service + partner + one of: PrivateLink both ways (0.0772) or Lattice resource with its workload (0.0685), never together; worst case PrivateLink | 3 x (0.0778 + 0.0425 + 0.0772) = 0.59 (Lattice: 3 x 0.1888 = 0.57); Lattice service and gateway rates: check | about **$0.59** |
| 9 | Capstone, 3.5 h as in [`operator/labs/capstone/SOLUTION.md`](operator/labs/capstone/SOLUTION.md) ("Cost of the day, summed"): internal ALB, tasks, partner, WAF 0.1213 an hour, plus worst-case Transit Gateway 0.14 | 3.5 x (0.1213 + 0.14) = 0.91 (peering 0.42, PrivateLink 3.5 x 0.1985 = 0.69); the overrun path adds about 0.20 | about **$0.91** |
| 10, 11 (optional) | Local tools; any AWS use is read-only | no priced resource (alarm and log prices: check) | about $0 |

**Sum Days 2 to 9:** 0.23 + 0.44 + 0.23 + 0.26 + 0.23 + 0.78 + 0.59 + 0.91 = **$3.67**. That is about 61% of the spec's
under-$6 planning figure, and leaves the rest of the $15 cap for reruns and the items marked check. Leaving the Day 2 service stack
up overnight costs 24 x 0.0778 = about $1.87; leaving Day 7 up (Transit Gateway included) costs 24 x 0.2603 = about $6.25
(0.0778 + 0.0425 + 0.14 = 0.2603 per hour). Tear down every session.

Peering has no charge to create and same-AZ transfer is free (the page `labs/day07/cost.sh` cites); ACM public certificates are free
for use with integrated services such as CloudFront and ALB ([operator Day 4](operator/content/day04.md)).

**Not priced yet (check, no AWS page read):** cross-AZ peering transfer, endpoint-service and Lattice resource-gateway hourly rates, Route 53 zones,
CloudFront requests and transfer, Budgets, TGW 1:1 NAT, CloudWatch alarm, log and 20-second-metric prices. Add them when read.
