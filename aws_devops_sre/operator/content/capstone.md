# Capstone — Day 9, three hours, no notes

You build a small production-shaped service from empty files, prove it with a script, repair three faults you did not choose, and defend the design on one page. Nothing here is new material: it asks whether Days 1 to 8 stayed with you.

| Part | Minutes | What |
|---|---|---|
| 1 | 90 | Build the stack in section "Part 1". `check.sh` marks it |
| 2 | 60 | Three injected faults, about 20 minutes each: evidence, cause, fix, prevention |
| 3 | 30 | One page: defend the design |

Setup before the clock (15 to 30 minutes of waiting, not counted) and teardown (about 15 minutes, not counted) are in [`../labs/capstone/README.md`](../labs/capstone/README.md) and [`../labs/capstone/teardown.md`](../labs/capstone/teardown.md). The day's run order is [`../labs/day09/README.md`](../labs/day09/README.md).

**Pass:** every Part 1 check passes, 2 of the 3 faults solved, and the rubric at 70% or more ([`../labs/capstone/RUBRIC.md`](../labs/capstone/RUBRIC.md)). Anything else is not a pass; the list of days to repeat (in [`../labs/capstone/teardown.md`](../labs/capstone/teardown.md)) comes from what failed.

## Rules

- **No notes, no AI, no day files, no checkpoint keys, and do not open `RUBRIC.md` before Part 3 ends.** It lists what a good Part 3 contains. Allowed: the Terraform and AWS provider reference docs and the AWS API or CLI reference pages, the output of your own commands, and the scripts in `labs/` (`tf.sh`, `check.sh`, `fault.sh`, `probe.sh`, `svc.sh` (`redeploy`, `events` and `wait`; `status` needs a green target group your roots may not have), `day07/ladder.sh`, `day07/cost.sh`). In Part 2 run `check.sh` only after your cause and fix are written down, to prove the fix: its failure lines name the object that is wrong.
- **Do not open `labs/layers/`.** It is the reference answer. Do not open `faults/*.sh`, `fault-targets.json` or the files in your `STATE_DIR`: they spoil Part 2.
- Do not open the capstone `SOLUTION.md` before you finish and score all three parts. It is for after the capstone, and it does not need to be open for any step.
- Run the clock with a timer. Stop each part when its time ends; an unfinished part scores what it has.
- Run everything from `aws_devops_sre/operator/labs`. Toggles go on the command line with `-var`, never saved in a variables file.
- The tools that need a variable `enable_probe` (`probe.sh a`, the service layer's probe toggle) do not apply to your roots: you have no such variable. Use the checks below instead.
- Paste-able blocks in this track contain no `#` comments: macOS zsh would treat the `#` as an argument.

## Before the clock (not counted)

Day 8 ended with `./down.sh` and `./verify-teardown.sh --allow-edge`. Start from that torn-down state with a fresh build of what the brief calls "given": base, and the partner service in account B. `ENABLE_ACCOUNT_B=true` and `DOMAIN_NAME=` (empty) in `lab.env`: Day 9 runs without a domain, so certificates are not part of it. The lab README's setup also removes the reference edge that Day 8 kept (it can take 15 minutes or more), before it builds the partner. The full commands, with what to expect, are in the lab README. When `./capstone/check.sh -h` prints its usage and `./up.sh day9` has finished, start the timer.

## Part 1 — build (90 minutes)

Build three Terraform roots in `labs/capstone/work/` (service, edge, xacct) from empty files. `base` is given. Account A holds everything except the partner service, which account B already runs.

### What must exist

1. **An ECS service on Fargate** (arm64, 256 CPU / 512 MB) running the course image from the ECR repository in `ecr_repo_url` (tag from `labs/out/image_tag`, passed to your root as `image_tag`). Desired count at least 2. Container port 8080, health path `/readyz`. Environment: `PORT=8080`, `VERSION`, `KEEPALIVE_SECONDS=75`, `DRAIN_SECONDS=20`, `READY=true` and `TARGETS` exactly `partner=http://partner.NAME_PREFIX.internal,team=http://team.NAME_PREFIX.internal,overlap=http://overlap.NAME_PREFIX.internal,self=http://127.0.0.1:8080/healthz` with your prefix. The container is named `app`, and the task security group has one ingress rule on port 8080 that references the ALB's security group. Tasks run in the public subnets with public IPs; log retention 1 day.
2. **An internal ALB** in the private subnets with an HTTP:80 listener. The production traffic goes through a **listener rule** (the `prod_rule_arn` output) that forwards to a target group. At least 2 targets, all healthy. No certificate: the capstone is HTTP between CloudFront and the ALB. Turn on access logs to an S3 bucket (the `alb_logs_bucket` output, with a bucket policy that lets Elastic Load Balancing write, [guide](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html)). AWS writes a test object into the bucket when logging is enabled, so the bucket must be destroyable while it holds objects (`force_destroy`), or `service destroy` stops at teardown.
3. **Scaling:** an Application Auto Scaling target on the service with minimum 2 or more and maximum 4 or more, and at least one scaling policy.
4. **A CloudFront distribution** whose origin is a **VPC origin** pointing at the ALB, with a **CLOUDFRONT-scope web ACL** attached, deployed. The distribution's comment is `NAME_PREFIX` or starts with `NAME_PREFIX-` or `NAME_PREFIX ` (the same goes for every name below). Its default behavior uses a cache policy that does **not** cache (default and minimum TTL 0, for example the managed CachingDisabled), not legacy forwarded values: the app's `/call/NAME` answers carry no cache headers, and a cached answer would hide a broken connection. The ACL has at least one rule and, in block mode, answers HTTP 403 to `GET /echo?q=<script>alert(1)</script>` (the course used `AWSManagedRulesCommonRuleSet` for this on Day 5). A request to `/healthz` through the distribution answers 200.
5. **Direct access refused:** a request from your laptop to the ALB's DNS name times out, and the ALB's security group has no ingress from `0.0.0.0/0` or `::/0`. It admits CloudFront on one port, plus the one rule your B-to-A path needs.
6. **A cross-account connection** of one of three types: VPC peering, Transit Gateway or PrivateLink. Both directions work on port 80: A calls `http://partner.NAME_PREFIX.internal`, B calls `http://team.NAME_PREFIX.internal`. `connection_id` is the peering connection id (`pcx-...`), the Transit Gateway id (`tgw-...`) or, for PrivateLink, **A's interface endpoint** to the partner (with a `Name` tag that follows the name rule in item 7). For peering and Transit Gateway, B's route table `rt_b_id` routes the **whole** `vpc_a_cidr` (not subnets) to the connection. For PrivateLink the endpoint's service in B is backed by the partner NLB. In every case the partner NLB's security group admits A's range on port 80 **by CIDR**, not by referencing a group. The partner service in B sits behind an internal NLB whose details are in the outputs of `labs/capstone/partner` (read them with `./tf.sh partner output`). The partner's NLB security group allows nothing until you open it; your rules are separate resources and survive `./tf.sh partner apply`. VPC Lattice does not fit this brief (it carries A to B only); the checker rejects it.
7. **Names and accounts:** the names of the distribution, security groups, target group, cluster, service, web ACL and endpoint are `NAME_PREFIX` itself or start with `NAME_PREFIX-` or `NAME_PREFIX ` (the fault scripts only act on resources named like that), and every other resource name starts with `NAME_PREFIX`; resources in account B contain `-b-`. Every `provider "aws"` block sets both `profile` and `allowed_account_ids` (skeleton below). us-east-1 is used only for the web ACL, through a provider alias.

```hcl
provider "aws" {
  region              = var.region
  profile             = var.profile_a
  allowed_account_ids = [var.account_a_id]
}
```

Add the same block with `alias = "partner"`, `profile_b` and `account_b_id` where a root has account B resources (the alias must be named `partner`: the teardown check counts B resources by that name), and with `alias = "use1"`, `region = "us-east-1"` and A's profile and ID for the web ACL. A block without `profile` would run on your terminal's default profile, which may be the company account, and without `allowed_account_ids` nothing checks the account: `tf.sh` refuses a root that has either gap.

The drills and the checks find your resources by exactly these properties; a stack without them makes `fault.sh random` print "no change fits" and Part 2 impossible. The checker tests the ones the AWS CLI can read.

### Variables your roots must declare

`tf.sh` passes each root a variable file. Declare every variable in it, used or not, or Terraform warns or fails: all roots `name_prefix`, `region`, `profile_a`, `account_a_id`, `profile_b`, `account_b_id`, `enable_account_b`; service also `image_tag` and `allow_cidrs`; edge also `domain_name` and `hosted_zone_id`; xacct also `image_tag`. State is read between roots with `terraform_remote_state` from `../<layer>/terraform.tfstate`; the partner state is at `../../partner/terraform.tfstate`. A root reads an optional output with `try(..., null)`. The base outputs you need for roles and subnets are all listed by `./tf.sh base output` (for example `ecs_execution_role_arn_a`, `ecs_task_role_arn_a` and `ecs_infrastructure_role_arn_a`).

### The output contract (names are fixed)

`check.sh` and the fault scripts find your resources only through these outputs. Each must be **declared** even where null is allowed.

| Root | Required, never null | Declared, null allowed |
|---|---|---|
| base (given) | `vpc_a_id vpc_a_cidr public_subnet_ids private_subnet_ids rt_public_a_id rt_private_a_ids ecr_repo_url diag_role_arn_a`, and with B on `vpc_b_id vpc_b_cidr subnets_b rt_b_id vpc_overlap_id subnets_overlap diag_role_arn_b` | |
| service | `alb_arn alb_dns_name alb_sg_id listener_arn prod_rule_arn tg_blue_arn cluster_name service_name task_family task_sg_id app_log_group alb_logs_bucket scalable_resource_id`; with B on `partner_cluster partner_service partner_sg_id` (re-emit them from the partner state) | `tg_green_arn test_rule_arn` |
| edge | `distribution_id distribution_domain web_acl_arn web_acl_name web_acl_id vpc_origin_id` | `cert_arn_regional`, `cert_arn_use1` (both null: Day 9 has no domain) |
| xacct (B on) | `connection_type` (`peering`, `tgw` or `privatelink`) `connection_id a_to_b_url b_to_a_url` | |

`scalable_resource_id` is `service/CLUSTER/SERVICE`. A root that is applied but whose output is null fails the check; so does an output that is not declared.

`check.sh` does **not** test: arm64 and the 256/512 size, the health path, `TARGETS` and the five environment variables, log retention, the name prefix on every resource, `-b-` in B names, `allowed_account_ids`, the us-east-1 alias. Tick these yourself before you stop. The rubric does not score them, but the fault scripts need the name prefix, the container name and `TARGETS` (with the `self` entry) to find and probe your stack, and the next days assume them.

### Run the check

```sh
export LAYERS_DIR=$PWD/capstone/work
./capstone/check.sh
```

Export `LAYERS_DIR` again in every new terminal you open today (and unset it only after teardown step 3 proved your roots empty): while `capstone/work` holds resources, `tf.sh` (including for `partner`) and `up.sh` refuse without it, and `down.sh` refuses whatever the export says.

Run it as often as you like: it only reads. Each missing item fails with its own line. The result is the last line and the exit code:

| Exit | Meaning |
|---|---|
| 0 | every check passed, A to B and B to A included: Part 1 done |
| 1 | at least one check failed, or the guard refused (wrong account or Region) |
| 3 | nothing failed but something **could not be checked**. This is never a pass: fix what the line says and rerun |
| 4 | account B is off: a rehearsal, not a pass |

"A reaches B" needs no opening: it asks your app, through the distribution, to call `partner`. "B reaches A" asks the partner app to call `team` and needs your address allowed on the partner task for the test. The check prints the exact command when it needs it. Close it again afterwards. The lab README shows both commands.

When all checks pass, write down the time and stop Part 1. Whatever is still red at 90 minutes stays red.

### If Part 1 overruns

At 90 minutes with a failing check, you do not pass Part 1. To still practice Parts 2 and 3, destroy your own stack first, then build the **reference** layers under the same `NAME_PREFIX`. The steps, with the check that your own state is empty before the reference build, are in the lab README, and the days to repeat are in the teardown file. Switch time does not count against Part 2. The result is recorded as a **partial pass**: write down which checks were red and repeat the days in the table in the teardown file.

### If account B is off

With `ENABLE_ACCOUNT_B=false` there is no capstone pass. `check.sh` exits 4 and says so. You may still run Part 1 without the B items, Part 2 with `./fault.sh random --days 2-6` three times (faults on account B are skipped automatically) and Part 3 as written. Record it as **rehearsal, not a pass**.

## Part 2 — three faults (60 minutes)

Part 2 runs on your own stack: the fault scripts reach your resources through the outputs above.

1. `./fault.sh random --days 2-8` twice, then `./fault.sh random --days 7-8` once. The third run can only pick a cross-account fault, so at least one fault is cross-account; that pool is small, so one may look familiar from Day 7. Run them **one at a time**: restore before you draw the next. If `reveal` shows the same fault twice, draw again; the order of the three runs is yours to choose.
2. After each draw, send steady traffic and also start one deployment (`./day02/svc.sh redeploy`, then `./day02/svc.sh wait 20`; if it clearly will not finish, stop waiting: that is evidence) and send one short burst through your distribution. Stop your steady loops for a minute before the burst and restart them a minute after, so loops plus burst stay under any rate rule of 100 a minute. Run `D=$(./tf.sh edge output -raw distribution_domain)`, then `echo "$D"` (it must print a domain name, not nothing), then `for i in $(seq 1 30); do curl -s -o /dev/null -w '%{http_code} ' "https://$D/burn?ms=300"; done`. Diagnose for about 20 minutes. For each fault write four short items in a text file: **evidence** (the command and the line of output that shows it), **cause**, **fix** (what you changed and where), **prevention** (what would have caught it or stopped it).
3. Fix it yourself. Write down the cause and the fix first, then rerun the failing request or `./capstone/check.sh` to show the fix worked (the checker's failure lines name wrong objects, so it comes after the diagnosis, not before). Then `./fault.sh restore`, `./fault.sh reveal`, and mark your cause against the revealed one. If you fixed it differently from the saved value (a new task-definition revision, say), `restore` refuses: it is safe to run `./fault.sh forget` then, which touches nothing in AWS.
4. A fault is **solved** when all four items exist: at least one real output line as evidence, the right cause (same object, same mechanism as the revealed text), a fix that you showed cleared the symptom before you ran `restore`, and a prevention. Naming the number is not evidence.

If `random` says no change fits, your stack lacks something a fault needs. No fault is active then, so run `./capstone/check.sh` and read what it says.

## Part 3 — design defence (30 minutes)

Write one page, as if a reviewer will read it tomorrow and ask questions:

1. The connection type you built, and why not the other two, on the six axes: direction, overlap, protocol, ownership, scale, cost.
2. What changes if **three more partners** join next year with ranges you do not control. Name at least one paid option and say what you would choose, and on what evidence.
3. The path of one request from a browser to a task and back, and where you would look for a 502, a 503 and a 504.
4. The cost per hour of what you built and for 730 hours, with arithmetic, from the unit prices under "Cost of the day".
5. Three things you would change before running it for real, and one risk you accepted.

`./day07/cost.sh 730 20` prints the connection options for you to quote. A design is judged on whether the evidence supports it, not on matching the author's choice.

## Scoring

Follow [`../labs/capstone/RUBRIC.md`](../labs/capstone/RUBRIC.md). The solution file [`../labs/capstone/SOLUTION.md`](../labs/capstone/SOLUTION.md) is for after the capstone: open it only after you score Parts 2 and 3. It holds a reference design, the common causes behind each check line and a model defence. Then write the total, the weakest part, and the first command you would run in a real incident. The +3, +7 and +21 day prompts in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) start from today.

## Cost of the day

Unit prices for Part 3, ap-southeast-1 (AWS public price list published 2026-11-18 to 25; the same table is in the [README](../README.md)): ALB or NLB $0.0252 an hour, ALB load balancer capacity unit $0.008 an hour; Fargate arm64 0.25 vCPU / 0.5 GB task $0.0123 an hour; public IPv4 address $0.005 an hour each; Transit Gateway VPC attachment $0.07 an hour each plus $0.02 per GB; interface endpoint $0.013 an hour per zone plus $0.01 per GB; WAF through 2027-01-31 $5 per web ACL-month plus $1 per rule-month, from 2027-02-01 $0.01 per protected resource-hour; peering has no hourly charge. Use 730 hours a month. A forgotten Transit Gateway for a month is about $102 ([`../labs/day07/cost.sh`](../labs/day07/cost.sh)). The whole day, setup and teardown included, costs between $0.42 and $0.91 for the three connection types (about $0.20 more if you take the overrun path), below the $15 cap; the sums are in the capstone SOLUTION, which is for after the capstone. Teardown is part of the exercise.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe, get and list calls:

```sh
aws elbv2 describe-load-balancers --query 'LoadBalancers[].[LoadBalancerName,Scheme,Type]' --profile WORK_PROFILE
aws application-autoscaling describe-scalable-targets --service-namespace ecs --profile WORK_PROFILE
aws application-autoscaling describe-scaling-policies --service-namespace ecs --query 'ScalingPolicies[].[PolicyName,ResourceId]' --profile WORK_PROFILE
aws cloudfront list-distributions --query 'DistributionList.Items[].[Id,DomainName,WebACLId]' --profile WORK_PROFILE
aws wafv2 list-web-acls --scope CLOUDFRONT --region us-east-1 --profile WORK_PROFILE
```

Questions: which internet-facing load balancers have a distribution in front of them, and which of those distributions have no web ACL? Which ECS services have a scalable target but no policy? Do not add the company account to `lab.env`.

## Done when

- [ ] `./capstone/check.sh` ended with `RESULT: PASS (exit 0)`, or you wrote down which checks were red and took the overrun path
- [ ] three faults drawn, each with evidence, cause, fix and prevention written down, and each restored
- [ ] one page of design defence written inside its 30 minutes
- [ ] scored with the rubric; weakest part and the days to repeat written down
- [ ] [`../labs/capstone/teardown.md`](../labs/capstone/teardown.md) done, ending with `./verify-teardown.sh` clean for both accounts
