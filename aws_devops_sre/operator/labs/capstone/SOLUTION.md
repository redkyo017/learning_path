# Capstone solutions

Open this after the capstone, once Parts 2 and 3 are scored. Everything here is expected behaviour read from the layers' code and AWS pages; the author has not run the capstone against AWS. "check" marks what the first live run decides.

## Part 1: the reference design

The reference answer is the stack in `labs/layers/` (service, edge, xacct). It is larger than the brief asks for (blue/green, a test rule, Lattice, a domain path). The brief's minimum is smaller. A design that differs and passes `check.sh` is correct.

| Part of the brief | What a minimal answer holds |
|---|---|
| Service root | an ECS cluster, a task definition (arm64, 256/512, port 8080, the five environment variables and `TARGETS`), a service with `desired_count` 2, a task security group that admits only the ALB's group on 8080, a log group with 1-day retention. Tasks in the public subnets with public IPs, so no NAT is needed |
| ALB | `internal = true` in the private subnets; a security group with one ingress rule: the managed prefix list `com.amazonaws.global.cloudfront.origin-facing` on port 80 (weight 55 against the default quota of 60); a target group of type `ip`, health path `/readyz`; a listener on 80; a **listener rule** forwarding to the group (this is `prod_rule_arn`, the listener's default action is not enough); an access-log bucket with a policy for Elastic Load Balancing and `force_destroy = true` (AWS writes a test object into it, so a plain bucket makes `service destroy` stop) |
| Scaling | `aws_appautoscaling_target` with resource id `service/CLUSTER/SERVICE`, min 2, max 4 or more, and a target-tracking policy on CPU. With min 2 the service never drops below the check's floor |
| Edge root | a VPC origin pointing at the ALB; a distribution with that origin; a WAF web ACL with `scope = "CLOUDFRONT"` created through a us-east-1 provider alias and attached with `web_acl_id`; the Common rule set in block mode (the `<script>` request matches its cross-site-scripting rule on query arguments); `cert_arn_regional` and `cert_arn_use1` declared and null without a domain |
| Xacct root | peering: a request in A, an accepter in B, routes in A's public and private route tables and in B's, two private zones (A: `partner.NAME_PREFIX.internal` to the partner NLB's DNS name; B: `team.NAME_PREFIX.internal` to the ALB's DNS name), security group rules on the partner NLB (from A's range, port 80) and on the ALB (from B's range, port 80), and the four outputs. Names of B's resources contain `-b-` |
| Contract | every output declared, `partner_*` re-emitted from `../../partner/terraform.tfstate` with `try(..., null)` |

Mistakes that cost time, from the layer code and the checks:

- The ALB's security group has one prefix-list rule per port; two ports add 110 against 60 and fail with a rule-limit error ([prefix list weight](https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/)). The capstone needs one port.
- Replacing the ALB while the VPC origin points at it, or building the ALB as `internal = false` first and flipping it, replaces the ALB (Day 6). Create it internal from the start.
- A return route missing in B is the most common reason `B reaches A` is a 502 with `context deadline exceeded` (Day 7's ladder: names, routes, security groups, listener).
- A zone that is not associated with B's VPC makes the partner app fail on the name, and in 12 ms rather than 5 s (Day 7).
- `check.sh` rejects `connection_type = lattice` because the brief needs B to call A as well.
- A distribution comment, a container name or a security-group rule that differs from the brief fails its own line: the drills look them up by those names.
- The partner NLB's group needs a port-80 rule **by CIDR**; a rule that references A's group does not satisfy the checker or the drills.
- With PrivateLink, `connection_id` is A's interface endpoint (not the endpoint service id).
- The output `scalable_resource_id` must equal `service/<cluster_name>/<service_name>`; a typo fails alone with its own message.

### What each check line usually means

| Line | Usual cause |
|---|---|
| `output X: no output "X" block` | the name is wrong or the block is in a file that is not `.tf`; names are case-sensitive |
| `output X: declared but null` | not applied, or a `count` of 0, or the output refers to the wrong attribute |
| `healthy targets: 1 healthy of 1` | desired count 1, or the second task was not placed (subnets, capacity, image pull without a public IP) |
| `healthy targets: ... states: ...unhealthy` | the health path, the task security group not admitting the ALB, or the container not listening on 8080 |
| `scaling policy: ... has no policy` | the target was registered, the policy resource was not |
| `direct ALB access refused: the ALB answered HTTP N` | an `internal = false` ALB with a rule open to the internet, or a private address that your own network reaches (a VPN on a 10.x range): read `dig` |
| `WAF blocks a test request: HTTP 200` | the web ACL is in count mode, the rule group is not in the ACL, or the ACL is attached to a different distribution |
| `WAF attached: ... not edge.web_acl_arn` | the output names another ACL than the one attached |
| `B reaches A: ... could not call team... within 5 s` | work down: name (`dig` from B's side), route or endpoint, security groups, listener |
| `... answered 503` | the ALB has no healthy target, or the listener rule forwards to a group with weight 0 |

## Part 2: faults

Each fault has its own explanation. After `./fault.sh reveal` prints the number and text, the full write-up is the matching section in [`../faults/SOLUTION.md`](../faults/SOLUTION.md). The method that finds most of them, in this order:

1. Which side of the front door answers? `curl -sI` the distribution, then read the status: 403 is WAF, 502 or 504 is the origin path, 503 is no healthy target.
2. Inside A: target health and its reason code, the task security group, the listener rule's actions, the access logs.
3. Across the accounts: the ladder, `./day07/ladder.sh outputs`, then `conn`, `routes`, `dns` and `sg` as five separate calls (the script takes one rung at a time). A failure at 12 ms is an answer (refused or no name); at 5000 ms it is a drop.
4. State what you saw before you change anything, then change one thing and rerun the check.

Marking tip: the cause scores only when it names the object and the mechanism. "A security group" scores 1; "the NLB's security group had no ingress from A's range" scores 3.

## Part 3: a model defence

Not the only answer; a different choice that follows from its evidence scores the same.

**Choice.** Peering for this brief: two VPCs, ranges `10.60.0.0/16` and `10.61.0.0/16` do not overlap, both directions on port 80, one team on each side, a few requests a minute. Direction both ways | overlap none | protocol HTTP over TCP | ownership two owners who agree on a route | scale two VPCs | cost no hourly line in the course table (data rate: check). Rejected: Transit Gateway ($0.14 an hour for two attachments plus $0.02 per GB, a hub for two VPCs); PrivateLink both ways ($0.0772 an hour over the partner NLB: two endpoints in two zones plus an NLB in A); Lattice resource, which carries A to B only.

**Three more partners with unknown ranges.** Peering fails the moment a range overlaps (the connection is refused), and a wide route to a third party gives it a path to every address in the VPC. The options: (1) PrivateLink, one service per direction, no routing and no dependence on ranges, an endpoint in two zones is $0.026 an hour, plus an NLB at $0.0252, and the provider chooses who connects; (2) Transit Gateway with **1:1 NAT**, which AWS offers for overlapping ranges ([what's new](https://aws.amazon.com/about-aws/whats-new/2026/10/aws-transit-gateway-cloud-wan-1-1-nat/)): a hub, an attachment per partner, NAT rules on both overlapping attachments and the add-on billed at Regional NAT gateway rates, rate check; (3) re-addressing, which the brief rules out. I would pick PrivateLink for an API at this scale, and revisit the Transit Gateway if partners multiply past what endpoint-per-service can manage or need many ports. Evidence to collect: `cost.sh` figures, quotas for endpoints per VPC (check), and a partner's actual range.

**Path.** browser to CloudFront (HIT or MISS from `x-cache`), WAF (a 403; the `action` and `terminatingRuleId` fields of the WAF log record say which rule, Day 5; the full field list: check), the VPC origin's ENI in A's private subnet, the internal ALB listener on 80, the listener rule, the target group, the task on 8080, and back. 502: the origin closed the connection or the target is unreachable (access log `elb_status_code` 502, `target_status_code` `-`; check the keep-alive 75 against the ALB idle 60); 503: no healthy target (`describe-target-health`, `HealthyHostCount`); 504: the origin took longer than the timeout (`target_processing_time`, the ALB or CloudFront origin timeout).

**Cost.** $0.1213 an hour without a connection charge (the capstone table), $88.55 over 730 hours with peering, plus $0.14 an hour ($102.20 a month) if it were Transit Gateway. Not priced: CloudFront data, logs, the 1:1 NAT add-on, cross-AZ transfer (check).

**Before running it for real.** HTTPS between CloudFront and the origin with an ACM certificate; alarms on `UnHealthyHostCount` and on 5xx with an SNS topic; Terraform state in a remote backend with locking. Accepted risk: the ALB and partner NLB are single-region, so a Regional event takes both down; accepted because the service is a lab.

## Time, and the partial pass

If you took the overrun path, note it as a partial pass and which checks were red. Repeat the days in the table at the end of `teardown.md`, retake only the failed checks on a fresh `./up.sh day9`, and score Parts 2 and 3 again on another day with a new draw; a retake of the same day is not a pass for the first attempt.

## Cost of the day, summed

Per hour, with 2 tasks and no load (README price table, ap-southeast-1):

| Item | Arithmetic | Per hour |
|---|---|---|
| ALB with 1 load balancer capacity unit | 0.0252 + 0.008 | 0.0332 |
| Two tasks and their public IPs in A | 2 x 0.0123 + 2 x 0.005 | 0.0346 |
| Partner in B: NLB, task, public IP | 0.0252 + 0.0123 + 0.005 | 0.0425 |
| WAF, model to 2027-01-31: $5 per ACL-month plus $1 per rule-month, about 3 rules, over 730 h | (5 + 3) / 730 | 0.0110 |
| WAF from 2027-02-01: $0.01 per protected resource-hour | 0.01 | 0.0100 |
| Peering | no hourly line in the table | 0 |
| PrivateLink both ways, extra over the partner NLB: 2 endpoints x 2 zones x 0.013 plus an NLB in A | 0.052 + 0.0252 | 0.0772 |
| Transit Gateway, 2 attachments | 2 x 0.07 | 0.1400 |

The base is $0.1213 an hour (0.0332 + 0.0346 + 0.0425 + 0.0110). With 3.5 hours (the clock plus setup and teardown): peering about **$0.42**, PrivateLink about **$0.69**, Transit Gateway about **$0.91**. The overrun path rebuilds the reference stack for about 1.5 hours: add about $0.20. The worst case stays under **$1.20**, well inside the $6 planning ceiling and the $15 cap. CloudFront requests and data, logs, the 1:1 NAT add-on and cross-AZ data are not in the table (check). Teardown is part of the exercise: forgetting a Transit Gateway for a month is about $102 ([`../labs/day07/cost.sh`](../day07/cost.sh)).
