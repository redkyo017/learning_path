# MSK operator track - design spec (short)

**Date:** 2026-11-30  **Location:** `kafka_practice/msk_operator/`  **Duration:** Day 0 (45 min) + 10 days x 3 h
**Approval:** the learner answered the question round and delegated the final choice ("you decide the most suitable one").
The map below was re-ranked after the answers (Connect, KRaft upgrade and legacy moved up), so it differs from the one shown.

## Outcome
Take over an inherited MSK estate: run and monitor MSK Connect as a platform that feature teams use through a blueprint,
and lead the move to Kafka 3.9.x KRaft without breaking it. Plain Kafka knowledge is missing today, so it is taught, fast.

## Success criteria
1. Explain from a blank page why a write was accepted, rejected or lost (RF, ISR, acks, min.insync.replicas).
2. Diagnose a failed or slow connector in 15 minutes: state, task trace, lag, offsets, then the smallest safe action.
3. Produce an inventory and risk register of inherited connectors from read-only calls.
4. Ship a Terraform connector blueprint with least-privilege role, logs, DLQ and alarms.
5. Write and defend a go/no-go checklist and runbook for ZooKeeper to KRaft on 3.9.x, knowing what cannot be undone.
6. Two no-notes checkpoints and a capstone handover pack passed.

## Constraints
- Local Docker first. Personal AWS account: optional, at most $5 in total. Company test account: read-only by default;
  changes only through the company's own change process. Scripts never mutate an account that is not in the guard's list.
- The KRaft migration does not support t3.small (Z3), so a personal low-cost rehearsal is impossible: rehearse the rolling
  restart locally (Day 7) and the real migration in the company test environment (Day 8).
- No secrets, account ids or company names in files. Facts only from `research/FACTS.md`. Labs run by nobody say "not run".
- Learner declined the live slice: build continues without it, labels stay honest.

## Versions (2026-11-30)
Kafka 3.9.2 local; 4.2.2 for the upgrade drill; MSK 3.9.x; MSK Connect 2.7.1 / 3.7.x / 3.9.x. Sources in FACTS.md.

## Approaches
A new track linking the 15-day path (chosen: least rewriting, same shape as `aws_devops_sre/operator`). B rewrite in place
(repeats sound material). C runbooks only (no proof by doing). The old Day 6 gets a warning banner only.

## Strategy
Load-bearing, in order: log and partition -> ISR, acks, min.insync.replicas -> consumer group, offset, lag -> Connect worker,
task, internal topics -> error tolerance and DLQ -> identity and least privilege -> safe rolling change -> irreversible change.
Kept although slow: replication and offsets, because nearly every incident here reduces to one of them (judgment).
AI: quiz me, read my runbook as a skeptic, explain a stack trace after I wrote my guess. Without AI: checkpoints, drills, capstone.

| Mistake | How you notice | Instead |
|---|---|---|
| Restarting a connector before reading the task trace | Same failure in minutes, evidence gone | Status and trace first, then restart only failed tasks |
| errors.tolerance=all without a DLQ | Connector green, records missing | DLQ plus alarm on its rate |
| Deleting and recreating a connector to fix it | Duplicates or gaps | Offsets first; keep name and offset topic (M8) |
| Reading "RUNNING" as healthy | Connector running, tasks failed | Compare running tasks with tasks.max |
| Treating KRaft as a version bump | No way back found out too late | Gate on Z1-Z8, rehearse, then go |
| Changing legacy before mapping it | An unknown owner breaks | Inventory, owner, risk, then change |

## Roadmap map (15 areas), ranked by this outcome
| # | Area | Status | Where |
|---|---|---|---|
| 1 | Kafka Connect | Core | D2, D3, D4, D6 |
| 2 | Administration, upgrades | Core | D7, D8, D9 |
| 3 | Observability | Core | D5 |
| 4 | KRaft | Core | D1 (quorum), D8 (migration) |
| 5 | Partitioning, replication, rebalancing | Core | D1, D4 |
| 6 | Foundations, CLI, topic operations | Core, condensed | D1; depth: old Days 1-2 |
| 7 | Security | Core for Connect roles | D6; SCRAM, ACL, mTLS lite D9 |
| 8 | Consumers and producers | Core for diagnosis | D4; depth: old Days 2-3 |
| 9 | Installation | In repo | old Day 1; local stack here |
| 10 | Production engineering, capacity | Lite | D9 |
| 11 | Performance | Lite | D9 |
| 12 | Data modeling, schemas | Lite | D4 converters; depth: old Day 12 |
| 13 | Disaster recovery | Lite | D9; depth: old Day 9 |
| 14 | Transactions, exactly-once | Lite | D4, symptoms only |
| 15 | Kafka Streams | Skipped | old Day 13; application-team work |
Syllabus PDF is cut inside "Production Engineering" after "Retry design"; topics after that are unknown, not invented.

## Days (one growing artifact: `ops-notebook/`, the learner's own runbooks)
0 pre-flight | 1 durable log, broken and recovered | 2 Kafka Connect inside out | 3 legacy inventory and risk register |
4 lag, errors, connector incidents | 5 monitoring as code + **checkpoint 1** | 6 connector blueprint (Terraform) |
7 upgrade under load (3.9.2 to 4.2.2, local) | 8 ZooKeeper to KRaft runbook and game day |
9 cluster operations, Express choice, DR | 10 **checkpoint 2** and capstone (blind faults, handover pack)

## Left to the builder
Wording, exercise choice, script detail, within CONSTRAINTS.md.
