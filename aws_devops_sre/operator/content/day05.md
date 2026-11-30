# Day 5 — WAF on CloudFront

Time: 180 minutes (limit 180). Order: spaced review first (15), then lab step 1 (the three apply prompts need you, the waits do not), then the concepts while the waits run.

| Block | Min |
|---|---|
| Spaced review (do it first) | 15 |
| Concepts (this file) | 35 |
| Lab steps 1 to 6 (8 + 6 + 12 + 9 + 12 + 8) | 55 |
| Exercises 1 to 4 (5 + 10 + 14 + 6) | 35 |
| Blind fault (step 7) | 25 |
| Self-check and teardown | 15 |

Account B is not needed. A domain is optional: nothing today changes with or without one. You need the image from Day 2 (`./build-push.sh` once) because `./up.sh day5` brings up the `service` layer too.
Rule of the day: **nothing blocks until you have read the evidence of what it would block.**

## Why this matters

At work you manage WAF rules on a distribution that real users depend on. The expensive mistakes are the same everywhere: a managed rule group switched to Block on day one and 403s for real users, a log group in the wrong Region so there is no evidence at all,
an exception that is written as "turn the group off", and a rate limit that never fires because it counts the wrong address. Today you roll one web ACL out the way AWS recommends (logs first, Count, read, narrow exception, Block) and you break it on purpose in each of those ways.

Cost today, with dates (both models matter because the price changes during this track's lifetime): through **2027-01-31** a web ACL is $5 per month and each rule $1 per month (a rule group counts as a rule), prorated hourly, plus $0.60 per million requests; from **2027-02-01**
the charge is $0.01 per protected resource-hour plus $0.60 per million requests, and web ACLs, rules and rule groups are free ([pricing](https://aws.amazon.com/waf/pricing/)). The page says the older prices "may vary across AWS Regions" and lists no separate CloudFront-scope rate: **check**. Exercise 4 does the arithmetic.
`./down.sh` removes the web ACL at the end of this day.

## Predict first

Write these in a scratch file before you run anything.

1. A web ACL for a CloudFront distribution: in which Region must it be created, and in which Region and with which name prefix must its log group be?
2. A managed rule overridden to Count matches a request. Is the request blocked? Does the request still get the rule's **label**? Can a rule with a **lower** priority number use that label? A **higher** one?
3. The rate rule's limit is 100 per 60 seconds per IP and you send 400 requests from one IP in under a minute in **Count** mode. What do you see in the status codes? In **Block** mode, does the 101st request get refused at once, and how late can the refusal start?
4. In Block mode you POST a 12 KB body to `/echo`. Which status code do you expect, and which component produced it? The app answers `GET` only: what would it have said without the web ACL?
5. You misspell the name of one rule in a per-rule override. Does `plan` fail? Does the apply fail? What does that rule do afterwards?
6. Roughly what does this lab's web ACL cost for a three-hour session today, and what would the same three hours cost after 2027-02-01?

## Core concepts

### Where the web ACL lives

A web ACL for CloudFront has scope `CLOUDFRONT` and must be created and called in **us-east-1**; the scope cannot be changed afterwards
([API](https://docs.aws.amazon.com/waf/latest/APIReference/API_DescribeManagedRuleGroup.html): "To work with CloudFront, you must also specify the Region US East (N. Virginia)"). A standard distribution has one web ACL. You attach it on the **distribution** (`web_acl_id`, here the ARN), not with a separate association:
to detach, update the distribution with an empty web ACL ID ([page](https://docs.aws.amazon.com/waf/latest/APIReference/API_DisassociateWebACL.html)).
So the delete order is: distribution stops using it, then the web ACL goes. The layer's `create_before_destroy` on the web ACL makes `enable_waf=false` follow that order (edge README). AWS says WAF "always executes before any content-handling rules such as cache-behaviors" ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/charting-the-life-of-an-amazon-cloudfront-request/)), so cache hits are inspected too. Changes to rules propagate in seconds to minutes, and for a while old and new actions can both be seen
([testing page](https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-testing.html)): retest after a few minutes before you conclude anything.

### Evaluation, actions, labels

Rules run in priority order, lowest number first. A rule with Allow or Block ends evaluation; **Count** does not: the request goes on and the match is logged. A managed rule group is a bundle of rules, each with its own action. When a rule matches, it can also add a **label** to the request, and a rule that runs **later** can match on that label.
A rule overridden to Count still adds its labels ([knowledge centre](https://repost.aws/knowledge-center/waf-managed-rules-count-to-block)). Two spellings to keep apart: the **rule** name is `SizeRestrictions_BODY` (upper-case BODY), the **label** is `awswaf:managed:aws:core-rule-set:SizeRestrictions_Body`
([rule groups](https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html)). An older AWS whitepaper writes the namespace `core-ruleset`; the log is the judge, which is why step 3 reads a real label.
A blocked request gets "403 Forbidden" by default ([page](https://repost.aws/knowledge-center/waf-block-respond-403-forbidden-error)).

### What this layer builds

| Priority | Rule | Count mode (Day 5 default) | Block mode |
|---|---|---|---|
| 10 | `rate-per-ip`: 100 requests per 60 s per source IP | counts | blocks |
| 20 | `AWSManagedRulesKnownBadInputsRuleSet` (20 rules) | every rule overridden to Count | each rule keeps its own action (8 of the 20 are Count by default) |
| 30 | `AWSManagedRulesCommonRuleSet` (CRS, 700 WCU, 22 rules) | every rule overridden to Count | each rule keeps its own action (Block) |
| 40 | `size-body-outside-exception` (only with `exception_enabled`) | counts | blocks |

Default action is Allow. The groups keep `override_action = none` and the Count comes from **per-rule** overrides; a group-level Count is not the tool for testing
([page](https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-rule-group-override-options.html), as quoted in the edge README).
**The trap:** a per-rule override with a name that does not exist (a typo, wrong case, or a rule AWS removed) is **silently ignored** for managed groups; that rule keeps its own action, usually Block
([API](https://docs.aws.amazon.com/waf/latest/APIReference/API_RuleActionOverride.html), as quoted in the edge README). Nothing in Terraform can see it, so `waf-probe.sh names` compares the names in `waf.tf` with the names AWS lists today
(`DescribeManagedRuleGroup` returns a `Rules` list; [API](https://docs.aws.amazon.com/waf/latest/APIReference/API_DescribeManagedRuleGroup.html)). The groups are unversioned here, so a rule AWS adds later enforces even in "count" mode until you add its name.

### Rollout order

1. **Logs first.** A log destination is a CloudWatch log group, an S3 bucket or a Firehose stream, one per web ACL, and its name must start with `aws-waf-logs-`. For a CloudFront web ACL the log group must be in us-east-1.
   The name prefix is required, and the log group must be in the web ACL's Region and account ([logging page](https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html), [knowledge centre](https://repost.aws/knowledge-center/waf-turn-on-logging)). What you see when either is wrong: **check** (the pages state the requirement, not the symptom).
   WAF creates the log group's resource policy itself when logging is enabled, and an account may hold at most 10 such policies per Region ([CloudFormation page](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-logs-resourcepolicy.html)). The layer writes no policy of its own; whether that is enough is **check** (first apply).
2. **Count**, over a representative period, then read: which rules match, on which paths, from whom.
3. **Narrow exception** for each legitimate match; **then** Block, one rule at a time where you can.

### Rate-based rules and the client address

Window 60, 120, 300 or 600 seconds; the limit is per aggregation instance (here per IP) and at least 10. WAF checks request counts approximately every 10 seconds ([knowledge centre](https://repost.aws/knowledge-center/waf-rate-based-rule-not-blocking)), so requests can keep passing after the limit is crossed: the caveats page says detection can take up to several minutes and is usually under 30 seconds, the limit is not exact, and changing a rate-limit setting (window, limit, aggregation, forwarded IP, scope) resets the rule's counts and can pause limiting for up to a minute
([settings](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-high-level-settings.html), [caveats](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-caveats.html)).
Once the count drops below the limit WAF unblocks the address by itself; a rate rule cannot hold a longer block ([knowledge centre](https://repost.aws/knowledge-center/waf-rate-based-rule-not-blocking)).
**Which address?** In a web ACL attached to CloudFront the source IP **is** the client address, so plain IP aggregation is right
([knowledge centre](https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront)); the layer does that. A web ACL on the **ALB behind** CloudFront sees CloudFront's address and needs the forwarded-IP setting on `X-Forwarded-For`.
The developer guide ([forwarded IP page](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-forwarded-ip-address.html), read 2026-11-29) says: for rate-based rules WAF uses the **first** address in the header; the header can be altered or spoofed;
**if the header is missing, WAF does not apply the rule to the request at all** (no action and no fallback), and fallback applies only to a header that is present but invalid. Two knowledge-centre pages worded the missing-header case differently; the developer guide is the service documentation, so it wins.
A nested scope-down statement does not inherit the forwarded-IP configuration. Consequence: a rate rule keyed on a header an attacker can leave out is a rule the attacker can switch off.

### Scope-down

A scope-down statement on a managed rule group exempts matching traffic from **every** rule in the group, not one rule; on a rate rule it limits what is counted
([knowledge centre](https://repost.aws/knowledge-center/waf-managed-rules-count-to-block)). Use it when a whole path should not see the group; use the label exception when one rule is wrong for one path.

### Body size

CloudFront inspects at most 16 KB of a body by default (raisable to 64 KB), an ALB 8 KB ([rule groups](https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html)). The lab sends bodies of 1 to 15 KB so the test is about the size rule, not oversize handling.

## AWS guidance

### Recommendations

1. **Turn logging on before any rule, and check that records arrive.** Count-mode tuning has nothing to read otherwise ([logging page](https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html)).
2. **Add managed groups in Count, review a representative period, then enforce**; test and tune in staging first ([testing page](https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-testing.html), [count to block](https://repost.aws/knowledge-center/waf-managed-rules-count-to-block)).
3. **Fix a false positive by overriding only the offending rule to Count and excepting it with a label rule; never disable the whole group** ([API](https://docs.aws.amazon.com/waf/latest/APIReference/API_OverrideAction.html), [knowledge centre](https://repost.aws/knowledge-center/waf-explicit-allow-file-uploads)).
4. **Start from a small baseline:** the Core Rule Set plus one or two groups that match the workload ([baseline rule groups](https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html)).
5. **Rate rules: measure first, run in Count, set the limit from the acceptable rate, scope down, and use IP aggregation unless a trusted proxy sits in front of WAF** ([settings](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-high-level-settings.html), [forwarded IP](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-forwarded-ip-address.html)).

### Use cases

- **File uploads blocked by the Core Rule Set:** `SizeRestrictions_BODY` flags bodies over 8 KB; set that rule to Count and add a rule on its label plus a body-size condition, so uploads under your real limit pass and the other CRS rules stay on ([knowledge centre](https://repost.aws/knowledge-center/waf-upload-blocked-files)). This day's exception is that pattern.
- **A legitimate cookie that looks like XSS:** CRS in Count, then custom rules keyed on the label allow the known cookie and block the same pattern in the URI path ([whitepaper](https://docs.aws.amazon.com/whitepapers/latest/guidelines-for-implementing-aws-waf/testing-and-tuning.html)).
- **An HTTP flood on one path:** a rate rule scoped to the path at a higher priority than the blanket rule ([blog](https://aws.amazon.com/blogs/security/three-most-important-aws-waf-rate-based-rules/)).

### Practice

- [Why WAF blocks a legitimate upload](https://repost.aws/knowledge-center/waf-upload-blocked-files): exercise 2 is this drill on your own distribution.
- [Turn on WAF logging](https://repost.aws/knowledge-center/waf-turn-on-logging): step 2.
- [Testing and tuning whitepaper](https://docs.aws.amazon.com/whitepapers/latest/guidelines-for-implementing-aws-waf/testing-and-tuning.html), 30 minutes: three worked label exceptions.
- [Three most important rate-based rules](https://aws.amazon.com/blogs/security/three-most-important-aws-waf-rate-based-rules/): reading; its Athena part needs S3 logs and costs extra, skip it.
- A WAF workshop: the search found no page, only Immersion Days on the [WAF resources page](https://aws.amazon.com/waf/resources/); a named workshop URL: check.

## Evidence map

| Hop or question | Evidence | Command (read-only unless it says send) |
|---|---|---|
| Is the web ACL attached, which rules, which overrides? | rule list with priority, action, group override, count of per-rule overrides; attachment line | `./day05/waf-probe.sh status` |
| Where do logs go, do they arrive? | log destination; newest records | `./day05/waf-probe.sh logs 20` |
| What exactly is in a record? | whole newest record (field and label spellings) | `./day05/waf-probe.sh logs raw` |
| Which rule matched, counted or blocked? | `action`, `terminatingRuleId`, rule-group rule ids, counted rules | `./day05/waf-probe.sh logs 20` |
| Do my override names exist today? | names in `waf.tf` against `DescribeManagedRuleGroup` | `./day05/waf-probe.sh names` |
| Did the web ACL or the app answer? | 403 = refused at CloudFront; 405 or 200 = reached the app | `./day05/waf-probe.sh send body /echo 12` |
| Is the rate rule firing? | status mix over 400 requests; `rate-per-ip` in the counted list | `./day05/waf-probe.sh send flood 400` |
| Is the client address the viewer? | `clientIp` in a record against your own address | `./day05/waf-probe.sh logs raw` |
| Who changed the web ACL? | CloudTrail `UpdateWebACL` in us-east-1 (delay: check) | `aws cloudtrail lookup-events` (Day 1) |

## Lab

Full text, expected output shapes and fixes: [`labs/day05/README.md`](../labs/day05/README.md). Answers: [`labs/day05/SOLUTION.md`](../labs/day05/SOLUTION.md). Cleanup: [`labs/day05/teardown.md`](../labs/day05/teardown.md).
Run everything from `aws_devops_sre/operator/labs`. Terraform runs only through `./up.sh` and `./tf.sh`. A `-var` on `./tf.sh` applies to that call only; the day's table (count mode, no exception) comes back on the next call without it.

### Step 1 - start the apply (8 min)

```sh
cd aws_devops_sre/operator/labs
./doctor.sh
./up.sh day5
```

`up.sh` prints the target state: `base`, `service` (CloudFront prefix list, public ALB) and `edge` with `origin_mode=public_alb enable_waf=true waf_mode=count`. Read each plan before you say yes. In the edge plan find: the web ACL, the log group, the logging configuration and the distribution update that attaches the ACL. Then:

```sh
./day04/edge-probe.sh wait
./day05/waf-probe.sh status
```

`status` must say "attached", list rules 10, 20, 30, and show a log destination ending in `aws-waf-logs-opslab-edge`. If the ACL is not attached, nothing below means anything.

### Step 2 - logs first (6 min)

```sh
./day05/waf-probe.sh send ok
./day05/waf-probe.sh logs 5
```

No record yet is normal at first: retry for a few minutes and write down how long the first record took (the delay is not documented: check). Then `logs raw` once and read the real field names. Compare `clientIp` with your own public address (your `MY_IP_CIDR`); the distribution has IPv6 on, so it may be an IPv6 address.

### Step 3 - Count mode: five requests that would be blocked (12 min)

```sh
./day05/waf-probe.sh send xss
./day05/waf-probe.sh send log4j
./day05/waf-probe.sh send nouseragent
./day05/waf-probe.sh send body /nocache 12
./day05/waf-probe.sh send body /echo 12
./day05/waf-probe.sh logs 20
```

Predict each status first. In Count mode all five reach the app. The app answers GET only, so the two POSTs return 405: that code means the web ACL let them through. In `logs`, for each request read which rules counted it and which labels it carries. Write the exact label of the body-size rule and compare it with `awswaf:managed:aws:core-rule-set:SizeRestrictions_Body`.
Exercise 1 goes with this step.

### Step 4 - the rate rule in Count (9 min)

```sh
./day04/edge-probe.sh headers /cache/7 3
./day05/waf-probe.sh logs 6
./day05/waf-probe.sh send flood 400
./day05/waf-probe.sh logs 100
```

The first two commands show that a cache hit is inspected too: look for the three `/cache/7` requests in `logs 6`. Then all 400 flood requests answer 200 in Count mode. In `logs 100` (the newest 100 records, so the **last** 100 requests) find `rate-per-ip` among the counted rules and note how many of the last 100 carry it.
Count mode does not stop anything; the first request that carries it is after the limit was crossed and WAF noticed (about every 10 seconds; AWS: usually under 30 seconds, up to several minutes). Wait a minute before the next step so the window clears.

### Step 5 - Count to Block, and meet the false positive (12 min)

```sh
./tf.sh edge plan -var waf_mode=block
./tf.sh edge apply -var waf_mode=block
```

Read the plan: it must be an in-place change to the web ACL, not a replacement. After the apply wait two minutes, then repeat step 3's five requests and read the answers. `xss`, `log4j` and `nouseragent` should now give 403.
The 12 KB POST to `/echo` gives 403 as well: that is a legitimate request refused by one CRS rule, the false positive. Find it in the log (action, terminating rule, the rule id inside the group). Do **not** disable the group: go to exercise 2.

### Step 6 - the rate rule in Block, then status (8 min)

After exercise 2, send `./day05/waf-probe.sh send flood 400` with the web ACL still in Block mode. Read the status mix: 403s appear once WAF has noticed the rate, not at the 101st request. If there are none, run it again within a minute (AWS: detection can take up to several minutes). Then run `./day05/waf-probe.sh status`. While the 403s clear (the address is unblocked when its count drops below the limit; how long that took: check, and time it), do exercise 4 on paper, then exercise 3.

### Step 7 - blind fault (25 min, no AI)

```sh
./up.sh day5
./fault.sh random --days 5-5
```

On every draw, also start one redeploy and wait for it to finish (`./day02/svc.sh redeploy`, then `./day02/svc.sh wait 20`; if it clearly will not finish, stop waiting: that is evidence), then send one short burst through the distribution (30 requests, about 10 seconds; the web ACL is in Count mode after `up.sh day5`, so the burst cannot be blocked by itself). The `echo` must print a domain name: if it prints nothing, stop and fix that before the loop.

```sh
D=$(./tf.sh edge output -raw distribution_domain)
echo "$D"
for i in $(seq 1 30); do curl -s -o /dev/null -w '%{http_code} ' "https://$D/burn?ms=300"; done
```

`up.sh day5` first returns the web ACL to Count mode, so your own steady traffic cannot trip the rate rule. One change was made somewhere. Diagnose from evidence (`waf-probe.sh`, `edge-probe.sh`, Day 2 access logs, your own commands); the tool tells you how to keep steady traffic running.
Write the first clue, then `./fault.sh restore` and `./fault.sh reveal`.

## Exercises

### Exercise 1 — Predict and read three requests (5 min)

For each of `send xss`, `send body /echo 12` and `send nouseragent`, write before you look: the rule that matches, its label, and whether the request is stopped in Count and in Block. Then compare with `logs`. Which label would an exception for the body-size rule have to match, and where does the spelling come from?

**Hint:** the rule names are in `crs_rules` in `layers/edge/waf.tf`; a label is `awswaf:managed:aws:core-rule-set:` plus a name whose capitals differ from the rule name's. Do not trust any spelling you have not seen in a log record.

**Solution sketch:** the XSS query matches `CrossSiteScripting_QUERYARGUMENTS`, the 12 KB body `SizeRestrictions_BODY`, the missing header `NoUserAgent_HEADER`; all three counted and allowed in Count, refused with 403 in Block. The label for the body rule is the one in your own `logs raw` output (the layer expects `...core-rule-set:SizeRestrictions_Body`). Copy it from the log, never from a page.

### Exercise 2 — The narrow fix (10 min)

Make the 12 KB POST to `/echo` pass while the rest of the group keeps blocking, and prove four things with requests: `/echo` passes, the same body to `/nocache` is still refused, `xss` is still refused, and the log shows the body rule counted on `/echo`.

```sh
./tf.sh edge plan -var waf_mode=block -var exception_enabled=true
./tf.sh edge apply -var waf_mode=block -var exception_enabled=true
```

**Hint:** the layer's variable does two things at once: it sets that one rule to Count and adds rule 40, which blocks requests carrying the rule's label unless the path is exactly `/echo`. Pass **both** `-var` flags every time: `exception_enabled` alone would apply with the day's Count mode.

**Solution sketch:** after the apply and about two minutes, `send body /echo 12` gives 405 (the app, not WAF), `send body /nocache 12` gives 403 from rule 40 (terminating rule `size-body-outside-exception`), `send xss` still gives 403 from the group, and the `/echo` record lists the body rule among counted rules with the label present. Priority matters: rule 40 is above the group's number (40 against 30), because a label exists only for rules that run after the group.
`/echo/` and `/echo-x` are not exempt: try `send body /echo/ 12` and explain why.

### Exercise 3 — The typo that does nothing (14 min)

Prove that a misspelled override is silent. This is not paper work: it needs two edge applies and two plans. Start with `./day05/waf-probe.sh names` (it must say identical). Then in your working copy of `layers/edge/waf.tf` change `"SizeRestrictions_BODY"` in `crs_rules` to `"SizeRestrictions_Body"` and run:

```sh
./tf.sh edge plan
./tf.sh edge apply
```

Wait two minutes (rule changes propagate in seconds to minutes), predict the status, then:

```sh
./day05/waf-probe.sh send body /echo 12
./day05/waf-probe.sh names
git checkout -- layers/edge/waf.tf
./tf.sh edge apply
./tf.sh edge plan
```

The plain `./tf.sh edge ...` calls use the day's table (Count mode, no exception), which is what the exercise needs; they also undo exercise 2's Block mode. `git checkout` drops any other edit to that file; run it from `labs/`.

**Hint:** in Count mode every CRS rule is meant to count, so a 12 KB POST should reach the app (405). The API page says what happens to an override whose name is invalid. The last plan must show no changes.

**Solution sketch:** `plan` shows an ordinary in-place change and the apply succeeds, no error anywhere. The 12 KB POST is refused with 403 although the layer says "count": the misspelled name matches no rule, so that rule keeps its own action. `names` lists `SizeRestrictions_Body` as "in waf.tf but not in AWS" and `SizeRestrictions_BODY` as "in AWS but not in waf.tf". Whether the 403 appears exactly as predicted is your observation to record.

### Exercise 4 — The client address, and the bill (6 min)

(a) You must rate-limit **per client** with a web ACL on the **ALB behind** CloudFront. Which aggregation, which header, which position, and what happens to a request that has no such header? What can an attacker do?
(b) Compute this lab's web ACL cost per hour and for three hours under today's model (1 web ACL, 3 rules: the rate rule and the two groups; add the exception rule for a variant) and under the model from 2027-02-01. Request charges for about 400 requests: how much?

**Hint:** (a) the forwarded-IP page lists what WAF uses for rate rules and what it does with a missing header. (b) $5 plus $1 per rule per month, prorated hourly; use 730 hours in a month and say so; one million requests cost $0.60.

**Solution sketch:** (a) forwarded-IP aggregation on `X-Forwarded-For`, the **first** address; a missing header means the rule is not applied at all (no fallback); an attacker can send a fake first address or leave the header out, so this is a control to complement, not trust. (b) $8 per month is about $0.011 per hour (8 / 730), so three hours is about $0.033, or about $0.037 with the exception rule ($9);
after 2027-02-01 one protected distribution is $0.01 per hour, $0.03 for three hours. 400 requests are 400 / 1,000,000 x $0.60 = $0.00024. The CloudFront-scope rate before 2027 is not on the pricing page: check. Log storage is extra; retention is one day.

## Anti-patterns

- **Blocking first.** Real users get 403 and you have no log to say which rule. Count, read, then enforce.
- **Logs in the wrong place.** The group name must start with `aws-waf-logs-` and the group must be in the web ACL's Region (us-east-1 for CloudFront); check the log stream before you trust any rule, because what happens otherwise is not documented on the pages: check.
- **Disabling the whole group to fix one rule.** Override that one rule and write a label exception.
- **A label exception placed before the group.** The label does not exist yet; the rule never matches.
- **Trusting a rule name you typed.** An unknown name in a per-rule override is silently ignored; verify with `names`.
- **Forwarded-IP aggregation in a CloudFront-scope web ACL**, or on a header the client can omit: the rule is skipped for exactly the requests you meant to stop.
- **Copying a label spelling from a page** instead of from a log record.
- **A web ACL that is not attached.** It filters nothing; run `status`.
- **Leaving the web ACL running after the lab.** It is the only hourly charge this layer adds; `./down.sh` removes it.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws wafv2 list-web-acls --scope CLOUDFRONT --region us-east-1 --profile WORK_PROFILE
aws wafv2 get-web-acl --scope CLOUDFRONT --name WEB_ACL_NAME --id WEB_ACL_ID --region us-east-1 --profile WORK_PROFILE
aws wafv2 get-logging-configuration --resource-arn WEB_ACL_ARN --region us-east-1 --profile WORK_PROFILE
aws wafv2 describe-managed-rule-group --scope CLOUDFRONT --vendor-name AWS --name AWSManagedRulesCommonRuleSet --region us-east-1 --profile WORK_PROFILE
aws cloudfront get-distribution-config --id DISTRIBUTION_ID --query 'DistributionConfig.WebACLId' --profile WORK_PROFILE
```

Questions: which rule groups are in Count and which enforce? Does any override name appear in `describe-managed-rule-group`'s rule list? Is a log destination configured, and does its name start with `aws-waf-logs-`? Is any rate rule keyed on `FORWARDED_IP`, and is a trusted proxy in front of WAF? Do not add the company account to `lab.env`.

## With / without AI

- **Without AI:** the predictions, the first read of each log record, the exception design, the first 20 minutes of the blind fault.
- **With AI, after your own attempt:** a review of your exception rule against the knowledge-centre pattern, an explanation of a log field via the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)),
  or a challenge to your rate-limit number. Check any rule or label name an assistant gives you against `describe-managed-rule-group` and a log record.

## Done when

- [ ] `./up.sh day5` finished, `waf-probe.sh status` says "attached", and you wrote how long the first log record took.
- [ ] You sent the five Count-mode requests, predicted each status first, and read the counted rules and labels for each in `logs`.
- [ ] You wrote how many of the last 100 records (`logs 100` after the Count-mode flood) carry `rate-per-ip`, and from the Block-mode flood totals how many 200s there were (the requests that passed before the 403s began).
- [ ] You applied Block mode, met the 12 KB false positive on `/echo`, and fixed it narrowly (exercise 2) with all four proofs.
- [ ] You produced the silent typo (exercise 3), saw `names` report it, reverted the file, and a last `./tf.sh edge plan` shows no changes.
- [ ] You wrote the forwarded-IP answer and the two cost figures with dates (exercise 4).
- [ ] You solved the blind fault, named the first clue, and `./fault.sh restore` ran.
- [ ] Day 5 predictions are compared with reality (one sentence on the largest miss).

## Spaced review

15 minutes, from memory, before the new material. Answers are in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) (Days 2 to 4); open them only after you wrote yours.

1. **Day 4:** which Region must a certificate for CloudFront live in, and what two conditions must hold for ACM to renew a certificate by itself?
2. **Day 3:** what does target tracking do on scale-out versus scale-in, and what happens to scale-in during a deployment?
3. **Link to today:** on Day 4 `/cache/*` answered with `Hit from cloudfront`. Does a cache hit reach the web ACL, or only the misses? Say how you could prove it from today's evidence. (Answer: [`SOLUTION.md`](../labs/day05/SOLUTION.md), section "Spaced review, item 3".)

## Teardown

Part of the last 15 minutes. `./down.sh`, then `./verify-teardown.sh --allow-edge`. `down.sh` puts the edge layer on `origin_mode=none` with `enable_waf=false` (the distribution drops the ACL first, then the ACL, its log group and logging configuration go), then destroys the service. The distribution stays on purpose.
First `git checkout -- layers/edge/waf.tf` from `labs/` if exercise 3's edit is still there, and `./fault.sh restore` if a fault is active. Cost of forgetting: about $0.011 per hour today, sourced above. Steps and the full removal: [`labs/day05/teardown.md`](../labs/day05/teardown.md). Next: [Day 6](day06.md).
