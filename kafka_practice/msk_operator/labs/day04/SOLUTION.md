# Day 4 lab - hints, causes and runbook sketches

Status: drills 1 to 5 were run on 2026-11-30 and the numbers below matched (drill 5 after its redesign). Explanations of why are reasoning. Where a result depends on timing or on the client version, the text says so. If your observation differs, trust it, then find out why.
Read a drill only after writing your own diagnosis. Hints first; the cause is below the hints.
Every command runs from the `msk_operator` folder. In this file `BS` stands for `kafka1:9092,kafka2:9092,kafka3:9092`.

## Drill 1 - lag on one partition

**Hints.** (1) Lag per partition, not the total. (2) Which records arrived while the group was stopped, and what do they have in common? (3) What decides which partition a record goes to?

```
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group d4-hot-app
```

You should see something like: three rows; one with LAG near 3000 and the other two with LAG 0; a line saying the group has no active members. Take the partition number P of the large row.

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic d4-hot --partition 0 --offset earliest --timeout-ms 10000 --property print.key=true | cut -f1 | sort | uniq -c | sort -rn | head -5
```

Replace `0` with P. You should see something like: `3000 tenant-42` at the top, then a few seed keys such as `k7`.
**Cause.** One key, `tenant-42`, carries almost all of the traffic. A key always hashes to the same partition, so one partition holds the backlog and the others are empty (L1: some partitions lag, so skew or hot key).
**Answer to the team.** Twelve instances do not help: one partition is read by one member (section 1 of the day file), so eleven sit idle. Adding partitions does not move the key's traffic, and it changes the key-to-partition map, which breaks per-key order across the change (L1: more partitions do not fix a hot key). Options for the owner: change the key (add a salt if order per tenant is not required), give the hot tenant its own topic, or make the single-partition consumer faster.
**Act and verify.** Stand in for the app and drain the backlog, then read the numbers again.

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic d4-hot --group d4-hot-app --max-messages 3000 --timeout-ms 60000 > /dev/null
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group d4-hot-app
```

"Fixed" for the drill is LAG 0 on all rows. For the real problem it is: the hot partition's lag stays near zero under normal load. Draining one partition is as fast as one consumer, which is the limit.
**On MSK:** the lag metrics at default level carry the dimensions cluster, group and topic (O4), so you see the group's total. Per-partition lag from metrics is not in FACTS (not confirmed): use the client tools against the cluster.

## Drill 2 - tasks.max 4 on a 1-partition topic

**Hints.** (1) Count partitions. (2) Who owns each partition in the group? (3) What does RUNNING count?

```
curl -sS http://localhost:18083/connectors/d4-single-sink/status | jq -c '{c: .connector.state, tasks: [.tasks[] | {id, state}]}'
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic d4-single
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-d4-single-sink --members --verbose
```

You should see something like: 4 tasks RUNNING; a topic with 1 partition; 4 members of the group of which one has the single assignment `d4-single(0)` and three have none.
**Cause.** A sink cannot use more tasks than partitions (M14). One partition goes to one task; three tasks are alive and idle. RUNNING counts tasks that exist, not tasks that work.
**Actions, smallest first.** (a) Set `tasks.max` back to 1: free, honest, reversible. (b) If throughput truly needs more parallelism: more partitions (cannot be reduced later, changes the key map, loses per-key order across the change) and then `tasks.max` up to the partition count. (c) Make the single task faster (target, batch size). The throughput limit is one partition per task, however many tasks exist.

```
curl -sS -X PUT -H 'Content-Type: application/json' http://localhost:18083/connectors/d4-single-sink/config -d '{"connector.class":"FileStreamSink","tasks.max":"1","topics":"d4-single","file":"/lab/data/d4-single.txt"}' | jq -c '.tasks'
sleep 10
curl -sS http://localhost:18083/connectors/d4-single-sink/status | jq -c '[.tasks[].state]'
```

Verify: one task, and members equal partitions. **On MSK:** autoscaled capacity overrides `tasks.max` (M14), so check RunningTaskCount against the partition count of the topic, and judge work by SinkRecordReadRate (M11), not by task count. A rebuild or update goes through the update call (M3).

## Drill 3 - the topic that does not exist

**Hints.** (1) Compare the topic in the connector's config with the topic list, character by character. (2) What does a lag alarm need to exist before it can fire? (3) Read the worker log.

```
curl -sS http://localhost:18083/connectors/d4-missing-sink/config | jq -r '.topics'
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --list | /usr/bin/grep '^d4-'
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-d4-missing-sink
labs/local/lab.sh logs connect1 | /usr/bin/grep -i d4-ordrs | tail -5
```

You should see something like: `d4-ordrs` in the config, `d4-orders` in the topic list, a group with no partition assigned and no offsets, and a repeating warning that the topic is unknown (UNKNOWN_TOPIC_OR_PARTITION; the exact wording is not confirmed). If the log is on `connect2`, run the same on it.
**Cause.** A typo in `topics`. Auto-create is off, so the topic is never made; the task polls a topic that does not exist and never fails. No group offset exists, so lag cannot even be computed: zero lag, no alarm. The group is Stable, the connector RUNNING.
**Act.** Fix the config (send all keys, `PUT` replaces the whole config).

```
curl -sS -X PUT -H 'Content-Type: application/json' http://localhost:18083/connectors/d4-missing-sink/config -d '{"connector.class":"FileStreamSink","tasks.max":"1","topics":"d4-orders","file":"/lab/data/d4-orders.txt"}' | jq -c '.config.topics'
sleep 15
wc -l labs/local/data/d4-orders.txt
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-d4-missing-sink
```

Verify: 200 lines (Connect sinks start from the earliest offset when the group has none; if you see fewer, wait and repeat) and LAG 0 on every row. Rollback: put the old config back; nothing is lost because the topic still holds the records (retention applies).
**On MSK:** you have no REST config call, but `DescribeConnector` returns `connectorConfiguration` (D1; read keys, mind secrets), and the fix is an update of configuration (M3). The alarm that would have caught it is a "data should be flowing" alarm on SinkRecordReadRate (M11), because the lag alarm is blind here (O4 lag needs a group with offsets). The blueprint (Day 6) should check that the topic exists before the connector is created.

## Drill 4 - DLQ growing

**Hints.** (1) What are the DLQ record values, and what do the headers say? (2) Is the connector's converter right for the agreed contract? (3) Where is the group offset relative to the end of the topic?

```
labs/local/k.sh kafka-get-offsets.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic d4-json-dlq
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic d4-json-dlq --from-beginning --max-messages 3 --timeout-ms 10000 --property print.headers=true | cut -c1-500
wc -l labs/local/data/d4-json.txt
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-d4-json-sink
```

You should see something like: `d4-json-dlq:0:300`; DLQ values like `id=2;status=ok` with headers such as `__connect.errors.topic:d4-json`, the original partition and offset, the exception class (a `DataException`) and a message about converting bytes; 300 lines in the file; group offset 600, LAG 0.
**Cause.** Every second record is no longer JSON: the producer's output changed format to key=value text (the "library upgrade"). The JsonConverter correctly rejects it; `errors.tolerance=all` routes it to the DLQ and the connector stays green. The connector is behaving as designed; the data contract was broken upstream.
**Act.** Do not loosen the connector to accept both formats. (1) Keep the DLQ as evidence and tell the producer team with a sample record and the header offsets. (2) The producer fixes its format. (3) Decide with the owner what to do with the 300 records: they are not JSON, so replaying them as they are refills the DLQ; they need conversion first, and records older than the topic's retention cannot be recovered from the source topic.
**Verify and alarm.** After the producer is fixed, the DLQ end offset stops moving: read `kafka-get-offsets.sh` twice, a minute apart. The signal to alarm on is the DLQ's growth: M11 lists no DLQ metric, so use a consumer group on the DLQ and alarm on its lag (O4; L3 is inferred, not confirmed), or topic metrics at the paid level (L3).
**Wrong converter after a worker default change looks different.** With a connector that has no converter of its own: if the default moved to a JSON converter while producers still write text, every record fails and the DLQ grows at the topic's full rate, output empty. If the default moved the other way (JSON topic, text default), nothing fails: the sink now writes the JSON as strings, no error and no DLQ, and downstream parsers break later. Both are told apart by the rate (all vs half vs none) and by a diff of the connector's explicit converters against the worker's (M9, M4, W1). Compare before the change, not after.
**On MSK:** the DLQ and context headers are connector settings (K6); read the DLQ with a client. Task errors are in the logs (M12), which can drop lines.

## Drill 5 - rolling restart without waiting

**Hints.** (1) What did the producer log say, and at which time? (2) With RF 3 and min ISR 2, how many replicas must be in sync for `acks=all` to succeed? (3) "One at a time" ends when what is true?

```
tail -30 labs/local/data/d4-perf.log
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic d4-roll
labs/local/lab.sh logs kafka1 | tail -60
```

Captured on 2026-11-30: `TimeoutException` on 63, 130 and 64 of 800 sends in three runs, and a topic whose ISR is complete again now.
**Cause.** Two faults met. (1) The script stopped the second broker on a timer, while the first was still down: for a few seconds one broker was left, the ISR was below `min.insync.replicas` 2 and, in this combined-mode lab, the controller quorum was lost too. (2) The client gave up after 3 s. An earlier version of this drill with `delivery.timeout.ms=10000` and only a short overlap lost **nothing**: retries hid it behind a 4.7 s latency spike. That is why AWS asks for at least 60000 (O1). "One broker at a time" is not enough: the rule is "next broker only when nothing is under-replicated" (O2: do not restart more brokers while URP is above 0).
**Right procedure.** Terminal A, a producer that must not fail:

```
labs/local/k.sh kafka-producer-perf-test.sh --topic d4-roll --num-records 1500 --record-size 100 --throughput 20 --producer-props bootstrap.servers=kafka1:9092,kafka2:9092,kafka3:9092 acks=all delivery.timeout.ms=10000 request.timeout.ms=4000
```

Terminal B, from the `msk_operator` folder:

```
isr_gap() { labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic d4-roll | awk '/Partition:/ {split($0, a, "Isr: "); split(a[2], b, " "); if (split(b[1], ids, ",") < 3) bad++} END {print bad + 0}'; }
settled() { until [ "$(isr_gap)" = "0" ] && [ -z "$(labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --under-replicated-partitions)" ]; do sleep 3; done; sleep 10; }
labs/local/lab.sh stop kafka2
labs/local/lab.sh start kafka2
settled
labs/local/lab.sh stop kafka3
labs/local/lab.sh start kafka3
settled
```

Verify: terminal A ends with a summary of 1500 records sent and no exception lines. Captured on 2026-11-30: 1500 sent, no exception, 322 ms maximum latency. The extra `sleep 10` guards against a stale empty answer right after a start; it was enough in that one run. Never lower `min.insync.replicas` to get through (O2).
**On MSK:** AWS guidance for clients: RF 3, min ISR 2, `acks=all`, `delivery.timeout.ms` at least 60000, `session.timeout.ms` 45000 to 60000 (O1). The lab used 10000 to make failures visible; do not copy it. During MSK-managed rolling updates the same rule is the service's job; your job is the client settings and the alarms (O3).

## One runbook entry, worked (drill 3)

**Symptom:** data from topic X does not reach the target; connector RUNNING; no lag alarm. **Check:** (1) connector configuration `topics` against the topic list; (2) group has assigned partitions and offsets; (3) the log shows unknown topic. **Decide:** topic name differs or topic missing -> fix the name; topic should exist -> create it through the normal process; none -> escalate. **Act:** update configuration with the corrected topic (all keys). **Verify:** target holds the expected count; lag 0 on all partitions; SinkRecordReadRate above 0 after the change. **Rollback:** restore the previous configuration; records stay in the topic while retention allows. **Escalate:** owner, if the topic is not theirs; AWS Support if the operation stays UPDATING (R8), with the operation id.
Write yours the same way for drills 1, 2, 4 and 5, each with the number that means "fixed".

## Quick reference for the ops notebook

| Alert shape | First read | Likely cause | Smallest safe action |
|---|---|---|---|
| Lag on one partition | Lag per partition, keys there | Hot key | Prove skew; owner changes key |
| More tasks, same speed | Partition count, member assignment | tasks above partitions (M14) | tasks.max = partitions |
| No data, no lag alarm | Config topic vs topic list, group offsets | Wrong or missing topic | Fix config; add flow alarm |
| DLQ growing | DLQ headers and values, rate vs total | Upstream format change | Producer fix; plan DLQ handling |
| Produce errors on restart | ISR and URP at that time | Second broker stopped too soon (O2) | Wait for URP 0 between brokers |
