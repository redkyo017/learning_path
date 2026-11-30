# Capstone rubric (Parts 2 and 3)

Score yourself after the clock ends, from what you wrote down, **before** you open the solution file (it is for after the capstone). Part 1 is not scored here: `check.sh` decides it. A point is whole or zero unless a row lists marks for its parts; give each part the marks you can point to in your own text.

## The rule for every design

Several designs are correct. Peering, Transit Gateway (with or without the paid 1:1 NAT add-on) and PrivateLink all meet the brief, and a different split of subnets, scaling policy or WAF rules is fine. A design scores full marks when its claims are **backed by evidence you can point to** (a command output, a line of a plan, an AWS page you name) and its costs are computed from the course price table. A design that matches the author's but is not defended scores less than one that differs and is. An unknown rate is written "check", never a guess; a guessed rate costs the point.

## Pass rule

All three must hold:

1. `./capstone/check.sh` ended with `RESULT: PASS (exit 0)`. Exit 3 ("could not check") and exit 4 ("rehearsal") never count.
2. At least **2 of the 3 faults solved** (below).
3. The total of Parts 2 and 3 is at least **49 of 70** (70%).

Anything else is not a pass. Overrun path or account B off: a recorded **partial pass** or **rehearsal, not a pass**, with the days to repeat (the table at the end of `teardown.md`).

## Part 2: three faults, 10 points each (30)

Score each fault separately. Marks need text you wrote **before** `./fault.sh reveal`.

| Item | Points | Full marks when |
|---|---|---|
| Evidence | 3 | 3: a command and the line of its output that shows the symptom, and a second observation that narrows where. 2: one real output line. 1: only a description ("it times out"). 0: none |
| Cause | 3 | 3: the right object and mechanism, matching the revealed text (same resource, same reason). 1: the right area (a security group, a route, a listener) but not the cause. 0: otherwise |
| Fix | 2 | 2: a change that cleared the symptom, shown by `check.sh` or the failing request answering again, before you ran `restore`. 1: right change, no proof. 0: otherwise |
| Prevention | 2 | 2: one concrete control that would have stopped or caught it (a plan review item, an alarm, a check in a script, a narrower rule), not "be careful". 1: vague. 0: none |

A fault counts as **solved** when it has evidence of at least 2, cause 3, fix 2 and prevention of at least 1 (all four items present, as the paper says). Evidence you copied from `reveal` scores 0 for the whole fault. A fault you diagnosed after more than about 25 minutes may still be solved; write the time, because it tells you what to practice.

## Part 3: design defence, 40 points

| Item | Points | Full marks when |
|---|---|---|
| Connection choice on six axes | 10 | direction, overlap, protocol, ownership, scale and cost each get a line tied to this brief (not a general statement): 1 point each, plus 4 for naming the type and the options you rejected and why |
| Three more partners, ranges unknown | 8 | 1 point each for three option families, each with what overlap does to it: a service-level one, a routed one, and the hub with the paid 1:1 NAT add-on as a real option (3); the NAT rate written "check" or sourced from the AWS pricing page (1); a choice made (2); the evidence for it named (2). Any choice that follows from the evidence scores full marks |
| Request path and 502 / 503 / 504 | 8 | the hops from browser to task and back, in order, 1 point per two correct hops up to 4; where you look for each of the three codes, one named log, metric or state each (1 each, 3), plus 1 for saying which side of the load balancer each code points at |
| Cost | 6 | the per-hour sum from the course price table (2); the arithmetic written out (2); the 730-hour figure (1); the line you cannot price marked "check" (1) |
| Before running it for real | 4 | three changes (for example HTTPS to the origin, alarms, state in a remote backend, a second partner path) 3, and one risk you accepted and why 1 |
| Evidence | 4 | at least four claims name where you saw them (output, plan line, page) |

## Total

| Part | Max | Yours |
|---|---|---|
| 2: faults | 30 | |
| 3: defence | 40 | |
| Total | 70 | |

Write the total, the weakest part, and the first command you would run in a real incident. Record the date: the +3, +7 and +21 prompts start from it.

The days to repeat for a red Part 1 check are in [`teardown.md`](teardown.md). Faults you did not solve: repeat the day whose range the fault came from (`./fault.sh targets` lists numbers and day ranges only) and rerun that day's blind fault.
