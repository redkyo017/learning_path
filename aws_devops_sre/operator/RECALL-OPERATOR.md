# Recall prompts: +3, +7, +21 days

Why this page exists: spaced retrieval is one of the two techniques Dunlosky and colleagues rated high-utility
([review summary](https://www.aft.org/ae/fall2013/dunlosky)). It only works if you **produce** the answer before you
look. Rereading the day's file does not count.

## How to use it

1. Finish a day. Note the date. You will come back three times: **+3 days**, **+7 days**, **+21 days**.
2. Take the prompt. Close the day file, the AWS console and AI. Write the answer on paper or in a blank file
   for at most 5 minutes (+3), 8 minutes (+7) or 15 minutes (+21).
3. Only then open the answer key. Mark each point right, partly right, or missed. Copy missed points into your
   journal.
4. A missed point means: redo that day's Predict-first step (not the whole lab) within two days.

What the three intervals ask for (a **Judgment** design, not a researched schedule):

- **+3:** recall the mechanism. What happens, in what order, by what rule.
- **+7:** diagnose from a symptom. You get a failure; name the evidence you would pull and the likely cause.
- **+21:** rebuild or defend. Sketch the configuration or the decision from nothing.

Optional Days 10 and 11 have no recall prompts here. Day 0 has a +3 prompt only. Answer keys use facts from
AWS pages cited next to them; anything unsettled says **check**.

---

## Day 0: pre-flight

**+3 days.** `doctor.sh` fails on the `aws` CLI. Name two different things it could be checking and how it tells them apart.
Then: how does the track decide the caller is root?

<details><summary>Answer key</summary>

- It checks the CLI can execute at all, and separately that its architecture matches the Mac (arm64). The known
  case here was an x86_64 binary that cannot run. The script runs `aws --version` and inspects the binary with
  `file -L`.
- Root is detected by the caller ARN from `aws sts get-caller-identity` ending in `:root` (this track's rule). The CLI returns `UserId`, `Account` and `Arn`
  ([page](https://docs.aws.amazon.com/cli/latest/reference/sts/get-caller-identity.html)).
</details>

## Day 1: accounts, identity, the map

**+3 days.** For a role in account B that account A's user should assume: what are the two statements that must both
exist, and in which account is each? What extra condition does this track's diagnosis role put in its trust policy, and for which chain?

<details><summary>Answer key</summary>

The role's **trust policy** (in B) names A's principal (a user, a role, or the account's root), and the caller needs an
IAM policy (in A) allowing `sts:AssumeRole` on that role's ARN. Both must say yes
([AWS page](https://repost.aws/knowledge-center/iam-switch-role)). Trusting an account root lets any identity in that
account assume the role, if it also has the permission. This track's read-only diagnosis roles also require `sts:ExternalId` in the trust
condition (so you must pass `--external-id`; a trust-condition block is a listed cause of AccessDenied on the
[troubleshooting page](https://docs.aws.amazon.com/IAM/latest/UserGuide/troubleshoot_roles.html)), and the account B role trusts the account A diagnosis
role, so the chain is your profile, then the A role, then the B role. Chained role sessions are capped at one hour (`aws-iam` skill).
</details>

**+7 days.** `aws sts assume-role` returns AccessDenied. List the checks you would make, in order, with one command
or page for each.

<details><summary>Answer key</summary>

1. `aws sts get-caller-identity`: am I the principal I think I am, in the account I think?
2. The role's trust policy: does the Principal match my ARN or my account?
3. My own policy: do I have `sts:AssumeRole` for exactly that role ARN?
4. Anything that denies on top: the troubleshooting page has a section on a role that "has a policy that allows it" yet
   access is denied; its details are **check** in the brief
   ([page](https://docs.aws.amazon.com/IAM/latest/UserGuide/troubleshoot_roles.html)). Do not rely on the knowledge-centre claim about
   service control policies and AssumeRole: its wording contradicts itself ([page](https://repost.aws/knowledge-center/iam-assume-role-error)).
</details>

**+21 days.** Without notes, write the Terraform `import` block for an existing IAM role and say what you read in the
plan before you apply.

<details><summary>Answer key</summary>

An `import { to = aws_iam_role.x  id = "<role name>" }` block (the `identity` form needs Terraform 1.12 or later,
above this track's 1.11 floor). Run `plan`: you want "1 to import, 0 to add, 0 to change, 0 to destroy". Any change
means your configuration differs from reality; fix the configuration, not the resource.
</details>

## Day 2: ALB + ECS under load

**+3 days.** In an ALB access log line, what combination of `elb_status_code` and `target_status_code` tells you the
load balancer, not your app, generated a 502? Which two CloudWatch metrics say the same thing?

<details><summary>Answer key</summary>

`elb_status_code` 502 with `target_status_code` `-` means the load balancer is the source; both 502 means the target
is. Metrics: `HTTPCode_ELB_502_Count` (load balancer) versus `HTTPCode_Target_5XX_Count` (target)
([page](https://repost.aws/knowledge-center/elb-alb-troubleshoot-502-errors)).
</details>

**+7 days.** Deploys cause a burst of 502s on a service whose app has a 5-second keep-alive. What is the likely cause,
what is the rule, and what two numbers do you compare?

<details><summary>Answer key</summary>

The app closes idle connections before the ALB does. The backend's keep-alive timeout must be **higher** than the ALB idle
timeout (default 60 seconds), or you get 502s
([page](https://repost.aws/knowledge-center/elb-fix-high-latency-on-alb)). Compare the ALB `idle_timeout.timeout_seconds` with the app's keep-alive
(the lab app defaults to 75). Check `TargetConnectionErrorCount` as supporting evidence.
</details>

**+21 days.** Draw the order of events when ECS stops a task during a deploy, with the three timers involved, and say
what you must change for a 30-second request in this lab.

<details><summary>Answer key</summary>

Task goes to DEACTIVATING and is deregistered; the load balancer stops new requests and keeps existing connections
for the **deregistration delay**. Only after deregistration completes does ECS send SIGTERM, then SIGKILL after the container's **stopTimeout**
(30 seconds default, up to 120 on Fargate). The app's own shutdown budget must be below stopTimeout. Sources: the order is described in an AWS
[.NET blog](https://aws.amazon.com/blogs/dotnet/deploy-blazor-server-applications-on-amazon-ecs-with-aws-fargate/) (blog-sourced, not a service page);
the 300-second AWS default is on the [target group attributes page](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-target-group-attributes.html).
Health-check grace period is a third timer: it stops the scheduler replacing a task before it can pass its first health check.

**In this lab the deregistration delay is 30 seconds, not AWS's default 300**, so a 30-second request sits exactly at the limit. If the delay
elapses while a request is still being handled, the load balancer returns a 502 (documented 502 cause). Raise `dereg_delay` above the longest request, and keep the service
README's rule `stop_timeout > drain_seconds + longest request`. The exact gap between deregistration and SIGTERM at defaults is **check** (measure it).
</details>

**+3 days (second prompt).** From the ALB troubleshooting page, name the documented causes of a 503 and of a 504, and one line of access log that
separates them from a 502.

<details><summary>Answer key</summary>

- **503:** the target groups have no registered targets, or all registered targets are in the `unused` state.
- **504:** the load balancer could not open a connection to the target within 10 seconds; or it connected but the target did not respond before the idle timeout;
  or the subnet's network ACL blocks the targets' replies to the load balancer on the ephemeral ports (1024-65535); or a `Content-Length` larger than the body.
- **502:** the target sent a TCP reset or closed the connection with a request outstanding, the response was malformed, or the deregistration delay elapsed
  while a request was in progress.
- In the log, `elb_status_code` is the code the client got and `target_status_code` is what the target returned. A `-` target status means the load balancer produced the error without a target response; that rule holds for 502, 503 and 504 alike, so it cannot tell them apart. The status code itself does, and the causes above tell you which to test.
([page](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html))
</details>

**+7 days (second prompt).** Every target in the group is unhealthy because the health-check path is wrong. Do clients get a 503? Why or why not?

<details><summary>Answer key</summary>

Not by itself. Unhealthy targets alone do not cause a 503: when every registered target is unhealthy the load balancer **fails open** and routes to all of them regardless of health
([health checks page](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html)).
Here only the health-check **path** is wrong, so the app itself is fine and clients get its normal responses (200s). If the targets were actually broken the code would depend on how they respond:
a TCP reset gives 502, a connect failure within 10 seconds gives 504
([knowledge-centre page](https://repost.aws/knowledge-center/alb-troubleshoot-503-errors)). A 503 comes from no registered targets or all targets `unused`. Be careful in a live service: ECS replaces tasks that fail the
load balancer's health check, so after the replacement churn there can be a moment with no registered target, and then clients do get a 503
(measure this churn in the lab).
</details>

## Day 3: scaling and safe deploy

**+3 days.** What does target tracking do on scale-out versus scale-in, and what happens to scale-in during a deployment?

<details><summary>Answer key</summary>

It scales out proportionally to the metric as fast as it can and scales in more gradually. Application Auto Scaling turns off scale-in
while ECS deployments are in progress; scale-out continues
([page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-autoscaling-targettracking.html)).
Insufficient data does not trigger scale-in.
</details>

**+7 days.** Your policy scales on CPU but latency spikes while CPU is 20%. What do you suspect and what do you measure?

<details><summary>Answer key</summary>

The bottleneck is not CPU (connections, a downstream, request concurrency). Measure latency and request count per target
from the load test, and compare policies on the same load profile. Whether `ALBRequestCountPerTarget` works with
the native LINEAR/CANARY strategies is **check**; with BLUE_GREEN it is a precondition error in this track
(the documented unsupported combination).
</details>

**+21 days.** Write the two steps to get 20-second scaling and name the metric types. Then say what you check before a blue/green
rollback drill.

<details><summary>Answer key</summary>

1) Turn on 20-second CPU and memory metrics on the service (in this track a CLI script runs `update-service --monitoring`;
the CLI version needed is **check**) and let the deployment finish. 2) Attach a target-tracking policy on
`ECSServiceAverageCPUUtilizationHighResolution` or `ECSServiceAverageMemoryUtilizationHighResolution`
([page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/target-tracking-faster-auto-scaling.html)). High-resolution
metrics are billed per metric; the price is **check** ([blog](https://aws.amazon.com/blogs/containers/deep-dive-auto-scaling-response-times-on-amazon-ecs/)).
Before a rollback drill, confirm every deployment alarm is OK: if an alarm is already in ALARM when a deployment starts,
ECS ignores the alarm configuration for that deployment ([page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deployment-alarm-failure.html)).
</details>

## Day 4: DNS, ACM, CloudFront

**+3 days.** Which Region must a certificate for CloudFront live in, and what status must it have?

<details><summary>Answer key</summary>

US East (N. Virginia), `us-east-1`; status **Issued** before you can attach it. You cannot move a certificate between Regions; request or import a new one
([page](https://repost.aws/knowledge-center/custom-ssl-certificate-cloudfront)). The ALB's certificate lives in the ALB's own Region.
</details>

**+7 days.** A page shows stale content from CloudFront and `curl -I` shows `X-Cache: Hit from cloudfront`. What
do you compare to decide whether that is expected?

<details><summary>Answer key</summary>

`Cache-Control` `max-age` against `Age`. If `max-age` is greater than `Age`, the response legitimately comes from cache
([page](https://repost.aws/knowledge-center/cloudfront-custom-object-caching)). `Miss from cloudfront` on the first request, then `Hit`, proves caching.
</details>

**+21 days.** Two different symptoms with `Host`. (a) Visitors of `a.example.com` sometimes get the page for `b.example.com` from the same distribution. (b) The cache hit
rate is poor because many near-identical copies are cached. Which policy does `Host` belong in for each, and what do you do for a header your origin
needs but that should not split the cache?

<details><summary>Answer key</summary>

Values in the **cache policy** are part of the cache key and are also sent to the origin. Values only in an **origin request policy** are sent to the origin but are not in the cache key;
an origin request policy requires a cache policy on the same behaviour
([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html)).

- (a) Wrong content for the wrong host: the origin varies its response by `Host` but `Host` is not in the cache key, so one host's page is served to another. Put `Host` in the **cache policy** so each host is a separate cache entry
  ([how-to](https://repost.aws/knowledge-center/configure-cloudfront-to-forward-headers)).
- (b) Fragmented cache: something that does not change the response is in the cache key (a tracking header or query string, or `Host` itself when the origin ignores it). Take it out of the **cache policy**. Only if the origin still needs `Host`, forward it through an **origin request policy** (sent to the origin, not in the key).
- General rule: a header the origin needs but that does not change the response goes through the origin request policy only.
</details>

**+7 days (second prompt).** An ACM certificate has been `Pending validation` for an hour. List the checks in order with the command for each.

<details><summary>Answer key</summary>

From the [AWS page](https://repost.aws/knowledge-center/acm-certificate-pending-validation): (1) is the CNAME in the right DNS configuration: `dig +short _<name>.<domain>` returns the value, and `dig NS <domain>` shows the zone you edited is the delegated one;
and a Route 53 **private** zone cannot validate ownership, the record must be in a public zone. (2) Extra or missing characters in the name or value. (3) The DNS provider appended the bare domain: `dig +short _<name>.<domain>.<domain>`
returns the value. (4) A TXT and a CNAME at the same name: delete the TXT. (5) DNSSEC: `dig @8.8.8.8 <name> CNAME` gives SERVFAIL but the same query with `+cd` works. ACM re-checks periodically; you cannot trigger a check.
The page says a request stuck on an appended bare domain fails 72 hours after the request.
</details>

**+21 days (second prompt).** How long is an ACM public certificate valid now, when does it renew, and what changed on 2026-02-18?

<details><summary>Answer key</summary>

198 days (down from 395) for public certificates issued or renewed from 2026-02-18, with renewal starting 45 days before expiry; existing 398-day certificates renew 60 days before expiry and come back at 198 days
([announcement](https://aws.amazon.com/about-aws/whats-new/2026/02/aws-certificate-manager-updates-default/)). No action is needed from you; the change follows a CA/Browser Forum rule.
</details>

## Day 5: WAF

**+3 days.** Why do you set a managed rule to Count before Block, and what do you still get from it?

<details><summary>Answer key</summary>

To see what it would block without blocking real users. A rule overridden to Count still applies its **labels** to matching
requests, which you can use in an exception rule ([page](https://repost.aws/knowledge-center/waf-managed-rules-count-to-block)).
</details>

**+7 days.** Real users get 403 from one rule in the core rule group. Describe the narrow fix, in order, and why not to disable the group. What silent trap
exists when you override a rule by name?

<details><summary>Answer key</summary>

1. Override **only that one rule** to Count (the group stays on). A rule overridden to Count still applies its **label** to matching requests. If the managed rule is left on Block, it ends the request and a later rule never runs.
2. Read the real label from the WAF log's `labels` field.
3. Add a custom rule at a **later priority** than the group: block when the request has that label and does **not** match a known-good attribute (an IP set or header) with a NOT statement
   ([page](https://repost.aws/knowledge-center/waf-managed-rules-count-to-block)). Alternatives: a scope-down statement (exempts traffic from the whole group) or, for body rules, excluding a request component.
4. Trap: **with a managed rule group, WAF silently ignores an override whose rule name is invalid** (names are case-sensitive and must match exactly); with your own rule groups the update fails instead
   ([API reference](https://docs.aws.amazon.com/waf/latest/APIReference/API_RuleActionOverride.html)). So after you set the override, confirm in the logs that the rule now counts instead of blocking.
5. The label spelling differs between AWS pages (`core-rule-set` on the current reference page, `core-ruleset` or `commonruleset` in older examples): use the one in your log
   ([reference](https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html)).
</details>

**+21 days.** What does WAF cost today and from 2027-02-01, and which source-IP setting do you use for a rate rule in a CloudFront-scope ACL versus on the ALB behind CloudFront? What happens when the `X-Forwarded-For` header is missing?

<details><summary>Answer key</summary>

Through 2027-01-31: $5 per web ACL per month and $1 per rule per month (a rule group counts as a rule), prorated hourly, plus $0.60 per million requests. From 2027-02-01: $0.01 per protected resource per hour plus $0.60 per million requests, and no web ACL, rule or rule-group charge
([pricing](https://aws.amazon.com/waf/pricing/)).
In a CloudFront-associated ACL the source IP is the actual client IP, so use plain IP aggregation
([page](https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront)). On a regional ACL behind CloudFront, WAF sees CloudFront's address, so you need the forwarded-IP setting on `X-Forwarded-For` (it can be spoofed).
**Resolved:** if the header is not present, WAF does not apply the rule to the request at all and fallback behaviour is not used; missing headers evaluate as "No match" for the statement, and fallback applies only to invalid header values
([WAF developer guide](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-forwarded-ip-address.html)). Two knowledge-centre pages worded this differently; the developer guide is the service documentation, so it wins.
</details>

## Day 6: origin lockdown

**+3 days.** Name the two ways to let CloudFront reach a private ALB through a VPC origin and which one is stricter.

<details><summary>Answer key</summary>

Allow inbound from the CloudFront managed prefix list `com.amazonaws.global.cloudfront.origin-facing`, or from the service-managed security group
`CloudFront-VPCOrigins-Service-SG` (only possible after the VPC origin exists, and stricter: only your distributions)
([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html)). This track uses the prefix list on one port (80 without a domain, 443 with one).
</details>

**+7 days.** You flip the ALB from internet-facing to internal and the plan shows a replacement. What do you read, in what
order, before apply, and what is the first thing you do to avoid dropping traffic?

<details><summary>Answer key</summary>

Read every `-/+` and "must be replaced" line, what depends on the ALB (listener rules, target-group attachments, VPC origin), and whether a fixed name blocks create-before-destroy.
CloudFormation documents that `Scheme` needs replacement; the provider's plan marks it `forces replacement` (a local validation run, not AWS; Day 6 has you confirm it in your own plan). In this track the production rule must first be at 100% blue (so the replaced ALB sends traffic to the right target group), and the
order is edge to `none`, then service, then edge to `vpc_origin`.
</details>

**+21 days.** From outside, how do you prove the ALB is no longer reachable except through CloudFront, and what evidence do you expect for each request?

<details><summary>Answer key</summary>

Request the distribution's domain and expect success (`X-Cache` header, and a line in the ALB access log). Request the ALB's DNS name directly from the internet and expect failure: an internal ALB's name resolves to private addresses,
so the request cannot connect and **times out** (a request that never reaches the ALB leaves no ALB log line; the proof is the failure itself plus the absence of a log line). The exact symptom of a lock-down that is wrong the other way (CloudFront cannot reach the origin) is a 504 or 502
([page](https://repost.aws/knowledge-center/cloudfront-troubleshoot-504-errors)); the exact error text without an internet gateway is **check**. Note the Day 6 lab runs with WAF off, so do not expect WAF log lines.
</details>

## Day 7: cross-account routed

**+3 days.** Why can a peering connection not be used to reach a third VPC, and what do you use instead?

<details><summary>Answer key</summary>

Peering is not transitive. To extend Transit Gateway connectivity to additional accounts, share the transit gateway through AWS RAM and create a new attachment, or peer transit gateways
([page](https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account)).
</details>

**+7 days.** A can reach B but B's reply never arrives. List the places you check, in order.

<details><summary>Answer key</summary>

With no return route the first packet arrives but the connection never completes, so the callee's application log stays empty: use VPC flow logs. Check the route table on B's subnet for A's CIDR (the return route), route table on A's side, security group on both ends (stateful: replies are allowed only if the request was), network ACL ephemeral ports,
then DNS and application. Reachability Analyzer reports explanation codes for route, SG and NACL blocks
([page](https://docs.aws.amazon.com/vpc/latest/reachability/explanation-codes.html)); it works within a Region, and in this track you start the analysis as account A, not as the diagnosis role.
</details>

**+7 days (second prompt).** You want security-group references between A and B over a peering connection. What must be true, what is the rule format, and what is the limit?

<details><summary>Answer key</summary>

The peering connection must be `active`; the peer VPC may be in another account; reference the group as `<account-id>/sg-...` (for example `111111111111/sg-1a2b3c4d` (placeholder account ID)); both VPCs must be in the **same Region**
(across Regions use the CIDR block). Peer security groups are not shown in the console picker, and `describe-security-group-references` shows who references a group. If the peering is deleted the rule becomes stale and is not removed automatically
([page](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html)). Whether it admits traffic in your account is a live check on first run.
</details>

**+21 days.** State where security-group referencing over Transit Gateway must be switched on, its defaults and its limits, and what the AWS pages disagree about.

<details><summary>Answer key</summary>

It must be enabled on the transit gateway **and** on each VPC attachment. Defaults: the attachment setting is enabled by default and the transit gateway setting is disabled by default
([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/); the SDK pages word the defaults inconsistently, so this track sets both flags explicitly).
You can reference security groups in **inbound rules only**; it is not supported across Transit Gateway peering, for PrivateLink endpoints, or across an inspection appliance
([Transit Gateway guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)). The multi-VPC whitepaper table still says Transit Gateway
does not support it ([page](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html)).
Across accounts it is documented for shared-VPC designs; for this track's two-account topology it is a labelled experiment, and the default is CIDR rules.
</details>

## Day 8: cross-account service level

**+3 days.** For PrivateLink, who creates what in the provider account and the consumer account?

<details><summary>Answer key</summary>

Provider: a Network Load Balancer in front of the service, and an endpoint service configuration that can require acceptance and list allowed principals.
Consumer: an interface endpoint to that service name. The SRA calls PrivateLink unidirectional, so two directions need two endpoint services, one per provider (that count is an inference)
([blog](https://aws.amazon.com/blogs/architecture/building-saas-services-for-aws-customers-with-privatelink/);
[prescriptive guidance](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html)).
</details>

**+7 days.** Your NLB forwards to an ALB target group and health checks fail. What do you check, in order?

<details><summary>Answer key</summary>

1. The target group's **port equals a listener port on the ALB**, and the ALB has a listener whose port and protocol match the health check port and protocol (the health check is sent to the ALB and forwarded on).
2. The health check protocol is HTTP or HTTPS (set it explicitly), and the path answers.
3. The ALB's **security group admits the NLB's security group** on the target port and health-check port
   ([page](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html)).
4. The documented limits: one ALB per target group; both load balancers in the same VPC and account; an ALB can be a target of up to two NLBs; NLB-to-ALB traffic is IPv4 only
   ([page](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/application-load-balancer-target.html)).
A blog says the health-check settings cannot be edited, while the AWS pages describe configurable HTTP/HTTPS checks; this track sets them explicitly and treats the blog as unverified.
</details>

**+21 days.** Two VPCs have overlapping CIDRs and you need A to reach one TCP service in B. Which options work and which do not, and why?

<details><summary>Answer key</summary>

Peering rejects an overlapping CIDR (state `failed`; [page](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html)) and Transit Gateway silently does not propagate it
([page](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)), so neither routes the overlapping VPC as built. Since October 2026 a Transit Gateway can route it with 1:1 NAT rules on both overlapping attachments, a paid add-on billed at Regional NAT gateway rates ([guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html), [pricing](https://aws.amazon.com/transit-gateway/pricing/)); for one TCP service it costs more than the options below. PrivateLink works (it uses ENIs in the consumer VPC, no IP conflict). A VPC Lattice resource gateway and
resource configuration also works with overlapping CIDRs (README price table; [limits](https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-gateway.html)). Decide the resource gateway's DNS resolution mode up front: the user guide says it can change later (a separate update call), but whether the provider updates it in place is **check**.
Defend the choice by direction, overlap, protocol, ownership, scale and cost.
</details>

## Day 9: capstone

**+3 days.** What are the three parts of the capstone and the pass condition?

<details><summary>Answer key</summary>

Build (90 min), three injected faults (60 min, each with evidence, cause, fix, prevention), design defence (30 min). Pass: all Part 1 checks, 2 of 3 faults, rubric of at least 70%.
</details>

**+7 days.** Pick the fault you were slowest on. Write the evidence you should have pulled in the first 5 minutes and the single-change rule you broke or kept.

<details><summary>Answer key</summary>

No fixed key: compare with the `SOLUTION.md` of that fault. You pass the prompt if your answer names a log, metric or CLI call (not a console screenshot) and one hypothesis you could have falsified in a minute.
</details>

**+21 days.** From memory, draw the request path in your stack from the browser to the task and, for each hop, the log or metric that proves the request got there.

<details><summary>Answer key</summary>

DNS (Route 53 / resolver, `dig`), CloudFront (`X-Cache`, standard log or response headers), WAF (web ACL log, labels), VPC origin or ALB (access log with `elb_status_code`, `target_status_code`,
`HTTPCode_ELB_*` and `HTTPCode_Target_*` metrics), target group health, ECS task (app log in CloudWatch, ECS service events), and for cross-account hops the connection's own evidence (peering or attachment state,
route tables, endpoint connection state, Reachability Analyzer). Check your drawing against your own `capstone` notes; this key is a checklist, not a script.
</details>
