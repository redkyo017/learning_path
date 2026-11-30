# Brief 05 - AWS WAF (Day 5, `edge` layer part 2)

Researched 2026-11-29 through the AWS Knowledge MCP and the hashicorp/aws **6.74.0** provider schema. Skills retrieved: `waf` (SKILL.md, references/setting-up-logging-and-request-sampling.md, references/adding-managed-rules-and-tuning-with-count-mode.md, references/adding-rate-based-rules.md), `cloudfront` (SKILL.md). A fact is usable only with a URL; "check" = unresolved, never guess. Skill files have no page URL of their own; rows that rest on one cite it plus the nearest page.

## 1. Recommendations

| # | Recommendation | Source |
|---|---|---|
| R1 | Turn logging and request sampling on **before** any rule; confirm records arrive before enabling rules, otherwise Count-mode tuning has nothing to read. | skill waf/references/setting-up-logging-and-request-sampling.md ; https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| R2 | Add managed rule groups in **Count first**, review matches over a representative period, then enforce. Test and tune in staging, then count mode on production traffic. | https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-testing.html ; skill waf/references/adding-managed-rules-and-tuning-with-count-mode.md |
| R3 | Fix a false positive by overriding **only the offending rule** to Count (`rule_action_override`) and keep the group's `override_action = none`; or set that rule to Count and add a label-match exception rule after the group. Never disable the whole group. | https://docs.aws.amazon.com/waf/latest/APIReference/API_OverrideAction.html ; https://repost.aws/knowledge-center/waf-explicit-allow-file-uploads |
| R4 | Start from a small baseline: Core Rule Set (AWSManagedRulesCommonRuleSet, 700 WCU) plus one or two targeted groups; match groups to the workload. | https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html ; skill waf/references/adding-managed-rules-and-tuning-with-count-mode.md |
| R5 | Rate-based rules: measure first, run in Count, set limit = acceptable req/s x window, scope them down; use fewer rules with custom keys rather than one per path. | skill waf/references/adding-rate-based-rules.md ; https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-high-level-settings.html |
| R6 | Redact `authorization` and `cookie` in logs and encrypt the log destination (CloudWatch Logs, S3 or Firehose). | skill waf/references/setting-up-logging-and-request-sampling.md |
| R7 | Confirm the web ACL is actually associated and its default action matches intent (an unassociated web ACL filters nothing). When updating via CLI, preserve the existing default action from `get-web-acl`. | skill waf/SKILL.md (Security considerations) |

## 2. Real use cases

| Use case | Evidence | Source |
|---|---|---|
| File uploads blocked by CRS `SizeRestrictions_BODY` (8 KB) | KC: set that rule to Count, add a rule using its label AND a body-size condition (e.g. > 20 KB) to Block, so uploads under the real limit pass and other CRS rules stay active. | https://repost.aws/knowledge-center/waf-upload-blocked-files |
| Legitimate XSS-looking cookie blocked by CRS | Whitepaper example: CRS in Count, custom rules after it keyed on the label allow the known cookie pattern and block the same pattern in the URI path. | https://docs.aws.amazon.com/whitepapers/latest/guidelines-for-implementing-aws-waf/testing-and-tuning.html |
| HTTP flood on a path | Rate-based rule scoped to the path; AWS recommends specific rules at higher priority (lower number), then a blanket rule. | https://aws.amazon.com/blogs/security/three-most-important-aws-waf-rate-based-rules/ |
| Evidence-driven rollout | Logs record `action` and, for count-overridden rules, `overriddenAction`; labels field holds the first 100 labels. | https://docs.aws.amazon.com/waf/latest/developerguide/logging-fields.html |

## 3. Mechanics and defaults

### 3.1 Scope, Region and association (settled)

| Fact | Source |
|---|---|
| A CloudFront web ACL has scope `CLOUDFRONT` and **must be created and called in us-east-1** (CLI: `--scope=CLOUDFRONT --region=us-east-1`). Scope is fixed at creation. | https://docs.aws.amazon.com/waf/latest/APIReference/API_DisassociateWebACL.html (and delete_web_acl page) ; skill waf/SKILL.md ; https://docs.aws.amazon.com/boto3/latest/reference/services/wafv2/client/delete_web_acl.html |
| Associating with CloudFront is done on the distribution (`UpdateDistribution` with the web ACL id); `DisassociateWebACL` is not used for CloudFront: pass an **empty web ACL ID** to `UpdateDistribution`. | https://docs.aws.amazon.com/waf/latest/APIReference/API_DisassociateWebACL.html |
| Before deleting a web ACL, disassociate it from all resources; list CloudFront users with `ListDistributionsByWebACLId`. => Delete order: distribution `web_acl_id` cleared (or distribution gone) -> web ACL. | https://docs.aws.amazon.com/boto3/latest/reference/services/wafv2/client/delete_web_acl.html |
| Standard distribution: one web ACL per distribution. | https://docs.aws.amazon.com/waf/latest/developerguide/cloudfront-features.html |
| A CloudFront flat-rate plan forbids removing the web ACL association (switch back to pay-as-you-go first). The lab uses pay-as-you-go. | https://docs.aws.amazon.com/waf/latest/developerguide/cloudfront-features.html |
| Rule/config changes propagate in seconds to minutes; you may briefly see old and new actions in different places. | https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-testing.html |
| CloudFront default request-body inspection limit **16 KB** (raisable to 64 KB); ALB default 8 KB. CRS body rules use `Continue` for oversize. | https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html |

### 3.2 Logging destination for a CLOUDFRONT-scope web ACL (settled)

| Fact | Source |
|---|---|
| Destination types: CloudWatch Logs log group, S3 bucket, Firehose stream. **One destination per web ACL.** | https://docs.aws.amazon.com/aws-sdk-php/v3/api/api-wafv2-2019-07-29.html (LoggingConfiguration) ; https://repost.aws/knowledge-center/waf-turn-on-logging |
| Name must start with **`aws-waf-logs-`** (log group, bucket or stream); without it logs silently never arrive. | https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html ; skill waf/references/setting-up-logging-and-request-sampling.md |
| Log group must be in the **same account and Region as the web ACL**; for a global (CloudFront) web ACL the log group must be in **us-east-1**. | https://repost.aws/knowledge-center/waf-turn-on-logging ; https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| Log stream name format `Region_web-acl-name_log-stream-number` (e.g. `us-east-1_TestWebACL_0`). | https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| `PutLoggingConfiguration` makes WAF create the needed access itself: a **resource policy on the log group** (CloudWatch), a bucket policy (S3) or a service-linked role (Firehose). Caller needs `wafv2:PutLoggingConfiguration`, `logs:CreateLogDelivery`, `logs:PutResourcePolicy`, `logs:DescribeResourcePolicies`, `logs:DescribeLogGroups`. | https://docs.aws.amazon.com/aws-sdk-php/v3/api/api-wafv2-2019-07-29.html ; https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| An account may hold at most **10 CloudWatch Logs resource policies per Region**; hitting it blocks new log-delivery policies (relevant if other services already used them in us-east-1). | https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-logs-resourcepolicy.html |
| WAF logging is billed in addition to WAF; log-group throughput is shared per Region (PutLogEvents quota). | https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| Lab constraint "retention 1 day" => `retention_in_days = 1` on the us-east-1 log group. Whether 1 is an accepted value for the provider: schema says number only; check at validate time. | schema 6.74.0 |
| ARN to pass: documented format `arn:aws:logs:Region:account-id:log-group:aws-waf-logs-suffix` (no trailing `:*`). Whether the provider's `aws_cloudwatch_log_group.arn` carries `:*` in 6.74.0: check (not on a page). | https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |

Useful log fields: `action`, `terminatingRuleId`, `terminatingRuleType`, `ruleGroupList[].ruleGroupId`/`terminatingRule`/`excludedRules`, `nonTerminatingMatchingRules`, `labels`, `httpSourceName` (`CF` for CloudFront), `httpSourceId` (distribution id), `clientIp`, `country`, `ja3Fingerprint`/`ja4Fingerprint` (CloudFront supported), `httpRequest.uri`. A rule overridden to Count appears as `action` + `overriddenAction` pairs, not in `excludedRules`. Source: https://docs.aws.amazon.com/waf/latest/developerguide/logging-fields.html (page read in part; remaining fields: check before quoting).

### 3.3 Labels (settled, with a conflict)

| Fact | Source |
|---|---|
| Label syntax: managed groups `awswaf:managed:<vendor>:<rule group name>:<custom namespace>:...:<label name>`; your own `awswaf:<account id>:<webacl or rulegroup>:<name>:<ns>:...:<label>`. Case-sensitive; <=128 chars per component; <=5 namespaces; reserved words (`awswaf`, `aws`, `waf`, `rulegroup`, `webacl`, `regexpatternset`, `ipset`, `managed`) cannot be used in custom labels. | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-label-requirements.html |
| CRS (`AWSManagedRulesCommonRuleSet`, WCU 700) labels: `awswaf:managed:aws:core-rule-set:SizeRestrictions_Body`, `...:CrossSiteScripting_Body`, `...:CrossSiteScripting_Cookie`, `...:CrossSiteScripting_QueryArguments`, `...:CrossSiteScripting_URIPath`, `...:NoUserAgent_Header`, `...:BadBots_Header`, `...:GenericLFI_Body`, `...:EC2MetaDataSSRF_Body`. Note the **rule name** is upper-case (`SizeRestrictions_BODY`) while the **label** is `SizeRestrictions_Body`. | https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html |
| Label match statement: `Scope = LABEL` matches the exact fully qualified label; `Scope = NAMESPACE` matches by prefix (e.g. `awswaf:managed:aws:managed-rule-set:header:`); a bare key like `header:encoding:utf8` is resolved to the web ACL's own context. A managed-group label always needs the full `awswaf:managed:...` key. | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-label-match-examples.html |
| Labels from a managed group are available only to rules that run **after** the group (higher priority number) in the same web ACL; the labels remain for the rest of that request's evaluation. | https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html ; https://docs.aws.amazon.com/whitepapers/latest/guidelines-for-implementing-aws-waf/testing-and-tuning.html |
| A rule overridden to Count still adds its labels, so a downstream label rule still sees it. | skill waf/references/adding-managed-rules-and-tuning-with-count-mode.md |
| `OverrideAction`: `None` = do not override the rule-group evaluation result (usual). `Count` overrides the group's evaluation RESULT to count only; per the page it "does not affect how the rules in the rule group are evaluated" (labels are still added, per-rule actions still evaluated). For per-rule Count, "do not use this and instead use the rule action override option, with `Count` action". Only valid on rule-group reference and managed rule group statements. (INFERENCE, not stated by the page: that group-level Count would cancel per-rule overrides; an earlier draft said so and it was removed in fix round 1.) | https://docs.aws.amazon.com/waf/latest/APIReference/API_OverrideAction.html |

### 3.4 Rate-based rules

| Fact | Source |
|---|---|
| Evaluation window 60, 120, 300 (default) or 600 s; minimum limit 10 (range 10 - 2,000,000,000); limit applies **per aggregation instance**. | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-high-level-settings.html ; https://repost.aws/knowledge-center/waf-rate-based-custom-key-not-blocking |
| WAF re-evaluates about every 10 s; typical delay under 30 s, up to minutes in worst case; limits are approximate, not exact. Changing rate settings resets counts and can pause limiting up to a minute. | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-caveats.html ; https://repost.aws/knowledge-center/waf-rate-based-rule-not-blocking |
| Cost: 2 WCU base + 30 per custom aggregation key + scope-down statement WCUs. Cannot be nested. Any action except Allow. | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based.html |
| `CONSTANT` aggregation requires a scope-down; custom keys up to 5; per-ACL cap on rate-based rules "roughly ten" (skill text, not confirmed on a page: check before quoting a number). | skill waf/references/adding-rate-based-rules.md |
| Max 10,000 IPs rate-limited per rule instance (highest rates kept). | https://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/WAFV2/Types/RateBasedStatementManagedKeysIPSet.html |
| RESOLVED in fix round 1. For a CLOUDFRONT-scope web ACL, use IP aggregation (source IP): "Because CloudFront is the first point of contact, the source IP address in a CloudFront-associated web ACL is the actual client IP address. You don't need to configure X-Forwarded-For inspection for these rules." For a REGIONAL ACL on the ALB behind CloudFront, WAF sees the CloudFront edge IP, so client-IP rules there need `ForwardedIPConfig` on `X-Forwarded-For` (HeaderName X-Forwarded-For; Position FIRST for IP-set rules; rate-based rules always use the first XFF address; XFF can be spoofed). Do NOT use `FORWARDED_IP` in a CloudFront-scope rate rule with no XFF from a trusted proxy: "Don't use FORWARDED_IP when there's no proxy in front ... the header is absent and AWS WAF exempts the requests from the rule"; with the header missing for forwarded-IP keys WAF does not apply the rule, and FallbackBehavior MATCH/NO_MATCH only applies when the header exists but is malformed (rate-limit KC). CONFLICT, not resolved: the waf-ipset KC says for IP-set rules "FallbackBehavior: MATCH if you want AWS WAF to treat the request as matching the rule when the header is absent or malformed" and for rate rules "set FallbackBehavior to MATCH to count requests toward the rate limit when the header is absent"; the rate-limit KC says absent header = rule not applied and fallback only for a malformed value. Decide in a lab with a request that has no XFF; do not teach either as settled. The skill's "FORWARDED_IP behind a CDN" advice applies to the ALB-attached ACL case only. | https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront ; https://repost.aws/knowledge-center/waf-rate-based-custom-key-not-blocking ; https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-forwarded-ip-address.html (linked from the KC, not read) ; skill waf/references/adding-rate-based-rules.md |
| In Block mode a rate rule is a prerequisite for Shield Advanced cost protection on CloudFront/ALB (not used here). | skill waf/references/adding-rate-based-rules.md |

## 4. Quotas, capacity and price

| Item | Value | Source |
|---|---|---|
| Web ACL capacity | hard max **5,000 WCU** (not raisable per skill); basic price covers up to 1,500; CRS = 700, Admin protection = 100 | skill waf/references/adding-managed-rules-and-tuning-with-count-mode.md ; https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html |
| Pricing **through 2027-01-31** | web ACL $5/month, rule $1/month (also $1 per rule group added), $0.60 per 1M requests; +$0.20 per 1M requests per extra 500 WCU beyond 1,500; +$0.30 per 1M per extra 16 KB body analysed; prorated hourly. Page says "pricing may vary across AWS Regions": the **CLOUDFRONT-scope rate is not listed: check** before stating it. | https://aws.amazon.com/waf/pricing/ |
| Pricing **from 2027-02-01** | protected resource $0.01/hour ($7.30/month), base request $0.60/1M, premium request +$5.00/1M; **no charge for web ACLs, rules, rule groups, WCU, body inspection, CAPTCHA or Challenge**; up to 2,500 WCU per ACL included (raisable via Service Quotas); 500 MB logging per 1M requests included | https://aws.amazon.com/waf/pricing/ ; https://aws.amazon.com/blogs/security/introducing-aws-waf-simplified-pricing/ |
| Worked estimate for the lab (design inference from the rows above, today's pricing): 1 ACL $5 + CRS group $1 + 1 custom rate rule $1 + 1 label rule $1 = about $8/month = about $0.011/hour, plus $0.60 per million requests; a 3-hour lab is cents. After 2027-02-01: $0.01/hour for the one protected distribution. | derived from https://aws.amazon.com/waf/pricing/ |
| Logs | CloudWatch Logs charges apply on top; 1-day retention | https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| WAF quotas page (read in full, fix round 2): per account per Region 100 protection packs (web ACLs), 100 rule groups, 100 IP sets, 10 regex pattern sets, 100,000 requests/s per web ACL, 100 ALB associations per web ACL; fixed: 5,000 WCU per web ACL and per rule group, 50 reference statements per web ACL (rule group, IP set, regex set references) and per rule group, 10 rate-based rules per web ACL (4 per rule group), minimum rate limit 10, 10,000 IPs per IP set, 10,000 unique IPs rate-limited per rate rule, body inspection max 64 KB (default 8 KB ALB, 16 KB CloudFront). Check closed. | https://docs.aws.amazon.com/waf/latest/developerguide/limits.html | 100 web ACLs/Region |

## 5. Failure modes -> evidence -> fix

| Symptom | Evidence | Cause and fix | Source |
|---|---|---|---|
| No WAF logs at all | log group absent in us-east-1; name lacks prefix; logging config missing | Create `aws-waf-logs-*` group in us-east-1 for CLOUDFRONT scope; put logging configuration. | https://repost.aws/knowledge-center/waf-turn-on-logging |
| Logging attach fails, "resource policy" error | CloudTrail/`describe-resource-policies` shows 10 policies | Delete or consolidate old policies (limit 10 per Region). | https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-logs-resourcepolicy.html |
| Legit request blocked after enabling CRS | 403 at CloudFront with WAF block; log `terminatingRuleId` = `SizeRestrictions_BODY` (or similar) | Override that single rule to Count (`override_action none`, `rule_action_override`), or exceptions via label; keep group on. | https://repost.aws/knowledge-center/waf-upload-blocked-files |
| Per-rule override "does nothing" (skill claim) | group `override_action` is `count` | Skill says set `override_action` to `none` and use rule action override. The AWS page (https://docs.aws.amazon.com/waf/latest/APIReference/API_OverrideAction.html) only says group-level Count changes the group's result and does not change how its rules are evaluated, and tells you to use rule action override for per-rule Count; it does NOT say per-rule overrides are cancelled, so verify live before teaching it as the cause. | skill waf/references/adding-managed-rules-and-tuning-with-count-mode.md |
| Label exception rule never matches | label in log is `...core-rule-set:...` but rule key has another spelling/case; or rule priority is before the group | Copy the label from the log's `labels` field; put exception rule at a higher priority number than the group. | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-label-requirements.html |
| Rate rule does not fire at the threshold | log shows requests above limit | Limits are approximate; evaluated about every 10 s; scope-down casing; per-instance limit; shorten window or lower limit. | https://repost.aws/knowledge-center/waf-rate-based-rule-not-blocking |
| Changed rule still shows old behaviour | seconds to minutes after update | Propagation delay; retest after a few minutes. | https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-testing.html |
| `terraform destroy` fails deleting web ACL | WAF association exception | Clear `web_acl_id` on the distribution first (or let the distribution go first). | https://docs.aws.amazon.com/boto3/latest/reference/services/wafv2/client/delete_web_acl.html |
| Web ACL cap reached | error at 5,000 WCU | Trim rules; 1,500 is only a pricing threshold. | skill waf/references/adding-managed-rules-and-tuning-with-count-mode.md |

## 6. Practice (AWS drill, fit, cost)

| Drill | Fit and cost | Source |
|---|---|---|
| Knowledge-centre: why WAF blocks a legitimate upload (SizeRestrictions_BODY, label exception) | Direct match for the Day 5 false-positive exercise; cost = WAF hours only | https://repost.aws/knowledge-center/waf-upload-blocked-files |
| Knowledge-centre: explicitly allow uploads without excluding the rule | Alternative exercise | https://repost.aws/knowledge-center/waf-explicit-allow-file-uploads |
| Knowledge-centre: turn on WAF logging to CloudWatch/S3/Firehose | Setup drill | https://repost.aws/knowledge-center/waf-turn-on-logging |
| Whitepaper: "Testing and tuning" (count mode, label exceptions, 3 worked examples) | 30 min reading | https://docs.aws.amazon.com/whitepapers/latest/guidelines-for-implementing-aws-waf/testing-and-tuning.html |
| Security blog: three most important rate-based rules (Athena over logs to choose limits) | Reading; Athena part optional (needs S3 logs, extra cost) | https://aws.amazon.com/blogs/security/three-most-important-aws-waf-rate-based-rules/ |
| AWS WAF workshop | MCP returned no workshop page, only "Immersion Days": https://aws.amazon.com/waf/resources/ . Named workshop URL: check | check |

## 7. Terraform notes (6.74.0 schema)

| Resource | Exact arguments | Notes |
|---|---|---|
| `aws_wafv2_web_acl` | REQ `scope` ("CLOUDFRONT"/"REGIONAL"), `default_action{allow{} \| block{}}` (min 1), `visibility_config{cloudwatch_metrics_enabled, metric_name, sampled_requests_enabled}` (all REQ). Opt `name`, `name_prefix`, `description`, `custom_response_body{key,content,content_type}`, `association_config{request_body{cloudfront{default_size_inspection_limit}}}`, `captcha_config`, `challenge_config`, `token_domains`, `rule_json`, `region`, `tags`. Computed `arn`, `id`, `capacity`, `lock_token`. | Use `provider = aws.use1`. Name is not changeable after creation (AWS page). Web ACL attaches via distribution `web_acl_id`, not a separate association (the schema's `aws_wafv2_web_acl_association` has `resource_arn` + `web_acl_arn` and is documented for regional resources: confirming it rejects CloudFront is **check**). |
| `rule{}` (set) | REQ `name`, `priority`, `statement`, `visibility_config`; opt `action{allow\|block\|count\|captcha\|challenge}`, `override_action{count{} \| none{}}`, `rule_label{name}`, `captcha_config`, `challenge_config` | Rule groups use `override_action`; plain rules use `action`. Count action = `action { count {} }`. |
| `managed_rule_group_statement` | REQ `name`, `vendor_name`; opt `version`, `managed_rule_group_configs`, `scope_down_statement`, `rule_action_override{name, action_to_use{count{} \| allow \| block \| captcha \| challenge}}` (max 100) | CRS: `vendor_name = "AWS"`, `name = "AWSManagedRulesCommonRuleSet"` (https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html). Override name uses the **rule name** (`SizeRestrictions_BODY`) not the label spelling. |
| `rate_based_statement` | REQ `limit`; opt `aggregate_key_type`, `evaluation_window_sec`, `custom_key{}` (<=5), `forwarded_ip_config`, `scope_down_statement` | Valid `aggregate_key_type` strings and window values: use AWS values (IP, FORWARDED_IP, CUSTOM_KEYS, CONSTANT; 60/120/300/600) from the skill/pages above. |
| `label_match_statement` | REQ `key`, `scope` | `scope` = `LABEL` or `NAMESPACE` (https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-label-match-examples.html). |
| `aws_wafv2_web_acl_logging_configuration` | REQ `log_destination_configs` (set), `resource_arn`; opt `logging_filter{default_behavior, filter{behavior, requirement, condition{action_condition{action}, label_name_condition{label_name}}}}`, `redacted_fields{method \| query_string \| single_header{name} \| uri_path}` (<=100), `region` | One destination per ACL. Redact `authorization` and `cookie` through two `single_header` blocks. Provider alias `use1`. |
| `aws_cloudwatch_log_group` | `name`, `retention_in_days`, `kms_key_id`, `log_group_class`, `skip_destroy`, `deletion_protection_enabled`, `region` | `name = "aws-waf-logs-..."` in us-east-1. |
| `aws_cloudwatch_log_resource_policy` | REQ `policy_document`; opt `policy_name`, `resource_arn`; computed `policy_scope`, `revision_id` | WAF writes its own policy on PutLoggingConfiguration (APIs page); a Terraform-managed policy is optional: whether it is needed/conflicts in 6.74.0: check. |
| `aws_cloudfront_distribution` | `web_acl_id` (opt string) | For WAFv2 the value is the web ACL ARN: check against provider docs (schema has no description). |
| New in schema (not used unless checked) | `aws_wafv2_web_acl_rule` (`name`, `priority`, `web_acl_arn`), `aws_wafv2_web_acl_rule_group_association` | Separate-rule resources; do not mix with inline `rule{}` on the same ACL without checking. |

## 8. Conflicts and unknowns

| Item | Detail | Dates / sources |
|---|---|---|
| **Label namespace spelling** | Baseline rule groups page: `awswaf:managed:aws:core-rule-set:...`. The whitepaper "Testing and tuning" example (undated) writes `awswaf:managed:aws:core-ruleset:CrossSiteScripting_Cookie`. Rule: use `core-rule-set` (current reference page, read 2026-11-29); in the lab, read the real label from the log `labels` field before writing the exception rule. | https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html vs https://docs.aws.amazon.com/whitepapers/latest/guidelines-for-implementing-aws-waf/testing-and-tuning.html |
| **Pricing vs spec** | Spec cost table says $1/rule-month and $5/web ACL-month. Pricing page (read 2026-11-29): valid through 2027-01-31; from 2027-02-01 charges move to $0.01/resource-hour + requests and web ACL/rule charges disappear. Day text must state both and the date. CLOUDFRONT-scope rate before 2027: check. | https://aws.amazon.com/waf/pricing/ |
| **WCU numbers** | Skill: priced up to 1,500, max 5,000. Pricing page (post-2027): 2,500 included. Max after 2027: check. | same |
| Skill statement "per-ACL cap of roughly ten rate-based rules" | not on a page read: check | skill waf |
| Whether `IP` aggregation sees the viewer IP for a CLOUDFRONT-scope ACL | RESOLVED (fix round 1): yes, source IP is the actual client IP in a CloudFront-associated ACL (https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront); still confirm once by a logged `clientIp` in the lab | - |
| Provider `web_acl_id` expected value; `:*` on log group ARN; `retention_in_days = 1` acceptance; `aws_wafv2_web_acl_association` with CloudFront | check (schema silent) | schema 6.74.0 |
| Spec said "WAF $5/web-ACL-month prorated hourly (Regional; confirm the CloudFront-scope rate)" | still unresolved | https://aws.amazon.com/waf/pricing/ |

## 9. Query log

| Query | Used |
|---|---|
| retrieve_skill waf (+3 references), cloudfront | yes |
| WAF logging CloudFront web ACL log group us-east-1 `aws-waf-logs-` | KC + CW Logs page (read) + API doc |
| WAF label namespace / CRS labels / label match examples / label requirements | baseline page, requirements and examples pages read |
| WAF testing and tuning, count mode, label exceptions | testing page (read), whitepaper chunk |
| WAF rate-based rule limits/windows/caveats | high-level settings chunk, caveats chunk, KC x2, rate-based page (read) |
| WAF pricing | pricing page read (two tabs); simplified pricing blog |
| WAF + CloudFront features | cloudfront-features page read |
| WAF logging fields | logging-fields page, first 9,000 chars |
| delete web ACL / disassociate | boto3 + API pages |
| CloudWatch Logs resource policy limit | CFN + CDK pages |
| workshop searches | none found |

## 10. Additions from Task 14 (read through the AWS Knowledge MCP, 2026-11-29)

| Fact | Source |
|---|---|
| Forwarded IP (developer guide, read in full): for rate-based, geo and ASN rules WAF uses the **first** address in the header; "If the header that you specify isn't present in a request, AWS WAF doesn't apply the rule to the request at all. This means that AWS WAF doesn't apply the rule action and doesn't apply the fallback behavior"; missing headers evaluate as "No match" (NOT turns it into Match); fallback only for invalid values; nested scope-down statements in rate rules do not inherit the forwarded-IP config. Resolves the conflict in section 3.4: the developer guide wins over the two knowledge-centre wordings. | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-forwarded-ip-address.html |
| `DescribeManagedRuleGroup` returns `Rules` (RuleSummary list with `Name` and `Action`), `AvailableLabels`, `LabelNamespace`, `Capacity`; `Scope` is required; CLI for CloudFront scope needs `--region us-east-1`. Used by `labs/day05/waf-probe.sh names`. | https://docs.aws.amazon.com/waf/latest/APIReference/API_DescribeManagedRuleGroup.html |
| Log fields: `action`, `terminatingRuleId`, `nonTerminatingMatchingRules[].action/ruleId`, `overriddenAction` for a rule overridden to count, `labels` (first 100), `httpRequest`, `httpSourceName` `CF`. The key name of an item inside `labels` and the exact shape of `ruleGroupList` were not on the part of the page read: the helper reads them tolerantly and `logs raw` shows the truth. | https://docs.aws.amazon.com/waf/latest/developerguide/logging-fields.html |
| Default block response is "403 Forbidden"; CloudFront cannot tell a WAF 403 from an origin 403 (custom error pages page, Classic). | https://repost.aws/knowledge-center/waf-block-respond-403-forbidden-error |
| WAF "always executes before any content-handling rules such as cache-behaviors": cache hits are inspected too. | https://aws.amazon.com/blogs/networking-and-content-delivery/charting-the-life-of-an-amazon-cloudfront-request/ |
| Count-to-block knowledge centre: labels still applied under Count override; exception rule at a later priority; scope-down exempts traffic from every rule of the group; transition one rule at a time; SizeRestrictions_BODY false-positive pattern named. | https://repost.aws/knowledge-center/waf-managed-rules-count-to-block |
| Pricing page re-read: through 2027-01-31 web ACL $5, rule $1 (+$1 per rule group), $0.60/M; the page still says "Pricing may vary across AWS Regions" and gives no CLOUDFRONT-scope rate (stays **check**). From 2027-02-01: $0.01 per protected resource-hour, "pricing is the same across all AWS Regions", a resource is charged only for the hours it is associated with a web ACL, unlimited web ACLs/rules/rule groups, up to 2,500 WCU, 500 MB logging per 1M requests. | https://aws.amazon.com/waf/pricing/ |
| Still **check**: log delivery delay after a request; how long a rate-limited address stays blocked; `retention_in_days = 1` acceptance and the need for a Terraform-managed log resource policy (first apply). | - |

## 11. Corrections after review round 1 (read through the AWS Knowledge MCP, 2026-11-29)

| Fact | Source |
|---|---|
| Rate-based rules check request counts "approximately every 10 seconds" (this figure is on the knowledge-centre page, not on the settings or caveats pages); once the count drops below the threshold WAF unblocks the address automatically and a longer block is not configurable in the rule. | https://repost.aws/knowledge-center/waf-rate-based-rule-not-blocking |
| Caveats page (read in full): the rate is estimated with an algorithm that weights recent requests; requests can come in too fast "for up to several minutes before AWS WAF detects and rate limits them"; "Usually, this delay is below 30 seconds"; changing the rate limit settings (evaluation window, limit, aggregation settings, forwarded IP configuration, scope of inspection) resets the counts and "can pause the rule's rate limiting activities for up to a minute". Not "any change resets the counts". | https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-caveats.html |
| Logging page (read in full): the log group name "must start with `aws-waf-logs-`", the group must be in the same Region and account as the web ACL, stream names `Region_web-acl-name_log-stream-number`. The page states requirements only. **Correction:** earlier text said logs "silently never arrive" with a wrong name or Region; that symptom is on neither page: check. | https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html |
| CloudTrail records CloudFront (and IAM, STS) global-service events in us-east-1; `lookup-events` shows them in the Region where they occurred: add `--region us-east-1` to find `UpdateDistribution`. | https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-concepts.html |
