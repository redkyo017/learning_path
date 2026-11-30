# AWS DevOps / SRE (CI/CD-First)

5-day CI/CD-first DevOps/SRE path. A pipeline is a chain of custody for an
artifact: every stage either preserves that custody or breaks it, and the
whole path is about learning to tell which. Scheduled work is ~3–4h/day,
~17h total across Days 1–5, plus a ~30 min Day 0 pre-flight.

## Two tracks

`aws_devops_sre/` holds two tracks. Pick by the question you have.

| Track | Question it answers | Start |
|---|---|---|
| Delivery (this README: Days 0-5, A1-A2) | How does an artifact get from a commit to production, and how do I reverse it? | [Day 0](labs/day00/README.md) below |
| Operator ([`operator/`](operator/README.md): Days 0-11) | How do ALB, ECS, scaling, ACM, CloudFront, WAF and cross-account networking behave as one system, and how do I find a fault from evidence? Region ap-southeast-1, $15 cap | [`operator/README.md`](operator/README.md) |

The tracks are independent. The operator track's Day 3 deploys with native ECS blue/green where this path's Day 3 uses
CodeDeploy, and its cost figures are in the operator section of [`COST.md`](COST.md).

### Operator day index

| Day | Title |
|---|---|
| 0 | [Pre-flight](operator/content/day00.md) |
| 1 | [Accounts, identity, the map](operator/content/day01.md) |
| 2 | [ALB + ECS under load](operator/content/day02.md) |
| 3 | [Scaling and safe deploy](operator/content/day03.md) |
| 4 | [DNS, ACM, CloudFront](operator/content/day04.md) |
| 5 | [WAF](operator/content/day05.md) |
| 6 | [Origin lockdown](operator/content/day06.md) |
| 7 | [Cross-account I: routed](operator/content/day07.md) |
| 8 | [Cross-account II: service level](operator/content/day08.md) |
| 9 | Capstone (linked from the [operator day table](operator/README.md#day-table)) |
| 10, 11 | Optional, in the same [day table](operator/README.md#day-table) |

## Prerequisites

- A personal AWS account (billing enabled, region us-east-1 recommended)
- A personal GitHub account
- Terraform >= 1.5
- AWS CLI v2
- Docker
- `kind` + `kubectl` (Day 4 only)
- Go 1.23
- The appendix (Days A1–A2) assumes AWS CLI **v2** specifically — it uses
  v2-only behavior such as auto-pagination and the built-in pager — and every
  example in it is quoted for `zsh`

This path assumes VPC, IAM, and ALB fundamentals and does not re-teach them —
if any of those feel shaky, the sibling `aws_network_components/` and
`aws_security_components/` paths in this repo cover them from the ground up.

## Start here: Day 0

Before Day 1, work through [`labs/day00/README.md`](labs/day00/README.md).
It takes ~30 minutes and it is not optional: it sets the $10 AWS Budget
alarm that makes the rest of this path safe to experiment in, and it does
the one-time console handshake (CodeConnections → GitHub) that Day 2 needs.

## How to use this path

For each day, read `content/dayNN.md` first, then work `labs/dayNN/`. The
daily loop is the same every day:

**read → build → break → fix → tear down**

Read the concepts and decision rules, build the lab's Terraform, deliberately
break something to see the failure mode, fix it, then run that day's
teardown so nothing keeps billing after you log off.

## Day index

| Day | Chain link | Title | What you can do after | ~Cost |
|---|---|---|---|---|
| 1 | PRODUCE | What exactly is the artifact? | Answer "what code is in prod right now?" | ~$0.20 |
| 2 | PROMOTE | The pipeline is a promotion machine | Scope a GitHub OIDC trust policy correctly | ~$0.30 |
| 3 | REVERSE | Promotion is only safe if reversible | Ship a blue/green deploy with alarm rollback | ~$0.13 |
| 4 | (substrate) | Same chain, different substrate | Map the chain onto Kubernetes | $0.00 |
| 5 | MEASURE | Close the loop | Define SLOs and measure DORA from your pipeline | ~$0.11 |
| A1 | (appendix) | Interrogate: what is actually there? | Answer any question about an account by CLI, console closed | ~$0.02 |
| A2 | (appendix) | Operate: changing things you can undo | Make a change you can predict, verify, and reverse | ~$0.03 |

PROVE has no day of its own — it is distributed across Days 1 and 2. See
`STRATEGY.md` for why.

## Appendix — AWS CLI mastery

Two days, ~7h, taken after Day 5 or any time after Day 3. They depend on
Days 1–3 because the drills interrogate the stacks Day 1 left standing
and the reasoning leans on Day 3's concepts —
[`content/dayA1.md`](content/dayA1.md) and
[`labs/dayA1/README.md`](labs/dayA1/README.md) ask twelve questions of
the `labs/foundation/` and `labs/day01/` resources and create nothing at
all, while [`content/dayA2.md`](content/dayA2.md) and
[`labs/dayA2/README.md`](labs/dayA2/README.md) add one small ECS stack —
no ALB — that you change and change back five times.

[`CLI-MASTERY.md`](CLI-MASTERY.md) is the standalone lookup reference the
two days produce: identity triage, JMESPath recipes, one-liners indexed by
the question you are asking. It is usable immediately — before the labs,
or without them — and it is the file you open on a Tuesday with someone
waiting.

## The foundation stack

`labs/foundation/` is a small shared stack — a public-subnet VPC and one ECR
repository — that you apply once, on Day 1, and leave running for the whole
week. It costs ~$0/month. Every day lab reads its outputs (`vpc_id`,
`public_subnet_ids`, `ecr_repository_url`) via `terraform_remote_state`
instead of re-creating a VPC and an image registry five times. You destroy
it only after Day 5, as the very last teardown step.

## Cost note

This path is designed so that following every teardown keeps the whole week
around **~$0.79** (tearing down after each session), rising to at most
**~$2.40** if you leave the Day 3 and Day 5 stacks up overnight instead —
see [`COST.md`](COST.md) for the full breakdown,
per-lab estimates, and the read-only `verify-teardown.sh` script that checks
whether you actually got to $0 between sessions. The three traps that blow
past that budget are a stray NAT gateway, an ALB left running overnight, and
an EKS control plane — none of which this path asks you to create by
accident, but all three are one wrong Terraform apply away.

## Scope boundary

Day 4 is deliberately capped at making you *conversant* in Kubernetes — able
to name the pod/deployment/service/ingress analogs of what you already
learned on ECS, and to explain why image immutability matters more there —
not *competent* to run it in production. Deep EKS, IRSA in anger, and GitOps
are their own future path.
