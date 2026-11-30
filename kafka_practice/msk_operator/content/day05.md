# Day 5 - Monitoring as code, then checkpoint 1

| Block | Min |
|---|---|
| Recall gate | 5 |
| Core concepts (read, then draw the dashboard yourself) | 30 |
| Lab: `labs/day05/README.md` | 60 |
| Exercises | 10 |
| Ops-notebook page | 10 |
| Checkpoint 1: `content/checkpoint1.md`, no notes | 60 |
| Teardown | 5 |
| **Total** | **180** |

## Why this matters

You inherit connectors that nobody watches properly, and your blueprint (Day 6) will create new ones. A green connector in the console tells you almost nothing (Day 2: RUNNING with every task FAILED). So the question for today is not "which graphs", it is "which four questions must an alarm answer, and what does each alarm do when the data stops".
By tonight you should have a Terraform module that turns a list of connectors into alarms, a rule for every `treat_missing_data` choice, and a first review of what the estate you inherited is missing.
The afternoon ends with checkpoint 1: Days 0 to 5, no notes.

## Recall gate

Answer from memory, no notes. Check against Day 2.
1. A sink connector shows RUNNING and its only task is FAILED. Which two numbers show it, and what does a plain restart touch?
2. `tasks.max` is 8, autoscaling is on, the topic has 3 partitions. How many tasks can work?
3. Where does a sink keep "how far", and where does a source?
4. What does `errors.tolerance=all` without a DLQ cause?
5. On MSK Connect 2.7.1, what does restart do and what is rejected?

## Core concepts

Facts are quoted by id from `docs/superpowers/research/FACTS.md`. Status I (inferred) or K (check) is said aloud: "not confirmed". Sources on first use: AWS MSK developer guide https://docs.aws.amazon.com/msk/latest/developerguide/ (M, W, R ids), AWS Knowledge MCP skill `managing-amazon-msk`, reference `monitor-and-alarm.md` (O ids), Apache Kafka 3.9 docs https://kafka.apache.org/39/ (K ids).

### 1. Four questions

Every alarm you write answers exactly one of these. If you cannot say which, delete it.

| Question | Meaning | Signals (free metrics, M11, O4) |
|---|---|---|
| **Is it running?** | the machine exists and the tasks are up | RunningTaskCount, ErroredTaskCount, PausedTaskCount, WorkerCount |
| **Is it moving?** | records pass through | SinkRecordReadRate (sink), SourceRecordPollRate (source) |
| **Is it keeping up?** | the backlog is not growing | EstimatedMaxTimeLag, MaxOffsetLag, SumOffsetLag per consumer group (sinks only) |
| **Is it losing?** | records vanish without a red light | DLQ growth, skipped records. No built-in metric (L3) |

The fourth is the dangerous one, and the one with the least support. M11 lists no DLQ-rate or skipped-record metric. Two routes exist (L3): custom JMX metrics through a plugin approach, or the DLQ topic's own rate via topic-level cluster metrics, which are a **paid** monitoring level (PER_TOPIC_PER_BROKER). The module uses a third, which is an **inference, not confirmed**: a consumer group of your own on the DLQ topic whose lag (a free DEFAULT metric, O4) counts the records nobody has triaged. It only works if that group commits offsets only after a human has looked. Try it on a test cluster before you rely on it.

### 2. Signals versus causes

A signal says "something is wrong for the business". A cause says "this part is broken". Page on signals; look at causes while you diagnose.

| Page a human (signal) | Look at while diagnosing (cause) |
|---|---|
| Running tasks below expected, for long enough | CpuUtilization, MemoryUtilization, rebalance metrics (M11) |
| Lag above what the consumer of the data can tolerate | WorkerCount, TaskStartupSuccessPercentage |
| Errored task | the task error in the logs (M12) |
| Offline partitions, under min ISR (O3) | broker CPU, disk (O3), URP |

CPU at 70 percent is not an incident if lag is flat. Lag growing with CPU at 10 percent is one. Alarm on the first kind of thing only when it predicts an outage you cannot react to in time: disk (O3: 85 percent) is the standard example, because a full disk is not undoable by a restart.

### 3. Why connector state is not health

The connector state (RUNNING, PAUSED, FAILED, ... D1) describes the control object. It can be RUNNING with every task FAILED (Day 2). Health is the number of tasks that run compared with the number that **should**.
"Should" is not `tasks.max`: autoscaled capacity overrides it, a sink cannot use more tasks than partitions, and on 2.7.x it is capped at the largest single topic's partition count (M14). So `expected_tasks` in the module is an input you work out per connector, and you check it against a live RunningTaskCount once. A wrong value gives a permanent false alarm or a permanent blind spot.
Restart does not prove health either: RESTART_COMPLETE only means the restart ended; a task may fail again. Check RunningTaskCount, ErroredTaskCount, TaskStartupSuccessPercentage and the read or poll rate (R2).

### 4. Metric traps

| Trap | What happens | Rule |
|---|---|---|
| Average on lag | One stuck partition hides inside the mean | Lag alarms use **Maximum** (O4) |
| Default `treat_missing_data` (`missing`) | A deleted or unreachable connector stops publishing; the alarm goes INSUFFICIENT_DATA and nobody is paged | Choose per alarm, write why (see below) |
| Idle topic | Throughput alarm pages every night | Opt in per connector, only where input never stops |
| Autoscaling changes the number of tasks | A fixed `expected_tasks` alarms after each scale event, or never | Compute the lowest count that is fine; alarm on that |
| Rebalance after worker loss | Tasks sit UNASSIGNED up to the rebalance delay: five minutes by Apache default (K6), and you cannot change it on MSK Connect (W1) | Task alarm windows longer than that, default 10 min |
| Counting in the wrong namespace | The alarm exists and is permanently INSUFFICIENT_DATA | Confirm the namespace once (N1, below) |

How the module chooses `treat_missing_data`:
- **breaching** for RunningTaskCount, WorkerCount, throughput and ActiveControllerCount: no data means the thing is gone or not reporting, and that is never fine.
- **notBreaching** for ErroredTaskCount, PausedTaskCount, lag and DLQ lag: they only describe a problem when they exist, and the running-tasks alarm already covers "gone".
- **missing**, plus a notification on INSUFFICIENT_DATA, for cluster alarms: those metrics read zero when healthy, so no data means the monitoring path broke, which a human should hear about but is not an outage.
A choice is only deliberate if you can name the alarm that catches the case it leaves open.

**N1, not confirmed.** The MSK Connect metrics are in a CloudWatch namespace that no page read states. The module defaults to `AWS/KafkaConnect` as a variable. Confirm on a test account: `aws cloudwatch list-metrics --profile PROFILE --region REGION --metric-name RunningTaskCount`. Dimension names are as in M11 (`ConnectorName`) and O4 (`Cluster Name`, `Consumer Group`, `Topic`); the broker dimension `Broker ID` and the cluster namespace are not in FACTS either, so the same command confirms them.

### 5. Cluster alarms (O3)

OfflinePartitionsCount Sum > 0. UnderMinIsrPartitionCount average >= 1. UnderReplicatedPartitions Sum > 0 for 15 minutes (a rolling restart makes it brief and expected, O1). ActiveControllerCount Maximum < 1 for 5 minutes. KafkaDataLogsDiskUsed > 85. CpuUser plus CpuSystem > 60.
CpuUser and CpuSystem are two metrics: the module adds them with metric math (`user + system`) and alarms on the sum. Which alarms need `Broker ID` and which only `Cluster Name` is not in FACTS: the module puts the controller and offline-partition alarms on the cluster and the other four per broker. If `list-metrics` shows otherwise, change the dimensions, not the thresholds.

### 6. Logs and their limit

Connector logs go to CloudWatch Logs, S3 or Firehose, and are **rate limited: lines can be dropped**. Settings not typed PASSWORD can print secrets (M12, https://docs.aws.amazon.com/msk/latest/developerguide/msk-connect-logging.html). Two rules follow:
- An empty log is not proof that nothing happened. Alarm on metrics; use logs to explain, not to detect.
- Treat the log group as sensitive. Retention and access are part of the blueprint (Day 6).

### 7. Dashboard sketch

One row per question, one column per connector. Order matters: a reader scans top to bottom and stops at the first red.

```
                 orders-s3-sink    customers-cdc    audit-http     metrics-es
Running?         tasks 6/6 ###     1/1 ###          4/4 ###        2/2 ###
  (Min vs expected, ErroredTaskCount as a red marker)
Moving?          read rate ~~~~    poll rate ~~     (blank: bursty) read rate ~~~
Keeping up?      max lag s ___     (n/a source)     max lag s _    max lag s ___
Losing?          DLQ lag 0         (n/a source)     -              -
Cluster strip:   offline 0 | under min ISR 0 | URP 0 | controller 1 | disk % | cpu %
```

Blank cells are honest: "n/a" and "off by design" are information. A dashboard with nothing blank usually hides a missing alarm.

### 8. Alarm to runbook

Each alarm must answer "what do I do at 03:00" in its description. The module appends a `runbook_url` to every alarm description. The runbook is your ops-notebook page for that alarm: first read-only look (Day 2 section 9), the smallest safe action, who to call. An alarm with no runbook is a pager with a surprise.

### 9. Reviewing the inherited estate

Run this against the Day 3 inventory, per connector:
1. Is there any alarm at all? Which of the four questions does it answer?
2. Does `expected_tasks` (what the alarm believes) match reality (partitions, autoscaling, version)?
3. What does the alarm do when data is missing?
4. Is a DLQ configured, and who looks at it? `errors.tolerance=all` without a DLQ is the first risk (K5).
5. Is the alarm's action an SNS topic someone reads?
6. Sources: what watches the outside system's lag?
Result: a table with one row per connector and one column per question; blank cells become tickets.

## Lab

Follow `labs/day05/README.md`: about 60 minutes. Design alarms for four described connectors on paper first, then fill the module variables, then `terraform init`, `validate` and `test` on your own machine. An optional read-only metric listing on the company test account settles N1. No apply, no plan, on any company account. Answers in `labs/day05/SOLUTION.md`.
Status: validated and tested with a mock provider on 2026-11-30 (9 of 9); never planned or applied against AWS. If something fails, write down what you saw; that is data for the author.

## Exercises

1. A teammate adds an alarm "RunningTaskCount below 1" to every connector "to keep it simple". Which connector failure does it still miss, and what do you change?
   **Hint:** a connector with 6 tasks, 5 of them FAILED.
   **Solution sketch:** It passes while one task runs. Compare with expected tasks per connector (M14 for how to count), and add ErroredTaskCount above 0.
2. The no-throughput alarm for `customers-cdc-source` paged three nights in a row. Fix it without deleting the alarm idea.
   **Hint:** where does the data come from?
   **Solution sketch:** The source reads a quiet database. Turn the module's `no_throughput_minutes` off for it, and watch the outside system's lag and ErroredTaskCount instead.
3. You alarm on EstimatedMaxTimeLag with the Average statistic and a 600 s threshold. One of six partitions is stuck for an hour and nothing fires. Why?
   **Hint:** O4.
   **Solution sketch:** An average over partitions dilutes the stuck one. Use Maximum.
4. A connector was deleted by mistake on Friday. Monday you find the running-tasks alarm in INSUFFICIENT_DATA since Friday. What was wrong, in one line?
   **Hint:** the default for missing data.
   **Solution sketch:** `treat_missing_data` was `missing`; it must be `breaching` for this alarm.
5. Autoscaling for a 2.7.1 sink goes between 1 and 3 workers, topics have 4 and 2 partitions. What `expected_tasks` do you set, and what do you check before trusting it?
   **Hint:** M14.
   **Solution sketch:** 4 (largest single topic on 2.7.x). Check a live RunningTaskCount over a day or two, including a scale event.

## Common mistakes

| Mistake | How you notice | Instead |
|---|---|---|
| Reading connector state as health | Green console, lag growing | Alarm on running tasks versus expected |
| Default `treat_missing_data` everywhere | Dead connector, quiet pager | Choose per alarm, write the reason |
| Throughput alarm on an idle topic | Pages at 03:00 for nothing, then ignored | Opt in only where input never stops |
| Average on lag | One stuck partition not seen | Maximum |
| Trusting an unconfirmed namespace | Alarms stay INSUFFICIENT_DATA | Run the read-only `list-metrics` once (N1) |
| Alarm without a runbook link | Responder starts from nothing | `runbook_url` on every alarm |
| Believing the log is complete | Missing line used as proof | Logs are rate limited (M12); use metrics to detect |

## Done when

- Your paper table was written before you opened the module, and you know which of P1 to P5 you got wrong and why.
- `terraform validate` and `terraform test` ran on your machine, or you wrote down exactly where they failed.
- You can state for each `treat_missing_data` value in the module which other alarm catches the case it leaves open.
- N1 is settled (step d) or marked "ask" on your page.
- Checkpoint 1 is done, scored with its key, and you have redone the days it points to.

## Spaced review

Answer tomorrow, no notes: (1) Which statistic for lag, and why? (2) Which of the four questions has no built-in metric? (3) Why is `tasks.max` the wrong value for `expected_tasks`?

## Teardown

Delete `labs/day05/mine.tfvars` and `labs/day05/alarms/tests/mine.tftest.hcl` if you made them. Nothing was created in AWS. Keep the local stack for Day 6 or `labs/local/lab.sh down`.

## Ops-notebook page for today

Create `ops-notebook/05-alarm-review.md` (your own folder, not shipped filled in). One page: the four-question table for each inherited connector you know, what alarm answers each cell today (or "none"), the `treat_missing_data` rule, N1 result, and the first three alarms you want, each with a runbook line.

## Depth if you want it

- `../../content/day06.md` is the older MSK-on-AWS day; it carries a warning banner and facts may be stale: check against FACTS.md.
- Day 4 for the incident drills these alarms are supposed to catch.
