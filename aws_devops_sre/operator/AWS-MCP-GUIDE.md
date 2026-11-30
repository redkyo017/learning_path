# Using the AWS Knowledge MCP server for this track

The AWS Knowledge MCP server lets an AI assistant search AWS documentation, read full pages and load "AWS skills"
(short guides of known pitfalls). Every day of this track was researched with it ([research briefs](../docs/superpowers/research/2026-11-29/)).
This page is for **you**, using it **after your own attempt**.

Every query below was run on 2026-11-29 with `search_documentation` (limit 2 or 3 results), except the lines marked `retrieve_skill`. "Quality" is what I
saw in the results, not a general claim about the tool. Result sets change over time; rerun before trusting them.

## When to use AI, and when not to

The rules and the reasoning are in [`STRATEGY-OPERATOR.md`](STRATEGY-OPERATOR.md#ai-rules). In short, use this server for documentation lookup and for review **after** you have
written your own attempt or hypothesis; work without it for predictions, the first 20 minutes of a fault, checkpoints and the capstone.

## How to work with the results

1. **Read the page the claim came from.** The search result is a chunk of a page; open the URL for limits and caveats.
2. **Prefer the AWS documentation or user guide over a blog or knowledge-centre answer,** and prefer the newer page when two
   disagree (the spec's rule). Blogs and knowledge-centre answers are often undated in the result.
3. **Note the Region and service version** in the page. Several results are for Classic Load Balancers, CDK v1 or us-east-1 prices.
4. **If you cannot settle it from pages, write "check"** and settle it in the lab. The track does this everywhere.
5. **Never paste account IDs, role ARNs or keys** into a prompt (or a search phrase).

## What to ask after an attempt

Use these only after you have a written attempt. Fill in your own evidence.

- "Here is my hypothesis and the log line that supports it. What would contradict it? Search AWS docs for the documented causes of this error."
- "Here is my `terraform plan`, and here is what I think will be replaced. Which resources does AWS document as requiring replacement when this argument changes? Give me the page URLs."
- "I think the default for X is N. Find the AWS page that states it and quote the sentence and the page's service."
- "Two pages seem to disagree on X. Show me both sentences with their URLs and dates, and say which is newer."
- "Quiz me on Day N without showing the answers. Ask one question at a time, then mark my answer."

## The skills

A skill is a short AWS-authored guide the server hands to the assistant. Ask the assistant to search for it, then load it
(the exact name must come from a search result). On 2026-11-29 I retrieved **aws-iam** and read it; the other names below come from the
research briefs, which retrieved them earlier the same day, and I did not re-load them today.

| Skill | Days | What it is for (from the briefs) |
|---|---|---|
| `aws-iam` | 0, 1, 7 | IAM pitfalls: trust policies, STS limits (role chaining is capped at one hour), Organizations quirks (a closed account cannot be removed until it is permanently closed, about 90 days) |
| `aws-containers` | 2, 3, 9 | ECS and Fargate guidance; its `references/ecs.md` is an index routing to sub-files |
| `cloudfront`, `route53` | 4, 6 | CloudFront behaviours and protecting origins; DNS and validation |
| `waf` | 5 | Rule groups, rate rules, labels, logging |
| `aws-networking`, `transitgateway` | 7, 8 | VPC endpoints, creating a Transit Gateway and attaching VPCs, migrating from peering |
| `aws-investigation` | 9 | A structured way to investigate a fault and to check a claimed root cause against the facts (its closing checklist is cited in brief 09) |

## Per day: queries I ran and what I saw

"Good" means the first or second result answered the question with a primary page. "Mixed" and "weak" are explained.

### Day 0: pre-flight
Skill: `aws-iam` (for Organizations behaviour).

| Query | Quality |
|---|---|
| `AWS Budgets create cost budget actual alert threshold` | Good: the Budgets user guide page (budgets-managing-costs) was in the results. Two blogs also appeared; one says 60 free budget-days a month then $0.02 a day. That is a blog, undated, so the price is still **check** |
| `AWS Organizations create member account OrganizationAccountAccessRole` | Good: the access-role user guide page and the `CreateAccount` API page (async, returns `IN_PROGRESS`). An older security blog warns a created account cannot be removed; it uses "master account" wording, so treat it as old |
| `install AWS CLI version 2 macOS Apple silicon arm64 verify installation` | Good on the point that matters: universal installers since v2.30.0 run natively on Apple silicon ([blog](https://aws.amazon.com/blogs/devops/introducing-universal-installers-for-aws-cli-v2-on-macos/)). The official install page itself was not in the top results; how to detect an x86_64 `aws` is not in any page (the doctor script uses `file -L`, not an AWS source) |
| `Free plan AWS account joining an organization upgrade to paid plan` | Weak: returned an SDK method page and a Savings Plans page. The page I wanted ([free-tier-plans](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html)) is better opened by URL |

After an attempt, ask: "Here is my `doctor.sh` output. For each FAIL, what does it check and what is the documented fix?"

### Day 1: accounts, identity, the map
Skill: `aws-iam`.

| Query | Quality |
|---|---|
| `IAM role trust policy AccessDenied when calling AssumeRole troubleshoot` (topic: troubleshooting) | Good: [knowledge-centre page](https://repost.aws/knowledge-center/iam-switch-role) shows the trust policy plus the caller's `sts:AssumeRole` policy. It also returned an unrelated Clean Rooms skill, which is noise |
| `aws sts get-caller-identity assume-role cross-account profile role_arn source_profile` | Mixed: facts were right (`get-caller-identity` needs no permission) but pages were the Ruby SDK and botocore references, not the CLI profile page. The profile configuration page was not surfaced |
| `IAM role trust policy sts:ExternalId condition assume role cross-account when to use` | Good on the concept: the security blog and an operations blog explain external ID as the third-party (confused deputy) pattern; neither says how this track's two-account setup should use it (see Day 1 content) |
| `retrieve_skill aws-iam` | Good: short and specific. Concrete corrections such as cross-account AssumeRole to an opt-in Region needing the target account to enable the Region |

After an attempt, ask: "My role trust policy is this and the error is this. Which of the three layers (trust, my policy, something that denies on top) is it, and what is the documented check for each?"

### Day 2: ALB and ECS under load
Skill: `aws-containers`.

| Query | Quality |
|---|---|
| `Application Load Balancer 502 504 errors access log elb_status_code target_status_code` | Good: knowledge-centre 502 page states the exact rule (ELB 502 with target status `-` is the load balancer) and a Logs Insights query from an AWS blog |
| `ECS health check grace period deployment dropped requests deregistration delay stopTimeout` | Mixed: a .NET blog gave the clearest task-lifecycle order (but its 60 s delay is its own setting); an ECS gateway page says 300 s default for its own connector; a grace-period knowledge-centre page uses the old console. Read the ECS and ELB pages, not these |
| `ALB idle timeout keep-alive 502 target closes connection` (topic: troubleshooting) | Good: knowledge-centre high-latency page states the keep-alive rule and default idle timeout of 60 s. One result is an EKS 504 page and mentions Classic Load Balancers |

After an attempt, ask: "Here are the access-log lines for my 502 burst. Which of the documented 502 causes fit, and which would the logs rule out?"

### Day 3: scaling and safe deploy
Skill: `aws-containers`.

| Query | Quality |
|---|---|
| `ECS service target tracking scaling policy scale-in cooldown ECSServiceAverageCPUUtilization` | Good: the ECS developer guide page, with the deployment and scale-in interaction |
| `ECS blue/green deployment bake time lifecycle hooks rollback` | Good on hooks (Lambda hooks page, containers blog); no page I saw stated whether the circuit breaker works with BLUE_GREEN (**check**) |
| `ECS service faster scaling 20-second CPU memory metrics` | Good: three pages agreed (docs, containers deep-dive blog, blog index); cost of 20-second metrics is stated only as "billed per metric" |

After an attempt, ask: "Here are my two scaling policies and the load profile I used. Which documented limits (cooldown, scale-in during deployments, metric type) explain what I saw?"

### Day 4: DNS, ACM, CloudFront
Skill: `cloudfront`, `route53`.

| Query | Quality |
|---|---|
| `ACM certificate for CloudFront must be in us-east-1 DNS validation pending validation` | Good: two knowledge-centre pages; the status must be Issued and the Region us-east-1 |
| `CloudFront cache policy origin request policy forward Host header cache key` | Good: the interaction page with the full table, and a knowledge-centre how-to for the Host header |
| `CloudFront X-Cache Hit from cloudfront Miss from cloudfront Age header verify caching` | Good: the custom-object-caching page explains `Cache-Control` against `Age`. A media-blog result is off-topic |

After an attempt, ask: "Here are my cache policy and origin request policy and the `curl -I` output from two requests. Which of the documented combinations explains the second response?"

### Day 5: WAF
Skill: `waf`.

| Query | Quality |
|---|---|
| `AWS WAF count mode rule action override managed rule group false positive label exclusion` | Mixed: both results are good practice pages, but they **spell the label differently** (`commonruleset` in an older security blog, `core-rule-set` in the knowledge-centre page). See "conflicts" below |
| `AWS WAF rate-based rule aggregation key CloudFront web ACL logging fields` | Good: a security blog and the CloudFormation reference for the aggregation criteria; log fields `limitKey` and `customValues` |
| `AWS WAF pricing web ACL rule request per resource hour` | Good and current: the pricing page states the change on 2027-02-01 and the new $0.01 per protected resource per hour (matches the date and rate in the spec) |

After an attempt, ask: "Here is the WAF log line that was blocked, with its labels. What are the documented ways to except it narrowly, and what does each one affect besides this request?"

### Day 6: origin lockdown
Skill: `cloudfront` (protecting origins).

| Query | Quality |
|---|---|
| `CloudFront VPC origins private ALB restrict access managed prefix list` | Good: the VPC origins page states both security-group options and the reserved `CloudFront-VPCOrigins-Service-SG` name |
| `Application Load Balancer scheme internal to internet-facing change requires replacement` | Weak: general ELB scheme pages; did not answer the replacement question. The answer I use comes from the CloudFormation reference (read in a brief); the Terraform behaviour is **check** |
| `CloudFront VPC origin troubleshooting 502 internal ALB security group` (topic: troubleshooting) | Mixed: generic CloudFront 502 and 504 pages, no VPC-origin-specific error text (this is a listed **check**) |

After an attempt, ask: "This plan wants to replace the ALB. List what depends on it and what AWS documents about the order of delete and create."

### Day 7: cross-account routed
Skill: `transitgateway`, `aws-networking`.

| Query | Quality |
|---|---|
| `VPC peering connection cross-account accept route tables security group reference` | Weak: a federated-learning blog and a CloudFormation error page. Open the [peering basics page](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html) by URL |
| `Transit Gateway security group referencing enable attachment cross-account RAM share` | Good: the launch blog (both levels must be enabled) and a knowledge-centre page on sharing a transit gateway through RAM |
| `VPC Reachability Analyzer explanation codes route table security group blocked` | Good: the explanation-codes page and a troubleshooting page (same Region only) |

After an attempt, ask: "Here is the Reachability Analyzer output and the route tables on both sides. Which hop discards the packet, and which explanation code names it?"

### Day 8: cross-account service level
Skill: `aws-networking`.

| Query | Quality |
|---|---|
| `PrivateLink endpoint service NLB acceptance required allowed principals cross-account` | Good: an Architecture Blog walk-through with the `--acceptance-required` flag; a CDK reference is incidental |
| `VPC Lattice resource gateway resource configuration share RAM overlapping CIDR` | Good: both the VPC and Lattice user guide versions of the resource-gateway page (same content, two URLs) |
| `choose between VPC peering Transit Gateway PrivateLink VPC Lattice multi-VPC connectivity` | Mixed: the whitepaper comparison table is useful but says Transit Gateway does not support security-group referencing, which newer pages contradict (see conflicts) |
| `Network Load Balancer ALB-type target group forward to Application Load Balancer PrivateLink` | Good: the NLB user guide page lists the limits (one ALB per target group, same VPC and account, IPv4 only, up to two NLBs) |

After an attempt, ask: "Here is my decision record for A to B and B to A. Argue the opposite choice using AWS's own limits, with URLs."

### Day 9: capstone and observability
Skill: `aws-investigation`, `aws-containers`.

| Query | Quality |
|---|---|
| `CloudWatch Logs Insights query ALB access logs 5xx by target` | Good: an AWS Cloud Operations blog with a ready query that splits load-balancer from application errors; the vended-logs page for ALB |
| `AWS Fault Injection Service ECS stop task experiment stop condition alarm` | Mixed: two blogs (Step Functions and EBS) rather than the FIS user guide; usable for the stop-condition concept. FIS is only an optional stretch here |
| `ECS deployment alarms rollback CloudWatch alarm deployment failure detection` | Mixed: the alarm page itself contains the contradiction recorded below (you can't set the bake-time value, versus rolling bake time) |

After an attempt, ask: "Here are my evidence, cause, fix and prevention for fault 2. Check each claim against the documents; which claim is unverified?" (the `aws-investigation` skill's closing check is to reread the claimed cause against every collected fact.)

### Day 10 (optional): Kubernetes, GitOps, metrics
Skill: none needed.

| Query | Quality |
|---|---|
| `Argo CD on Amazon EKS capability or GitOps sync drift` | Mixed: the EKS Argo CD capability page was good for concepts (it is EKS-managed; your lab runs locally); the second result was a Karpenter upgrade guide, off-topic |
| `Amazon Managed Service for Prometheus Grafana alert ECS metrics` | Good: the AWS ingest page for ECS through the OpenTelemetry collector |
| `Prometheus alerting rule Alertmanager Grafana dashboard ECS service CPU` | Mixed: AWS pages about connecting Alertmanager to Managed Grafana, not how to write the rule; for the rule itself use the Prometheus docs and [`k8s_docker_mastery`](../../k8s_docker_mastery/README.md) |

### Day 11 (optional): IaC, config, pipeline literacy
Skill: none needed.

| Query | Quality |
|---|---|
| `CodePipeline Bitbucket source connection CodeConnections pipeline structure stages actions` | Mixed: the results were CDK **v1** docs (old); the CodeStar-connection step (a one-time console handshake) is still useful |
| `AWS CDK synth CloudFormation template cdk diff compared to Terraform` | Weak: a Bedrock-agent CDK page and CDK v1 best practices; no CDK-versus-Terraform comparison. That comparison is yours to build in the lab |
| `AWS CodePipeline pipeline structure reference stages actions artifacts V2 pipeline type` | Good: the pipeline structure reference and concepts pages (stage, action, transition) |

## Judging conflicting AWS pages

When two pages disagree: read both, check the date or version, prefer the service documentation over a blog and the newer over the older,
decide **in the lab** if you can, and otherwise write "check". These are the real conflicts the briefs recorded, so you can practise on
them. Do not teach either side as settled where the brief says so.

| Topic | Page A | Page B | What this track does |
|---|---|---|---|
| Security-group referencing over Transit Gateway | [Whitepaper](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html): Transit Gateway "Not supported" | [Launch blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/) and [TGW guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html): supported, on both gateway and attachment | Newer service pages win; default is CIDR rules and referencing over TGW is a labelled experiment |
| ECS blue/green types and alarms | [Old containers blog](https://aws.amazon.com/blogs/containers/migrating-from-aws-codedeploy-to-amazon-ecs-for-blue-green-deployments/): native blue/green is all-at-once only; [alarms page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deployment-alarm-failure.html): alarms for rolling (`ECS`) controller | [Failure-detection page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deployment-failure-detection.html): both methods support rolling and blue/green; [how blue/green works](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/blue-green-deployment-how-it-works.html): alarms roll back | Newer docs win: linear and canary exist, alarm rollback is taught for BLUE_GREEN; circuit breaker with BLUE_GREEN stays **check** |
| Target-tracking evaluation granularity | [Target tracking overview](https://docs.aws.amazon.com/autoscaling/application/userguide/target-tracking-scaling-policy-overview.html): one-minute for all predefined metrics | [Faster scaling page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/target-tracking-faster-auto-scaling.html): the high-resolution types use 20-second metrics | The faster-scaling page for the high-resolution types, one minute for the rest |
| Does CloudFront VPC origin work cross-account and with IPv6 | [Knowledge-centre page](https://repost.aws/knowledge-center/cloudfront-vpc-origins): same account, no IPv6 | [Developer guide](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html) and [cross-account blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cross-account-support-for-amazon-cloudfront-virtual-private-cloud-vpc-origins/) | Same account, IPv4, only; dual-stack not taught as settled |
| Route-table quota for the CloudFront managed prefix list (weight 55) | [VPC page](https://docs.aws.amazon.com/vpc/latest/userguide/working-with-aws-managed-prefix-lists.html): 50 routes per route table by default | [Blog](https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/) (recorded in brief 06): default quota for non-propagated routes is 500 | Not used in a route table here (the lab uses a security-group rule: weight 55 against a default quota of 60); check Service Quotas first if you ever use it in a route table. The VPC page looks stale but that is unproven |
| Lattice resource-gateway DNS mode | [User guide](https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-gateway.html) and its [update page](https://docs.aws.amazon.com/vpc-lattice/latest/ug/update-resource-gateway.html): in-place update is documented (with constraints); the more specific page | [Networking blog](https://aws.amazon.com/blogs/networking-and-content-delivery/use-private-domain-name-targets-with-amazon-vpc-lattice/): immutable, switching means replacing the gateway | Prefer the user guide for the console and API; the lab chooses once and never changes it; expect replacement in Terraform until shown otherwise (**check**) |
| NLB with an ALB target: health-check settings | [Networking blog](https://aws.amazon.com/blogs/networking-and-content-delivery/application-load-balancer-type-target-group-for-network-load-balancer/): not editable | [NLB page](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/application-load-balancer-target.html) and [health-check page](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/target-group-health-checks.html): HTTP/HTTPS checks configurable | Set HTTP explicitly; treat the blog as stale |
| WAF label spelling | [Baseline rule groups](https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html): `core-rule-set` | [Whitepaper](https://docs.aws.amazon.com/whitepapers/latest/guidelines-for-implementing-aws-waf/testing-and-tuning.html): `core-ruleset` | Read the label from your own WAF log before writing the rule |
| WAF rule when `X-Forwarded-For` is absent | [IP-set page](https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront): `FallbackBehavior MATCH` covers absent headers | [Rate-limit page](https://repost.aws/knowledge-center/waf-rate-based-custom-key-not-blocking) and the [WAF developer guide](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-forwarded-ip-address.html): an absent header means the rule is not applied and fallback is not used; "missing headers don't trigger fallback behavior - only invalid header values do" | **Resolved** in favour of the developer guide (service documentation wins over a knowledge-centre answer). Still a good example: the IP-set page's wording is the odd one out. Confirm once with a request that has no header |
| Logs Insights concurrent queries | [Knowledge-centre](https://repost.aws/knowledge-center/cloudwatch-logs-query-errors): 30 | [Cloud Operations blog](https://aws.amazon.com/blogs/mt/aws-observability-icymi-jan-may-2026/): up to 100 | Newer: 100 |
| FIS network actions on Fargate | [Old blog](https://aws.amazon.com/blogs/containers/announcing-aws-fault-injection-simulator-new-features-for-amazon-ecs-workloads/): EC2 only | [FIS ECS task actions guide](https://docs.aws.amazon.com/fis/latest/userguide/ecs-task-actions.html) (see brief 09): works on Fargate with the ECS fault-injection endpoint enabled | Newer: user guide |
| Closing or removing a member account | [Knowledge-centre](https://repost.aws/knowledge-center/control-tower-account-quota-error): remove first, then close | `aws-iam` skill: closed accounts cannot be removed for about 90 days; [close page](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_close.html) says closing depends on mode | Never taught as quick; both pages linked on Day 0 |
| Service control policies and AssumeRole | [Knowledge-centre](https://repost.aws/knowledge-center/iam-assume-role-error): says SCPs do not restrict AssumeRole, then tells you to update the SCP | same page | Self-contradictory: teach neither claim, **check** |

Practice exercise: pick one row, open both pages, find the sentence, and write what you would test to decide it. That is the
skill this table is for.
