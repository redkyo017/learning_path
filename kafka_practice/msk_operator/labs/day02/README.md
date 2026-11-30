# Day 2 lab - Kafka Connect, two workers, five failures (about 110 minutes)

Status: run end to end once on 2026-11-30 (apache/kafka:3.9.2, arm64), then corrected: the start loop, the first status call and step g. Those corrected commands were not re-run as a whole. The group name, alias, offset keys, trace, DLQ headers and offsets below matched that run.

Run all commands from the `msk_operator` folder. Brokers: `kafka1:9092,kafka2:9092,kafka3:9092` (RF 3, auto-create off). Workers: `connect1` on http://localhost:18083 and `connect2` on http://localhost:18084, plain HTTP, one Connect cluster.
Connectors are the FileStream examples only. A source reads a file line by line into a topic; a sink appends records to a file. Inside both containers the folder `/lab/data` is `labs/local/data` on your host (one bind mount shared by both workers).
`worker.properties` pins the plugin path to `/opt/kafka/libs/connect-file-3.9.2.jar` (K8). The connector class is given as the alias `FileStreamSource` or `FileStreamSink`; if the REST call answers "Failed to find any class", run `curl -sS http://localhost:18083/connector-plugins | jq -r '.[].class'` and use the full class name it lists (check).

How to work: before each **Predict** write your answer on paper. Then run. Then compare with `SOLUTION.md`. Where a step depends on a rebalance or an offset flush, "wait and repeat" is the right answer: offsets are saved every 5 s (`offset.flush.interval.ms=5000`).
`k.sh` runs a Kafka tool inside a running broker container, without a terminal, so producer input is piped in.
If a write into `labs/local/data` fails with "permission denied" inside a container, run `chmod 777 labs/local/data` once on the host.

| Step | What | Min |
|---|---|---|
| a | Start, plugins, internal topics | 15 |
| b | Topics, a source connector, its offset | 20 |
| c | A sink, its consumer group, pause and lag | 15 |
| d | Poison record: RUNNING connector, FAILED task | 20 |
| e | Fix it: DLQ, and the silent variant | 15 |
| f | Offsets surgery | 15 |
| g | Kill a worker, time the failover, clean up | 10 |

## Step a - start, plugins, internal topics

```
labs/local/lab.sh up-connect
until curl -sS -o /dev/null -f http://localhost:18083/connectors 2>/dev/null; do sleep 3; done
until curl -sS -o /dev/null -f http://localhost:18084/connectors 2>/dev/null; do sleep 3; done
curl -sS http://localhost:18083/ | jq
curl -sS http://localhost:18083/connector-plugins | jq -r '.[].class'
```

The loops ask for `/connectors`, not `/`: the root path answers before the worker has created its internal topics. If a loop runs longer than about two minutes, press Ctrl-C and read `labs/local/lab.sh logs connect1`.

**Predict P1:** which connector classes will the plugin list contain from the jar on `plugin.path`? Will it list anything else?

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic lab-connect-configs
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic lab-connect-offsets
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic lab-connect-status
```

**Predict P2:** for each of the three topics, how many partitions, which replication factor, and which `cleanup.policy` do you expect in the `Configs:` column (K1)? Why does the config topic have the number it has?

You should see something like: a ConnectorClass list with `org.apache.kafka.connect.file.FileStreamSinkConnector` and `...FileStreamSourceConnector`, possibly also other classes found on the classpath; three topics with 1, 25 and 5 partitions, RF 3, and `cleanup.policy=compact` in each `Configs:` column.
In this lab the workers created these topics at start. K1 advice for real clusters is to create them by hand.

## Step b - topics, a source connector, its offset

Auto-create is off, so you create every topic.

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --create --topic conn-in --partitions 3 --replication-factor 3
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --create --topic conn-out-json --partitions 1 --replication-factor 3
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --create --topic conn-dlq --partitions 1 --replication-factor 3
touch labs/local/data/in.txt
curl -sS -X PUT -H 'Content-Type: application/json' http://localhost:18083/connectors/file-src/config -d '{"connector.class":"FileStreamSource","tasks.max":"1","file":"/lab/data/in.txt","topic":"conn-in"}' | jq
sleep 5
curl -sS http://localhost:18083/connectors/file-src/status | jq
```

You should see something like: three "Created topic" lines, the connector JSON echoed back with `"type": "source"`, then a status with connector RUNNING and one task RUNNING, each with a `worker_id` such as `connect1:8083`.

Now append three lines on the host and read them from Kafka.

```
printf 'line 1\nline 2\nline 3\n' >> labs/local/data/in.txt
sleep 8
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic conn-in --from-beginning --timeout-ms 10000 --property print.partition=true --property print.offset=true
```

**Predict P3:** the source offset is read with the call below. What are the keys inside `partition` and inside `offset`, and what number will the position be (hint: `printf` wrote 3 lines of 7 bytes)?

```
curl -sS http://localhost:18083/connectors/file-src/offsets | jq
```

You should see something like: three records spread over the 3 partitions (order across partitions is not defined), then an `offsets` array with one entry. If the array is empty, wait 10 seconds and repeat.

## Step c - a sink, its consumer group, pause and lag

```
curl -sS -X PUT -H 'Content-Type: application/json' http://localhost:18083/connectors/file-sink/config -d '{"connector.class":"FileStreamSink","tasks.max":"1","topics":"conn-in","file":"/lab/data/out.txt"}' | jq
sleep 15
cat labs/local/data/out.txt
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --list
```

**Predict P4:** which group id does the sink use (K7 is inferred, so this lists it)? Which group id do the two workers use themselves (K2, see `worker.properties`)?

```
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-file-sink
```

If the group name is different on your run, use the name from the list. You should see something like: three rows (one per partition of `conn-in`) with `CURRENT-OFFSET` equal to `LOG-END-OFFSET` and `LAG` 0, all rows owned by one CONSUMER-ID. Wait and repeat if the sink has not committed yet. The file holds the 3 lines (the sink flushes on the 5 s tick).

Pause the sink, put 5 records into the topic, and watch the lag.

```
curl -sS -X PUT http://localhost:18083/connectors/file-sink/pause
sleep 3
curl -sS http://localhost:18083/connectors/file-sink/status | jq -c '{connector: .connector.state, tasks: [.tasks[].state]}'
printf 'p1\np2\np3\np4\np5\n' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic conn-in
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-file-sink
curl -sS http://localhost:18083/connectors/file-src/offsets | jq -c '.offsets'
```

**Predict P5:** what is the total of the `LAG` column? Did the source offset from step b move?

```
curl -sS -X PUT http://localhost:18083/connectors/file-sink/resume
sleep 12
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-file-sink
wc -l labs/local/data/out.txt
```

You should see something like: lag 5 while paused (state PAUSED for connector and task), the source offset unchanged (you wrote straight to the topic, not through the file), then lag 0 and 8 lines in `out.txt`.

## Step d - poison record: RUNNING connector, FAILED task

This sink reads JSON, with no schemas in the payload.

```
curl -sS -X PUT -H 'Content-Type: application/json' http://localhost:18083/connectors/json-sink/config -d '{"connector.class":"FileStreamSink","tasks.max":"1","topics":"conn-out-json","file":"/lab/data/json-out.txt","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}' | jq
printf '{"id":1}\n{"id":2}\n{"id":3}\n' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic conn-out-json
sleep 15
cat labs/local/data/json-out.txt
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-json-sink
```

You should see something like: three lines such as `{id=1}` in the file and `CURRENT-OFFSET` 3 with `LAG` 0 (the topic has one partition, so offsets 0, 1, 2 are the good records). If the group offset is not 3 yet, wait and repeat. Now one non-JSON line, then two good ones, all in one partition so the order is fixed.

```
printf 'this is not json\n' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic conn-out-json
printf '{"id":4}\n{"id":5}\n' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic conn-out-json
sleep 10
```

**Predict P6:** what are the connector state and the task state now? What does the REST status field `trace` hold?

```
curl -sS http://localhost:18083/connectors/json-sink/status | jq -c '{connector: .connector.state, tasks: [.tasks[] | {id, state, worker_id}]}'
curl -sS http://localhost:18083/connectors/json-sink/status | jq -r '.tasks[0].trace' | head -15
cat labs/local/data/json-out.txt
```

**Predict P7:** you run a plain restart of the connector. Then you restart task 0. What state does the task have after each? Which attempt gives you the original trace back?

```
curl -sS -X POST http://localhost:18083/connectors/json-sink/restart
sleep 5
curl -sS http://localhost:18083/connectors/json-sink/status | jq -c '{connector: .connector.state, tasks: [.tasks[].state]}'
curl -sS -X POST http://localhost:18083/connectors/json-sink/tasks/0/restart
sleep 8
curl -sS http://localhost:18083/connectors/json-sink/status | jq -c '{connector: .connector.state, tasks: [.tasks[].state]}'
```

**Predict P8:** where does the consumer group offset sit, and what is `LAG`? Is the task "stuck", or something else?

```
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-json-sink
```

You should see something like: connector RUNNING and the task FAILED at every check; a trace that starts with a `ConnectException` about the error handler being exceeded and, further down, a `DataException` "Converting byte[] to Kafka Connect data failed due to serialization error" and a JSON parse error. The file still holds the 3 earlier lines only. `CURRENT-OFFSET` 3, `LOG-END-OFFSET` 6, `LAG` 3, and no active member. If your numbers differ, write them down and read `SOLUTION.md` P8 before you go on.

## Step e - fix it two ways

Fix 1: keep the pipeline moving and keep the bad record. `PUT .../config` replaces the whole config, so send all keys again. The DLQ gets its replication factor passed explicitly.

```
curl -sS -X PUT -H 'Content-Type: application/json' http://localhost:18083/connectors/json-sink/config -d '{"connector.class":"FileStreamSink","tasks.max":"1","topics":"conn-out-json","file":"/lab/data/json-out.txt","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false","errors.tolerance":"all","errors.log.enable":"true","errors.deadletterqueue.topic.name":"conn-dlq","errors.deadletterqueue.topic.replication.factor":"3","errors.deadletterqueue.context.headers.enable":"true"}' | jq
sleep 15
curl -sS http://localhost:18083/connectors/json-sink/status | jq -c '{connector: .connector.state, tasks: [.tasks[].state]}'
```

If the task is still FAILED, restart only failed tasks, wait, and repeat the status call.

```
curl -sS -X POST 'http://localhost:18083/connectors/json-sink/restart?includeTasks=true&onlyFailed=true'
sleep 10
curl -sS http://localhost:18083/connectors/json-sink/status | jq -c '{connector: .connector.state, tasks: [.tasks[].state]}'
cat labs/local/data/json-out.txt
```

**Predict P9:** what does `json-out.txt` hold, what does `conn-dlq` hold, and where is the group offset now?

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic conn-dlq --from-beginning --timeout-ms 10000 --property print.headers=true | cut -c1-600
labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group connect-json-sink
```

You should see something like: the file with 5 lines (ids 1 to 5); one DLQ record whose value is `this is not json` and whose headers start with `__connect.errors.topic:conn-out-json`, then partition and offset (3), the connector name, task id, the exception class and message; group offset 6, lag 0. Headers only appear because `context.headers.enable` is true (K6 default false).

Fix 2 is not a config: fix the producer that wrote text into a JSON topic, or give that producer its own topic. The DLQ is a safety net, not a design.

**Predict P10 (discussion, no command):** now suppose `errors.tolerance=all` had been set, with no DLQ name and `errors.log.enable` false. What would `json-out.txt` hold, what would the status say, what would the group offset be, and how would anyone find out the record was lost?

## Step f - offsets surgery

Stop the connector (state STOPPED; K3 requires it for PATCH), wait for the offset flush, then read the offsets.

```
curl -sS -X PUT http://localhost:18083/connectors/json-sink/stop
sleep 8
curl -sS http://localhost:18083/connectors/json-sink/status | jq -c '{connector: .connector.state, tasks: [.tasks[].state]}'
curl -sS http://localhost:18083/connectors/json-sink/offsets | jq
```

Move the sink back to offset 3, the poison record.

```
curl -sS -X PATCH -H 'Content-Type: application/json' http://localhost:18083/connectors/json-sink/offsets -d '{"offsets":[{"partition":{"kafka_topic":"conn-out-json","kafka_partition":0},"offset":{"kafka_offset":3}}]}' | jq
curl -sS http://localhost:18083/connectors/json-sink/offsets | jq -c '.offsets'
```

If the PATCH answers with an error about the group being active, wait 10 seconds and repeat. **Predict P11:** after `resume`, what lands in `json-out.txt`, what lands in `conn-dlq`, and which of those are duplicates?

```
curl -sS -X PUT http://localhost:18083/connectors/json-sink/resume
sleep 15
cat labs/local/data/json-out.txt
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic conn-dlq --from-beginning --timeout-ms 10000 | cut -c1-200
```

You should see something like: ids 4 and 5 twice in the file, two copies of the bad line in the DLQ, group offset 6 again. Moving a sink offset backwards means "read these again": the file sink does not deduplicate. Moving it forward skips records for good.
The reset variant, `DELETE .../offsets` on a stopped connector (K3), is not run here.

## Step g - kill the worker that owns the task, time the failover

Find which worker runs the sink's task (`worker_id` in the status), then kill that container. `SIGKILL` gives no goodbye, like a node loss.

```
owner=$(curl -sS http://localhost:18083/connectors/json-sink/status | jq -r '.tasks[0].worker_id | split(":")[0]')
echo $owner
if [ "$owner" = connect1 ]; then port=18084; else port=18083; fi
echo $port
```

**Predict P12:** the worker setting is `scheduled.rebalance.max.delay.ms=30000`. How many seconds until task 0 shows RUNNING on the other worker? Write one number and one range. What state does the task show in between?

```
labs/local/lab.sh kill $owner
start=$(date +%s)
for i in $(seq 1 30); do echo "$(( $(date +%s) - start ))s $(curl -sS -m 5 http://localhost:$port/connectors/json-sink/status | jq -c '[.connector.state, (.tasks[] | [.state, .worker_id])]')"; sleep 3; done
```

Captured on 2026-11-30: the status kept saying RUNNING on the dead worker until the move; the move came after 12 to 13 s when the killed worker was the group leader (3 runs) and after 40 s when it was not (1 run). Find out which one you killed: `labs/local/lab.sh logs $owner | /usr/bin/grep -o "leaderUrl=[^,]*" | tail -1`. Write your time down. If the dead worker also hosted the connector object, that moves as well.
Now bring the worker back and check that both workers serve the same view.

```
labs/local/lab.sh start $owner
sleep 20
curl -sS http://localhost:18083/connectors | jq -c
curl -sS http://localhost:18084/connectors | jq -c
cat labs/local/data/json-out.txt | wc -l
```

You should see something like: the same list on both ports. The returned worker is idle, and nothing moves back by itself necessarily. The file may hold extra lines if the failover repeated records.

Clean up the connectors and your files.

```
for c in file-src file-sink json-sink; do curl -sS -X DELETE http://localhost:18083/connectors/$c; done
curl -sS http://localhost:18083/connectors | jq -c
rm -f labs/local/data/*.txt
```

You should see `[]`. The three internal topics, the topics `conn-*` and the consumer groups `connect-*` stay. That is the local version of M7: deleting a connector does not clean its Kafka state. Leave the stack running for Day 4, or run `labs/local/lab.sh down`.
