# Day 4 - Lag, errors and connector incidents

| Block | Min |
|---|---|
| Recall gate | 5 |
| Core concepts (read, then redraw the lag-pattern table yourself) | 40 |
| Lab: `labs/day04/README.md` (5 drills) | 100 |
| Exercises | 15 |
| Ops-notebook page | 15 |
| Teardown | 5 |
| **Total** | **180** |

## Why this matters

Alerts reach you as numbers: lag rising, a DLQ growing, a connector RUNNING while nothing moves. Today you learn just enough consumer group mechanics, delivery semantics and converter behaviour to read those numbers, and the MSK Connect actions you may take, with their traps.
Then you practise: five pages ("Alert: ..."), each a fault injected into the local stack. You diagnose before reading the cause, then write the runbook entry. No AWS calls today.

## Recall gate

Answer from memory, no notes. Check against Days 2 and 3.
1. Which rule rows need a new connector to fix, and why?
2. A sink's consumer group: what is its name pattern, and is that confirmed?
3. What does a plain restart touch on Connect 3.7+, and on 2.7.1?
4. Where does a source connector keep its position?
5. Why is "no risk row" not "healthy"?

## Core concepts

Facts are quoted by id from `docs/superpowers/research/FACTS.md`. Status I (inferred), K (check) and B (blog) are said aloud: "not confirmed". Sources on first use: AWS MSK developer guide https://docs.aws.amazon.com/msk/latest/developerguide/ (M, R ids), Apache Kafka 3.9 docs https://kafka.apache.org/39/ (K ids), AWS Knowledge skill `troubleshoot-consumer-lag.md` (L ids). Numbers that are client defaults are not given: they change by version, read your client's documentation.

### 1. Consumer groups, enough to diagnose

- A **group** is a set of consumers sharing a `group.id`. The broker side **group coordinator** gives each partition of the subscribed topics to at most one member. So one partition is read by one member, however many members exist. Extra members sit idle.
- Progress is a **committed offset** per partition, stored in the internal topic `__consumer_offsets`. **Lag** is the log end offset minus the committed offset. It is a count of records, not time. `EstimatedMaxTimeLag` is the time version (O4).
- A **rebalance** is the group re-dealing partitions. Triggers: a member joins; a member leaves or is removed; a member stops heartbeating for longer than `session.timeout.ms` (AWS guidance 45000 to 60000, O1); a member does not call `poll()` again within `max.poll.interval.ms` (slow processing counts as leaving); the topic's partition count changes; a pattern subscription matches a new topic.
- During an **eager** rebalance every member gives up all partitions and nothing is consumed until the new deal. **Cooperative** assignment (`CooperativeStickyAssignor`) moves only the partitions that change owner. On MSK Connect worker configurations `consumer.partition.assignment.strategy` is allowed (W1); on 2.7.x the default RangeAssignor limits active sink tasks (M14).
- **Static membership** (`group.instance.id`) lets a member restart and keep its partitions if it returns within the session timeout: a rolling deploy then causes no rebalance. The price is that a really dead member is noticed only after the timeout.
- **Reading a rebalance storm:** lag sawtooth, members joining and leaving in the logs, processing time per batch close to `max.poll.interval.ms`. Fix the cause (smaller batches, slower poll limit, stable members), not the symptom.
- On Connect, the worker group (`group.id` of the workers, K2) is separate from each sink's group (`connect-<name>`, K7, inferred). A worker rebalance reassigns tasks; after a worker is lost the leader waits `scheduled.rebalance.max.delay.ms` (K6) before reassigning. On MSK Connect you see this as WorkerCount and the Rebalance metrics (M11).

### 2. Lag patterns (L1)

| What you see | Likely cause | First check |
|---|---|---|
| All groups, all partitions lag | Brokers (disk, CPU, network, under-replication) | Cluster alarms (O3), not the clients |
| Only some partitions lag | Skew: a **hot key**, or a stuck member | Lag per partition; which keys land there |
| One group lags, others do not | That group's client: slow processing, errors, too few members | Group state, members, logs |
| Lag spiked, then falls | Maintenance, a restart, a rebalance | Time of the spike against changes |
| Lag but no members, or state empty | Consumers stopped | Who runs them; Connect: status of tasks |
| Lag flat and non-zero, records old | Consumer blocked: poison record, hanging transaction | Section 3 |

**More partitions do not fix a hot key** (L1): the key still hashes to one partition, and changing the count changes which partition a key maps to, which breaks per-key order across the change. For a sink one partition is one task (M14), so `tasks.max` cannot help either. Fix the key (design), or make the one consumer faster.
Also: "no lag" is not "healthy". A group that reads nothing (wrong topic, no assignment) shows no lag at all. Compare the log end offset with what you expect to have arrived.
Metrics you will alarm on (Day 5): `EstimatedMaxTimeLag`, `MaxOffsetLag`, `SumOffsetLag`, statistic Maximum, per group and topic (O4).

### 3. Hanging transactions (L2)

A producer that uses transactions writes records then commits or aborts. A consumer with `isolation.level=read_committed` cannot read past the first record of an **open** transaction: its position stops at the last stable offset. If the transaction never ends ("hanging", for example the producer died), that partition's lag grows while other partitions are fine. `kafka-transactions.sh find-hanging` lists candidates (L2). Aborting one is an intervention on someone else's data: other subcommands of the tool exist, but their use is not in FACTS (not confirmed), so use `--help`, and only with the owner.
Most Connect sinks read with the default isolation level, so this shows up for application consumers more than for sinks. Today it is a symptom to recognise, no drill.

### 4. Delivery semantics and their limits

- Connect source and sink are **at-least-once** (Day 2): progress is saved after delivery, so a crash or an offset move repeats records. Plan for duplicates: idempotent targets, keys, upserts.
- The **idempotent producer** removes duplicates caused by the producer's own retries to one partition. It does not remove duplicates caused by your consumer re-reading.
- **Exactly-once** in Kafka means a read-process-write cycle inside Kafka, using transactions. It does not help when the target is outside Kafka and not transactional (a file, a REST call, most databases without upserts), when `errors.tolerance=all` drops a record, or when the consumer reads from the wrong offset. Connect has a source-side exactly-once option on newer versions: not in FACTS, not confirmed for MSK Connect, do not assume it.
- "Lost" and "duplicated" are the two outcomes of a wrong guess about where the offset was. Always ask: where was the offset before, where is it now, who wrote after it?

### 5. Converters and schemas, enough to read an error

A converter turns bytes into a Connect record and back, for the key and for the value separately (Day 2). The default on MSK is `StringConverter` for both (M9), and key and value converters are required in a custom worker configuration (W1).
- **JsonConverter** with `schemas.enable=true` expects an envelope `{"schema": ..., "payload": ...}`; with `false` it expects plain JSON. A producer that writes plain JSON into a topic read with `true` fails every record.
- **Avro and similar** need a schema registry and a framing header on each record. A plain-text record fails with an error about a bad magic byte or a registry lookup.
- **Reading the trace:** the outer exception says the error handler's tolerance was exceeded. The next one down names the converter ("Converting byte[] to Kafka Connect data failed due to serialization error"). The innermost names what was wrong with the bytes. Read from the bottom up.
- **A "harmless" worker default change** (a different default converter in a worker configuration, an update allowed on existing connectors, M4) changes every connector that does not set its own converter. If a connector sets its own, the default does not touch it. Compare the connector's explicit converters with the worker's before and after.
- A schema change by a producer is a contract change. Adding an optional field is usually safe; changing a type or format is not. Schema registry depth is in the older path (Depth, below).
- **DLQ (sink only, K6):** with `errors.deadletterqueue.topic.name` set and `errors.deadletterqueue.context.headers.enable=true`, each failed record is copied with headers saying which topic, partition, offset and exception. A growing DLQ is the signal; there is no built-in DLQ-rate metric in M11, so alarm on the lag of a group reading the DLQ (O4) or on topic metrics (L3, inferred, not confirmed). Replaying a DLQ without fixing the cause refills it.

### 6. MSK Connect actions and their traps

You have no REST port on MSK Connect: only lifecycle API calls, metrics and logs (Day 2).

| Action | Rule | Trap | Facts |
|---|---|---|---|
| Restart | Connect 3.7+: connector and tasks, or only failed tasks. 2.7.1: connector instance only; `--only-failed-tasks` gets a 400; no per-task restart | A complete restart is not health: tasks may fail again. Read RunningTaskCount, ErroredTaskCount, TaskStartupSuccessPercentage, SinkRecordReadRate or SourceRecordPollRate | M5, R1, R2 |
| Restart state | The restart page says RUNNING is needed; the pause page says a PAUSED connector can also be restarted. The pages disagree | Not confirmed: test on a non-critical connector | R3 |
| Pause / resume | Pause needs RUNNING, resume needs PAUSED | Paused connectors bill at full capacity, records past retention are lost to the sink, FAILED tasks stay failed through both | M6, R4 |
| Update | Configuration and worker settings in separate requests; worker settings need RUNNING or PAUSED; `connector.class` cannot change | Rolls back if tasks fail that did not before, or fewer tasks run; `skipHealthValidation` turns that off. Needs free IPs for old and new workers | M3, M4, R6 |
| Lifecycle | Operations are asynchronous; one at a time | "Call accepted" is not "done": poll `DescribeConnectorOperation` (`errorInfo`) and `ListConnectorOperations` | R5 |
| Failure codes | `ConnectorNotReachedTargetState`, `NotFound` (for example internal topics deleted: update the configuration to recreate them), `BrokerAuthenticationFailure`, `BrokerUnreachable`, `BrokerNamesUnresolvable`, `InsufficientFreeAddressesInSubnet` | Each points at a different layer: Kafka identity, network, DNS, subnet | R7 |
| Stuck UPDATING | No final operation state | Open an AWS Support case; do not stack more calls | R8 |

Safe order: read state and errors, copy them out, pick the smallest action, do it once, wait for the operation to finish, verify with metrics. A restart that did not change the metrics is information, not a failure to repeat.

### 7. Triage and runbooks

1. Classify with the table in section 2 (everything, some partitions, one group, a spike).
2. Read before acting: state of connector and each task; the trace or log line; lag per partition; what changed.
3. Smallest action that is reversible; say what "fixed" looks like as a number before you act.
4. Verify with that number; if not, roll back or escalate.
A runbook is that sequence written for someone at 3 a.m.: **symptom, check, decide, act, verify, rollback, escalate**. `labs/day04/RUNBOOK-TEMPLATE.md` is the skeleton. A runbook that says "restart it" with no check, no verify and no rollback is a wish.

## Lab

Follow `labs/day04/README.md`: about 100 minutes, 5 drills on the local stack with FileStream connectors and console tools. Faults go in with `labs/day04/fault.sh N` and out with `labs/day04/fault.sh clean`. Answers in `labs/day04/SOLUTION.md`: read a drill's solution only after writing your diagnosis.
Status: all five faults were injected on 2026-11-30; see the lab README. Stack: `labs/local/lab.sh up-connect`, `apache/kafka:3.9.2` (V5). If a command does not behave as written, write down what you saw; that is data for the author.

## Exercises

1. Lag is high on every partition of one topic for every group. Is the problem in a connector? Where do you look?
   **Hint:** L1, first row.
   **Solution sketch:** No: all groups and partitions point to brokers. Check cluster alarms (O3), under-replicated partitions, disk and CPU, not the clients.
2. A team asks you to raise partitions from 3 to 12 to fix lag on one partition. What do you ask first?
   **Hint:** section 2.
   **Solution sketch:** What is the key, and does one key dominate? If yes, 12 partitions change nothing for that key and change the key-to-partition map. Show them lag per partition and a key count.
3. A connector's restart on 2.7.1 returns success and the task is still FAILED. Is that a bug?
   **Hint:** R1, R2.
   **Solution sketch:** No: restart on 2.7.1 does not restart tasks. Read the error, fix the cause, and plan the version move; there is no per-task restart on MSK Connect.
4. Why can exactly-once not rescue a sink that writes to a file or a plain REST API?
   **Hint:** section 4.
   **Solution sketch:** The guarantee covers the read-process-write cycle inside Kafka. The write outside is not part of the transaction, so a crash between delivery and offset save repeats it. Make the target idempotent.
5. You pause a failing sink "to stop the noise" and leave for the weekend. What can go wrong?
   **Hint:** M6, R4.
   **Solution sketch:** It still bills, FAILED tasks stay failed, and records past topic retention are lost to the sink. Compare retention with how long you will pause.

## Common mistakes

| Mistake | How you notice | Instead |
|---|---|---|
| Adding partitions or `tasks.max` for a hot key | Same partition lags, key map changed | Prove the skew with keys; fix the key or consumer speed |
| Treating zero lag as healthy | Output is empty while lag is 0 | Compare end offsets with what should have arrived; check assignment |
| Restarting before saving the error | Same failure, original trace gone | Copy state and error first |
| Restarting on 2.7.1 and expecting task restart | State unchanged | R1: read the cause, plan the version move |
| `errors.tolerance=all` with no DLQ and no alarm | Output is short, nothing red | DLQ with headers, alarm on its group lag |
| Replaying a DLQ before the cause is fixed | DLQ refills | Fix the producer or converter first |
| Restarting two brokers close together | Writes fail with acks=all | One at a time, wait for full ISR (O1, O2) |

## Done when

- All 5 diagnoses are written before you read `SOLUTION.md`, and you know which you got wrong.
- `fault.sh clean` ran and left no `d4-` connector, group, topic or file.
- You wrote runbook entries for at least 3 drills using `labs/day04/RUNBOOK-TEMPLATE.md`, each with a number that says "fixed".
- You can explain why more partitions do not fix a hot key, and what tasks do on a 1-partition topic.

## Spaced review

Answer tomorrow, no notes: (1) Day 3: which fact makes a rebuild of a source risky? (2) Which two settings from Day 1 decide whether an `acks=all` write is accepted? (3) Name three rebalance triggers.

## Teardown

```
labs/day04/fault.sh clean
```

Then check that nothing is left: `labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092 --list` shows no `d4-` topic, and `ls labs/local/data` shows no `d4-` file. Keep the stack for Day 5, or `labs/local/lab.sh down`.

## Ops-notebook page for today

Create `ops-notebook/04-incident-runbooks.md` (your own folder, not shipped filled in). Three to five runbook entries from the drills in the template's seven parts, each with the number that means "fixed", plus a table "MSK Connect action, what it does on 2.7.1, what it does on 3.7+" in your words, with unknowns marked "ask" or "check".

## Depth if you want it

- `../../content/day03.md`, sections "What triggers a rebalance", "Cooperative-sticky rebalancing (KIP-429)", "Consumer lag, precisely", "Static group membership".
- `../../content/day02.md`, sections "What the idempotent producer actually prevents" and "Why manual commit-after-processing gives at-least-once, not exactly-once".
- `../../content/day12.md`, sections on schema compatibility. The older path may carry facts that are now stale: check against FACTS.md.
