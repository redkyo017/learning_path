# Checkpoint 2 — Days 0 to 8, 40 minutes, no notes

This replaces Day 8's blind fault and self-check. It is weighted to Days 4 to 8 and tests what you can **produce**, **read** and **draw**, not what you can look up.

## Rules

- **40 minutes**, timer running from the first question. Stop at 40 even if you are not finished: an unanswered question scores 0.
- **No notes, no AI, no day files, no AWS console, no code open**, no terminal. Paper or a blank text file only. Do not run any command. Finish `./down.sh` and `./verify-teardown.sh --allow-edge` before you start.
- Answer in short lines. Each question says what it needs; marks are in brackets. A missing point costs only that point.
- Pacing: 12 questions in 40 minutes is about 3 minutes each. Questions 6 (read the output), 11 (draw the path) and 12 (defence) are the longest: allow 5 minutes each and be quick on 1 to 5.
- When the timer ends, score yourself (section "Scoring" below). Never open the key before the timer ends.

## Questions

### 1. Accounts and teardown (Days 0 and 1) [4]

(a) `verify-teardown.sh` runs with `ENABLE_ACCOUNT_B=false` and no state holds account B resources. What does the last line say, what is its exit code, and what does it not claim? [2]
(b) Why must `ENABLE_ACCOUNT_B` stay `true` while you destroy the cross-account layer? [2]

### 2. Load balancer and deploys (Days 2 and 3) [6]

(a) Which two timeouts must be in which order for an app behind an ALB, and which error shows when the order is wrong? [3]
(b) Before the service's ALB is replaced, what must be true of the production listener rule, and which script checks it? [3]

### 3. Certificates (Day 4) [8]

(a) Which two conditions must hold for ACM to renew a certificate by itself? [2]
(b) A public certificate valid for 198 days is issued on 2027-01-10 and is in use. On which date does it expire and on which date does renewal start (renewal starts 45 days before expiry)? [4]
(c) In which Region does the certificate for a CloudFront distribution live? [2]

### 4. Rolling out WAF (Day 5) [8]

(a) A new managed rule group goes to production tomorrow. Give the four stages of the rollout, in order. [4]
(b) What silent trap exists when you override a managed rule by name, and how do you catch it? [2]
(c) Which Region holds a CLOUDFRONT-scope web ACL? [2]

### 5. The Day 6 move (Day 6) [6]

(a) Give the three steps of the move to a VPC origin, in order, naming the layer of each. [3]
(b) The CloudFront prefix list counts 55 rules in a security group and the default quota is 60. A second port is added for the list: what is the total, what is the error name, and what is one way out? [3]

### 6. Read this output (Day 7) [12]

Account A calls the partner service in B over peering. Output of `./day07/ladder.sh conn` and `sg`, and of the probe:

```
connection type: peering   id: pcx-0abc
== as seen from A (requester)
pcx-0abc   pending-acceptance   10.60.0.0/16   10.61.0.0/16   222222222222
== as seen from B (accepter)
pcx-0abc   pending-acceptance   10.60.0.0/16   10.61.0.0/16   222222222222
== B: partner NLB SG sg-0nlb ingress
tcp  80  80  10.60.0.0/16  None  None  None  None

$ ./probe.sh a partner
{"target":"partner","error":"context deadline exceeded","elapsed_ms":5003}
```

(a) Which rung of the ladder fails, and which single line shows it? [3]
(b) Does A's first packet reach B, and does the partner application ever see an HTTP request? Say why. [3]
(c) Why does `elapsed_ms` of about 5000 matter, and what would a failure after 12 ms have meant (what decides between the possible meanings)? [2]
(d) Why is the security group not the cause here? [2]
(e) Name the fix, the account it is made in, and how long the request waits for it before it expires. [2]

### 7. Routed connections (Day 7) [8]

(a) Two VPCs have the same range. What does peering report, and what does a Transit Gateway do with them when no NAT is configured? [3]
(b) How do you write a rule that admits a peer's security group across accounts over peering, and which two conditions must hold? [3]
(c) Over Transit Gateway, in which rule direction can you reference a group, and where must the feature be on? [2]

### 8. PrivateLink (Day 8) [8]

(a) Who creates what in the provider account and in the consumer account? [3]
(b) A and B call each other through PrivateLink. How many endpoint services exist? [1]
(c) An endpoint fails with "does not support the Availability Zone of the subnet". What do you compare, and why not the zone names? [2]
(d) An endpoint exists but calls hang. Which state do you read, in which account? [2]

### 9. An NLB in front of an ALB (Day 8) [8]

The NLB in A reports its ALB target unhealthy. Give four distinct checks, each with what you look at. [8]

### 10. VPC Lattice resources (Day 8) [6]

(a) Why does a Lattice resource endpoint work to a VPC whose range overlaps yours? [2]
(b) The provider shares the resource configuration by RAM to another account while RAM sharing with the organization is off. How long is the invitation valid, and what then? [2]
(c) What do the security groups on a resource gateway control? [2]

### 11. Draw the path (Day 8) [12]

Draw, as a list of boxes with arrows, the path of one request from the partner app in account B to the app task in account A when PrivateLink B to A is on (the app calls `http://team.opslab.internal`). Name every hop between the two apps, and for each hop write the log, metric, state or command that proves the request got there. At least eight hops. [12]

### 12. Defend a design (Days 7 and 8) [14]

Brief: a partner in B calls A's order API over HTTP, and A calls B's pricing API over HTTP. B's VPC uses the same range as A's. Three more partners will join next year, each with ranges you do not control. Cost matters (one month is 730 hours). Rates, ap-southeast-1, README price table (AWS public price list published 2026-11-18 to 25): Transit Gateway $0.07 per attachment-hour (two attachments) and $0.02 per GB, plus a 1:1 NAT add-on whose rate is not in the table; interface endpoint $0.013 per zone-hour, two zones per endpoint, $0.01 per GB; NLB $0.0252 per hour; VPC Lattice service $0.0325 per hour per service; peering: AWS charges nothing to create one and same-AZ transfer is free. Count every component on each side, the provider's NLB included.

Choose one connection type for both directions and defend it: (a) name the choice [3]; (b) why the other options are out [2]; (c) one line for each of the six axes (direction, overlap, protocol, ownership, scale, cost) [6]; (d) the hourly cost of your choice and its hourly part for 730 hours, with the arithmetic [2]; (e) one thing you monitor or one trigger to revisit [1].

## Scoring

1. Open [`../labs/day08/CHECKPOINT2-KEY.md`](../labs/day08/CHECKPOINT2-KEY.md) only now. Mark each point in the key you wrote **in your own words**; synonyms count, vague answers do not. A point is whole or zero, except where the key says otherwise.
2. Add the marks per question, then the total out of **100**. A question you looked something up for scores 0 for that question (and tells you what to revise).
3. **Pass mark: 70.** The marks are the author's judgment, not an AWS standard.
4. Below 70, or any question under 50%: repeat that day's **Predict first** and its exercises (not the whole lab) within two days, then retake only those questions after a day. Map: question 1 = Days 0 and 1; 2 = Days 2 and 3; 3 = Day 4; 4 = Day 5; 5 = Day 6; 6 and 7 = Day 7; 8, 9, 10 = Day 8; 11 and 12 draw on Days 6 to 8.
5. Write down the total, the weakest question, and the first thing you would look at if this were a real incident. Record the date; the +3, +7 and +21 prompts in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) start from today.
