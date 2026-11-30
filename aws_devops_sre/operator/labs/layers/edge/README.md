# edge layer

CloudFront distribution, ACM certificates, Route 53 records, CloudFront VPC origin and an optional CLOUDFRONT-scope WAF web ACL. Reads `../base` and `../service` state (local files); never reads xacct. Account A only: the default provider (`ap-southeast-1`) and `aws.use1` (us-east-1, same account, pinned) are the only providers.

```sh
cd aws_devops_sre/operator/labs
./tf.sh edge plan
./tf.sh edge apply -var origin_mode=none
```

`lab.env` holds PROFILE_A, ACCOUNT_A_ID and DOMAIN_NAME.

Run every command from `aws_devops_sre/operator/labs/` through `./tf.sh` (it checks the accounts, builds the identity variables from `lab.env`, applies the current day's settings from `labs/out/day`,
then `labs/out/edge.local.tfvars` if you made one, then any `-var` you pass). Do not run bare `terraform apply`. Do not create a `terraform.tfvars` here: `tf.sh` warns about it because Terraform would load it behind the script's back.
`tf.sh` looks up the public hosted zone for `DOMAIN_NAME` itself when one is set.

With `origin_mode = "none"` (the default) the service layer does not have to exist: its state is not read. A distribution deploy takes several minutes.

## Service settings each combination needs

`edge` reads the service layer, so the two must agree. Set these on the **service** layer: pass them as `-var` on every `./tf.sh service ...` call (or keep them in `labs/out/service.local.tfvars`; but `./up.sh` refuses `alb_internal`, `ingress_mode`, `origin_mode` and `cert_arn` in that file):

| `origin_mode` | domain | service `alb_internal` | service `ingress_mode` | service `cert_arn` | Origin leg |
|---|---|---|---|---|---|
| `none` | no | any (not read) | any | `""` | none (placeholder, requests fail) |
| `none` | yes | any (not read) | any | `cert_arn_regional` (after this layer's first apply) | none |
| `public_alb` | no | `false` | `cloudfront_prefix_list` | `""` | HTTP 80 to the ALB DNS name |
| `public_alb` | yes | `false` | `cloudfront_prefix_list` | `cert_arn_regional` | HTTPS 443 to `origin.<domain>` |
| `vpc_origin` | no | `true` | `vpc_origin` | `""` | HTTP 80 through a VPC origin |
| `vpc_origin` | yes | `true` | `vpc_origin` | `cert_arn_regional` | HTTPS 443 through a VPC origin |

The service default `ingress_mode = public` opens only `allow_cidrs`: with it, `public_alb` plans and applies cleanly but CloudFront gets 504s. The origin guard checks that the ALB is internal or internet-facing as the mode needs, that it is in VPC A, and that the service listener is HTTP:80 (no domain) or HTTPS:443 (domain). It does NOT check the ALB security group: use `cloudfront_prefix_list` or `vpc_origin`.

### Apply order

No domain:

1. edge `origin_mode = none` (works before service exists).
2. service with the settings above, then edge `public_alb` or `vpc_origin`.

With a domain (set `DOMAIN_NAME` in `lab.env`; `tf.sh` looks up the public zone and passes `domain_name` and `hosted_zone_id` to this layer):

1. edge `origin_mode = none`: creates both certificates and waits for ACM validation (minutes to hours, 72 h limit).
2. service with `cert_arn = <cert_arn_regional>` and the ingress settings above (the HTTPS listener needs the certificate first).
3. edge `public_alb` or `vpc_origin`. Do NOT add `DOMAIN_NAME` to `lab.env` while `origin_mode` is not `none`: the origin leg moves to HTTPS 443, the listener check fails, and the certificate service needs does not exist yet (a deadlock, not a wait). Go back to `none` first, then follow steps 1 to 3. To REMOVE a domain: edge `none` -> service with `cert_arn = ""` -> clear `DOMAIN_NAME` in `lab.env`.

Day 6 (public to private ALB; the order matters because the VPC origin must stop using the old ALB before it is replaced): edge `none` -> service with `alb_internal = true` and `ingress_mode = vpc_origin` (replaces the ALB; keep `cert_arn` as it was) -> edge `vpc_origin`. Do each step with `./tf.sh` and pass the `-var` values every time you call that layer on Day 6 (the day table would otherwise put the public ALB back).

### Teardown order

- No domain: edge `none` (or destroy edge) -> destroy service.
- With a domain: edge `origin_mode = none` -> destroy service (or apply it with `cert_arn = ""`) -> destroy edge. The service ALB listener holds the regional certificate, and ACM refuses to delete a certificate that is in use (the provider retries about 20 minutes, then fails); the VPC origin must go before the ALB. Neither "edge first" nor "service first" works in one step.

## Variables you will change in drills

| Variable | Default | Notes |
|---|---|---|
| `origin_mode` | `none` | `none`, `public_alb`, `vpc_origin`. The ALB must be internet-facing for `public_alb` and internal for `vpc_origin`; a mismatch is a plan-time error naming the fix. |
| `domain_name`, `hosted_zone_id` | `""`, `""` | Both or neither. The zone must be a public Route 53 zone you own. |
| `enable_waf` | `false` | Creates the web ACL, log group and logging configuration, and attaches the ACL by ARN. |
| `waf_mode` | `count` | `count`: every rule only counts. `block`: managed groups and the rate rule enforce. |
| `rate_limit` | `100` | Per source IP per 60 s window, minimum 10. |
| `exception_enabled`, `exception_path` | `false`, `/echo` | The Day 5 fix, see below. `exception_path` is one exact path. |

## What it builds

| Piece | No domain | With domain |
|---|---|---|
| Viewer certificate | default `*.cloudfront.net` (CloudFront forces minimum TLS to `TLSv1`) | ACM certificate for `domain_name` in us-east-1, SNI only, `TLSv1.2_2021` (an inference from the list of valid values: check the current supported-protocols page) |
| Origin leg | HTTP port 80 to the ALB DNS name | HTTPS port 443 to `origin.<domain_name>`, a CNAME to the ALB, covered by the regional certificate |
| Regional certificate | none | ACM certificate for `origin.<domain_name>` in `ap-southeast-1`: pass `cert_arn_regional` to the service layer `cert_arn` |
| DNS | none | alias A and AAAA to the distribution, ACM validation CNAMEs (keep them: ACM renews through them), `origin.<domain_name>` CNAME when `origin_mode != none` |

Why `origin.<domain_name>`: the certificate the origin returns must contain the origin domain name or the forwarded Host, and an `*.elb.amazonaws.com` name never matches an ACM public certificate; a self-signed certificate is rejected by CloudFront. Source: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html

`origin_mode = none` points the origin at `origin-not-configured.invalid`, a name reserved by RFC 2606 that never resolves. **A request through it fails (502 or 504).** That is the intended state of a distribution with no origin yet. Check: CloudFront is not known to resolve the origin name at create time; if the first apply rejects the name, use another reserved name.

## Behaviours

| Path | Cache policy | Origin request policy |
|---|---|---|
| default | managed `CachingDisabled` | managed `AllViewerExceptHostHeader` (CloudFront sets Host to the origin domain, the name on the ALB certificate) |
| `/cache/*` | custom `opslab-honour-origin-cache-control`: TTL from the origin `Cache-Control` (min 0, default 0, max 86400), keys no header, cookie or query string | same |

The managed `UseOriginCacheControlHeaders` policy was not used: it keys Host and all cookies, which fragments the cache and forwards the viewer Host (https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html). `/echo` reflects headers, so the default behaviour must not cache. Viewer protocol is `redirect-to-https` on both.

## WAF

Web ACL `opslab-edge`, scope `CLOUDFRONT`, default action allow. Rules, in order:

| Priority | Rule | count mode | block mode |
|---|---|---|---|
| 10 | `rate-per-ip` (aggregate by IP, 60 s window, `rate_limit`) | count | block |
| 20 | `AWSManagedRulesKnownBadInputsRuleSet` (20 rules) | every rule overridden to Count | each rule keeps its own action; 8 of the 20 are Count by default (ApacheMod_HTTP2, Java4Shell x4, Ruby2Shell x3) |
| 30 | `AWSManagedRulesCommonRuleSet` (700 WCU, 22 rules) | every rule overridden to Count | each rule keeps its own action (Block) |
| 40 | `size-body-outside-exception` (only with `exception_enabled`) | count | block |

Count mode keeps `override_action = none` on both groups and overrides each rule with `rule_action_override` Count. A group-level Count override is not recommended for testing (an earlier match can stop evaluation of the rest of the group and hide its labels; https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-rule-group-override-options.html). The rule-name lists are in `waf.tf` (`crs_rules`, `kbi_rules`), copied from https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html on 2026-11-29. The groups are unversioned: a rule AWS adds later enforces even in count mode until you add its name, and a removed or misspelled name is SILENTLY IGNORED by AWS WAF (https://docs.aws.amazon.com/waf/latest/APIReference/API_RuleActionOverride.html): that rule keeps its own action, usually Block, although the layer says count. Verify the names with `aws wafv2 describe-managed-rule-group --scope CLOUDFRONT --region us-east-1 --vendor-name AWS --name <group>` (read-only) or by checking per-rule metrics in count mode.

Every rule has `sampled_requests_enabled` and its own CloudWatch metric (`opslab-<rule>`). Logs go to log group `aws-waf-logs-opslab-edge` in us-east-1 with 1-day retention; authorization and cookie headers are redacted. AWS requires the log group name to start with `aws-waf-logs-` and the group to be in the same Region and account as the web ACL (https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html, read 2026-11-30); that page does not say what happens when either is wrong.

**Day 5 exception.** CRS rule `SizeRestrictions_BODY` blocks large request bodies. With `exception_enabled = true` that one rule is overridden to Count (the group stays on) and rule 40 blocks requests that carry its label `awswaf:managed:aws:core-rule-set:SizeRestrictions_Body` unless the path, after `NORMALIZE_PATH`, is exactly `exception_path` (`/echo/` and `/echo-x` are not exempt). SizeRestrictions_BODY is Count in BOTH modes when the exception is on. The rule name is upper-case `BODY`, the label is `Body`. An older AWS whitepaper spells the namespace `core-ruleset`; read the real label from a log record's `labels` field before trusting either. Pattern: https://repost.aws/knowledge-center/waf-upload-blocked-files

`IP` aggregation is correct here: in a CloudFront-associated web ACL the source IP is the client IP (https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront). Do not copy it to a regional ACL on the ALB behind CloudFront.

## Cost (read 2026-11-29)

| Item | Fact | Source |
|---|---|---|
| WAF through 2027-01-31 | web ACL $5/month, rule $1/month (a rule group counts as a rule), $0.60 per million requests, prorated hourly. This layer: 1 ACL + 3 rules = about $8/month (about $0.011/hour); with `exception_enabled` the ACL has 4 rules, about $9/month. The CLOUDFRONT-scope rate is not listed on the page: check. | https://aws.amazon.com/waf/pricing/ |
| WAF from 2027-02-01 | $0.01 per protected resource-hour (about $7.30/month), $0.60 per million requests; no charge for web ACLs, rules or WCU | https://aws.amazon.com/waf/pricing/ ; https://aws.amazon.com/blogs/security/introducing-aws-waf-simplified-pricing/ |
| WAF logs | CloudWatch Logs charges on top; 1-day retention | https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| VPC origin | no additional cost | https://docs.aws.amazon.com/whitepapers/latest/aws-best-practices-ddos-resiliency/protecting-your-origin-bp1-bp5.html |
| CloudFront requests and transfer, Route 53 hosted zone fee, ACM public certificates | not read in this pass: check before stating a figure | - |

Destroy `enable_waf` as soon as the Day 5 lab is done: it is the only hourly charge this layer adds.

## Delete order: a toggle and a full destroy differ

Terraform deletes a resource that has left the plan BEFORE it updates the resources that referenced it; on a full `destroy` it deletes dependents first. Two toggles hit the first case, so both resources carry `create_before_destroy = true` (it makes the delete wait for the distribution update, which itself waits for deployment):

- **`enable_waf` true -> false**: a web ACL cannot be deleted while a distribution uses it (WAFAssociatedItemException; the provider retries 5 minutes then errors). `aws_wafv2_web_acl.main` has `create_before_destroy`, so the distribution drops `web_acl_id` first.
- **`vpc_origin` -> `none` or `public_alb`**: `DeleteVpcOrigin` returns 409 `CannotDeleteEntityWhileInUse` while a distribution origin uses it and is not retried (https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_DeleteVpcOrigin.html). `aws_cloudfront_vpc_origin.alb` has `create_before_destroy` for the same reason.
- **Full `./tf.sh edge destroy`**: the distribution goes first anyway.

Both names are fixed (`opslab-edge`, `opslab-alb`). A REPLACEMENT under `create_before_destroy` would create a second resource with the same name and fail; nothing in the drills replaces them. Check, in your own plan, that no `-/+` appears on either.

Changing the ALB under a live VPC origin: AWS says to disassociate a VPC origin from every distribution before editing it. Whether the provider does that: check. The Day 6 order above avoids relying on it. A VPC origin takes up to 15 minutes to deploy and the distribution several; allow for it.

## Checks left open (do not teach as fact)

- Whether the provider needs an explicit CloudWatch Logs resource policy for the WAF log group (WAF is documented to create it itself; the account limit is 10 per Region).
- What the provider does when `hosted_zone_id` is a private zone; ACM cannot validate through one.

## Tests

`terraform init -backend=false && terraform test` runs `tests/contract.tftest.hcl` offline with mock providers and overridden state: three origin modes with and without a domain, no service state (empty outputs and no file) for `none` and for the guard, WAF off/count/block/exception in both modes, API-pattern assertions for the web ACL description and names, listener port/protocol checks, illegal variables and wrong-ALB preconditions. Tests cannot see destroy ordering; that rests on `create_before_destroy` and the reviewed `terraform graph`.
