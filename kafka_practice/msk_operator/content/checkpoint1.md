# Checkpoint 1 - Days 0 to 5, no notes (60 minutes)

Rules: no notes, no AI, no browser for answers. You may use `--help` of a tool and the files you create during the practical tasks. Set a timer. Write answers on paper or in a scratch file, then score yourself with the key at the end.
Do not read below the line "STOP" until you have finished.

| Block | Min |
|---|---|
| Part A: 12 short questions | 20 |
| Part B: 3 practical tasks on the local stack and the Day 5 module | 40 |
| **Total** | **60** |

Status: not run by anyone as of 2026-11-30. The Terraform module behind B3 was tested with a mock provider; the B3 task itself was not. If a task cannot be done as written, note what you saw and score it by what you did.

## Part A - 12 questions (2 points each, 24 in total)

1. Name the three facts in the older path's Day 6 that are wrong today.
2. A topic has RF 3 and min ISR 2. With `acks=all`, are writes accepted when one broker is down? When two are down? Say what the producer sees.
3. Give one Kafka signal that is a warning and two that are incidents, with the reason for each.
4. A sink connector shows RUNNING, its only task is FAILED. What does a plain `restart` do, and what do you read before you restart anything?
5. You delete a connector and create it again with the same name. What happens to its internal topics, and what does that mean for a source connector's position?
6. A team sets `errors.tolerance=all` without a DLQ. What do they lose, what is the DLQ setting scoped to, and what do you ask them to add?
7. You must move a connector from Connect 2.7.1 to 3.9.x. Which call do you not use, why, and what is the status of that claim?
8. On MSK Connect 2.7.1 what does restart cover, what is rejected, and why is RESTART_COMPLETE not proof of health?
9. Lag grows on 2 of 12 partitions for one consumer group; all other groups are fine. What do you suspect first, and why will adding partitions not fix it?
10. Which of the four questions (running, moving, keeping up, losing) has no built-in metric, and what is the status of the route this track uses for it?
11. What `treat_missing_data` do you choose for a RunningTaskCount alarm, and why?
12. An autoscaled 2.7.1 sink reads topics of 5 and 3 partitions, `tasks.max=8`. What is `expected_tasks`? And what is unconfirmed about the metric these alarms read?

## Part B - practical tasks (12 points each, 36 in total)

Run from the `msk_operator` folder. Write each command you ran and its relevant output in a scratch file; the scoring key tells what to look for. Clean up after each task.

### B1 - a write refused (Day 1), 10 minutes

On the local stack (`labs/local/lab.sh up`): create a topic `cp1` with 1 partition, RF 3, and `min.insync.replicas=3`. Show with a Kafka tool that it is healthy. Stop one broker. Show which Kafka tool output proves the partition is under-min-ISR. Produce one record with `acks=all` and record what happens. Restore the broker and show the write now works.
Evidence: describe output before, during, after; the produce result during and after.

### B2 - RUNNING but FAILED (Day 2), 15 minutes

With `labs/local/lab.sh up-connect`: create topic `cp1-in`, a FileStream source reading a file into it, and a FileStream sink writing `cp1-in` to a file (see `labs/day02/README.md` for the call shapes; use new names `cp1-src`, `cp1-sink`). Put one record the sink's converter cannot handle into the topic, so the sink task fails while the connector stays RUNNING. Save the status JSON. Then bring the sink back to a working state **without deleting the connector**, and prove it moves records again. Do not restart before you saved the trace.
Evidence: status JSON with RUNNING and FAILED, the trace, the fix you chose and its command, status afterwards.

### B3 - alarms for one connector (Day 5), 15 minutes

Terraform 1.7 or newer needed. In `labs/day05/alarms` run `terraform init -backend=false`. Create `tests/cp1.tftest.hcl` (mock provider, `command = plan`) for this connector: a sink named `ledger-sink`, group `connect-ledger-sink`, topics `ledger` (3 partitions) and `ledger-corrections` (1 partition), Connect 2.7.1, autoscaling 1 to 4 workers, steady traffic day and night, lag tolerated up to 15 minutes. Cluster `demo`, brokers 1 and 2. Assert: the `expected_tasks` threshold you chose, that its running-tasks alarm treats missing data as breaching, that there are two lag alarms, and that the throughput alarm exists. Then add a second run that proves a sink without `consumer_group` is rejected.
Evidence: your file and the `terraform test` output.

## Teardown

`labs/local/lab.sh down` (or `wipe` if you want the topics gone). Delete connectors `cp1-src` and `cp1-sink` first if the stack stays up. `rm -f labs/local/data/cp1*`. Delete `labs/day05/alarms/tests/cp1.tftest.hcl` if you do not want it kept.

---

# STOP - scoring key below

## Key - Part A

| Q | Answer in short | Points |
|---|---|---|
| 1 | 3.7.x support ended 2026-09-01, 3.9.x is recommended (V1); public access cannot be turned on at cluster creation (I2); an IAM policy with only the cluster ARN is not enough, data-plane actions need topic, group and transactional-id ARNs with name and uuid (I1). 2 points for three, 1 for two | 2 |
| 2 | One down: accepted (ISR of 2 meets the floor). Two down: refused, `NOT_ENOUGH_REPLICAS`; the producer retries and usually shows a timeout after `delivery.timeout.ms`. 1 point each half | 2 |
| 3 | Warning: under-replicated partitions above 0 (expected in a restart). Incidents: under min ISR above 0 (acks=all writers refused), offline partitions above 0 (no leader), no active controller also counts. Two incidents with reasons for full marks | 2 |
| 4 | A plain restart touches the connector object only; tasks stay FAILED (K4). Read the task trace and status (and the offset or lag) first; the trace is replaced after a restart. 1 point each half | 2 |
| 5 | Internal topics are not removed when a connector is deleted (M7). A source keeps its position in the offsets topic; reuse needs `offset.storage.topic` in the worker configuration and the same name (M8). Without that you may repeat or skip data. 1 point each half | 2 |
| 6 | Silent loss: the connector is green, records are gone (K5 defaults). DLQ is a sink-connector setting only (K6). Ask for a DLQ with context headers plus an alarm on records in it. 1 point for loss plus sink-only, 1 for the ask | 2 |
| 7 | Not `UpdateConnector`: it has no version field, so create a new connector (M2, status I: inferred from the request body, not confirmed). Reuse source offsets as in Q5 (M8); the sink group name `connect-<name>` is inferred too (K7), so test that its offsets carry over | 2 |
| 8 | On 2.7.1 restart covers only the connector instance, not its tasks; `--only-failed-tasks` is rejected with a 400 (R1). RESTART_COMPLETE only says the restart ended; a task can fail again; check running and errored task counts, startup success percentage and the read or poll rate (R2) | 2 |
| 9 | Partition skew or a hot key on those partitions (L1: some partitions point to skew or hot key; all groups would point to brokers; one group to its client). More partitions do not fix a hot key | 2 |
| 10 | "Is it losing?": no DLQ-rate or skipped-record metric among the free ones (M11). The track's route, a consumer group on the DLQ topic with its lag as signal, is an inference (L3): not confirmed | 2 |
| 11 | `breaching`: a deleted or silent connector stops publishing; with `missing` the alarm would sit in INSUFFICIENT_DATA and nobody is told | 2 |
| 12 | 5: on 2.7.x active sink tasks are capped at the partition count of the largest single topic, `tasks.max` is overridden by autoscaling (M14). Unconfirmed: the metric namespace for MSK Connect (N1); the module default is `AWS/KafkaConnect`, confirmed only by a read-only `list-metrics`. 1 point each | 2 |

## Key - Part B

**B1** (12): topic created with RF 3 and min ISR 3 (2); describe shows ISR of 3 (2); with one broker stopped, `kafka-topics.sh --describe --under-min-isr-partitions` lists `cp1` (3); the `acks=all` produce fails or times out, and you can say why (3: the ISR of 2 is below the floor of 3, so the leader refuses); after the broker is back and the ISR is 3, the produce works (2).
**B2** (12): status JSON shows connector RUNNING and the task FAILED (3); trace saved before any restart (2); you chose a legitimate fix: remove the cause or route the record (for example a DLQ with tolerance, or correct the converter or data), not delete and recreate (3); restart used `includeTasks=true&onlyFailed=true`, or a plain restart was understood as not enough (2); status afterwards shows the task RUNNING and the sink file grows (2).
**B3** (12): `expected_tasks` threshold is 3, not 4 (the largest single topic on 2.7.x has 3 partitions; 4 workers and the sum 4 are wrong) (4); assert that `treat_missing_data` is `breaching` (2); two lag alarms with keys like `x|ledger` and `x|ledger-corrections`, using `lag_seconds = 900` (2); `no_throughput_minutes` above 0 gives a throughput alarm (2); a run with `expect_failures = [var.connectors]` for a sink without group (2). If Terraform fails for a reason unrelated to your file, say so: score what you wrote, and tell the author.

## Scoring

Total 60. **Pass: 42 or more, and at least 12 of 24 in Part A and at least 18 of 36 in Part B.** Below that, redo what the table says, then re-take only the parts you missed after two days.

| Missed | Redo |
|---|---|
| Q1 or the idea of old-versus-current facts | Day 0 |
| Q2, Q3, B1 | Day 1, labs steps 3 to 5 |
| Q4, Q5, Q6, B2 | Day 2, sections 3 to 6 and the lab |
| Q7 | Day 3 (inventory and risks) and Day 2 section 8 |
| Q8, Q9 | Day 4 and Day 2 section 6 |
| Q10, Q11, Q12, B3 | Day 5, sections 1 to 4 and the lab |

Write your score and the misses in `ops-notebook/05-checkpoint1.md`: one line per miss, what you answered, what was right, the day you redid.
