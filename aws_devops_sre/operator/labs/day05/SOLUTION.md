# Day 5 solutions

Spoilers for the lab. Open this after your own attempt. The blind fault has no section here: `./fault.sh reveal` prints it.

## Predictions

1. us-east-1 for the web ACL (scope `CLOUDFRONT`); the log group also in us-east-1 and named `aws-waf-logs-...` ([page](https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html)).
2. Not blocked. It keeps its labels. A rule with a higher priority **number** (it runs later) can use the label; a lower number runs before the label exists ([page](https://repost.aws/knowledge-center/waf-managed-rules-count-to-block)).
3. Count: 400 times 200 (the counts are in the log). Block: not at the 101st request: WAF checks counts about every 10 seconds ([knowledge centre](https://repost.aws/knowledge-center/waf-rate-based-rule-not-blocking)), the limit is not exact, and detection is usually under 30 seconds but can take up to several minutes ([caveats](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-caveats.html)). A short run can finish before WAF reacts, which is why the lab sends 400 and says to rerun.
4. 403, produced by CloudFront on WAF's instruction. Without the web ACL the app answers 405 (`GET /echo` is its only `/echo` route; Go's router answers a wrong method with 405). If your run differs, write what you saw.
5. `plan` and apply succeed; the misspelled rule keeps its own action ([API](https://docs.aws.amazon.com/waf/latest/APIReference/API_RuleActionOverride.html)).
6. About $0.033 today (8 / 730 x 3), about $0.03 after 2027-02-01 (3 x $0.01); requests add cents at most.

## Steps

- Step 1: the edge plan creates the web ACL, the log group (`aws-waf-logs-opslab-edge`, 1 day retention), the logging configuration, and updates the distribution (`web_acl_id`). Whether `retention_in_days = 1` is accepted and whether WAF's own resource policy is enough were open checks: if the apply failed, you found the answer; write it down.
- Step 3, Count mode: `xss` and `log4j` reach the app (`/echo` answers 200); `nouseragent` reaches `/healthz` (200); both POSTs answer 405. Counted rules to expect: `CrossSiteScripting_QUERYARGUMENTS`, `Log4JRCE_QUERYSTRING`, `NoUserAgent_HEADER`, `SizeRestrictions_BODY` (twice). Whether Log4j matches in the query string as sent and whether CloudFront adds a User-Agent before WAF sees the request are things to confirm in the log; if a request does not show, say so rather than force it.
- Step 4: `rate-per-ip` appears among the counted rules of the later records of the run (`logs 100` shows the last 100 requests); how many carry it depends on when WAF noticed. `/cache/7` hits show in the log as well.
- Step 5, Block mode: `xss`, `log4j`, `nouseragent` and both POSTs answer 403, the `/echo` POST included: that is the false positive. In the log the terminating rule is the group (`core-rule-set`) and the rule id inside the group is `SizeRestrictions_BODY`; read both fields.
- Step 6: the 403s of the flood start late; the time until 200 returns is yours to record (not documented: check).

## Exercise 1

`xss`: `CrossSiteScripting_QUERYARGUMENTS`; the body: `SizeRestrictions_BODY`; missing header: `NoUserAgent_HEADER`. All counted in Count, 403 in Block. Label pattern `awswaf:managed:aws:core-rule-set:` plus a name such as `SizeRestrictions_Body`. The exception rule in `waf.tf` uses `awswaf:managed:aws:core-rule-set:SizeRestrictions_Body`: if your log shows another spelling, `waf.tf` is wrong for your account's current rule group and the exception never fires. Say so and fix the key.

## Exercise 2

After the apply and a short wait: `send body /echo 12` 405; `send body /nocache 12` 403 (terminating rule `size-body-outside-exception`); `send xss` 403 (group still on); the `/echo` log record lists the body rule among counted rules and carries the label. `send body /echo/ 12` is refused: the exception compares the **normalised** path to exactly `/echo`, and `/echo/` differs. Priority: the label exists only after the group has run (30), so the exception is 40.

## Exercise 3

Plan: one in-place update of the web ACL. After the apply `send body /echo 12` answers 403 (the typo'd rule keeps its default Block). `names` prints `SizeRestrictions_Body` under "in waf.tf but not in AWS" and `SizeRestrictions_BODY` under "in AWS but not in waf.tf". After `git checkout -- layers/edge/waf.tf` (from `labs/`) and an apply, `names` says identical and `./tf.sh edge plan` shows no changes. The lesson: Terraform cannot know the names AWS accepts; the check against `DescribeManagedRuleGroup` has to be a step of your process, and rerun it when AWS adds a rule (the groups are unversioned here).

## Exercise 4

(a) Forwarded-IP aggregation (`FORWARDED_IP`) on header `X-Forwarded-For`; WAF uses the first address for rate rules; a missing header means the rule is not applied at all (no action, no fallback); fallback only covers a header that is present but invalid; an attacker can send a fake first address or no header. ([page](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-forwarded-ip-address.html).) In a CloudFront-scope web ACL none of this is needed: the source IP is the client's.
(b) Rules: rate rule + two groups = 3 rules; $5 + 3 x $1 = $8 per month; 8 / 730 = $0.0110 per hour; 3 hours = $0.033; with the exception rule $9 gives $0.037. After 2027-02-01: 3 x $0.01 = $0.03. 400 requests: $0.00024. Plus log ingestion: not computed here (rate not read: check).

## Spaced review, item 3

Every request, hits included: WAF "always executes before any content-handling rules such as cache-behaviors" ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/charting-the-life-of-an-amazon-cloudfront-request/)). Proof: three `headers /cache/7 3` requests show one miss and two hits in `X-Cache`, and `logs 6` shows three records for `/cache/7`.
Items 1 and 2: [`RECALL-OPERATOR.md`](../../RECALL-OPERATOR.md), Day 4 (+3 days) and Day 3 (+3 days).
