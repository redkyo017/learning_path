# Day 4 lab - five pages, five faults (about 100 minutes)

Status: all five faults were injected on a real local stack on 2026-11-30 (apache/kafka:3.9.2, arm64); drills 1 to 4 matched `SOLUTION.md` the first time, drill 5 was redesigned and then failed as intended in 3 of 3 runs. If something behaves differently, write down what you saw.

Run all commands from the `msk_operator` folder. Brokers: `kafka1:9092,kafka2:9092,kafka3:9092` (RF 3, min ISR 2, auto-create off). Workers: `connect1` on http://localhost:18083, `connect2` on http://localhost:18084. All connectors are the FileStream examples; their files appear in `labs/local/data` on your host.
No AWS calls today. `fault.sh` refuses to run unless the compose project is `msk-operator`, and talks to Connect only on 127.0.0.1.

**How to work.** Each drill is a page. Inject the fault, then diagnose with the tools listed. Before opening `SOLUTION.md`, write on paper: (1) what is wrong, (2) the evidence (command and what it showed), (3) the smallest safe action, (4) the number that says "fixed", (5) the rollback. Do not read `fault.sh`: it contains the answers. If you are stuck after 10 minutes, read only the "Hints" of that drill in `SOLUTION.md`.
Use `labs/day04/RUNBOOK-TEMPLATE.md` to write each entry in your notebook.

| Step | What | Min |
|---|---|---|
| 0 | Start the stack, clear Day 2 leftovers | 5 |
| 1 | Alert: lag on one partition | 15 |
| 2 | Alert: more tasks, same throughput | 15 |
| 3 | Alert: records not arriving, no lag alarm | 15 |
| 4 | Alert: dead letter queue growing | 20 |
| 5 | Alert: produce errors during a rolling restart | 25 |
| 6 | Clean | 5 |

## Step 0 - start

```
labs/local/lab.sh up-connect
until curl -sS -o /dev/null -f http://localhost:18083/connectors 2>/dev/null; do sleep 3; done
until curl -sS -o /dev/null -f http://localhost:18084/connectors 2>/dev/null; do sleep 3; done
curl -sS http://localhost:18083/connectors | jq -c
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --list
```

You should see something like: `[]` (or leftovers from Day 2: delete them with `curl -sS -X DELETE http://localhost:18083/connectors/NAME`), and only the three `lab-connect-*` internal topics plus whatever you kept. If a loop runs longer than two minutes, press Ctrl-C and read `labs/local/lab.sh logs connect1`.
The data folder must be writable from the containers: if a sink later fails with "permission denied", run `chmod 777 labs/local/data` once.

## Drill 1

```
labs/day04/fault.sh 1
```

> **Alert: consumer group `d4-hot-app`, topic `d4-hot`: SumOffsetLag is above threshold for 10 minutes and not falling.**
> The owning team says: "We have scaled the app to 12 instances and nothing changed. Please add partitions."

Tools: `labs/local/k.sh kafka-consumer-groups.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --describe --group d4-hot-app`, `kafka-topics.sh --describe --topic d4-hot`, and the console consumer with `--partition N --offset earliest --max-messages M --timeout-ms 10000 --property print.key=true --property print.partition=true`.
Questions: which partition lags, how much, what arrived there, would adding partitions help, what do you tell the team? Note: the group has no live member in this drill (the app is "stopped" so the lag stays still); ask what arrived while it was stopped, not why it stopped.
Fixed means: a number you can read from the group description. Prove it by draining with `--group d4-hot-app --max-messages 3000` on the console consumer only after you have written your diagnosis.

## Drill 2

```
labs/day04/fault.sh 2
```

> **Alert: sink `d4-single-sink`: records are written slowly. The owner raised `tasks.max` from 1 to 4 yesterday and says throughput did not move. Connector state RUNNING, 4 tasks RUNNING.**

Tools: `curl -sS http://localhost:18083/connectors/d4-single-sink/status | jq`, `kafka-consumer-groups.sh --describe --group connect-d4-single-sink`, the same with `--members --verbose`, `kafka-topics.sh --describe --topic d4-single`.
Questions: how many tasks do work, why, which two ways can you change that and what does each cost? What does "RUNNING" tell you here?

## Drill 3

```
labs/day04/fault.sh 3
```

> **Alert: data product `orders`: nothing from topic `d4-orders` has reached `d4-orders.txt` for 20 minutes. Connector `d4-missing-sink` is RUNNING with RUNNING tasks. No lag alarm fired.**

Tools: connector status and config (`curl -sS http://localhost:18083/connectors/d4-missing-sink/config | jq`), `kafka-topics.sh --list`, `kafka-consumer-groups.sh --list` and `--describe --group connect-d4-missing-sink`, `labs/local/lab.sh logs connect1` and `connect2` (look at the last lines only: `| tail -40`).
Questions: why is there no lag alarm, what does the log say, what is the one-line fix, and how do you prove the fix by a number? What alarm would have caught it?

## Drill 4

```
labs/day04/fault.sh 4
```

> **Alert: DLQ topic `d4-json-dlq` is growing: more than 250 records in minutes. Sink `d4-json-sink` is RUNNING, no task has failed. Its output file holds about half of the records produced. The producer team says: "We only upgraded a library."**

Tools: connector status and config, `kafka-get-offsets.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --topic d4-json-dlq`, the console consumer on the DLQ with `--property print.headers=true` (pipe through `cut -c1-400`), `wc -l labs/local/data/d4-json.txt`, `kafka-consumer-groups.sh --describe --group connect-d4-json-sink`.
Questions: what do the DLQ headers say, what is in the DLQ records, where do the good records stand, which side is wrong (producer, converter or connector), and what do you do about the 300 records? What would a "wrong converter after a worker default change" look like differently? What alarm do you set (L3)?

## Drill 5

This drill stops two brokers in turn and takes about a minute. Nothing else should run against the cluster.

```
labs/day04/fault.sh 5
```

> **Alert: producer job writing to `d4-roll` (acks=all): record send failures during last night's "rolling restart". Ops says: "We only restarted one broker at a time, with a script that waits a fixed time between brokers."**

When the script returns, the producer's output is in `labs/local/data/d4-perf.log`.
Tools: `tail -30 labs/local/data/d4-perf.log`, `kafka-topics.sh --describe --topic d4-roll`, `kafka-topics.sh --describe --under-replicated-partitions`, `labs/local/lab.sh ps`, `labs/local/lab.sh logs kafka1 | tail -60`.
Questions: which errors did the producer see, what was the cluster state at that moment, what was wrong in the script, what was wrong in the client settings (the job ran with `delivery.timeout.ms=3000`), what is the right procedure (O1, O2), and how do you know it is safe to touch the next broker? Then run that procedure for `kafka2` and `kafka3` with a producer running and show zero failed sends.

## Step 6 - clean

```
labs/day04/fault.sh clean
labs/local/k.sh kafka-topics.sh --bootstrap-server kafka1:9092,kafka2:9092,kafka3:9092 --list
labs/local/lab.sh ps
ls labs/local/data
```

You should see something like: no `d4-` topic, all three brokers and both workers running, no `d4-` file. If a broker is still stopped, `labs/local/lab.sh start kafka3` (or the one that is down) and run clean again.
Then write your five runbook entries in `ops-notebook/04-incident-runbooks.md` (see `content/day04.md`, Ops-notebook page).
