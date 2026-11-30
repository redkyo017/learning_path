# Checkpoint 1 answer key

Open only after the 40 minutes (the day file and the README do not link here on purpose). Marks are in brackets; a point is whole or zero unless it says otherwise. Total 100, pass 70.

## 1. Identity [8]

(a) The caller ARN from `aws sts get-caller-identity` ends in `:root` [2].
(b) It asks STS which account the profile really is and compares it with `ACCOUNT_A_ID` (or `_B_`) in `lab.env` [1 for the compare, 1 for "from STS, not from the file"]; on a mismatch it stops before any call that changes something, so a script cannot run in the wrong (for example the company) account [1].
(c) Three checks in this order, 1 mark each: 1. `aws sts get-caller-identity`: am I the principal and account I think. 2. The role's trust policy: does its Principal match my ARN or account. 3. My own policy allows `sts:AssumeRole` on exactly that role ARN (a condition such as `sts:ExternalId` that is not met is an acceptable third check).

## 2. ALB log [8]

(a) Line 1: both `elb_status_code` and `target_status_code` are 502, so the target returned it [2].
(b) The load balancer produced the error without a target response [1]; it cannot separate 502 from 504: the status code does [1].
(c) Any one: the load balancer could not open a connection to the target within 10 seconds; connected but no response before the idle timeout; a network ACL blocks the targets' replies on the ephemeral ports; a `Content-Length` larger than the body [2].
(d) `HTTPCode_ELB_502_Count` (load balancer) and `HTTPCode_Target_5XX_Count` (target) [1 each].

## 3. Scaling and deploys [8]

(a) The bottleneck is not CPU: connections, a downstream dependency, request concurrency [2]. Measure latency and request count per target during a load test and compare policies on the same load profile [2].
(b) The production rule sends exactly blue 100 and the others 0 [1]; the ECS service exists and is ACTIVE [1]; no deployment is pending or running [1]; `check-live-blue.sh` [1].

## 4. Certificates [8]

(a) `us-east-1` for the CloudFront certificate [1]; `ap-southeast-1` for the ALB certificate [1].
(b) The certificate is in use by an integrated service [1] and its validation CNAME is still in place [1].
(c) 2026-12-15 plus 198 days is **2027-07-01** [2]; renewal starts 45 days earlier, **2027-05-17** [2]. (Both dates were computed with a calendar script; if you wrote the right method but one wrong date, 1 mark each.)

## 5. Cache key and forwarded addresses [8]

(a) The cache policy keys no query string, so both requests share one cache key and one stored object [2]. Change the `/cache/*` cache policy to the `whitelist` query-string behaviour with `lang` as the one item, apply, and wait for the distribution to be Deployed before retesting [2].
(b) The client as CloudFront saw it is the second entry from the right, `198.51.100.4` [2]. Rule: skip the **one** entry the ALB appended (the CloudFront edge address, `203.0.113.200`, the last), and take the next one: CloudFront wrote that from the TCP peer, so it is the viewer address as CloudFront saw it [1]. Counting from the left is spoofable because CloudFront keeps whatever `X-Forwarded-For` the viewer sent and appends after it: the first entries are the client's own words, here `192.0.2.77` [1]. (Same rule as Day 4, exercise 3.)

## 6. The narrow WAF fix [10]

(a) Six points, 1 each: logging is on and you have records; override only that one rule to Count (the group stays on); read the real label from the log's `labels` field; add a rule with a **later** priority than the group (it runs after the label exists); the rule blocks the label **unless** a known-good attribute matches (a NOT statement: for example the exact path); test that the legitimate request passes and other requests still block, in the log, and only then enforce.
(b) The other rules in the group would stop protecting everything [2].
(c) An override whose rule name does not exist (typo, wrong case, a rule AWS removed) is silently ignored for a managed group, so the rule keeps its own action [1]; catch it by comparing your names with `DescribeManagedRuleGroup` (`waf-probe.sh names`) and by reading the log after the change [1].

## 7. WAF log lines [10]

(a) Count [1]: `rate-per-ip` appears under `counted` while the request is allowed [1].
(b) Line 2 [1]; rule `SizeRestrictions_BODY` [1] in the Core Rule Set (terminating rule `core-rule-set`, `AWSManagedRulesCommonRuleSet`) [1].
(c) `awswaf:managed:aws:core-rule-set:SizeRestrictions_Body` [1]; copy the spelling from a record's `labels` field, not from a page [2]. (The rule name has capital BODY; the label has `Body`.)
(d) A higher priority **number** than the group, so it runs after the group [2].

## 8. Rate rules and cost [8]

(a) `IP` (source IP) [1]: in a web ACL on CloudFront the source IP is the actual client address [1].
(b) Forwarded-IP aggregation on the `X-Forwarded-For` header [1]; the **first** address [1]; a request without the header is not evaluated by the rule at all, with no action and no fallback (fallback is only for an invalid header) [1]. (Accept "can be spoofed" as a bonus remark, no mark.)
(c) Through 2027-01-31: $5 + 3 x $1 = $8 a month, 8 / 730 x 10 = about **$0.11** [1 for the model, 1 for the figure]. From 2027-02-01: $0.01 per protected resource-hour, 10 hours = **$0.10**, and no charge for web ACLs, rules or groups [1].

## 9. The Day 6 move [8]

(a) edge `-var origin_mode=none` [1]; service `-var alb_internal=true -var ingress_mode=vpc_origin` [1]; edge `-var origin_mode=vpc_origin` [1].
(b) Exactly three valid reasons, 1 each: changing the ALB's scheme replaces it, so its DNS name and ARN change; the distribution's origin (a custom origin by name, or a VPC origin by ARN) still refers to the old one; AWS says to disassociate a VPC origin before editing it, and whether the provider does so is not documented, so the order does not rely on it. (The blue-100 guard is a separate precondition for the service step, not a reason for the edge to go first: no mark.)
(c) The day table says `alb_internal=false` and `ingress_mode=cloudfront_prefix_list`, so the plan puts the public ALB back (a second replacement) [2].

## 10. Security-group quota [6]

(a) 55 [1]; 60 [1].
(b) 110 [1]; `Client.RulesPerSecurityGroupLimitExceeded` [1].
(c) Any two: ask for a quota increase; open a single port; use the service-managed security-group option after the VPC origin exists [1 each].

## 11. Is it locked down? [10]

(a) Four findings, 1.5 each (round the total down): scheme `internet-facing` (first block); a `0.0.0.0/0` rule on port 80 (the `cidrs=0.0.0.0/0` field and the OPEN TO THE WORLD line, on the same rule line as the prefix list because EC2 groups one protocol and port into one rule); the origin entry is a custom origin with no VPC origin id (and "no VPC origin on the distribution"); the ALB name resolves to PUBLIC addresses.
(b) Exit 1 [1] with the wording REACHABLE (the ALB answered without CloudFront) [1].
(c) CloudTrail: look up `AuthorizeSecurityGroupIngress` on that group to see who and when [1]; remove the rule (it is not in the layer's code, so Terraform will not remove it) and say why it was needed [1].

## 12. Diagnosis [8]

Any four sensible checks in a sensible order, 2 each (a fifth is a bonus, no mark). Expected list: 1. Is the distribution `Deployed` and does its origin entry carry the VPC origin id (`edge-probe.sh status`). 2. Is the VPC origin `Deployed` (`lockdown.sh wait-origin` or `state`). 3. Does the ALB security group have the prefix-list rule on the listener's port (80 without a domain, 443 with one): a missing rule is a silent failure that shows as 504 (`lockdown.sh state`). 4. Does the ALB access log contain any line for those requests: empty means they never arrive (security group, VPC origin, ENI), lines with 5xx mean the targets. 5. Target health and ECS service state, the listener port and protocol against the origin protocol policy, and, with a custom network ACL, outbound TCP 1024-65535.

## Result bands

| Total | Meaning |
|---|---|
| 85 to 100 | Pass with margin. Do the +3 and +7 prompts as scheduled. |
| 70 to 84 | Pass. Redo the Predict-first section of every day where a question scored under 70%. |
| 50 to 69 | Not yet. Repeat the days of your weakest questions (map in the checkpoint file), retake those questions after a day, then go to Day 7. |
| under 50 | Repeat Days 2 to 6 exercises, not the labs, before Day 7. |
