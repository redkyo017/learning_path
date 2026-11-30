# Day 1 lab - solution and reasoning

Status: not run by anyone as of 2026-11-30. Answers are reasoned from Kafka's design; where behaviour depends on timing, the text says so.
If your observation differs, trust the observation, then find out why. Do not edit the answer to fit.

## P1 - placement

RF 3 on a 3-broker cluster means every broker holds a replica of every partition: 6 partitions x 3 replicas = 18 replicas, 6 per broker.
Isr starts equal to Replicas (all three). Leaders are spread, usually two per broker, but the spread is not guaranteed.
`fragile` has RF 1: one replica on one broker, no copy anywhere else. That broker is your single point of failure for it.

## P2 - offsets

The sum is 30. Each partition has its own offsets starting at 0, so the six numbers are unequal (keys hash to partitions). A key always
maps to one partition, so order is guaranteed per key (per partition), never across the topic.

## P3 - one broker down, min ISR 2

- Isr shrinks to the two live replicas on every partition. The stopped broker is removed from the ISR by the controller, within seconds on a clean stop.
- Partitions that were led by the stopped broker elect a new leader from the ISR. This needs the controller, and the quorum is alive (2 of 3 voters).
- `acks=all` write: accepted. ISR size 2 is not below `min.insync.replicas` 2. The write is acknowledged when both ISR members have it.
- Reads: work. Consumers read up to the high watermark, which still advances.
- Under-replicated: all six (ISR 2 < replicas 3). Under-min-ISR: none. Offline: none.
- Lesson: RF 3 and min ISR 2 tolerate one broker loss with no client-visible failure beyond a brief leader move (O1). Under-replicated is a warning; under-min-ISR is an outage for `acks=all` writers.

## P4 - min ISR 3 and one broker down

- (a) `acks=all`: refused. ISR size 2 is below 3, so the leader answers `NOT_ENOUGH_REPLICAS`. The error is retriable, so the producer retries. Captured on 2026-11-30: the
  console producer gives up after 3 retries (about 2 s) with `NotEnoughReplicasException`. A client with the default retry count keeps trying until `delivery.timeout.ms` and reports a `TimeoutException` (author knowledge, not run).
- (b) `acks=1`: accepted. The check applies to `acks=all` only. These records have no all-replica guarantee. This is why the client setting matters as much as the topic setting.
- (c) Reads of the earlier 36 records: work. They are committed (below the high watermark); refusing writes does not hide data.
- (d) `--under-min-isr-partitions` lists all six partitions. Nothing is offline: every partition still has a leader, because the controller quorum is fine.
- Nothing from the refused batch is written: the leader rejects before appending. So 42 records exist after recovery (30 + 6 + the 6 written with `acks=1`).
- Visible while under min ISR: **36** (captured on 2026-11-30, Kafka 3.9.2). The `acks=1` records were accepted but not visible while kafka3 was down, which fits a high watermark that does not advance under min ISR (the reason is author knowledge, the count is observed). Older versions may differ.
- Why this demo and not "stop two brokers": see P7. With min ISR 2, losing two brokers also loses the controller quorum, which mixes two effects.
- Do not run this change on a real cluster to "test": O2 says do not lower min ISR during maintenance, and raising it means every broker restart refuses writes.

## P5 - RF 1 topic, its broker down

- (a) Write: fails. The only replica is gone, there is no one to elect. After the timeout: `TimeoutException`.
- (b) Read: nothing returned, `Processed a total of 0 messages`.
- (c) `orders` with `acks=all`: still works, ISR 2 and min ISR 2 (restored at the end of step 4).
- (d) `--unavailable-partitions` lists `fragile`, leader none.
- The record is not lost. It is on that broker's disk, and comes back when the broker returns. RF 1 means no availability and no durability against disk loss. O1: RF=1 topics go unavailable on every rolling restart.
- Operator use: find RF 1 topics before any maintenance (`--describe` and look at Replicas of one id).

## P6 - stopping the active controller

- LeaderId changes to another voter; LeaderEpoch increases (a new election happened). CurrentVoters still lists three: membership is configuration, not liveness.
  The stopped voter shows large lag or an old last-fetch time.
- Writes with `acks=all` still succeed: two voters remain (a majority of three), brokers 2 and 3 still serve data, and partition leaders that were on the stopped node move.
- The returned node rejoins as a follower and catches up. Leadership does not return. It is not a preferred-leader system.
- Alarm tie-in (O3): `ActiveControllerCount` Max < 1 for 5 minutes means no controller; a brief dip during an election is normal.

## P7 - quorum loss with one node left

Two separate things are lost, and they must not be confused:

0. Both nodes were killed at once, so no leader moved: leaders 2 and 3 stay listed although dead.
1. Replicas. Topic `orders` still has min ISR 2 here. With two brokers gone the ISR cannot be 2 for partitions that need the others.
2. The controller quorum. 1 of 3 voters is not a majority. Nothing in the metadata log can be committed.

Consequences. (a), (b), (c), (d) and (e) were observed on 2026-11-30 (Kafka 3.9.2); the reasons given are author knowledge:

- (a) `acks=all` write: fails. For partitions led by a dead broker, there is no leader and none can be elected. For partitions led by kafka1, the leader would need to shrink the ISR to a size it can satisfy, and ISR changes are committed through the controller, which cannot answer. Observed: `TimeoutException` after 10 s for partitions led by kafka1; in a run where no partition had a living leader the console producer had not returned after 200 s.
- (b) Read of a partition led by kafka1: works for data already committed (it is below the high watermark). It does not need the controller.
- (c) Read of a partition whose leader was kafka2 or kafka3: stalls. No new leader can be elected. The data is intact on disk.
- (d) Creating a topic or changing a config: hangs and times out, because it needs a committed metadata record.
- (e) `describe --status`: observed: `TimeoutException` after about 60 s. Treat a hang, an error or stale information as evidence of no quorum.
- Recovery: start the two nodes. A leader is elected, writes and admin changes resume. Check under-replicated partitions drain.
- Difference from P4: P4 refuses writes by policy, protecting durability, and the cluster is otherwise healthy. P7 is a cluster-wide control-plane stop, and data-plane work degrades as leaders die. The fix for P4 is "bring a broker back"; the fix for P7 is "bring a controller back", and meanwhile do not try admin changes.
- On MSK, the sizing question "how many nodes may fail" has two answers, one for replicas (RF and min ISR) and one for the controller quorum. Which controller layout your clusters have is not in FACTS: ask (Day 0 question list).

## Decision table - symptom, likely cause, first safe command

All commands are read-only. Replace the bootstrap with the cluster's own on real clusters.

| Symptom | Likely cause | First safe command |
|---|---|---|
| Producer `TimeoutException`, expired records, one topic | Leader offline or ISR below min ISR with `acks=all` | `k.sh kafka-topics.sh --bootstrap-server ... --describe --topic T` then add `--under-min-isr-partitions` and `--unavailable-partitions` |
| Producer timeouts on every topic at once | Controller quorum lost, or many brokers down | `k.sh kafka-metadata-quorum.sh --bootstrap-server ... describe --status`, then `lab.sh ps` |
| Writes with `acks=1` fine, `acks=all` fail | ISR smaller than min ISR | `--describe --topic T`, compare Isr with the topic's `min.insync.replicas` (`kafka-configs.sh --describe`) |
| `--unavailable-partitions` non-empty, RF 1 topic | The only replica's broker is down | `--describe --topic T` and read Replicas; check that broker |
| Everything works but under-replicated non-empty | A broker is down or lagging; ISR shrank | `--under-replicated-partitions`; do not reassign or restart more brokers meanwhile (O2) |
| Topic or config change hangs | No controller quorum, or no active controller | `kafka-metadata-quorum.sh describe --status`: is there a LeaderId, are two voters caught up |
| LeaderId changes repeatedly, epoch climbs | Unstable controller (restarts, network, disk) | Same command twice, a minute apart; compare LeaderEpoch; read controller logs `lab.sh logs kafkaN` |
| Consumer reads nothing from one partition only | Its leader is offline; consumer sees no error beyond a stall | `--describe --topic T`, find that partition's Leader |
| Old data readable, new data refused | Min ISR policy working as designed | Restore the missing broker; do not lower min ISR to make the error go away (O2) |
| After a restart the ISR is not full | Replica catching up | Repeat `--under-replicated-partitions`; wait until empty before touching the next broker |
