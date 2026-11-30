# RECALL - spaced prompts for Days 0 to 5

How to use: after you finish Day N, put the date in the table. Review on day+1, day+3 and day+7. Answer each prompt out loud or on paper **before** you open the answer. A wrong answer goes on a list; re-read the section it points to, and ask the same prompt again at the next slot.
Facts are cited by id from `docs/superpowers/research/FACTS.md`; status I or K means "not confirmed". Days 3 and 4 prompts use facts only; check them against those day files.

| Day | Finished on | Review +1 | Review +3 | Review +7 |
|---|---|---|---|---|
| 0 | | | | |
| 1 | | | | |
| 2 | | | | |
| 3 | | | | |
| 4 | | | | |
| 5 | | | | |

Each review takes 10 minutes: at +1 and +3 answer the prompts of that day, at +7 answer one prompt from every day done so far.

## Day 0 - pre-flight

1. Name the three places the older Day 6 is wrong today.
<details><summary>Answer</summary>3.7.x support ended 2026-09-01 and 3.9.x is recommended (V1); public access cannot be turned on at cluster creation (I2); an IAM policy with only the cluster ARN is not enough, topic, group and transactional-id ARNs need name and uuid (I1).</details>

2. Which Docker image tag does the local stack use, and which comes on Day 7?
<details><summary>Answer</summary>`apache/kafka:3.9.2`, then `4.2.2` (V5).</details>

3. What may you do on the company test account without a change process?
<details><summary>Answer</summary>Read-only calls only (spec constraints). Changes only through the company's own change process.</details>

## Day 1 - the durable log

1. What do `acks` and `min.insync.replicas` decide together?
<details><summary>Answer</summary>What "accepted" means. min ISR is checked only for `acks=all`. RF 3, min ISR 2, `acks=all`, `delivery.timeout.ms` at least 60000 is the AWS guidance (O1).</details>

2. What is the high watermark and what can a consumer read relative to it?
<details><summary>Answer</summary>The offset up to which every ISR member has the data. Consumers read only below it.</details>

3. Which signals are warnings and which are incidents?
<details><summary>Answer</summary>Under-replicated above 0: warning, expected in restarts. Under min ISR above 0, offline partitions above 0, no active controller: incidents.</details>

4. Why does an RF 1 topic go unavailable during a rolling restart?
<details><summary>Answer</summary>One copy, no follower to take over (O1).</details>

5. Diagnosis order for a failing producer?
<details><summary>Answer</summary>Is there a leader, is the ISR at least min ISR, is there a controller, only then client config.</details>

## Day 2 - Kafka Connect

1. Worker, connector, task: which one moves data, and what is `tasks.max`?
<details><summary>Answer</summary>The task. `tasks.max` is a ceiling, not a promise.</details>

2. Where does a sink keep its position, and where a source?
<details><summary>Answer</summary>Sink: a consumer group offset (group `connect-<name>`, K7, inferred). Source: in the offsets topic; no consumer lag exists.</details>

3. What do the three internal topics hold, and what happens to them when a connector is deleted?
<details><summary>Answer</summary>Configs, offsets, status. On MSK Connect they are not removed on delete (M7).</details>

4. What does `restart` without `includeTasks` do?
<details><summary>Answer</summary>Restarts the connector object only, tasks stay as they are (K3, K4).</details>

5. `errors.tolerance=all` with no DLQ?
<details><summary>Answer</summary>Silent loss. DLQ is a sink setting only (K5, K6).</details>

6. What can MSK Connect not tell you that local REST could?
<details><summary>Answer</summary>No REST to the workers; task trace comes from logs, health from metrics (M11, M12). Whether the trace is in the logs is not confirmed.</details>

## Day 3 - inventory and risk register

1. Which connector versions does MSK Connect run, and can an update change the version?
<details><summary>Answer</summary>2.7.1, 3.7.x, 3.9.x (M1). `UpdateConnector` has no version field, so create a new connector (M2, inferred).</details>

2. Which fields does DescribeConnector give you for an inventory?
<details><summary>Answer</summary>connectorConfiguration, connectorState, currentVersion, kafkaConnectVersion, capacity, kafkaCluster, authentication, logDelivery, plugins, serviceExecutionRoleArn, workerConfiguration, stateDescription (D1). The configuration may hold secrets: never print its values.</details>

3. Name four risks for a risk register.
<details><summary>Answer</summary>Connect 2.7.1, orphan internal topics, `errors.tolerance=all` without a DLQ, no logs, shared roles, no owner tag (BUILD_STATE plan; check Day 3).</details>

4. How many tasks can a sink really run?
<details><summary>Answer</summary>No more than the partitions; autoscaling overrides `tasks.max`; on 2.7.x capped at the largest single topic's partition count (M14).</details>

## Day 4 - lag, errors, incidents

1. Lag on all groups and partitions, versus some partitions, versus one group, versus spiked then falling?
<details><summary>Answer</summary>Brokers; skew or hot key; that group's client; maintenance (L1). More partitions do not fix a hot key.</details>

2. Restart on 2.7.1 versus 3.7+?
<details><summary>Answer</summary>3.7+: connector and tasks, or only failed tasks. 2.7.1: connector instance only; `--only-failed-tasks` is rejected (R1).</details>

3. RESTART_COMPLETE: healthy?
<details><summary>Answer</summary>No. A task may fail again; check running and errored counts, startup success, read or poll rate (R2).</details>

4. What does pause cost, and what can it lose?
<details><summary>Answer</summary>A paused provisioned connector bills in full; records past topic retention while paused are lost to the sink; FAILED tasks stay failed (M6, R4).</details>

5. Where do you follow an asynchronous lifecycle operation?
<details><summary>Answer</summary>DescribeConnectorOperation (`errorInfo`) and ListConnectorOperations; one operation at a time (R5).</details>

## Day 5 - monitoring as code

1. The four questions?
<details><summary>Answer</summary>Is it running, is it moving, is it keeping up, is it losing.</details>

2. Which statistic for lag, and which three dimensions?
<details><summary>Answer</summary>Maximum. `Cluster Name`, `Consumer Group`, `Topic` (O4).</details>

3. Which `treat_missing_data` for RunningTaskCount and why?
<details><summary>Answer</summary>`breaching`: a gone connector stops publishing and must not look fine.</details>

4. Why is the throughput alarm opt-in?
<details><summary>Answer</summary>An idle topic is normal; it would page every night.</details>

5. Which of the four has no built-in metric, and what is the status of our route?
<details><summary>Answer</summary>"Is it losing". The DLQ-group lag route is an inference (L3).</details>

6. What is unconfirmed about the connector alarms?
<details><summary>Answer</summary>The MSK Connect metric namespace (N1). Confirm with a read-only `aws cloudwatch list-metrics --metric-name RunningTaskCount`.</details>

7. Why is a log line not proof of an event, and a missing one not proof of none?
<details><summary>Answer</summary>Logs are rate limited, lines can be dropped; non-PASSWORD settings can print secrets (M12).</details>
