# Day 9 lab: the capstone

Day 9 is one three-hour exam, not a lesson. The paper is [`../../content/capstone.md`](../../content/capstone.md); the commands and the overrun and account-B-off paths are in [`../capstone/README.md`](../capstone/README.md). Run everything from `aws_devops_sre/operator/labs`. Needs account A and account B (`ENABLE_ACCOUNT_B=true`) and the image from Day 2. Without B you can only rehearse.

## Run order

| Step | Minutes | What | Counted |
|---|---|---|---|
| 1 | 15 to 30 | `unset LAYERS_DIR`, `./doctor.sh`, `./down.sh`, `./tf.sh edge destroy`, `./verify-teardown.sh --allow-edge`, then a fresh `./up.sh day9`; make the work folder and export `LAYERS_DIR` as the lab README shows | no |
| 2 | 90 | Part 1: build service, edge and xacct from empty files; `./capstone/check.sh` until `RESULT: PASS` | yes |
| 3 | 60 | Part 2: `./fault.sh random --days 2-8` twice, `./fault.sh random --days 7-8` once, about 20 minutes each, restoring between them | yes |
| 4 | 30 | Part 3: one page of design defence | yes |
| 5 | 15 | Score with [`../capstone/RUBRIC.md`](../capstone/RUBRIC.md); only then open the solution file, which is for after the capstone | no |
| 6 | 15 | [`../capstone/teardown.md`](../capstone/teardown.md), ending with `./verify-teardown.sh` clean in both accounts | no |

The clock is 180 minutes. No notes, no AI, no day files, `labs/layers/` stays closed until you finish, and the rubric stays closed until Part 3 ends. Cost: about $0.42 with peering to about $0.91 with Transit Gateway for the 3.5 hours; arithmetic in the paper.

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `../capstone/check.sh` | Part 1 checks; exit 0 pass, 1 fail, 3 could not check (not a pass), 4 account B off (rehearsal) | no |
| `../capstone/partner/` | the given partner service in B, built by `./up.sh day9` | yes, before the clock |
| `../capstone/RUBRIC.md` | Parts 2 and 3 scoring and the pass rule | no |

Pass: all Part 1 checks, 2 of 3 faults, rubric at 70% or more. An overrun or account B off is recorded as a partial pass or a rehearsal, with the days to repeat.
