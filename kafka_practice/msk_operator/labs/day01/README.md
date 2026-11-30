# Day 1 lab - break and recover one log (about 100 minutes)

Status: run end to end once on 2026-11-30 (Docker 29.8, arm64, apache/kafka:3.9.2); step 7 was corrected and its election, kill, read loop and write were re-run. Lines marked "Captured" are from that run; the rest is "you should see something like".

Run all commands from the `msk_operator` folder. Cluster: 3 nodes, each is broker and controller (combined mode).
Bootstrap list used everywhere: `kafka1:9092,kafka2:9092,kafka3:9092`. `k.sh` runs the tool inside the first broker container
that is running, so the list is resolved inside the Docker network and dead brokers in it are skipped.

How to work: before each **Predict** write your answer on paper. Then run. Then compare with `SOLUTION.md`.

| Step | What | Min |
|---|---|---|
| 0 | Start, read quorum status | 10 |
| 1 | Create `orders` and `fragile` | 10 |
| 2 | Produce and consume | 10 |
| 3 | Stop one broker, watch ISR | 15 |
| 4 | Raise min ISR to 3, stop one broker | 15 |
| 5 | RF=1 topic with its broker down | 10 |
| 6 | Stop the active controller | 10 |
| 7 | Quorum-loss drill (separate experiment) | 15 |
| 8 | Restore | 5 |

Two timeouts you will meet. The console producer is given `request.timeout.ms=5000` and `delivery.timeout.ms=10000`.
Rule: `delivery.timeout.ms` must be at least `request.timeout.ms` plus `linger.ms` (console default linger is about 1000 ms), so 10000 is legal.
The console consumer is given `--timeout-ms`, so it quits after that many ms without a record instead of hanging.
`k.sh` uses `docker compose exec -T`, so there is no terminal: producer input must be piped in, as below.

## Step 0 - start and look at the quorum

```
labs/day00/doctor.sh
labs/local/lab.sh up
labs/local/lab.sh ps
```

Wait about 30 seconds after `up`; there is no health check, so "running" does not mean "ready". Then:

```
labs/local/k.sh kafka-metadata-quorum.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 describe --status
```

If it errors, wait 15 seconds and run it again. You should see something like: a ClusterId, a LeaderId (1, 2 or 3), a LeaderEpoch,
a HighWatermark, MaxFollowerLag values near 0, CurrentVoters listing ids 1, 2, 3, and an empty CurrentObservers list (K9, source in the Day 1 file).

Write down: LeaderId ______ LeaderEpoch ______.

## Step 1 - create the topics

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --create --topic orders --partitions 6 --replication-factor 3 --config min.insync.replicas=2
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --create --topic fragile --partitions 1 --replication-factor 1 --config min.insync.replicas=1
```

Why `min.insync.replicas=1` on `fragile`: the lab brokers default it to 2. A floor above the
RF is a misconfiguration that Kafka versions may treat differently (some refuse the write, some cap the floor at the RF: not confirmed in FACTS). Setting 1 removes the doubt.

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic fragile
```

**Predict P1** (before the describe): how many replicas does each `orders` partition have, which brokers hold them, and what will
the Isr column list? Which broker holds `fragile`?

You should see something like: six lines for `orders`, each with `Replicas: 2,3,1` in some order and `Isr` with the same three ids;
`Leader` values spread over 1, 2, 3. One line for `fragile` with a single id in Leader, Replicas and Isr.

Write down: fragile lives on broker ______.

## Step 2 - produce and consume

```
seq 1 30 | awk '{print "k" $1 ":order-" $1}' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --producer-property acks=all --producer-property request.timeout.ms=5000 --producer-property delivery.timeout.ms=10000 --property parse.key=true --property key.separator=:
```

You should see something like: no output and a quick return (a prompt `>` per line is not shown because stdin is a pipe).

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --from-beginning --max-messages 30 --timeout-ms 15000 --consumer-property enable.auto.commit=false --property print.key=true --property print.partition=true --property print.offset=true
```

You should see something like: 30 lines such as `Partition:3 Offset:0 k7 order-7`, then `Processed a total of 30 messages`.
Look at one key (say `k7`): it always lands on the same partition.

```
labs/local/k.sh kafka-get-offsets.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders
labs/local/k.sh kafka-get-offsets.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders | awk -F: '{s+=$3} END {print s}'
```

**Predict P2**: what does the second command print? Are the six per-partition offsets equal?

Put one record into `fragile` for step 5:

```
echo 'before-the-outage' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic fragile --producer-property acks=all --producer-property request.timeout.ms=5000 --producer-property delivery.timeout.ms=10000
```

## Step 3 - stop one broker (quorum stays alive)

**Predict P3**: after `kafka3` stops, what will the Isr column show for the six partitions? Will an `acks=all` write succeed with
`min.insync.replicas=2`? Will reads work? Will any partition be unavailable?

```
labs/local/lab.sh stop kafka3
```

Wait 10 seconds. A stopped broker leaves the ISR within seconds when it shuts down cleanly; if you still see three ids, wait and repeat.

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders --under-replicated-partitions
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders --under-min-isr-partitions
```

You should see something like: every partition with `Isr` of two ids and no `3`; any partition that was led by 3 now has a new Leader
(1 or 2); the second command lists all six; the third command prints nothing.

Now write six more records with `acks=all`:

```
seq 31 36 | awk '{print "k" $1 ":order-" $1}' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --producer-property acks=all --producer-property request.timeout.ms=5000 --producer-property delivery.timeout.ms=10000 --property parse.key=true --property key.separator=:
```

You should see something like: no error. Now read everything back:

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --from-beginning --max-messages 36 --timeout-ms 15000 --consumer-property enable.auto.commit=false
```

Restore and wait until nothing is under-replicated (repeat the second command until it prints nothing):

```
labs/local/lab.sh start kafka3
```

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders --under-replicated-partitions
```

## Step 4 - raise min ISR to 3, stop one broker (quorum stays alive)

This is the clean demonstration of "writes refused". Two of three controllers stay up, so leader election and admin work still function.

```
labs/local/k.sh kafka-configs.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --alter --entity-type topics --entity-name orders --add-config min.insync.replicas=3
labs/local/k.sh kafka-configs.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --entity-type topics --entity-name orders
```

**Predict P4**: with one broker down and min ISR 3 on a RF 3 topic: (a) `acks=all` write? (b) `acks=1` write? (c) read of the 36 records
already there, and of any record you just wrote with `acks=1`? (d) what does `--under-min-isr-partitions` show? What error text will the producer print, and after how long?

```
labs/local/lab.sh stop kafka3
```

Wait 10 seconds, then:

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders --under-min-isr-partitions
```

```
seq 37 42 | awk '{print "k" $1 ":order-" $1}' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --producer-property acks=all --producer-property request.timeout.ms=5000 --producer-property delivery.timeout.ms=10000 --property parse.key=true --property key.separator=:
```

Captured on 2026-11-30: three WARN lines per partition (`Error: NOT_ENOUGH_REPLICAS`, 2, 1, then 0 attempts left), then `NotEnoughReplicasException: Messages are rejected since there are fewer in-sync replicas than required`, all within about 2 seconds.
The console producer stops after 3 retries, so you see the real cause. An application that keeps the default retry count would go on until `delivery.timeout.ms` and report a timeout instead (author knowledge, not run).

```
seq 37 42 | awk '{print "k" $1 ":order-" $1}' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --producer-property acks=1 --producer-property request.timeout.ms=5000 --producer-property delivery.timeout.ms=10000 --property parse.key=true --property key.separator=:
```

You should see something like: no error. The same records, accepted, because `min.insync.replicas` gates the acknowledgement only for `acks=all`.
Now read. Accepted is not the same as visible, so count carefully (36 or 42?) and write the number down; asking for 42 ends in a timeout if only 36 are visible (captured on 2026-11-30: 36, then a timeout):

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --from-beginning --max-messages 42 --timeout-ms 15000 --consumer-property enable.auto.commit=false
```

Restore everything, in this order:

```
labs/local/lab.sh start kafka3
```

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders --under-replicated-partitions
```

Repeat the second command until it prints nothing. Run the 42-record read again and compare the count, then:

```
labs/local/k.sh kafka-configs.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --alter --entity-type topics --entity-name orders --add-config min.insync.replicas=2
```

## Step 5 - the RF=1 topic with its broker down

Look up which broker holds `fragile` and stop exactly that service:

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic fragile | awk '/Partition: 0/ {print "kafka" $6}'
```

You should see something like: `kafka2` (your value may differ). Use that name below; the example assumes `kafka2`.

**Predict P5**: with that broker stopped, what happens to (a) a write to `fragile`, (b) a read of `fragile`, (c) a write to `orders` with `acks=all`,
(d) `--unavailable-partitions`? Is the record `before-the-outage` lost?

```
labs/local/lab.sh stop kafka2
```

```
echo 'during-the-outage' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic fragile --producer-property acks=all --producer-property request.timeout.ms=5000 --producer-property delivery.timeout.ms=10000
```

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic fragile --from-beginning --max-messages 1 --timeout-ms 15000 --consumer-property enable.auto.commit=false
```

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --unavailable-partitions
```

You should see something like: the write ends in a `TimeoutException`; the read ends with `Processed a total of 0 messages`; the third command
lists `fragile` with `Leader: none` (or an offline leader). If you stopped broker 1 instead of 2, `k.sh` simply runs inside the next running broker.

```
labs/local/lab.sh start kafka2
```

Wait 20 seconds, then read again:

```
labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic fragile --from-beginning --max-messages 1 --timeout-ms 15000 --consumer-property enable.auto.commit=false
```

You should see something like: `before-the-outage`. Unavailable is not lost.

## Step 6 - stop the active controller

Everything is running again. Quorum before:

```
labs/local/k.sh kafka-metadata-quorum.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 describe --status
labs/local/k.sh kafka-metadata-quorum.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 describe --status | awk '/^LeaderId:/ {print "kafka" $2}'
```

**Predict P6**: after stopping that node, does the LeaderId change? Does the LeaderEpoch change? How many voters does the status list?
Do topic writes (`acks=all`, min ISR 2) still work? Does the stopped node get its job back when it returns?

Stop the service the second command printed (example assumes `kafka1`):

```
labs/local/lab.sh stop kafka1
```

```
labs/local/k.sh kafka-metadata-quorum.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 describe --status
```

You should see something like: a different LeaderId, a larger LeaderEpoch, CurrentVoters still listing three ids with the stopped one showing a large lag or an old fetch time.
Run the step 3 produce command (the `seq 31 36` one): it should still succeed. Then:

```
labs/local/lab.sh start kafka1
```

Wait 20 seconds, run the quorum status again: the old node is back as a follower; leadership does not move back.

## Step 7 - quorum-loss drill (a separate experiment, not the min-ISR demo)

Here two of three nodes die, so the controller quorum has no majority. This is a different failure from step 4: not "too few replicas for this
topic" but "nobody can commit cluster metadata". Check all three are up (`lab.sh ps`) and ISR is full. After step 6 the restarted broker may lead nothing (captured on 2026-11-30: leaders were only 2 and 3), which would hide the point, so first give every partition back to its preferred leader. Then note which partitions have `Leader: 1`:

```
labs/local/k.sh kafka-leader-election.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --election-type PREFERRED --all-topic-partitions
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders
```

**Predict P7**: with only `kafka1` left, which of these work: (a) `acks=all` write to `orders`, (b) read of a partition whose leader was kafka1,
(c) read of a partition whose leader was kafka2 or kafka3, (d) creating a topic, (e) `kafka-metadata-quorum.sh describe --status`?

```
labs/local/lab.sh kill kafka2 kafka3
```

Why `kill` and not `stop`: a clean stop of one node at a time lets the controller move leaders first, which hides the effect. Killing both at once
leaves leadership frozen where it was. Wait 20 seconds. Each command below can take up to a minute to give up; Ctrl-C is safe.

```
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --create --topic drill --partitions 1 --replication-factor 3
```

```
labs/local/k.sh kafka-metadata-quorum.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 describe --status
```

```
for p in 0 1 2 3 4 5; do echo "partition $p"; labs/local/k.sh kafka-console-consumer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --partition $p --offset earliest --max-messages 1 --timeout-ms 8000 --consumer-property enable.auto.commit=false 2>&1 | tail -n 2; done
```

```
seq 43 48 | awk '{print "k" $1 ":order-" $1}' | labs/local/k.sh kafka-console-producer.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic orders --producer-property acks=all --producer-property request.timeout.ms=5000 --producer-property delivery.timeout.ms=10000 --property parse.key=true --property key.separator=:
```

Captured on 2026-11-30: create and quorum status each end in a `TimeoutException` after about 60 seconds; the loop returns a record for every partition led by 1 and `Processed a total of 0 messages` for the others. A write to a partition led by 1 ends in a `TimeoutException` after about 10 seconds. In a run where every partition was led by a dead broker, the producer had not returned after 200 seconds: press Ctrl-C if yours does that. Compare with your P7, and note which partitions answered.

Restore:

```
labs/local/lab.sh start kafka2
labs/local/lab.sh start kafka3
```

Wait 30 seconds, then:

```
labs/local/k.sh kafka-metadata-quorum.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 describe --status
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --delete --topic drill --if-exists
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --list
```

You should see something like: a leader again, three voters, and a topic list with `orders` and `fragile` (and no `drill`).

## Step 8 - restore and record

```
labs/local/lab.sh ps
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --topic orders --under-replicated-partitions
labs/local/k.sh kafka-configs.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --entity-type topics --entity-name orders
```

You should see something like: three running containers, no under-replicated partitions, `min.insync.replicas=2` on `orders`.
Leave the stack as is for Day 2, or run `labs/local/lab.sh down` (keeps data) or `labs/local/lab.sh wipe` (deletes data).
Then fill the ops-notebook page described in the Day 1 file.
