# Strategy: the operator track

Source for everything below: the [design spec](../docs/superpowers/specs/2026-11-29-platform-operator-track-design.md).
Where I give a view rather than a fact, it is marked **Judgment**. Where a claim comes from learning research,
the source is linked.

## One sentence

Follow one request through one growing stack, predict each hop, break it, find the break from evidence, then
rebuild without notes.

## Why this design

**Evidence.** Dunlosky and colleagues reviewed ten study techniques and rated two as high-utility: practice
testing and distributed practice ([review summary](https://www.aft.org/ae/fall2013/dunlosky)). The track uses
both on purpose:

- *Practice testing* shows up as **Predict first** (write the expected result before you run anything), no-notes
  checks, blind faults and the capstone.
- *Distributed practice* shows up as a 15-minute spaced review at the start of each day from Day 2, and
  [`RECALL-OPERATOR.md`](RECALL-OPERATOR.md) at +3, +7 and +21 days.

**Judgment.** That fault-first labs suit *operations* work is the author's view, not a research finding. The
reasoning: an operator's job is mostly noticing that something is wrong and narrowing it down, so the practice should
look like that job. If you find it slower than reading, say so; the spec lists this as open to correction.

**Why one stack, not one service at a time.** The services here (ALB, ECS, ACM, CloudFront, WAF, cross-account
links) are already taught in this repo, but across separate paths with disconnected stacks. What is missing is
the *composition*: one request crossing DNS, CloudFront, WAF, ALB, ECS and an account boundary. In my experience
(**Judgment**, not a measured share) many real faults sit at a seam between two services, so that is where the labs break things.

## What "done" means

Without notes, AI or existing code, you can do the 12 success criteria in the spec. In short: draw a request's path and
name the log or metric at each hop; map an unfamiliar account's entry points read-only; read ALB log fields and tell a
load-balancer error from a target error (502, 503, 504); tune a deploy to drop zero requests; choose and defend a
scaling policy; run and roll back an ECS blue/green deploy; issue certificates in the right Region; design cache
keys and lock the ALB behind CloudFront; roll a WAF rule from count to block; choose between peering, Transit Gateway,
PrivateLink and Lattice; diagnose a cross-account failure layer by layer; and review a Terraform plan before applying.

Non-goals: writing pipelines, EKS depth, certification, other clouds, multi-Region DR, Direct Connect and VPN.
Anti-goals (a failure even if it works): a tour of services with no shared stack, labs that only follow the happy
path, re-explaining what existing days teach well, and surprise bills.

## The roughly-20% concepts, in dependency order

"Highest-use 20%" is **Judgment**, ranked from your job list (ALB, ECS, scaling, ACM, WAF, CloudFront, cross-account
connectivity); it is not a measured share of anything. The order is by dependency: each step needs the one before it.

| # | Concept | Day | Why it comes here |
|---|---|---|---|
| 1 | Accounts, identity, the map (who may do what; what exists) | 1 | Every later action assumes you are the right principal in the right account |
| 2 | VPC path: subnets, routes, security groups | 1-2 | A request needs a path before anything on it matters |
| 3 | ALB + ECS: targets, health checks, draining | 2 | The workload the rest protects and scales |
| 4 | Observability at each hop: logs and metrics as evidence | 2, 9 | Without it every later fault is guesswork |
| 5 | Scaling and deploy safety | 3 | Needs a running service and metrics to measure |
| 6 | Certificates and DNS | 4 | TLS and names must exist before the edge can use them |
| 7 | CloudFront: caching and cache keys | 4 | Sits in front of the ALB; needs the certificate |
| 8 | WAF and origin lockdown | 5-6 | Protects an edge that already works; lockdown needs the edge in place |
| 9 | Cross-account connectivity (peering, Transit Gateway, PrivateLink, Lattice) | 7-8 | Needs routes, DNS, SGs and identity understood first |
| 10 | Unaided diagnosis and design defence | 9 | The test that the other nine stuck |

## Fundamentals kept, and why

These are the basics I judge (**Judgment**) to sit under the largest number of faults in this stack. Everything else is looked up.

1. **IAM evaluation and role trust.** Every cross-account action needs both sides to say yes: the role's trust
   policy names you, and your own policy lets you call `sts:AssumeRole`
   ([AWS knowledge-centre page](https://repost.aws/knowledge-center/iam-switch-role)).
2. **Routing, return path, longest prefix.** A missing route, often the return route, is a common reason a connection times out
   (**Judgment**). Packets that leave but never come back look exactly like packets that never left.
3. **Security group (stateful) versus network ACL (stateless).** A security group lets the reply through automatically; a network ACL does
   not, so you must also allow the return traffic (ephemeral ports). Both drop silently, so both show up as a **timeout**. A **refusal** (a reset)
   means the host itself answered (nothing listening on that port, or a firewall on the host), which tells you the network path is fine
   ([AWS troubleshooting page](https://repost.aws/knowledge-center/ec2-linux-resolve-ssh-connection-errors) lists security group, network ACL and route under "timed out").
4. **DNS resolution scope.** The same name can resolve differently from different places (a public zone, a private zone, another VPC, your laptop). Some
   "cannot connect" reports are really "resolved to the wrong address", and you only see that by asking the same question from the failing place.
5. **TLS.** Chain, SNI, name match, and where it terminates. It matters here because a certificate must be in the right Region and match the name the client
   used, and CloudFront and the ALB terminate TLS separately. Deeper study: [`network_certificates_and_more`](../../network_certificates_and_more/README.md).
6. **HTTP.** Status codes, headers, keep-alive, timeouts, caching. Every hop in this stack (CloudFront, WAF, ALB, app) speaks HTTP, and the status code
   plus the header it came with usually tells you which hop produced it (for example a 502 with no target status in the ALB log is the load balancer).
7. **Feedback control.** Metric, delay, cooldown, saturation. Scaling is this.
8. **Terraform state and replacement semantics.** How a small diff becomes an outage.

## Deferred or skipped

The roadmap's alternatives (Chef, Puppet, TeamCity, Zabbix and so on), email protocols, other clouds and non-Linux
operating systems. [`ROADMAP-MAP.md`](ROADMAP-MAP.md) records every one of the 22 roadmap topics.

## The daily loop

15 min spaced review (from Day 2), 35 min concepts, 90 min build and break, 25 min blind fault, 15 min self-check.
Teardown is part of the lab. Every exercise has a **Hint** and a **Solution sketch**; fault explanations live
only in each lab's `SOLUTION.md`, so you cannot read the answer by accident.

## Checkpoints

| When | What | Rules |
|---|---|---|
| Day 6 | [Checkpoint 1](content/checkpoint1.md): Days 0-6, 40 min | No notes, no AI, no existing code open. Replaces that day's blind fault and self-check |
| Day 8 | [Checkpoint 2](content/checkpoint2.md): 40 min closed-book test of Days 0 to 8 (12 questions, 100 marks; 14 are a design defence) | Recall, read an output, draw a path, and defend a connection type by direction, CIDR overlap, protocol, ownership, scale and cost |
| Day 9 | [Capstone](content/capstone.md): 3 h | Part 1 (90 min) build an ALB+ECS service with scaling behind CloudFront+WAF, reachable from B, from empty files plus provider and resource reference docs only. Part 2 (60 min) three random injected faults, at least one cross-account; each needs evidence, cause, fix, prevention. Part 3 (30 min) one-page design defence |

**Capstone pass:** every Part 1 check passes (`check.sh`), 2 of 3 faults solved, rubric of at least 70%.
If Part 1 overruns, destroy your stack and use the reference layers for Part 2 (the switch time does not count);
that is recorded as a partial pass with a list of days to repeat. Pass marks are the author's judgment.

## The 12 mistakes: notice, then do this instead

| # | Mistake | You notice it when | Instead |
|---|---|---|---|
| 1 | **Studying services one by one** | You can describe an ALB but cannot say which log proves a request reached it | Follow one request end to end; for every hop name the log or metric that proves it was there |
| 2 | **Changing several things while debugging** | A fix "worked" and you cannot say which of three edits did it | One change, then re-run the same test. Write the hypothesis first; revert before the next idea |
| 3 | **Reading the console instead of evidence** | Your explanation starts with "it looks like" | Pull the access log line, the metric, the CLI output; paste it next to your claim |
| 4 | **Opening a security group to 0.0.0.0/0 to "test"** | The problem vanishes after a wide rule and you do not know why | Open only the rule the symptom points to (a specific source, one port). AWS itself says to use the CloudFront prefix list rather than opening origins to all addresses ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/)) |
| 5 | **Forgetting the return route** | Packets reach the far side (flow logs show accepted) but the client sees a timeout | Check both directions: route table on each side, security group, and network ACL ephemeral ports |
| 6 | **Wrong-Region certificate or WAF** | The certificate does not show up when attaching it to CloudFront, or a web ACL cannot attach | CloudFront certificates must be in us-east-1 ([page](https://repost.aws/knowledge-center/custom-ssl-certificate-cloudfront)); CloudFront-scope WAF is also us-east-1; the ALB uses a certificate in its own Region |
| 7 | **Scaling on CPU when the bottleneck is elsewhere** | Tasks scale out but latency does not improve, or CPU stays flat while queues grow | Find the bottleneck from the load test first (latency, connections, a downstream); choose the metric that tracks it, then compare policies on the same load profile |
| 8 | **WAF straight to block** | Real users get 403 after enabling a rule group | Count first, read the logs and labels, write a narrow exception, then block. A rule overridden to Count still applies labels ([AWS page](https://repost.aws/knowledge-center/waf-managed-rules-count-to-block)) |
| 9 | **Protecting CloudFront but leaving the ALB public** | `curl` straight to the ALB DNS name returns your app, bypassing WAF | Restrict the origin: CloudFront managed prefix list or a VPC origin with a private ALB; test from outside that direct access fails |
| 10 | **Picking Transit Gateway by default** | You chose it because it is "the enterprise one", and cannot say what two VPCs gained | Decide by direction, CIDR overlap, protocol, ownership, scale and cost; peering for two VPCs, PrivateLink or Lattice when only one service is exposed or ranges overlap (Transit Gateway 1:1 NAT can also route overlapping ranges since October 2026, as a paid add-on: [guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html)) |
| 11 | **Running apply without reading replacements** | The plan shows `-/+` or "must be replaced" and you scrolled past it | Read the plan for replacements, outages and drift before you confirm. Example in this track: changing an ALB's scheme replaces it |
| 12 | **Letting AI diagnose first** | You paste the error and wait for an answer before forming your own | Write a hypothesis and the evidence you would expect first; ask AI after, to challenge it |

Sources for row 11's example: the CloudFormation reference says a load balancer's `Scheme` update "requires
replacement" ([page](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html));
a local validation run shows the provider plan as `forces replacement` too, and Day 6 has you confirm it in your own plan.
Row 10's selection criteria are from the spec; the AWS comparison table is in
[this whitepaper page](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html)
(note that its security-group row disagrees with newer pages, see [`AWS-MCP-GUIDE.md`](AWS-MCP-GUIDE.md)).

## AI rules

This is the one place the rules are written. [`AWS-MCP-GUIDE.md`](AWS-MCP-GUIDE.md) only shows how to use the MCP server within them.

- **With AI:** quizzing you after you have tried to recall; reviewing Terraform or a plan after your first attempt; explaining an error after you
  wrote a hypothesis; AWS documentation lookup through the AWS Knowledge MCP server; interviewing you in design defence.
- **Without AI:** your predictions; the first 20 minutes of every fault; every checkpoint; the capstone.

**Judgment (why):** AI that answers first removes the retrieval effort the practice-testing evidence above depends
on, and a confident wrong answer is expensive when the cause is a missing return route. The 20-minute figure is a
working rule, not a measured threshold.

## Honest limits

AWS behaviour here comes from documentation, not from running it. Anything a day could not settle is written
"check". Quotas and defaults change; each day links the page it used.
