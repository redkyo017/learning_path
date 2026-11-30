# Checkpoint 1 — Days 0 to 6, 40 minutes, no notes

This replaces Day 6's blind fault and self-check. It tests what you can **produce** and **read**, not what you can look up.

## Rules

- **40 minutes**, timer running from the first question. Stop at 40 even if you are not finished: an unanswered question scores 0.
- **No notes, no AI, no day files, no AWS console, no code open**, no terminal. Paper or a blank text file only. Do not run any command.
- Answer in short lines. Each question says what it needs; marks are in brackets. The key gives a mark for each point, so a missing point costs only that point.
- Pacing: 12 questions in 40 minutes is about 3 minutes each; questions 7 and 11 are the longest (read the output first, then answer).
- When the timer ends, and not before, open the answer key (it is the one place that links it, in "Scoring" below) and score yourself.

## Questions

### 1. Identity (Days 0 and 1) [8]

(a) How does this track decide that the caller is the root user? [2]
(b) Every script that changes anything calls `require_account` first. What does it compare, and which mistake does it stop? [3]
(c) `aws sts assume-role` returns AccessDenied. Give three checks in order, each with the command or the thing you read. [3]

### 2. Reading an ALB access log (Day 2) [8]

Three lines of an ALB access log, reduced to the fields that matter:

| Line | `elb_status_code` | `target_status_code` | `target:port` |
|---|---|---|---|
| 1 | 502 | 502 | 10.0.1.25:8080 |
| 2 | 502 | - | - |
| 3 | 504 | - | 10.0.1.31:8080 |

(a) On which line did the application itself produce the error, and how do you know? [2]
(b) Lines 2 and 3 have `-` as the target status. What does that say, and does it separate a 502 from a 504? [2]
(c) Name one documented cause for line 3. [2]
(d) Which two CloudWatch metrics split load-balancer-made 502s from target-made 5xx? [2]

### 3. Scaling and safe deploys (Day 3) [8]

(a) Your service scales on CPU but latency spikes while CPU is 20%. What do you suspect and what do you measure? [4]
(b) Before the service's ALB is replaced, what must be true of the production listener rule and of the ECS service, and which script checks it? [4]

### 4. Certificates (Day 4) [8]

(a) For `app.example.com` on CloudFront with its origin at `origin.app.example.com` on an ALB in `ap-southeast-1`: in which Region does each of the two ACM certificates live? [2]
(b) Which two conditions must hold for ACM to renew a certificate by itself? [2]
(c) A public certificate is issued on 2026-12-15 and valid for 198 days. On which date does it expire, and on which date does renewal start? [4]

### 5. Cache key and forwarded addresses (Day 4) [8]

(a) `/cache/9?lang=en` and `/cache/9?lang=fr` return the same body and the same `time` value. Why, and what do you change? [4]
(b) The app receives `X-Forwarded-For: 192.0.2.77, 198.51.100.4, 203.0.113.200` through CloudFront and an ALB, and the viewer sent a fake first entry. Which entry is the client as CloudFront saw it, which entry did the ALB append, what is the rule for finding the client, and why is counting from the left unsafe? [4]

### 6. The narrow WAF fix (Day 5) [10]

Real users get 403 from one rule in the Core Rule Set.
(a) Give the steps of the narrow fix in order. [6]
(b) Why not simply turn the rule group off? [2]
(c) What silent trap exists when you override a managed rule by name, and how do you catch it? [2]

### 7. Reading WAF log lines (Day 5) [10]

Output of `waf-probe.sh logs` (time, action, client, method and path, terminating rule, rule inside the group, counted rules, labels):

```
03:10:11  ALLOW  198.51.100.4  GET /healthz  terminating=Default_Action  group-rule=  counted=  labels=
03:10:19  BLOCK  198.51.100.4  POST /echo  terminating=core-rule-set  group-rule=SizeRestrictions_BODY  counted=  labels=awswaf:managed:aws:core-rule-set:SizeRestrictions_Body
03:10:27  BLOCK  198.51.100.4  GET /echo  terminating=core-rule-set  group-rule=CrossSiteScripting_QUERYARGUMENTS  counted=  labels=awswaf:managed:aws:core-rule-set:CrossSiteScripting_QueryArguments
03:11:02  ALLOW  198.51.100.4  GET /healthz  terminating=Default_Action  group-rule=  counted=rate-per-ip  labels=
```

This is another team's web ACL (the lab layer has one `waf_mode` for every rule, so it cannot look like this). The team says `POST /echo` is the legitimate upload endpoint.
(a) What mode is the rate rule in, and how do you know from this output? [2]
(b) Which line is the false positive, and which rule inside which group caused it? [3]
(c) Which label key would the exception rule match, and where do you take its exact spelling from? [3]
(d) Where does the exception rule go in the priority order relative to the group? [2]

### 8. Rate rules and cost (Day 5) [8]

(a) In a web ACL attached to CloudFront, which aggregation key do you use for a per-client rate rule, and why? [2]
(b) On a regional web ACL on the ALB behind CloudFront, what setting do you use, which address of the header does WAF use, and what happens to a request that has no such header? [3]
(c) A web ACL with one rate rule and two managed rule groups runs for 10 hours. Give the cost of the web ACL itself under the pricing through 2027-01-31 and under the pricing from 2027-02-01 (use 730 hours a month; ignore requests). [3]

### 9. The Day 6 move (Day 6) [8]

(a) Give the three steps in order, naming the layer and the `-var` values of each. [3]
(b) Why must the edge step come first? Give three reasons. [3]
(c) What happens if you drop the `-var` values on the service call? [2]

### 10. Security-group quota (Day 6) [6]

(a) What weight does the CloudFront prefix list have in a security group, and what is the default quota? [2]
(b) Someone adds a second port for the same list. What is the total and what is the error name? [2]
(c) Give two valid ways out. [2]

### 11. Is it locked down? (Day 6) [10]

A teammate says "we moved to a VPC origin yesterday, the origin is locked down". Output of `lockdown.sh state` and `lockdown.sh dns`:

```
== ALB
internet-facing	active	opslab-alb-1234.ap-southeast-1.elb.amazonaws.com
== ALB security group sg-0abc (ingress)
  tcp 80-80  prefix lists=pl-0def  cidrs=0.0.0.0/0  ipv6=  source groups=
  pl-0def is 'com.amazonaws.global.cloudfront.origin-facing'
  OPEN TO THE WORLD: a 0.0.0.0/0 or ::/0 rule is present. The origin is not locked down.
== distribution E1EXAMPLE: origins
  opslab-alb-1234.ap-southeast-1.elb.amazonaws.com  custom origin protocol=http-only  vpc origin id=-
== no VPC origin on the distribution

  203.0.113.10  PUBLIC
  203.0.113.11  PUBLIC
The name resolves to a public address: the ALB is internet-facing.
```

(a) Which findings contradict the claim? Give each with the part of the output that shows it. [6]
(b) What exit code and wording do you expect from `edge-probe.sh direct` here? [2]
(c) The `0.0.0.0/0` rule is not in the layer's code. How do you find who added it, and what do you do with it? [2]

### 12. Diagnosis across the path (Days 2 to 6) [8]

After the move, a colleague reports that every request to `https://<distribution>/healthz` returns 504. Give your first five checks in order, each with the command or log you would read. [8]

## Scoring

1. Open the key: [`../labs/day06/CHECKPOINT1-KEY.md`](../labs/day06/CHECKPOINT1-KEY.md). Mark each point in the key you wrote **in your own words**; synonyms count, vague answers do not. A point is whole or zero, except where the key says otherwise.
2. Add the marks per question, then the total out of **100**. A question you looked something up for scores 0 for that question (and tells you what to revise).
3. **Pass mark: 70.** The marks are the author's judgment, not an AWS standard.
4. Below 70, or any question under 50%: repeat that day's **Predict first** and its exercises (not the whole lab) within two days, then retake only those questions after a day. Map: questions 1 = Days 0 and 1; 2 = Day 2; 3 = Day 3; 4 and 5 = Day 4; 6, 7, 8 = Day 5; 9, 10, 11, 12 = Day 6 (12 draws on all days).
5. Write down the total, the weakest question, and the first thing you would look at if this were a real incident. Record the date; the +3, +7 and +21 prompts in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) start from today.
