# Day 2 lab - solution and reasoning

Status: not run by anyone as of 2026-11-30. Answers are reasoned from Kafka and Connect design and from FACTS.md ids; where behaviour depends on timing or version the text says so.
If your observation differs, trust the observation, then find out why. Do not edit the answer to fit.

## P1 - plugins

The jar on `plugin.path` supplies `FileStreamSinkConnector` and `FileStreamSourceConnector` (K8). The list may also show other classes that sit on the worker classpath (the mirror connectors, for example); that depends on the image and was not checked. Aliases work because Connect accepts the short name when it is unambiguous.
If a plugin is missing, the usual cause is a wrong `plugin.path` entry: the jar must be named by its absolute path, and the file name carries the version (3.9.2 here).

## P2 - internal topics

- configs: 1 partition, RF 3, `cleanup.policy=compact`. One partition because configuration changes must be read in one total order by every worker (K1).
- offsets: 25 partitions, RF 3, compact. Source positions are keyed, so compaction keeps the latest per key.
- status: 5 partitions, RF 3, compact.
Compacted means "latest value per key", so these topics are a key-value store shared by all workers. On MSK Connect the counts are 1, 25 and 5 by name pattern `__amazon_msk_connect_<offsets|status|configs>_<connector>_<id>` (M7), and they survive connector deletion.

## P3 - source offset

`partition` has the key `filename` with the path `/lab/data/in.txt`; `offset` has the key `position` with a byte count. The file is `line 1\nline 2\nline 3\n`: 3 x 7 = 21 bytes, so position 21. The exact key names come from the file source's own code, not FACTS: if yours differ, trust yours.
Lesson: a source offset is private to the connector class. It is not a Kafka offset, and no other tool can read it as lag. If the array is empty, the 5 s flush has not happened yet: wait and repeat.

## P4 - group ids

The sink group is `connect-file-sink`, so the pattern `connect-<connector name>` holds locally (K7, inferred; the list confirms it for this build only). The workers' own group is `lab-connect-workers` (`group.id` in `worker.properties`; K2 says it must not clash with a consumer group id).
So `--list` shows two kinds of group: one for the workers (they coordinate through the config topic), one per sink connector. Source connectors have no group.

## P5 - lag while paused

Total lag 5 (spread over up to 3 partitions). Pausing stops delivery, not the topic: the 5 records are in the log, the group offset stays. The source offset stays 21, because the 5 records came from the console producer and never went through the file. Source position and sink lag are separate bookkeeping.
After resume the lag falls to 0 within one commit tick (5 s) and the file has 8 lines. On MSK Connect a paused connector is still billed, and records that pass topic retention while paused are never delivered (M6).

## P6 - RUNNING, but FAILED

Connector RUNNING, task FAILED. `trace` holds the Java stack trace: an outer `ConnectException` ("Tolerance exceeded in error handler") over a `DataException` from the JsonConverter ("Converting byte[] to Kafka Connect data failed due to serialization error") over a JSON parse error naming the offending text. The failure is in the converter, before the connector code runs. Defaults (K5): `errors.tolerance=none`, retry timeout 0, so one bad record ends the task.
Note what the connector state hides: nothing is moving, and the top-level state is green. Count tasks.

## P7 - restarts

- Plain `POST .../restart`: the connector object restarts, the task stays FAILED (K4: `includeTasks` defaults to false). The trace stays as before.
- `POST .../tasks/0/restart`: the task starts, reads the record at the group offset, fails the same way, and the new trace replaces the old. Same message, new timestamp: the original context is gone.
Rule: copy the status JSON (`curl ... > file`) before any restart. A restart is the right action for a transient cause (a target that was down). It does nothing for a record that can never convert.

## P8 - where the offset sits

The group offset is 3, log end 6, lag 3. Connect commits an offset only after the records before it were handed to the task. The conversion of record 3 failed, so the committed offset stays at 3, pointing at the poison record, and records 4 and 5 sit behind it. No active member: a FAILED task is not stuck, it has no thread and no consumer. It cannot be "unstuck": it can only be restarted or its offset moved.
Whatever you do, a new task starts at 3. That is why every plain restart fails again on the same record. If your offset is lower than 3, the 5 s commit had not happened before you produced the poison record: wait longer next time, the reasoning is unchanged.

## P9 - after the DLQ fix

The config change gives the task a new configuration, so it restarts (if it is still FAILED, `includeTasks=true&onlyFailed=true` does it). It resumes at offset 3: the poison record goes to `conn-dlq`, 4 and 5 go to the file. The file has 5 lines, the DLQ has 1 record, the group offset is 6.
The DLQ record value is the raw bytes `this is not json`. With context headers on you get `__connect.errors.topic`, `.partition`, `.offset`, the connector name, task id and the exception class, message and stack trace. Without the headers you would know the record, not where it came from (K6: default false).
Retry defaults (K5, K6): timeout 0 means no retries, so nothing waits before the DLQ. Retries help for transient errors only.

## P10 - the silent-loss variant

`errors.tolerance=all` with no DLQ and logging off: the file holds the 5 good lines, status shows RUNNING for connector and task, the group offset moves to 6. The poison record is read and dropped. There is no failure, no DLQ record, no log line. Someone finds out when a downstream count differs from an upstream count.
Detect: compare input and output counts (topic end offsets against the sink's own count); turn on `errors.log.enable` at least; prefer a DLQ and alarm on records arriving in it. A metric name for skipped records is not in FACTS: not confirmed, find it in the live-check on Day 5. This is the first mistake in the design spec: `errors.tolerance=all` without a DLQ.

## P11 - offset surgery

After PATCH to 3 and resume: `json-out.txt` gets ids 4 and 5 a second time (duplicates); the poison record is read again, goes to the DLQ a second time (a duplicate there too); the group ends at 6. Records 1 to 3 are not repeated because you moved to 3, not 0.
At-least-once in one picture: moving back repeats, moving forward skips, a crash between delivery and commit also repeats. Dedupe in the target, not in the connector. Safe order: stop, GET offsets (save them), PATCH, GET again to confirm, resume. PATCH needs the stopped state (K3). On MSK Connect this endpoint is not available to you (no worker REST); whether another route exists for sinks is not in FACTS: not confirmed.

## P12 - failover time

Observed on 2026-11-30: **40 s** when the killed worker was not the group leader (1 run: about 10 s to notice plus the 30 s delay) and **12 to 13 s** when it was (3 runs: the delay did not apply; likely because the new leader does not know what the old one had assigned, which is author knowledge). In between, the status still said RUNNING on the dead worker: a stale status is the trap here, not UNASSIGNED. So the delay is a typical upper wait, not a promise. The leader waits `scheduled.rebalance.max.delay.ms` for the lost worker to return before redistributing (K6: Apache default is 300000, so with defaults the same drill would take about five minutes).
After the move the task re-reads from its last committed offset, so a few records may repeat. The worker you restart rejoins with no tasks: the cluster does not move work back by itself in a way you should rely on. If the killed worker also hosted the leader role, expect one more rebalance.

## Symptom, cause, first safe action - local Connect

| Symptom | Likely cause | First safe action |
|---|---|---|
| Connector RUNNING, no output | Task FAILED (or fewer tasks than `tasks.max`) | `GET /connectors/{n}/status`; save it; read `.tasks[].trace` |
| Plain restart "worked", task still FAILED | `restart` touches the connector only (K4) | Read the trace first; then `restart?includeTasks=true&onlyFailed=true` |
| Task FAILED again right after restart | Poison record or permanent error at the same offset | Group describe: offset before the failing record; fix cause, or DLQ, or move the offset |
| Sink lag grows, connector RUNNING, tasks RUNNING | Slow target, too few tasks, or paused | `kafka-consumer-groups.sh --describe --group connect-<n>`; check state PAUSED; check partitions versus tasks |
| Source seems idle | Nothing new in the outside system, or a position past it | `GET /connectors/{n}/offsets` and check the source (file size, table) |
| Output has fewer records than input, nothing red | `errors.tolerance=all` with no DLQ | Compare end offsets with output count; add a DLQ and logging |
| Tasks UNASSIGNED after a worker died | Waiting for `scheduled.rebalance.max.delay.ms` | Wait up to the delay; check worker list; do not restart the others |
| `PATCH /offsets` refused | Connector not STOPPED, or group still active | `PUT .../stop`; wait 10 s; repeat |
| Config change did nothing | Used `PATCH` or sent only some keys to `PUT .../config` | `PUT` replaces the whole config: send all keys |
| Class not found at create | `plugin.path` not set or jar name wrong (K8) | `GET /connector-plugins`; check `worker.properties` |
| Duplicates after offset move or failover | At-least-once delivery | Make the target idempotent; do not "fix" by deleting records |

## Symptom, cause, first safe action - MSK Connect

Everything here is read-only first. Facts by id; "not confirmed" means look it up in the live check, not guess.

| Symptom | Likely cause | First safe action |
|---|---|---|
| Connector state RUNNING, ErroredTaskCount above 0 (M11) | A task failed; trace is in the logs | Read the task error in CloudWatch Logs or the S3/Firehose target (M12; the error being there is inferred); copy it before restarting |
| Running tasks below `tasks.max` | Autoscaling overrides `tasks.max`, or sinks are limited by partitions (M14) | Compare RunningTaskCount with partition count of the source topics |
| Few active tasks on a 2.7.x connector with many topics | RangeAssignor limit: largest single topic's partitions (M14) | Count partitions per topic; plan the version move (M1, M2: a new connector) |
| Lag grows on the sink group | Slow target, paused, or errored tasks | Describe the group `connect-<name>` (K7 inferred) with the client tools; check PausedTaskCount (M11); check M6 retention risk if paused |
| A task errored, cause was transient | Target down, throttling | Connect 3.7+: restart only failed tasks (M5, R1). On 2.7.1 that call is rejected and a plain restart leaves tasks alone (R1): escalate to the owner. Then watch RunningTaskCount |
| Connector restarts on its own | Config provider default (M15) | Read the connector's worker settings for `config.action.reload` |
| Update failed or rolled back | Health check failed, subnet out of free IPs (M4), wrong state (M3) | Read the failure reason; check free IPs; do not skip health validation to "get it through" |
| Wanted Connect version change | Not available through update (M2, inferred) | Create a new connector; reuse source offsets as in M8; test sinks |
| Logs missing a line | Rate limiting drops lines (M12) | Use metrics (M11) for facts; do not read silence as no error |
| Sink gets nothing after a long pause | Records aged out of retention (M6) | Compare topic start offset with group offset; accept the loss, tell the owner |
| Delete and recreate "fixed" it | Orphan internal topics kept (M7) | Inventory `__amazon_msk_connect_*` topics; clean up only with the owner (Day 3) |
| Permission errors after a role change | Role lacks group `connect-*` or `__amazon_msk_connect_*` topics (M13) | Compare role policy with M13; change only through the change process |

## Connector triage card (the ops-notebook page for Day 2)

Copy to `ops-notebook/02-connector-triage.md` in your own words. One page.

**First five minutes, read-only, no restarts**
1. State of connector, and of every task. Compare running tasks with expected (M14). Local: `GET /connectors/{n}/status`. MSK: API state, RunningTaskCount, ErroredTaskCount (M11).
2. Save the trace. Local: `jq -r '.tasks[].trace'`. MSK: task error in the logs (M12).
3. Lag or offset. Sink: group `connect-<name>` (K7, inferred): where is the committed offset against the end offset? Source: `GET .../offsets` locally; the outside system on MSK.
4. What changed: config, plugin, worker, role (M3, M4, M13), a rebalance (M11), a config provider reload (M15).
5. Smallest safe action, in this order: nothing (wait out a rebalance delay); restart only failed tasks (K4, M5); fix the cause (converter, schema, permissions); DLQ with headers; stop, alter offset, resume (local only, K3); new connector (version change, M2).

**Never**
- Plain restart as a fix for a FAILED task (K4).
- `errors.tolerance=all` without a DLQ and an alarm.
- Delete and recreate before checking offsets and internal topics (M7, M8).
- Treat a missing log line as no event (M12).

**Quick reads**
- Sink progress = consumer lag. Source progress = offsets topic (M7), no lag number.
- Pause keeps billing and can lose records to retention (M6).
- Failover wait = `scheduled.rebalance.max.delay.ms` (K6), local 30 s, Apache default 5 min; skipped when the group leader was the one lost (observed 2026-11-30).

**Ask on the inherited estate:** Connect version of each connector (M1); autoscaled or fixed; who owns the DLQ and its alarm; which connectors are still on 2.7.1 (no task restart there, R1); which `__amazon_msk_connect_*` topics have no connector.
