# Day 6 — Origin lockdown and Checkpoint 1

Time: 180 minutes (limit 180). Order: spaced review (15), lab step 1, step 2 (read the plans), start the move in step 3, read the concepts while the long deploys run, then steps 4 and 5, the exercises, and the checkpoint last.

| Block | Min |
|---|---|
| Spaced review (do it first) | 15 |
| Concepts (this file) | 35 |
| Lab steps 1, 3, 4, 5 (8 + 22 + 10 + 10) | 50 |
| Exercises 1 to 4 (12 + 5 + 8 + 5; exercise 1 is step 2) | 30 |
| Deploy waits that reading does not cover (VPC origin, distribution) | 10 |
| [Checkpoint 1](checkpoint1.md): no notes, no AI, no code open | 40 |

The checkpoint replaces today's blind fault and self-check. Account B is not needed. You need the image from Day 2 (`./build-push.sh` once). Today's lab changes only the service and edge layers; nothing in it is optional except the return path in step 5.
Day 7 starts from the state you reach today: do not tear down if you will begin Day 7 soon (cost of leaving it up: step 5).

## Why this matters

Since Day 4 the ALB has been protected by a security group that admits only CloudFront's address list. That already makes a request from your laptop time out. It is not the same as "the ALB is private": it still has public addresses and a public DNS answer, anyone's CloudFront distribution is inside that list,
and the first bad edit to the group opens it. A CloudFront VPC origin lets the ALB sit in private subnets with no public addresses at all. The move has a trap worth meeting on a lab: the ALB's scheme is not a free setting, and a distribution that still points at the old ALB breaks while you work. So you read the plan before you touch anything, you decide the order of the steps from what the plan shows, and you prove the result from outside.
At work these are the four questions behind "is our origin really locked down?": what is the scheme, what does the name resolve to, what do the security groups admit, and what happens to a request that goes around CloudFront.

Cost: a VPC origin has no extra charge ([whitepaper](https://docs.aws.amazon.com/whitepapers/latest/aws-best-practices-ddos-resiliency/protecting-your-origin-bp1-bp5.html)). WAF is off today (the day table turns it off). Leaving the stack up costs about $0.06 per hour: ALB $0.0252, two tasks $0.0246 and two task public addresses $0.010 (README price table for ap-southeast-1), plus load-balancer capacity units.

## Predict first

Write these in a scratch file before you run anything.

1. You change `alb_internal` from false to true in the service layer. Does the plan update the ALB in place or replace it? Name two other resources that must change because of it.
2. A distribution has the old ALB as its origin when you apply that plan. What does a viewer see between the ALB's destruction and the end of the move? Which step of the order prevents the distribution from pointing at a dead name?
3. The new ALB has no public address. You run `dig +short` on its DNS name from your laptop. Does the name resolve? To what kind of address?
4. The ALB security group has one rule: the CloudFront prefix list on port 80. A teammate adds port 443 for the same list. What happens at the apply, with default quotas? Why?
5. After the move, a request from your laptop straight to the ALB name times out. On Day 4, before the move, it timed out too. What does the timeout prove after the move that it did not prove before, and what two other facts prove it?
6. How long can the VPC origin take to become usable, and what do you wait on besides it?

## Core concepts

### A private ALB behind a VPC origin

For an ALB, NLB or EC2 origin in a private subnet, AWS recommends a CloudFront **VPC origin** instead of a public origin with an IP allow-list
([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html)). Mechanics from that page:

- CloudFront creates a **service-managed network interface** in your private subnet and a service-managed security group named `CloudFront-VPCOrigins-Service-SG` (do not edit it, and do not create a group whose name starts with that string). The subnet needs at least one free IPv4 address; private addresses cost nothing.
- The ALB's security group must admit CloudFront: **option 1** the managed prefix list `com.amazonaws.global.cloudfront.origin-facing` (possible before the VPC origin exists), **option 2** the service-managed group (possible only after the VPC origin exists, and stricter because it limits traffic to your distributions). Missing both is a silent failure.
  This track uses option 1 (the service-managed group's ID is not an output of the CloudFront resources; AWS CDK's documentation says it must be looked up by name: [page](https://docs.aws.amazon.com/cdk/api/v2/docs/aws-cdk-lib.aws_cloudfront_origins-readme.html)).
- The VPC needs an **internet gateway** "to denote that the VPC can receive traffic from the internet"; it is not used to route to the origin. Your base layer already has one. The error text you get without one: **check** (not on a page).
- Supported: ALB, NLB (not with a TLS listener) and EC2 in private subnets; **not** Gateway Load Balancer, gRPC or Lambda@Edge origin triggers. Inbound network ACL rules are not evaluated for this traffic; outbound rules are, so a custom ACL must allow TCP 1024-65535 back out.
- The VPC origin must be **Deployed**; AWS says that can take up to 15 minutes, also after an update. It needs the service-linked role `AWSServiceRoleForCloudFrontVPCOrigin`. Origin protocol policy values are `http-only`, `match-viewer`, `https-only`.
  Without a domain the leg is HTTP port 80 to the internal ALB: an ALB name cannot match an ACM certificate, so HTTPS needs a custom domain. Do **not** say the leg is encrypted: the page only calls it "private".
- Limits: 25 VPC origins per account, 50 distributions per VPC origin ([quotas](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html)).

### The prefix list weighs 55

The CloudFront prefix list counts as **55** rules in a security group; the default quota is 60, so one port fits and a second (HTTP and HTTPS together is 110) does not
([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/)). The error is `Client.RulesPerSecurityGroupLimitExceeded` ([knowledge centre](https://repost.aws/knowledge-center/vpc-limit-exceeded-errors)).
That is why the layer opens one port: 80 without a domain, 443 with one. The prefix list ID differs per Region: look it up by name, never hard-code it. For route tables the VPC page says the weight needs a quota increase (50 routes) and the blog says the default is 500: the two pages disagree, and this track never puts the list in a route table.

### Why the ALB is replaced, and why the order

Changing an ALB's scheme is "Update requires: Replacement" in CloudFormation ([page](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html)); the service layer's own comments record that the provider's plan shows `internal ... # forces replacement` (seen in a local validation run, not on AWS), so read **your** plan. Consequences you will see:
the ALB gets a new ARN and DNS name; its listener and the production rule are recreated; the ECS service is updated for the new rule; the CloudWatch alarms that use the ALB's name suffix change. The ALB name is fixed (`opslab-alb`), and the layer does not use `create_before_destroy` for it, so expect destroy, then create: a short outage.
CloudFront side: a custom origin holds the old ALB name, a VPC origin holds the old ALB's ARN, and AWS says to disassociate a VPC origin from every distribution before editing it. Whether an ALB can be deleted while a VPC origin still references it: **check** (no page found), and whether the provider performs the disassociation by itself: **check**. The plan avoids relying on either:

1. **edge to `none`**: the distribution points at a reserved placeholder name that never resolves; nothing references the ALB.
2. **service with `alb_internal=true` and `ingress_mode=vpc_origin`**: the ALB is replaced.
3. **edge to `vpc_origin`**: the VPC origin is created against the new ALB and the distribution switches to it.

The production rule must be at blue 100 before an ALB replacement; `check-live-blue.sh` checks it. Rule of the day: **every `./tf.sh` call that day carries the same `-var` values** (below), because the day table says `alb_internal=false` and would plan the public ALB back.

### The command block

The values live **on the command line, never in `labs/out/*.local.tfvars`**: `./up.sh` refuses `alb_internal`, `ingress_mode`, `origin_mode` and `cert_arn` in those files, because it orders edge and service from the day table and a file would move them behind its back. With a domain you pass no `cert_arn`: the day table supplies it.

| Step | Layer | `-var` values on every plan and apply of that step |
|---|---|---|
| 1 | edge | `-var origin_mode=none` |
| 2 | service | `-var alb_internal=true -var ingress_mode=vpc_origin` |
| 3 | edge | `-var origin_mode=vpc_origin` |

### Proving a lockdown from outside

A timeout from your laptop was already true on Day 4. After today three more things must hold: the ALB's scheme is `internal`; its DNS name resolves to **private** addresses (the name stays publicly resolvable; the addresses are not reachable from the internet: [page](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html));
its security group has no `0.0.0.0/0` rule. And the path through CloudFront still works. Caution: if your own network uses 10.x addresses (a VPN, an office), a request to a private address can reach something else and answer: read `dig`, not only `curl`. A distribution that is protected while its origin is reachable directly protects nothing
([VPC origins page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html); with a public origin the AWS answer is the prefix list plus a secret header, [whitepaper](https://docs.aws.amazon.com/whitepapers/latest/secure-content-delivery-amazon-cloudfront/custom-origin-with-cloudfront.html)).

### How long things take

A distribution is Deployed when its information has reached all edge locations; AWS says changes "typically" take a few minutes ([features](https://aws.amazon.com/cloudfront/features/)). A VPC origin: up to 15 minutes. Creating or replacing an ALB: check (not read). So the three applies are long; `edge-probe.sh wait` and `lockdown.sh wait-origin` poll for you.

## AWS guidance

### Recommendations

1. **Put an ALB/NLB/EC2 origin in a private subnet behind a VPC origin**, not in a public subnet behind an IP allow-list ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html)).
2. **Allow CloudFront in the origin's security group** (managed prefix list, or the service-managed group): "missing this rule causes silent failures" ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html)).
3. **Use the managed prefix list, never hand-kept CIDR lists**, and budget its weight of 55 against the quota ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/)).
4. **Migrate a live public origin without an outage through a staging distribution** (continuous deployment), promote, then make the subnet private; this lab accepts a short outage instead because the ALB is replaced ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/migrate-amazon-cloudfront-public-origins-to-private-vpc-origins/)).
5. **Prove the lockdown by testing the origin directly from outside**, and audit changes to the distribution and the groups with CloudTrail ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html)).

### Use cases

- **Fargate service behind a public ALB moved to a private ALB:** the AWS walk-through uses a staging distribution, a test, a promotion and then removal of public access ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cloudfront-virtual-private-cloud-vpc-origins-shield-your-web-applications-from-public-internet/)). Today is the same move, with the ALB replaced instead of a staging distribution.
- **A central networking account owns the distribution and workload accounts own private ALBs:** VPC origins can be shared across accounts with RAM ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cross-account-support-for-amazon-cloudfront-virtual-private-cloud-vpc-origins/)); not used in this track.
- **Less public IPv4 cost:** internal addresses are free and VPC origins route to private-subnet origins ([FAQ](https://aws.amazon.com/cloudfront/faqs/)).

### Practice

- [Use VPC origins to secure apps in a private subnet](https://repost.aws/knowledge-center/cloudfront-vpc-origins): its prerequisite list is today's preflight.
- [Introducing VPC origins](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cloudfront-virtual-private-cloud-vpc-origins-shield-your-web-applications-from-public-internet/), 20 minutes: compare its order with today's.
- [Migrating public origins to VPC origins](https://aws.amazon.com/blogs/networking-and-content-delivery/migrate-amazon-cloudfront-public-origins-to-private-vpc-origins/): design-defence material for Checkpoint 2.
- [Security group limit exceeded](https://repost.aws/knowledge-center/vpc-limit-exceeded-errors): exercise 2.
- A VPC-origin workshop: the search found none: check.

## Evidence map

| Hop or question | Evidence | Command (read-only) |
|---|---|---|
| ALB scheme, its group's ingress, the distribution's origins, VPC origin status | scheme `internal`; prefix-list rule only; `vpc origin id` set; status | `./day06/lockdown.sh state` |
| What does the ALB name resolve to? | private addresses (internal) or public ones | `./day06/lockdown.sh dns` |
| Can the ALB be reached around CloudFront? | curl exit code (28 timeout, 7 refused, 6 no DNS) | `./day04/edge-probe.sh direct` |
| Does the path through CloudFront work? | status, `X-Cache`, then `client_ip` and `host` | `./day04/edge-probe.sh headers /healthz 1`, `./day04/edge-probe.sh echo` |
| Is the VPC origin usable? | `Deployed` | `./day06/lockdown.sh wait-origin` |
| Is the distribution deployed? | `Status`, origin entries | `./day04/edge-probe.sh status` |
| What did the plan replace? | `-/+` and `must be replaced` lines | `./tf.sh service plan` with the `-var` block |
| Did traffic reach the ALB? | access-log lines (Day 2 reading); none = not arriving | the Day 2 log steps |
| Who changed it? | CloudTrail `UpdateDistribution` (CloudFront events are recorded in us-east-1: [page](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-concepts.html)), `AuthorizeSecurityGroupIngress` (lab Region) | `aws cloudtrail lookup-events` (Day 1); add `--region us-east-1` for the CloudFront one |

## Lab

Full text, expected output and fixes: [`labs/day06/README.md`](../labs/day06/README.md). Answers: [`labs/day06/SOLUTION.md`](../labs/day06/SOLUTION.md) (it holds no checkpoint key). Cleanup: [`labs/day06/teardown.md`](../labs/day06/teardown.md).
Run everything from `aws_devops_sre/operator/labs`. Terraform runs only through `./up.sh` and `./tf.sh`. Minutes are your attention; deploy waits overlap the reading.

### Step 1 - the starting state (8 min)

```sh
cd aws_devops_sre/operator/labs
./doctor.sh
./up.sh day6
./day04/edge-probe.sh wait
./day06/lockdown.sh state
./day06/lockdown.sh dns
./day04/edge-probe.sh direct
./day04/edge-probe.sh headers /healthz 1
```

`up.sh day6` is Day 4's state with the WAF off (public ALB, prefix-list rule on one port, edge on `public_alb`); if Day 5's web ACL is still there, it is removed. Write down the baseline: scheme `internet-facing`, `dns` says PUBLIC addresses (exit 1), `direct` times out (exit 0), the request through CloudFront works. That is the "before" you compare with.

### Step 2 - read the plans before you apply anything (exercise 1, 12 min)

```sh
./tf.sh edge plan -var origin_mode=none
./tf.sh service plan -var alb_internal=true -var ingress_mode=vpc_origin
./tf.sh edge plan -var origin_mode=vpc_origin
```

Plans change nothing. List every `-/+`, `~` and `-` line. The third plan, run against the still-public ALB, is expected to stop with a message about an internal ALB: read it, it names the order. Do exercise 1 now.

### Step 3 - the move (22 min of attention)

```sh
./layers/service/check-live-blue.sh
./tf.sh edge apply -var origin_mode=none
./day04/edge-probe.sh wait
./tf.sh service apply -var alb_internal=true -var ingress_mode=vpc_origin
./tf.sh edge apply -var origin_mode=vpc_origin
./day06/lockdown.sh wait-origin
./day04/edge-probe.sh wait
```

Each `apply` shows its plan and asks you to type `yes`: compare it with what you read in step 2. Stop and re-read if the service plan differs from your list, or if the edge plan shows a replacement of the distribution. While a deploy runs, read the concepts. From the first apply on, a request through CloudFront fails (placeholder origin) until the VPC origin is live: that is the outage window; note when it began and how long it lasted.
Do **not** run `./up.sh day4`, `day5` or `day6` between steps 3 and 5: its table puts the public ALB back. In step 5 `./up.sh day6` is deliberately the return path. Do not put the `-var` values in a `.local.tfvars` file.

### Step 4 - verify from outside (exercise 3, 10 min)

```sh
./day06/lockdown.sh state
./day06/lockdown.sh dns
./day04/edge-probe.sh direct
./day04/edge-probe.sh status
./day04/edge-probe.sh headers /healthz 2
./day04/edge-probe.sh echo
```

Expect scheme `internal`, one prefix-list rule on one port, no `0.0.0.0/0`, a VPC origin id on the origin entry with status `Deployed`, private addresses (exit 0), `direct` exit 0 ("no connection"), and a working request through CloudFront. In `echo` compare `host` and the `X-Forwarded-For` entries with Day 4. Then do exercise 3.

### Step 5 - return to the day table, or tear down (10 min)

Exercises 2 and 4 come first (paper). Then **either** go on to Day 7 (leave everything), **or** pick one:

```sh
./layers/service/check-live-blue.sh
./tf.sh edge apply -var origin_mode=none
./tf.sh service apply
./tf.sh edge apply
```

That returns to the day table (public ALB, edge on `public_alb`), in the same edge-first order; `./up.sh day6` does the same with a prompt per layer and adds the edge step itself. Or `./down.sh` followed by `./verify-teardown.sh --allow-edge` (it removes the VPC origin first, then the service). Check `cat out/day` says `day6` before the first form.

### Checkpoint 1 (40 min)

Close this file, the AWS console, assistants and any code. Set a timer and open [`checkpoint1.md`](checkpoint1.md). Score it with the key only afterwards.

## Exercises

### Exercise 1 — Read the three plans (12 min)

From the three plans of step 2 build a table: resource, action (`-/+`, `~`, `-`, `+`), why. Mark which lines come from `alb_internal` and which from `ingress_mode`. Predict, then check: is the production rule listed? the ECS service? an alarm? the access-log bucket? And say why the first step is the edge layer, using only what the plans show.

**Hint:** search the plan text for `must be replaced` and `forces replacement`, then for what refers to the ALB's ARN or name suffix. The edge layer's third plan has an error, not a diff: read its message.

**Solution sketch:** expected from the `.tf` files, to be confirmed by your plan: `aws_lb.main` replaced (`internal`, and the subnets move to the private set), its listener and the production listener rule replaced (their parent changes), the ECS service updated in place (new rule ARN), the ALB alarms updated (name suffix), the prefix-list rule unchanged, the log bucket untouched.
With a domain also the HTTPS listener (same). The edge `none` plan updates the distribution's origin and, with a domain, removes the `origin.<domain>` record; no VPC origin exists yet. The distribution still holds the ALB's name until edge goes first, which is the whole reason for the order.

### Exercise 2 — The 55-rule arithmetic (5 min)

The ALB group has one inbound rule (prefix list, port 80) and outbound one rule. (a) How many inbound rules does the default quota leave? (b) Someone adds port 443 for the list: what is the total weight and what is the error name? (c) Name three ways out and the one you must not take. (d) Why does the layer still pass with a domain?

**Hint:** the blog says the managed list counts as 55 and the default is 60; inbound and outbound are counted separately.

**Solution sketch:** (a) 60 - 55 = 5 further inbound rules. (b) 55 + 55 = 110 > 60: `Client.RulesPerSecurityGroupLimitExceeded`. (c) request a quota increase, open one port only (choose the origin protocol so a single port is used), or move to the service-managed group option after the VPC origin exists; never a `0.0.0.0/0` rule "to test".
(d) With a domain the layer opens 443 only, not both ports. The IPv6 list would weigh another 55 against a separate IPv6 quota: check before teaching dual-stack.

### Exercise 3 — Evidence for a lockdown (8 min)

After the move write the five facts that show the ALB is locked and CloudFront still works, and for each say what it proves and what it does not. Then explain why `edge-probe.sh direct` exiting 0 was already true on Day 4. Last: what in the output would tell you the move is **not** complete although CloudFront answers?

**Hint:** think in layers: scheme, DNS answer, security group, origin type on the distribution, behaviour of a request.

**Solution sketch:** (1) scheme `internal`: the ALB has no public addresses (does not prove the SG is right). (2) `dns` private addresses: the name does not lead to the internet (does not prove CloudFront can reach it). (3) the SG has the prefix-list rule only: nothing else is admitted. (4) the origin entry has a VPC origin id and status Deployed: CloudFront uses the private path. (5) the request through CloudFront returns 200 (the path works) while `direct` times out.
On Day 4 the SG already dropped your address, so a timeout proves the group, not the scheme. A distribution still on a custom origin (`custom origin protocol=...`, no VPC origin id) or a public address in `dns` means the move is incomplete: a working CloudFront can hide it.

### Exercise 4 — Three bad moments (5 min)

(a) The service apply finished, then your edge `vpc_origin` apply failed. (b) `edge plan -var origin_mode=vpc_origin` says an internal ALB is needed. (c) The VPC origin has been "Deploying" for 20 minutes. For each: what state are you in, what do you run next, what do you not run?

**Hint:** the edge layer's `none` mode does not need the service; the day table in `lib/days.sh` is what `./tf.sh` adds when you pass no `-var`.

**Solution sketch:** (a) service internal, distribution on the placeholder: viewers get errors, nothing is broken further; read the error, fix it, rerun the **same** edge command with its `-var`; do not run `./up.sh day6` (it replaces the ALB again). (b) the ALB is still internet-facing: the service step is missing or failed; check `lockdown.sh state`, run the service step. (c) the page says up to 15 minutes: after that check a free IPv4 in the private subnets, the ALB state, the internet gateway and that the origin type is supported (brief's failure table), then `lockdown.sh state`; the exact error text without an internet gateway is check.

## Anti-patterns

- **Protecting CloudFront and leaving the origin reachable.** WAF and cache are bypassed by a request that never touches CloudFront.
- **Calling a timeout "locked down".** It proves the security group; it does not show whether the ALB has public addresses. Read the scheme and the DNS answer too.
- **Changing the ALB while a distribution points at it.** Take the origin away first.
- **Dropping the `-var` values on one call.** The day table puts the public ALB back in the plan; if you apply it, you rebuild it.
- **Putting the toggles in `labs/out/*.local.tfvars` to avoid typing them.** `up.sh` refuses them; and a forgotten file moves the ALB on the next day.
- **Opening `0.0.0.0/0` "to test CloudFront".** Use the prefix list; one port.
- **Hard-coding the prefix list ID.** It differs per Region.
- **Editing the service-managed security group, or naming your own `CloudFront-VPCOrigins-Service-SG...`.**
- **Starting the checkpoint with notes open.** The result then measures your search, not your recall.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws elbv2 describe-load-balancers --query 'LoadBalancers[].[LoadBalancerName,Scheme,VpcId]' --profile WORK_PROFILE
aws ec2 describe-security-groups --group-ids ALB_SG_ID --query 'SecurityGroups[0].IpPermissions' --profile WORK_PROFILE
aws ec2 describe-managed-prefix-lists --filters Name=prefix-list-name,Values=com.amazonaws.global.cloudfront.origin-facing --profile WORK_PROFILE
aws cloudfront list-vpc-origins --profile WORK_PROFILE
aws cloudfront get-distribution --id DISTRIBUTION_ID --query 'Distribution.DistributionConfig.Origins.Items[].[DomainName,VpcOriginConfig.VpcOriginId]' --profile WORK_PROFILE
```

Questions: which internet-facing ALBs sit behind a CloudFront distribution, and does any of their groups hold a `0.0.0.0/0` rule? Which origins use a VPC origin and which a custom origin? Is the CloudFront prefix list used, and on how many ports? Do not add the company account to `lab.env`.

## With / without AI

- **Without AI:** the predictions, your own list of replacements before the plan is applied, the five facts of exercise 3, and the whole checkpoint.
- **With AI, after your own attempt:** a second reading of a plan you have already annotated, or a lookup of an option on the VPC-origin page via the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)).
  Check any ID, flag or quota an assistant gives you against the page it names.
- Optional, outside the 180 minutes: `./fault.sh random --days 6-6`, diagnosed from `lockdown.sh` and `edge-probe.sh`, then `./fault.sh restore` and `./fault.sh reveal`.

## Done when

- [ ] You wrote the baseline (scheme, `dns`, `direct`) before the move and the same three after it.
- [ ] You read all three plans first and your replacement list matches what the apply showed (or you wrote down the difference).
- [ ] The three applies ran in the order edge `none`, service, edge `vpc_origin`, each with its `-var` values, and `lockdown.sh state` shows `internal`, a prefix-list rule only, and a Deployed VPC origin.
- [ ] A request through CloudFront works and `edge-probe.sh direct` exits 0; you can say why the timeout alone proves less than the scheme and the DNS answer.
- [ ] You answered exercise 2 (55 + 55 against 60) and exercise 4.
- [ ] You returned to the day table or ran `./down.sh`, or you left the stack up on purpose for Day 7.
- [ ] Checkpoint 1 is taken, scored with the key, and the score and the weakest day are written down.

## Spaced review

15 minutes, from memory, before the new material. Answers are in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) (Days 2 to 5); open them only after you wrote yours.

1. **Day 5:** why do you set a managed rule to Count before Block, and what do you still get from it?
2. **Day 4:** which Region must a certificate for CloudFront live in, and which two conditions let ACM renew it by itself?
3. **Link to today:** the internal ALB's group lacks the prefix-list rule and CloudFront starts answering errors. Which status code, from Day 2's list, would viewers see, and what would the ALB's access log show? (Answer: [`SOLUTION.md`](../labs/day06/SOLUTION.md), section "Spaced review, item 3".)

## Teardown

Step 5. `./down.sh` then `./verify-teardown.sh --allow-edge`: it applies the edge layer on `origin_mode=none` (the VPC origin is removed before the ALB can go: `DeleteVpcOrigin` returns 409 `CannotDeleteEntityWhileInUse` while a distribution still uses it), then destroys the service. The distribution stays. If you stay for Day 7, leave it: about $0.06 per hour as computed above.
Steps and the full removal: [`labs/day06/teardown.md`](../labs/day06/teardown.md). Next: [Day 7](day07.md).
