# Day 2 - Kafka Connect inside out, then mapped to MSK Connect

| Block | Min |
|---|---|
| Recall gate | 5 |
| Core concepts (read, then redraw the picture yourself) | 35 |
| Lab: `labs/day02/README.md` | 110 |
| Exercises | 15 |
| Ops-notebook page | 10 |
| Teardown | 5 |
| **Total** | **180** |

## Why this matters

Your team owns the MSK Connect blueprint, feature teams create connectors from it, and you watch the inherited legacy ones. When one of them breaks you will not have a worker shell or a REST port. You will have status calls, logs and metrics.
So learn the machine where you can touch it: two local workers and the failure modes you will meet. Then map each local move to the MSK Connect equivalent, and note honestly where there is none.
By tonight you should be able to say, for a connector that shows RUNNING, why its data may still be stuck, and what the smallest safe action is.

## Recall gate

Answer from memory, no notes. Check against Day 1.
1. A topic has RF 3 and min ISR 2. One broker stops. Are `acks=all` writes accepted? Why?
2. What is the high watermark, and what can a consumer read relative to it?
3. Where is "how far has this consumer group read" stored, and does reading remove a record?
4. Name one signal that is a warning and one that is an outage (Day 1 section 7).
5. Why did the Day 1 lab use `fragile` with RF 1, and what did it show?

## Core concepts

Facts are quoted by id from `docs/superpowers/research/FACTS.md`. Status I (inferred) or K (check) is said aloud: "not confirmed". Sources on first use: Apache Kafka 3.9 docs https://kafka.apache.org/39/ (K ids), AWS MSK developer guide https://docs.aws.amazon.com/msk/latest/developerguide/ (M ids).

### 1. The parts

| Part | What it is | Go analogy |
|---|---|---|
| **Worker** | A JVM process that runs connectors and tasks and serves the REST API. Workers with the same `group.id` form one Connect cluster (K2: it must not clash with a consumer group id; default `connect-cluster`) | one replica of a service |
| **Connector** | Configuration plus a small control object. It decides how many tasks and what each gets. It moves no data itself | the deployment spec |
| **Task** | The thread that moves data. Source task: reads the outside system, writes to Kafka. Sink task: reads Kafka, writes outside. `tasks.max` is a ceiling, not a promise | a worker goroutine |
| **Converter** | Bytes <-> in-memory record, for key and for value (String, JSON, Avro). Set per worker, overridable per connector. Default on MSK: StringConverter (M9) | a codec |
| **Transform (SMT)** | A per-record step between task and converter. Chain them in config | HTTP middleware |
| **Plugin** | The jars that contain connector classes, converters, transforms. Found via `plugin.path` (K8: `connect-file-<version>.jar` is not on it by default; add its absolute path) | a module |

```
sink:    topic -> consumer -> converter(bytes->record) -> transforms -> task.put() -> outside system
source:  outside system -> task.poll() -> transforms -> converter(record->bytes) -> producer -> topic
```

A converter failure is the classic poison record: a task that expects JSON meets a plain string. That failure happens before the task code, and it is governed by the error settings in section 5.

### 2. Internal topics

Workers keep their shared state in three Kafka topics, not on disk: **configs** (connector and task configuration), **offsets** (where source connectors stopped), **status** (state of connectors and tasks).
Apache says: config has a single partition, offsets many, all replicated and compacted; create them by hand instead of auto-create (K1). Compacted means the log keeps the latest record per key, so it is a key-value store, not a history.
On MSK Connect the names are `__amazon_msk_connect_<offsets|status|configs>_<connector>_<id>` with 1, 25 and 5 partitions (config, offset, status), and they are **not removed when the connector is deleted** (M7). Reusing source offsets means setting `offset.storage.topic` in the worker configuration and giving the new connector the same name (M8).
Consequence for you: deleting and recreating a connector is not a clean slate. Offsets may outlive it, and you must know which.

### 3. Where "how far" lives: sink versus source

- **Sink**: the task is an ordinary Kafka consumer. Its progress is a consumer group offset, like any consumer you met on Day 1. The group is `connect-<connector name>` (K7: inferred. The Apache page was not found; the AWS role policy allows group `connect-*` (M13). Not confirmed, so the lab starts by listing groups).
  So **sink lag is consumer lag**: end offset of the topic minus the group's committed offset, readable with `kafka-consumer-groups.sh` and in CloudWatch lag metrics (O4, Day 5).
- **Source**: there is no topic being consumed. The task reads a file, a table, an API. It records its own position (a file byte position, a database cursor) in the **offsets topic**, keyed by the source partition. That is not a consumer group, so no lag number exists. The question "how far behind is the source" is answered by the outside system, plus `GET /connectors/{n}/offsets` (K3).
- Both are at-least-once: progress is saved after delivery, so a crash between delivery and save repeats records. Design sinks to accept duplicates.

### 4. State: connector versus task

`GET /connectors/{n}/status` (K3) returns one state for the connector and one per task: RUNNING, PAUSED, STOPPED, FAILED, UNASSIGNED.
The connector object is cheap and rarely fails. Tasks do the work and fail on bad data, bad credentials, a dead target. **A connector can be RUNNING while its only task is FAILED.** Nothing moves, and the top-level state is green.
Never read the connector state alone. Compare running tasks with `tasks.max`. A FAILED task carries a `trace` (a stack trace) in the status. It is not "stuck": the thread is gone and its consumer left the group, so nothing is polling.
On MSK Connect the matching metrics are RunningTaskCount, ErroredTaskCount and PausedTaskCount per connector (M11).

### 5. Errors: tolerance, retries, DLQ

Defaults (K5): `errors.tolerance=none`, `errors.retry.timeout=0`, `errors.log.enable=false`, DLQ topic name empty. So by default: one bad record fails the task at once, with no retry and no log line beyond the trace.
- `errors.tolerance=all` skips records that fail in the converter or a transform; it does not hide a dead target system, and a failure inside the sink's own write code is covered only if that plugin reports bad records (check per plugin). Used alone it is **silent loss**: the connector is green, records are gone.
- The **dead letter queue** (DLQ) is a topic that receives the raw failed records. It is a **sink-connector** setting only (K6). A source connector has no DLQ.
- Related settings (K6, read from the config page, read them again before relying on them): `errors.deadletterqueue.topic.replication.factor` default 3, `errors.deadletterqueue.context.headers.enable` default false (turn it on: the headers say which topic, partition, offset and exception), `errors.retry.delay.max.ms` 60000.
- Retry applies to transient errors only, and with a timeout of 0 nothing retries. A malformed record is not transient: retrying changes nothing.
- A DLQ with no alarm is a silent loss with a nicer name. Day 5 and 6 add the alarm.

### 6. Restart, stop, pause, resume

- `POST /connectors/{n}/restart` restarts the **connector object only**. Tasks are untouched unless `includeTasks=true`; `onlyFailed=true` narrows to failed ones; both default false (K3, K4). So a plain restart of a connector with a FAILED task changes nothing visible. This is the most common wasted five minutes.
- Restarting a task that fails on the same record fails the same way, and the trace you needed is replaced by a new one. Read first, restart second.
- `PUT .../pause` and `.../resume`: threads stay allocated, a sink stops reading. `PUT .../stop` ends the tasks and releases the consumer, state STOPPED; offsets can be read, altered with PATCH, or reset with DELETE only in that state (K3).
- On MSK Connect: restart exists (M5, launched 2026-08, extended to existing connectors 2026-11), but **it depends on the Connect version** (R1, https://docs.aws.amazon.com/msk/latest/developerguide/mkc-restart-connector.html): on 3.7+ it covers connector and tasks, or only failed tasks with `--only-failed-tasks`; on 2.7.1 it restarts only the connector instance, and `--only-failed-tasks` is rejected. Pause and resume exist (M6, 2026-10): paused connectors are still billed, and records that pass topic retention while paused are lost to the sink. The same retention trap applies locally.
  A STOPPED state, and PATCH on offsets, are not in FACTS for MSK Connect: not confirmed, check.

### 7. Worker loss and the rebalance delay

When a worker dies its tasks are unassigned. The leader worker waits `scheduled.rebalance.max.delay.ms` before giving them to the survivors, in case the worker comes straight back (e.g. a restart). Apache default 300000 ms, five minutes (K6); the lab sets 30000. Observed in the lab on 2026-11-30: if the lost worker was the group leader, tasks moved after about 12 s instead of 40 s, and the status API showed a stale RUNNING on the dead worker until then.
So after a hard loss: a few seconds to detect it, then up to the delay of nothing moving, then tasks restart elsewhere and re-read from their last saved offset. Expect duplicates (section 3). Tasks sit UNASSIGNED during the wait: that is expected, not a fault.
On MSK Connect the matching signals are WorkerCount and the rebalance metrics RebalanceTimeAvg, RebalanceTimeMax and RebalanceTimeSinceLast (M11). You cannot set this delay yourself: `scheduled.rebalance.max.delay.ms` is on the list MSK Connect does not support in a worker configuration (W1, https://docs.aws.amazon.com/msk/latest/developerguide/msk-connect-supported-worker-config-properties.html).

### 8. Mapping: self-managed Connect <-> MSK Connect

| Self-managed (what you do locally) | MSK Connect | What changes for you |
|---|---|---|
| Worker process, `connect-distributed.sh` | Managed workers; capacity is yours to set, quota 10 workers per connector (M10) | No process to log into |
| `worker.properties` | Worker configuration resource; default is StringConverter for key and value (M9) | Change it with an update call (M4) |
| `plugin.path` jars | Custom plugin; quota 100 (M10) | Swap by update, offsets kept (M4) |
| REST on port 8083 | **No REST API to the workers.** Use the MSK Connect API calls instead: update (M2, M3, M4), restart (M5), pause and resume (M6) | No `GET /status` with trace and no `PATCH /offsets`: not confirmed, check. Read state from the API, task errors from logs (M12), health from metrics (M11) |
| Update connector config with `PUT .../config` | `UpdateConnector`: capacity, connectorConfiguration, plugins, workerConfiguration (M2). `connector.class` cannot change; config and worker settings go in separate requests; worker settings need state RUNNING or PAUSED (M3) | Two requests, not one |
| Kafka version = whatever you start | Runs Connect 2.7.1, 3.7.x or 3.9.x (M1). **Connect version cannot be changed by update**: `UpdateConnector` has no such field, so a new connector is needed (M2, inferred from the request body, not confirmed) | Version change = create new, plan offset reuse (M8) |
| `tasks.max` | **Autoscaled capacity overrides `tasks.max`**; a sink cannot use more tasks than partitions; on 2.7.x the default RangeAssignor limits active sink tasks to the partition count of the largest single topic (M14) | Compare running tasks with partitions, not with `tasks.max` |
| Internal topics you create | Created for you, named per connector, kept after delete (M7) | Inventory orphans; offsets may be reused (M8) |
| Group `connect-<name>` | Role must allow `connect-*` groups and `__amazon_msk_connect_*` topics (M13); group name itself inferred (K7) | Check lag by group, as locally |
| Log on the worker | CloudWatch Logs, S3 or Firehose, rate limited: lines can be dropped; secrets in non-PASSWORD settings can print (M12) | A missing line is not proof of no event |
| Config providers | Connectors restart often by default; `config.action.reload=none` stops that (M15) | Surprise restarts are a setting |
| (nothing) | Restart, pause/resume, plugin and worker updates are all 2026 features (M4, M5, M6). Old runbooks that say "delete and recreate" predate them | Prefer the new calls; they keep offsets (M4) |

### 9. First five minutes on a sick connector

Read-only first. Do not restart anything in these minutes.
1. **State and tasks.** Connector state, then every task state and worker. Locally `GET /connectors/{n}/status`; on MSK, the connector state from the API plus ErroredTaskCount and RunningTaskCount (M11). Compare running tasks with expected (M14).
2. **Trace.** Local: `jq -r '.tasks[].trace'`. MSK: the task error in the logs (M12; the trace being there is inferred: not confirmed). Copy it out before any restart.
3. **Lag or offsets.** Sink: `kafka-consumer-groups.sh --describe --group connect-<n>`: does the committed offset sit before a specific record? Source: `GET /connectors/{n}/offsets`, and check the outside system.
4. **Last change.** Was there a config, plugin, worker or role change (M4, M13) or a rebalance (M11) just before?
5. **Smallest safe action.** Transient or worker loss: restart only failed tasks (`includeTasks=true&onlyFailed=true`; on MSK `--only-failed-tasks`, Connect 3.7+ only, R1). Poison record: fix the cause, or send to a DLQ, never `tolerance=all` alone. Wrong offsets: stop, alter, resume, then expect duplicates.

## Lab

Follow `labs/day02/README.md`: about 110 minutes, 7 steps (a to g) with a prediction each. Answers and symptom tables in `labs/day02/SOLUTION.md`.
Status: run end to end once on 2026-11-30, then corrected; see the lab README. Stack: `labs/local/lab.sh up-connect`, two workers on http://localhost:18083 and http://localhost:18084, `apache/kafka:3.9.2` (V5). If a command does not behave as written, write down what you saw; that is data for the author.

## Exercises

1. A sink connector shows RUNNING, its single task FAILED, and the group offset is 3 below the topic end. A teammate says "restart the connector". What do you answer, and what do you read first?
   **Hint:** K4, and what a plain restart touches.
   **Solution sketch:** A plain restart restarts the connector object only, the task stays FAILED. Read the task trace and the group offset first (the offset points at the record the task cannot pass). Then fix the cause and restart only failed tasks.
2. A feature team sets `errors.tolerance=all` "so it stops failing". What do they now lose, and what do you ask them to add?
   **Hint:** where does a skipped record go?
   **Solution sketch:** Nowhere: the record is dropped, the connector stays green. Add a DLQ with context headers and an alarm on records arriving in it.
3. A legacy MSK connector has `tasks.max=8`, autoscaling on, and reads a topic with 3 partitions. How many tasks can do work?
   **Hint:** M14, two parts.
   **Solution sketch:** At most 3 (a sink cannot use more tasks than partitions), and autoscaling overrides `tasks.max`, so the 8 means nothing. Compare RunningTaskCount with 3.
4. You must move a connector from Connect 2.7.1 to 3.9.x on MSK Connect. Which call do you reach for, and why is it wrong?
   **Hint:** M2.
   **Solution sketch:** `UpdateConnector`. It has no version field (M2, inferred), so create a new connector. To keep source offsets, set `offset.storage.topic` in a worker configuration and reuse the name (M8). Sink offsets: group `connect-<name>` (K7, inferred) is a consumer group, so check it carries over: not confirmed, test first.
5. A worker dies at 10:00:00 and `scheduled.rebalance.max.delay.ms` is 300000. At 10:02 the sink's lag is growing and its task is UNASSIGNED. Is that a bug?
   **Hint:** section 7.
   **Solution sketch:** No. The leader is waiting for the worker to return; reassignment comes after about five minutes. If the delay is too long for the business, discuss lowering it; do not restart other workers.

## Common mistakes

| Mistake | How you notice | Instead |
|---|---|---|
| Reading the connector state as health | RUNNING, but lag grows or output stops | Read every task state and compare with expected tasks |
| `restart` and expecting tasks to restart | Task still FAILED after "success" | `includeTasks=true&onlyFailed=true`, after reading the trace (K4) |
| Restarting before copying the trace | New trace shows the same error, first context lost | Save status JSON first |
| `errors.tolerance=all` with no DLQ | Output has fewer records than input, nothing red | DLQ, context headers, alarm |
| Treating a source like a sink | Searching for a consumer group lag that does not exist | Read the source offset and the outside system |
| Delete and recreate to fix | Duplicates, or a gap, or old offsets reused by accident | Update, restart, or stop/alter/resume (M4, M8) |
| Assuming `tasks.max` is what runs | Fewer running tasks than the config says | Count partitions and autoscaling (M14) |

## Done when

- Predictions P1 to P12 are written before you ran each step, and you know which you got wrong and why.
- You can explain, in your words, why the sink offset stayed before the poison record, and what a duplicate after PATCH means.
- You measured the failover time and compared it with 30000 ms.
- The triage card in `labs/day02/SOLUTION.md` is in your ops notebook in your own words.
- Connectors are deleted, files cleaned.

## Spaced review

Answer tomorrow, no notes: (1) Day 1: which two settings decide an accepted write? (2) Which state shows a failed connector task, and which command restarts only it? (3) Where does a source connector keep its position?

## Teardown

Delete the three connectors (README step g), then `rm -f labs/local/data/*.txt` from the `msk_operator` folder. Keep the stack for Day 4, or `labs/local/lab.sh down`. `labs/local/lab.sh wipe` removes data and volumes; use it if you want the internal topics gone too.

## Ops-notebook page for today

Create `ops-notebook/02-connector-triage.md` (your own folder, not shipped filled in). One page: the "connector triage card" at the end of `labs/day02/SOLUTION.md`, rewritten in your words, with the MSK column filled for the clusters you inherited, and every unknown marked "ask".

## Depth if you want it

- `../../content/day07.md`, sections "What Kafka Connect actually is, and why it exists" and "Source connectors vs. sink connectors". The older path may carry facts that are now stale: check against FACTS.md.
- `../../content/day03.md`, sections "How consumer group coordination works" and "Consumer lag, precisely".
