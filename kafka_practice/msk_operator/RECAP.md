# RECAP - MSK operator track, phase by phase

Newest phase first. Updated at the end of every phase. This file is the story; [BUILD_STATE](docs/superpowers/BUILD_STATE.md) is the
resume point for the builder, [RECALL](RECALL.md) holds the learner's review prompts, [FACTS](docs/superpowers/research/FACTS.md) the sources.

## Where the path stands (2026-11-30, end of Phase 2)

Outcome: take over an inherited MSK estate, run MSK Connect as a platform for feature teams, and move clusters to Kafka 3.9.x KRaft
without breaking it. 10 days x 3 h plus Day 0. Local Docker first; personal AWS at most $5; company test account read-only.

| Day | You finish with | Written | Checked how |
|---|---|---|---|
| 0 | Tools, access request, notebook | Phase 1 | `doctor.sh` run; one FAIL: the AWS CLI on this Mac (Intel build on arm64) |
| 1 | A durable log, broken and recovered | Phase 1 | Run end to end; step 7 corrected and its key commands re-run |
| 2 | Kafka Connect, inside out | Phase 1 | Run end to end, then corrected; start and first status re-run, not the whole lab |
| 3 | Connector inventory and risk register | Phase 2 | 24 of 24 checks on made-up data; live mode never run |
| 4 | Five incident drills, runbook template | Phase 2 | All five faults injected; drill 5 redesigned (3 of 3); its correct procedure run once |
| 5 | Alarms in Terraform, checkpoint 1 | Phase 2 | Valid, 9 of 9 mock tests; checkpoint not tried |
| 6 | Connector blueprint in Terraform | Phase 2 | Valid, 19 of 19 mock tests; example validates; never planned or applied |
| 7-10 | Upgrade, KRaft runbook, operations, capstone | Phase 3, not started | - |

Nothing has run against AWS. Commit state: see git log.
**To start learning:** `bash labs/day00/doctor.sh`, then [Day 0](content/day00.md). **To continue building:** paste the block in [NEXT_PHASE_PROMPT](NEXT_PHASE_PROMPT.md).

## What we know now that matters at work

Documented by AWS or read in the provider source (ids in FACTS):
- Connect 2.7.1: a restart covers the connector instance only, not its tasks; "only failed tasks" is rejected (R1).
- RESTART_COMPLETE does not mean healthy: check task counts and record rate (R2).
- Terraform (aws provider 6.74.0): only capacity, connector configuration and tags change in place. Changing plugin, worker configuration,
  version or logging destroys and recreates the connector (T2), although the AWS API can update plugin and worker configuration (M4).
- Deleting a connector leaves its internal topics; a source keeps its position only with `offset.storage.topic` and the same name (M7, M8).
- Standard-broker KRaft migration is in place and cannot be undone; the gates are Z1-Z8.

Observed in the local lab (Kafka 3.9.2, not MSK):
- With min ISR 3 and one broker down, `acks=1` records were accepted but not visible: 36 of 42.
- With two of three nodes killed, reads worked only for partitions led by the survivor; admin calls timed out after about 60 s.
- Worker failover: 12-13 s when the killed worker led the group (3 runs), 40 s when it did not (1 run). Until then the status still
  said RUNNING on the dead worker.
- A producer with a 10 s delivery timeout hid a short rolling-restart mistake behind a 4.7 s latency spike. In the redesigned drill, with a
  3 s timeout and both brokers briefly down, 63, 130 and 64 of 800 sends were lost. Restarting each broker only after URP was 0 and the ISR full lost none.

## Open risks and checks

1. Does a Connect 2.7.1 connector survive the KRaft migration (Z9)? Unknown: test it or ask AWS Support.
2. Moving 2.7.1 to 3.9.x needs a new connector (M2, inferred).
3. Metric namespace and broker dimensions (N1): confirm with `list-metrics` before trusting any alarm.
4. `inventory.sh` live mode: fixtures are hand-made, real response shapes not seen.
5. Blueprint role sufficiency and log delivery permissions: need a throwaway connector.
6. Plugin or worker-configuration change without replacement (T4): inferred, rehearse first.
7. The syllabus PDF is cut inside "Production Engineering"; later topics were not invented.
Minor items: [ENHANCEMENTS](docs/superpowers/ENHANCEMENTS.md).

## Phase 2 - Days 3-6 (2026-11-30, 22:39 to 23:20, about 41 minutes of 90 allowed)

**Built:** Days 3-6, checkpoint 1, RECALL, `inventory.sh`, `fault.sh`, alarms module, blueprint module, plan gate.
**Run:** the learner started Docker Desktop ("just in case"); the controller read that as the OK asked for earlier, pulled
`apache/kafka:3.9.2`, ran Days 1, 2 and 4, then removed the lab containers and volumes. Terraform ran in a scratch copy, no credentials.
**Found only by running, all fixed:** Day 1 step 4 error text and timing; Day 1 step 7 could not show its point; Day 2 wait loop and first
status call; Day 2 failover time; Day 4 drill 5.
**Found by reading, fixed:** a failed AWS login could pass the account check for `0000` (test added); an unreadable worker configuration was not
flagged; the blueprint's untested IAM narrowing was the default (now opt-in); Day 3 answer said 11 risk rows, it is 12.
**Review:** by the controller, no separate reviewer. Not fully read: `content/day03.md`, the test files, RECALL.
**Decisions:** risky Terraform replacements are blocked by `prevent_destroy` plus `plan-gate.sh`; alarms choose `treat_missing_data` one by one.

## Phase 1 - Days 0-2 (2026-11-30, about 20 minutes of 120 allowed)

**Built:** FACTS, spec and 15-area map, writer rules, local 3-broker KRaft stack with 2 Connect workers, Days 0-2, warning banner on the old
15-day path's `content/day06.md`.
**Fixed in review:** Day 0 (KRaft is blocked by Public Access and Open Monitoring together, not Public Access alone); Day 1 step 7 stopped
brokers one by one; Day 1 claims softened (`acks=1` visibility, RF 1 with min ISR 2); Day 2 `errors.tolerance` wording.
**Decisions:** new track next to the old path; Kafka Streams skipped; no AWS cluster rehearsal (KRaft migration excludes t3.small, Z3);
learner declined the live slice.

## Cost and size so far

Agents: 6 of 12 (2 web facts, 4 Sonnet writers). Output tokens: not measured. Phase 2 writers reported 164.8k and 179.0k total subagent tokens.
Lines: 1,464 day text, checkpoint and RECALL; 1,612 lab guides; 1,195 Terraform; 503 tests.

## For LESSONS.md when the path ends

- Running the labs found 5 defects that reading had missed. Ask for Docker at the start of Phase 1, not after it.
- The first runner script executed nothing and still exited 0: check that a run really ran.
- Phase recap was forgotten twice: it is now a phase-end step in BUILD_STATE.

## Phase recap checklist (copy for Phase 3)

Built / run / not run / defects found by running and by reading / decisions / open checks / agents, time, tokens (measured or "not measured").
