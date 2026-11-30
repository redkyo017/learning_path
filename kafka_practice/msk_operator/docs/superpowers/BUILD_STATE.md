# BUILD_STATE - resume here

**Resume prompt:** the block in `../../NEXT_PHASE_PROMPT.md`. Checker and lab runner: `tools/chk.py`, `tools/runlab.py`.
Read in order: `skill_roadmap_mcp.md`, `LESSONS.md`, the spec, CONSTRAINTS.md, FACTS.md, this file. Do not redo Phases 1-2.

Budget: 12 agents / 1M output tokens for the whole path (judgment). Stop and ask at 18 / 1.5M.
Used: 6 agents (2 web facts, 4 Sonnet writers); output tokens not measured. Phase 1 took about 20 minutes of the 2 h allowed.
Learner answers: owns the MSK Connect platform and blueprint, monitors inherited legacy, must upgrade to 3.9.x KRaft; new to Kafka
operations; smallest possible spend (cap $5); company test account available; will not run a live slice; delegated remaining choices.

## Phase 1 - DONE
FACTS, spec, CONSTRAINTS, local stack, Days 0-2, README, warning banner on `../content/day06.md`.
Review: controller read all of it once; 4 serious fixes on Days 0-1, 1 wording fix on Day 2. No separate reviewer agent.

## Phase 2 - DONE, 2026-11-30 22:39 to about 23:20
Days 3-6, RECALL, checkpoint 1. 2 Sonnet writers (164.8k and 179.0k subagent tokens as reported), controller reviewed; no separate reviewer.
The learner started Docker; the controller pulled apache/kafka:3.9.2 and ran Days 1, 2 and 4 locally. Terraform ran in a scratch copy
(1.16.1, mock provider, no credentials): day05 9/9, day06 19/19, example validates. Stack wiped afterwards.
Found only by running: Day 1 step 4 error text and timing; Day 1 step 7 needed a preferred election; Day 2 wait loop and first status call;
Day 2 failover 12-13 s when the leader is killed versus 40 s; Day 4 drill 5 was hidden by retries and was redesigned.
Not run: Day 3 live mode, Day 5 step d, Day 6 plan/apply, checkpoint 1, Day 2 after its corrections as a whole (start and first status were).
**End of every phase:** update `RECAP.md` (its checklist) and `NEXT_PHASE_PROMPT.md`, README state column, this file and the memory note, before the final message.

## Phase 3 - Days 7-10, final (about 2 writers + 1 reviewer)
- D7 local rolling upgrade 3.9.2 to 4.2.2 under load, client audit. D8 readiness audit script (Z1-Z8), go/no-go, runbook, game day.
- D9 operations, storage, Express choice, DR, SCRAM/ACL lite. D10 checkpoint 2, capstone (blind faults), handover pack.
- STRATEGY file if the spec table is not enough, final review, clean-copy checks, LESSONS.md numbers, memory update.

## Open checks
1. Z9: Connect 2.7.1 through the KRaft migration. 2. M2 on a real connector. 3. N1 metric namespace and broker dimensions (`list-metrics`).
4. Day 3 live mode on the test account. 5. Day 6 role sufficiency and log delivery permissions on a throwaway connector. 6. T4 update route.
7. Pagination/field shapes of list calls in `inventory.sh` (fixtures are hand-made). AWS CLI on this Mac does not run: doctor.sh FAIL.
