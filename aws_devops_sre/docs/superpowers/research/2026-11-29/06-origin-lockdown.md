# Brief 06 - Origin lockdown with a CloudFront VPC origin (Day 6, `edge` layer part 3)

Researched 2026-11-29 through the AWS Knowledge MCP and the hashicorp/aws **6.74.0** provider schema. Skills retrieved: `cloudfront` (SKILL.md, references/protecting-your-origins.md), `route53` (SKILL.md). A fact is usable only with a URL; "check" = unresolved, never guess. Skill files have no page URL; rows that rest on one cite it plus the closest page.

## 1. Recommendations

| # | Recommendation | Source |
|---|---|---|
| R1 | For an ALB/NLB/EC2 origin, put it in a private subnet and use a **CloudFront VPC origin**, not a public subnet plus IP allow-lists. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html ; skill cloudfront/references/protecting-your-origins.md |
| R2 | The origin's security group must allow the CloudFront managed prefix list (or the service-managed SG): "missing this rule causes silent failures". | skill cloudfront/references/protecting-your-origins.md ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| R3 | Use the **managed prefix list**, never hand-maintained CIDRs, and prune stale CIDR rules. | skill cloudfront/references/protecting-your-origins.md ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/LocationsOfEdgeServers.html |
| R4 | Migrate a live public origin to a VPC origin without outage by testing through a staging distribution (continuous deployment), then promote, then make the subnet private. In the lab the ALB is replaced (scheme change), so use the Day 6 order from the plan, accepting a short outage. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html ; https://aws.amazon.com/blogs/networking-and-content-delivery/migrate-amazon-cloudfront-public-origins-to-private-vpc-origins/ |
| R5 | A protected CloudFront alone is not protection: a public ALB reachable directly bypasses cache, WAF and rate limits. Prove lockdown by testing the ALB directly from outside. | skill cloudfront/SKILL.md ("a content control only holds when the origin is also locked"); https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| R6 | Audit changes (`cloudfront:UpdateDistribution`, `ec2:AuthorizeSecurityGroupIngress`) with CloudTrail. | skill cloudfront/references/protecting-your-origins.md |

## 2. Real use cases

| Use case | Evidence | Source |
|---|---|---|
| Fargate nginx behind a public ALB moved to a private ALB behind a VPC origin | AWS blog walks through staging distribution, test, promote, remove public access. | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cloudfront-virtual-private-cloud-vpc-origins-shield-your-web-applications-from-public-internet/ |
| Centralized networking account owns the distribution; workload accounts own private ALBs | Cross-account VPC origins shared with RAM (not used in this track; Day 7+ context only). | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cross-account-support-for-amazon-cloudfront-virtual-private-cloud-vpc-origins/ |
| Public/hybrid origin that cannot be private | origin mTLS, or prefix list + secret header together. | skill cloudfront/references/protecting-your-origins.md ; https://docs.aws.amazon.com/whitepapers/latest/secure-content-delivery-amazon-cloudfront/custom-origin-with-cloudfront.html |
| Reduce public IPv4 cost | Internal IPv4 addresses are free; VPC origins route to private-subnet origins. | https://aws.amazon.com/cloudfront/faqs/ |

## 3. Mechanics and defaults

### 3.1 How a private ALB is reached without 0.0.0.0/0 (question settled)

| Fact | Source |
|---|---|
| CloudFront creates a **service-managed ENI** in your private subnet after the VPC origin is defined, and routes to the origin through it. The subnet needs **at least one free IPv4 address** (and one IPv6 for dual-stack); private addresses cost nothing. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| CloudFront also creates a service-managed security group named **`CloudFront-VPCOrigins-Service-SG`**; do not edit it, and do not create your own SG whose name starts with that string. | same |
| **ALB SG ingress, two options.** Option 1: allow the **CloudFront managed prefix list** `com.amazonaws.global.cloudfront.origin-facing` (IPv4 VPC origin; for dual-stack also `com.amazonaws.global.ipv6.cloudfront.origin-facing`); this can be done **before** the VPC origin exists. Option 2: allow the service-managed SG `CloudFront-VPCOrigins-Service-SG`; possible only **after** the VPC origin is created, and "more restrictive" because it limits traffic to your distributions. | same |
| Lab decision (plan ruling R4, not an AWS statement): use Option 1 because the service-managed SG id is not an output of the CloudFront resources; CDK docs confirm the id "is not provided by CloudFormation currently" and must be looked up by `describe-security-groups` with group-name `CloudFront-VPCOrigins-Service-SG`. | https://docs.aws.amazon.com/cdk/api/v2/docs/aws-cdk-lib.aws_cloudfront_origins-readme.html |
| The origin resource must be fully deployed and **Active** before it can be used; the origin must have a security group attached (an NLB must have one attached). | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| ALB's DNS name stays publicly resolvable but resolves to **private IPs** when scheme is internal (so `dig` from the internet shows 10.x and a connection attempt fails; the connect failure itself is inference). | https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html |
| Public-subnet fallback (not VPC origin): SG with the managed prefix list; "simpler but less secure" because the origin keeps a public IP; combine with a secret header checked at the ALB, since the list admits any CloudFront distribution. | skill cloudfront/references/protecting-your-origins.md ; https://docs.aws.amazon.com/whitepapers/latest/secure-content-delivery-amazon-cloudfront/custom-origin-with-cloudfront.html |

### 3.2 Does a VPC origin need an IGW? (question settled)

**Yes.** The VPC with the origin resources needs an internet gateway "to denote that the VPC can receive traffic from the internet. The internet gateway is not used for routing traffic to origins inside the subnet, and you don't need to update the routing policies." Also confirmed by the knowledge-centre prerequisite list ("Make sure that your VPC has an internet gateway"). Sources: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html ; https://repost.aws/knowledge-center/cloudfront-vpc-origins . Consequence for the lab (inference): VPC A already has the IGW for task public subnets (plan R6), so nothing to add; the private subnets keep no route to it.

### 3.3 Other prerequisites, restrictions, timing

| Fact | Source |
|---|---|
| Supported origin types: ALB, NLB, EC2 in private subnets. **Not**: Gateway Load Balancer; NLB with a TLS listener. NLB must have an SG. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| Not supported: gRPC; Lambda@Edge origin-request/response triggers; NACL inbound evaluation (**inbound NACL rules are not evaluated** for CloudFront -> origin traffic; **outbound NACL rules are evaluated** on the return path and must allow ephemeral TCP 1024-65535 to `0.0.0.0/0` or CloudFront origin-facing ranges). | same |
| ap-southeast-1 (Singapore) is a supported Region. | same |
| VPC origin status goes to **Deployed**; "can take up to 15 minutes", also after an update. | same |
| Needs the service-linked role `AWSServiceRoleForCloudFrontVPCOrigin`. | https://repost.aws/knowledge-center/cloudfront-vpc-origins |
| Origin protocol policy values: `http-only`, `match-viewer`, `https-only`; ports default 80/443; `ipv4` or `dualstack`. | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_VpcOriginEndpointConfig.html |
| Per-distribution VPC origin settings: keep-alive 1-300 s (default 5), read timeout 1-120 s (default 30), HTTP version `http1.1`/`http2` (default 1.1), `OwnerAccountId`. | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_VpcOriginConfig.html |
| Origin domain for the distribution's VPC origin: select the ALB (console). HTTP-only setup uses "internal DNS name or origin domain"; HTTPS needs a custom domain with an ACM cert as the origin domain. | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cross-account-support-for-amazon-cloudfront-virtual-private-cloud-vpc-origins/ |
| No additional cost for VPC origins. | https://docs.aws.amazon.com/whitepapers/latest/aws-best-practices-ddos-resiliency/protecting-your-origin-bp1-bp5.html |

### 3.4 HTTP-only origin for the no-domain variant (question settled)

CloudFront accepts `OriginProtocolPolicy = http-only` for a VPC origin (values above), so the no-domain variant is: viewer HTTPS with the default `*.cloudfront.net` certificate, CloudFront -> VPC origin over **HTTP port 80** to the internal ALB's DNS name, one ALB listener on 80. Why not HTTPS: the cert the origin returns must contain the origin domain name or the forwarded Host (https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html), and an ALB DNS name cannot match an ACM public cert; self-signed is rejected by CloudFront. Whether AWS describes the VPC-origin leg as encrypted-by-default is only a marketing sentence ("private, secure connection": https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html): do not claim it is TLS-encrypted.

### 3.5 Prefix-list weight on security-group rules (question settled)

| Fact | Source |
|---|---|
| The CloudFront managed prefix list **counts as 55 rules** in a security group; default 60 rules => 5 left. HTTP **and** HTTPS rules = 110 total; the IPv6 list adds another 55. Request a quota increase, or open only one port (preferably HTTPS) via origin protocol policy. | https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/ |
| VPC doc states the weight of the CloudFront managed list is 55; route tables: default 50 routes, so a quota increase is needed before adding it to a route table. CONFLICT (fix round 1): the blog cited at the row above now says the default quota for non-propagated routes per route table is 500 (quota ID L-93826ACB), so weight 55 fits without an increase. Both pages read; the VPC doc looks stale but unproven. Not used in this track (the lab uses the SG, not a route table): if a route-table use appears, check the Service Quotas value in the account first. https://docs.aws.amazon.com/vpc/latest/userguide/working-with-aws-managed-prefix-lists.html (50) vs https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/ (500) |
| Quota "inbound or outbound rules per security group" = 60, enforced separately for inbound/outbound and separately for IPv4/IPv6; security groups per network interface 5 (rules x groups <= 1,000). | https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html |
| Error when exceeded: `Client.RulesPerSecurityGroupLimitExceeded`; a referenced prefix list counts its max entries toward the quota. | https://repost.aws/knowledge-center/vpc-limit-exceeded-errors |
| Lab consequence (arithmetic on the rows above): with default quota one rule on **port 80** only (55 <= 60) fits, plus up to 5 other rules; a second rule (443) would need a quota increase. Do not also add a 0.0.0.0/0 rule to "test": it is exactly the anti-pattern. | derived |
| Prefix list id differs per Region (a blog screenshot shows `pl-31a34658` for Singapore: do not hard-code); look up by name with `aws ec2 describe-managed-prefix-lists` (read-only) or Terraform data `aws_ec2_managed_prefix_list` name = `com.amazonaws.global.cloudfront.origin-facing`. | https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/ ; schema 6.74.0 |

### 3.6 Delete order (question settled, with one unknown)

| Fact | Source |
|---|---|
| A distribution must be **disabled** before delete (`DistributionNotDisabled`); deleting is not recoverable. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/HowToDeleteDistribution.html ; https://docs.aws.amazon.com/aws-sdk-php/v3/api/api-cloudfront-2020-05-31.html |
| `DeleteVpcOrigin` returns **409 `CannotDeleteEntityWhileInUse`** when something still uses it; HTTP 202 on success; needs `If-Match` ETag. | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_DeleteVpcOrigin.html |
| To **edit** a VPC origin, first make sure it is not a default-origin of any behaviour, delete (disassociate) it from every distribution's Origins, update the VPC origin, wait for Deployed (up to 15 min), then re-associate. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| Cross-account shared VPC origin: disable distribution (consumer) -> unshare (owner) -> delete (owner). Existing traffic keeps working after unsharing. | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cross-account-support-for-amazon-cloudfront-virtual-private-cloud-vpc-origins/ |
| **Lab order** (plan R7): edge to `none` (distribution points at nothing private; VPC origin removed) -> service with `alb_internal = true` replaces the ALB -> edge to `vpc_origin`. Teardown: edge VPC origin removed from the distribution -> VPC origin deleted -> ALB. | derived from rows above |
| Whether an ALB can be deleted while a VPC origin that references its ARN still exists, and whether CloudFront blocks it: **check** (no page found). Terraform replaces the ALB with a new ARN, so `aws_cloudfront_vpc_origin` would need an in-place update that AWS says requires disassociating first: whether the provider handles this automatically: **check**; the plan order above avoids relying on it. | - |

## 4. Quotas and limits

| Quota | Default | Source |
|---|---|---|
| VPC origins per account | 25 (adjustable) | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html |
| Distributions associated with the same VPC origin | 50 | same |
| Staging distributions per account | 20 | same |
| Managed prefix list weight in SG | 55 (default SG rule quota 60) | see 3.5 |
| SG rules per group / SGs per ENI | 60 / 5 | https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html |
| VPC origin deploy time | up to 15 min | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| Cost of VPC origins | none extra | https://docs.aws.amazon.com/whitepapers/latest/aws-best-practices-ddos-resiliency/protecting-your-origin-bp1-bp5.html |

## 5. Failure modes -> evidence -> fix

| Symptom | Evidence | Cause and fix | Source |
|---|---|---|---|
| CloudFront 504 or silent failure, no origin logs | ALB access log empty; target health fine; `describe-security-groups` on ALB SG shows no prefix-list rule | Missing prefix list/service-SG ingress. Add the managed prefix list rule on the ALB SG (port 80 for the HTTP-only variant). | skill cloudfront/references/protecting-your-origins.md ; https://repost.aws/knowledge-center/cloudfront-troubleshoot-504-errors |
| `Client.RulesPerSecurityGroupLimitExceeded` when adding the rule | Error text; SG already has rules | Prefix list weighs 55. Remove other rules, use one port, or raise quota. | https://repost.aws/knowledge-center/vpc-limit-exceeded-errors ; https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/ |
| VPC origin stays "Deploying" | `aws cloudfront get-vpc-origin` (read-only) status | Wait (up to 15 min); check a free IPv4 in the subnet, ALB Active, IGW attached, supported type. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| VPC origin cannot be created for the VPC | create error (text: **check**) | VPC lacks an IGW, ALB not Active, or unsupported type (GLB, NLB with TLS). | same |
| `CannotDeleteEntityWhileInUse` on VPC origin | 409 | Still referenced by a distribution origin. Remove from the distribution first. | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_DeleteVpcOrigin.html |
| Edge works in staging, outage after ALB replacement | new ALB ARN/DNS, VPC origin still old ARN | Scheme change replaces the ALB: CloudFormation lists `Scheme` as "Update requires: Replacement". Follow the Day 6 order and re-point the VPC origin. | https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html |
| 502 after switching origin to HTTPS | `X-Cache: Error from cloudfront` | Origin cert does not contain the origin domain/forwarded Host; use http-only (no domain) or a custom domain with ACM. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html |
| Return traffic dropped with custom NACLs | outbound NACL lacks ephemeral ports | Allow outbound TCP 1024-65535; inbound NACL is not evaluated. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |
| "Locked down" ALB still answers from the internet | `curl http://<alb-dns>` returns 200 from outside | ALB still `internet-facing` or SG still has `0.0.0.0/0`. Check scheme and SG; internal ALB DNS resolves to private IPs. | https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html |

## 6. Practice (AWS drill, fit, cost)

| Drill | Fit and cost | Source |
|---|---|---|
| Knowledge-centre: use CloudFront VPC origins to secure apps in a private subnet (prerequisite checklist) | Matches Day 6 preflight; no extra cost for VPC origins | https://repost.aws/knowledge-center/cloudfront-vpc-origins |
| Blog: introducing VPC origins (public ALB -> private, with staging distribution) | Compare with the lab's replace-the-ALB order; reading 20 min | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cloudfront-virtual-private-cloud-vpc-origins-shield-your-web-applications-from-public-internet/ |
| Blog: migrate public origins to private VPC origins (strategies) | Design-defence material | https://aws.amazon.com/blogs/networking-and-content-delivery/migrate-amazon-cloudfront-public-origins-to-private-vpc-origins/ |
| Blog: limit access with the managed prefix list (weight 55, port choice) | Source for the SG-quota exercise | https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/ |
| Knowledge-centre: SG limit exceeded with prefix lists | Fault drill (prefix list + quota) | https://repost.aws/knowledge-center/vpc-limit-exceeded-errors |
| Workshop for VPC origins | search returned none: **check** | - |

## 7. Terraform notes (6.74.0 schema)

| Resource | Exact arguments | Notes |
|---|---|---|
| `aws_cloudfront_vpc_origin` | `vpc_origin_endpoint_config{arn, http_port, https_port, name, origin_protocol_policy}` (all REQ; list, **min 0** items in schema but the API requires it) + nested `origin_ssl_protocols{items (set of string), quantity}`; `tags`; `timeouts{create,update,delete}`; computed `arn`, `etag`, `id` | `arn` is the ALB ARN. No `ip_address_type` argument in 6.74.0 although the API has `IpAddressType`. Set `timeouts` generously (deploy up to 15 min). `origin_protocol_policy = "http-only"` for the no-domain variant. |
| `aws_cloudfront_distribution` origin | `origin{domain_name, origin_id, vpc_origin_config{vpc_origin_id (REQ), origin_keepalive_timeout, origin_read_timeout, owner_account_id}}` | `custom_origin_config` and `vpc_origin_config` are separate blocks: use only one per origin. No `origin_http_version` in 6.74.0. `domain_name` = the ALB's DNS name (page: select the ALB; for HTTPS a custom domain). |
| `aws_lb` | `internal` (bool), `subnets`, `security_groups`, `ip_address_type`, `load_balancer_type`, `idle_timeout`, `client_keep_alive`, `enable_deletion_protection`, `xff_header_processing_mode`, `preserve_host_header`, `desync_mitigation_mode`, `enable_xff_client_port` | AWS says changing scheme is a replacement (CFN `Scheme`: "Update requires: Replacement"; page read in fix round 1, same fact as brief 02 U1). The same CFN page's `Name` note: "If you specify a name, you cannot perform updates that require replacement of this resource, but you can perform other updates. To replace the resource, specify a new name." That is CloudFormation behaviour; for Terraform a fixed `name` matters because the new ALB cannot be created with the old name while the old one still exists (create-before-destroy would collide; destroy-then-create works), but this is inference. Whether the provider marks `internal` ForceNew and how a fixed `name` behaves on replace: **check** with `terraform plan` (the plan-reading exercise). https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html |
| `aws_vpc_security_group_ingress_rule` | REQ `security_group_id`, `ip_protocol`; opt `from_port`, `to_port`, `prefix_list_id`, `cidr_ipv4`, `cidr_ipv6`, `referenced_security_group_id`, `description`, `tags` | One rule with `prefix_list_id` + port 80. A prefix-list rule is a single rule resource but weighs 55 in the quota. Remove the old `cidr_ipv4 = "0.0.0.0/0"` rule resource in the same apply (order inside `service` layer: check plan). |
| data `aws_ec2_managed_prefix_list` | opt `name`, `id`, `region`, `filter`; computed `entries`, `max_entries`, `arn`, `address_family`, `owner_id` | `name = "com.amazonaws.global.cloudfront.origin-facing"`. The data source is read in `service` or `edge` layer, per plan R4 (the SG rule lives with the ALB: check which layer owns it to avoid a cycle). |
| `aws_ec2_managed_prefix_lists` / `aws_prefix_list` | present in schema | argument lists not dumped: check |

## 8. Conflicts and unknowns

| Item | Detail | Sources |
|---|---|---|
| **IPv6 support** | Developer-guide page lists dual-stack VPC origins with `com.amazonaws.global.ipv6.cloudfront.origin-facing`; knowledge-centre article says "VPC origins doesn't support IPv6 addresses". Page is the primary doc; both read 2026-11-29. Lab uses IPv4 only, so no effect; do not teach dual-stack as settled. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html vs https://repost.aws/knowledge-center/cloudfront-vpc-origins |
| **Account of the VPC** | KC says the VPC must be in the same account as the distribution; the blog (2025-10/11) and page describe cross-account VPC origins via RAM. Same-account is all this track needs until Day 7+. | KC above vs https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cross-account-support-for-amazon-cloudfront-virtual-private-cloud-vpc-origins/ |
| **NACLs** | KC says "include an inbound and outbound rule in your NACL"; the developer-guide page says inbound NACL rules are **not evaluated**, only outbound ephemeral. Default NACL allows both; lab does not edit NACLs. | KC vs developer-guide page |
| **SG rules quota** | Blog: "default 60" and "counts as 55"; VPC quota page: 60 per direction and separately for IPv4/IPv6 (so the IPv6 prefix list weighs against the IPv6 quota?): not stated, **check** before teaching dual-stack. | https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html |
| ALB scheme change replacement | Proven for CloudFormation (`Scheme` Update requires: Replacement). For the Terraform provider: **check** with `plan` (this is the point of the Day 6 "read the plan first" exercise). | CFN page above |
| Delete ALB while VPC origin references it | **check** | - |
| VPC origin creation error text without IGW | **check** | - |
| Spec statement "private subnets in A hold only ALB/NLB/endpoint ENIs" + VPC origin ENI | The VPC origin ENI also lands in the private subnets (service-managed): consistent, but note it needs a free IP. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html |

## 9. Query log

| Query | Used |
|---|---|
| retrieve_skill cloudfront protecting-your-origins; route53 | yes |
| VPC origins page (read in full) | prerequisites, SGs, IGW, NACL, regions |
| managed prefix list weight / SG quota | blog, VPC prefix-list page, VPC quotas page, KC limit exceeded |
| delete VPC origin; DeleteVpcOrigin | API page read; cross-account blog considerations |
| VPC origin API objects | API_VpcOriginEndpointConfig, API_VpcOriginConfig |
| ALB scheme replacement | CFN LoadBalancer page (read) |
| 504/VPC origin SG troubleshooting; CDK service SG note | KC + CDK README |
| VPC origin pricing | DDoS whitepaper, FAQ, KC |
| CloudFront quotas | quotas page |
| workshop search | none found |
| Schema dump | scratchpad `schema-c` (6.74.0) |

## 10. Additions from Task 14 (read through the AWS Knowledge MCP, 2026-11-29)

| Fact | Source |
|---|---|
| `GetVpcOrigin` response has `VpcOrigin.Status`, `VpcOriginEndpointConfig` (`HTTPPort`, `HTTPSPort`, `OriginProtocolPolicy`, `IpAddressType`); errors `EntityNotFound`, `AccessDenied`. Used by `labs/day06/lockdown.sh wait-origin` and `state`. The status string for "ready" is `Deployed` per the VPC origins page; the helper compares with `Deployed`. | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_GetVpcOrigin.html |
| WAF runs before cache behaviours and Functions (relevant when the WAF is on during the move). | https://aws.amazon.com/blogs/networking-and-content-delivery/charting-the-life-of-an-amazon-cloudfront-request/ |
| Still **check**: ALB creation/replacement time; CloudFront distribution update upper bound; the error text without an IGW; whether an ALB can be deleted while a VPC origin references it. The Day 6 text says so. | - |
