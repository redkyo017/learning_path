# Day 1 - One durable log, broken and recovered

| Block | Min |
|---|---|
| Recall gate | 5 |
| Core concepts (read, draw the pictures yourself) | 45 |
| Lab: `labs/day01/README.md` | 100 |
| Exercises | 20 |
| Ops-notebook page | 5 |
| Teardown | 5 |
| **Total** | **180** |

## Why this matters

Almost every incident you will inherit reduces to one question: why was this write accepted, refused or lost, and why can this read not see it?
Connect lag, a stuck sink, a failed rolling restart, a failed KRaft move: all of them end in replication, ISR and the controller quorum.
By tonight you should be able to look at one `describe` output and say what will happen to a producer and a consumer, before you run anything.

## Recall gate

Answer from memory, no notes. Check against Day 0.
1. Which AWS profile do you use for experiments, which for the company test account, and what is the spend cap?
2. What is the first thing you run against a company account? Name one thing you never run there.
3. Which image tag does the local stack use today, and what tag comes on Day 7?
4. Name three of the ten handover questions.
5. Which three facts in the older path's Day 6 are wrong for today?

## Core concepts

Source for facts quoted below by id: FACTS.md in `docs/superpowers/research/`. Ids are cited like (K9). Basic Kafka behaviour that has not changed in years is stated without an id.

### 1. Log, partition, offset

A **topic** is a name. Its data lives in **partitions**. A partition is an append-only log: records are added at the end, never edited, and each gets
an **offset**, a number that starts at 0 and only goes up, per partition. Offsets mean nothing across partitions.

- Order is guaranteed inside one partition only. A record key picks the partition (hash of the key), so one key keeps its order. More partitions give more parallelism and no global order.
- Reading never removes a record. A consumer only remembers a position (an offset). Records go away by retention, not by being read.
- A Go analogy: a partition is a file opened with O_APPEND, an offset is a byte-like cursor you keep yourself, and a consumer group is "who has read how far" bookkeeping stored in another topic.

### 2. Leader, follower, replica

Each partition has a **replication factor** (RF) number of **replicas**, each on a different broker. One replica is the **leader**; the others are **followers**.
All writes and reads go to the leader (by default). Followers just fetch from the leader, like a consumer, and append to their own copy.

With 3 brokers and RF 3, every broker holds every partition. With RF 1 there is one copy: no follower, no failover.

### 3. ISR, log end, high watermark

The **ISR** (in-sync replicas) is the set of replicas that are caught up with the leader: the leader itself plus every follower that has fetched
recently enough (`replica.lag.time.max.ms`, default 30 s). A follower that falls behind or whose broker dies is removed from the ISR; when it catches up it is added back.
The leader asks the controller to change the ISR; it cannot decide alone.

Two positions on the leader's log:
- **Log end offset (LEO)**: the next offset to be written. Each replica has its own.
- **High watermark (HW)**: the point up to which every ISR member has the data. Consumers can read only below the HW.
  Recent versions also hold the HW still while a partition is under its min ISR (not in FACTS; lab step 4 tests it).

```
leader   LEO=10   [0 1 2 3 4 5 6 7 8 9]
follower LEO=8    [0 1 2 3 4 5 6 7]
follower LEO=10   [0 1 2 3 4 5 6 7 8 9]      ISR = leader + both  -> HW = 8
```

"Committed" means: replicated to the whole current ISR, so below the HW. Committed data is not lost as long as one ISR member survives and leaders are elected only from the ISR.

### 4. acks and min.insync.replicas

These two settings together decide what "accepted" means.

| Producer `acks` | The leader answers when | Can lose an accepted write? |
|---|---|---|
| 0 | immediately, never checks | yes, even without a failure |
| 1 | it appended to its own log | yes: leader dies before followers copy it |
| all | every member of the current ISR has it | only if all ISR members die |

`min.insync.replicas` (min ISR) is a floor on the ISR size, checked **only for `acks=all`**: if the ISR is smaller than the floor, the leader refuses the write
(`NOT_ENOUGH_REPLICAS`). Without a floor, `acks=all` with an ISR of 1 means "the leader has it", the same as `acks=1`.
The producer treats this error as retriable, so an application with default retries usually sees a timeout after `delivery.timeout.ms`, not the clean error. (The console tool in the lab stops after 3 retries and does show it.)
Rule for timeouts: `delivery.timeout.ms` must be at least `request.timeout.ms` plus `linger.ms`.

The standard safe setting, also AWS guidance: RF 3, min ISR 2, `acks=all`, and `delivery.timeout.ms` of at least 60000 (O1; source: AWS Knowledge MCP skill `managing-amazon-msk`, reference file `maintenance-operations.md`).

Tolerance with RF 3 and min ISR 2:

| Brokers lost (of 3) | `acks=all` writes | Reads of committed data | Notes |
|---|---|---|---|
| 0 | yes | yes | |
| 1 | yes | yes | brief leader move; under-replicated warning |
| 2 | refused | yes, for partitions that still have a leader | data safe on the survivor |
| 3 | no | no | data safe on disks, unavailable |

An RF 1 topic loses availability when its one broker is down; on a rolling restart it goes unavailable for each restart of that broker (O1).

### 5. Leader election, clean and unclean

When a leader dies, a new leader is chosen from the ISR. That is **clean** election and loses no committed data.
If the ISR is empty, Kafka can either wait (default: `unclean.leader.election.enable=false`, partition offline) or choose an out-of-sync replica, which may silently lose
committed records. Your job as an operator: keep it off, and treat "offline partition" as an availability problem, not a reason to turn it on.

### 6. The KRaft quorum: who decides leaders

In Kafka without ZooKeeper (KRaft), the cluster's metadata (topics, partition leaders, ISR, configs) is itself a replicated log. A small group of nodes called **controllers** is
the **quorum** (voters). They elect one **active controller** (the Raft leader) by majority. The active controller is the only one that changes metadata, for example:
elect a leader, accept an ISR change from a partition leader, create a topic. A change counts only when a majority of voters has it.

- Majority of 3 is 2: you can lose 1 voter. Majority of 5 is 3: you can lose 2.
- Lose the majority and metadata is frozen. Existing leaders keep serving what they can; nothing can be elected, no topic or config can change, ISR cannot shrink or grow.
- In this lab each of the 3 nodes is broker and controller at once. Losing 2 nodes therefore loses two brokers **and** the quorum: two separate effects at the same time.
  That is why the min-ISR demonstration uses "min ISR 3 and stop one", and the quorum loss is a separate drill.
- `kafka-metadata-quorum.sh describe --status` shows leader, epoch, voters and lag (K9; https://kafka.apache.org/39/operations/kraft/).
- All Kafka 4.x on MSK is KRaft and Apache Kafka 4.0 removed ZooKeeper mode (V3; https://aws.amazon.com/blogs/big-data/announcing-in-place-zookeeper-to-kraft-cluster-upgrades-for-amazon-msk/). Day 8 is about moving there.
  Whether MSK exposes the controllers as separate nodes in your clusters is not in FACTS: ask the team (Day 0 questions).

### 7. Reading incidents: which signal means what

| Signal | Meaning | Severity |
|---|---|---|
| Under-replicated partitions > 0 | ISR smaller than the replica list | warning; expected during restarts |
| Under-min-ISR > 0 | ISR below the floor | `acks=all` writers are being refused: incident |
| Offline partitions > 0 | no leader at all | reads and writes stop for that partition: incident |
| No active controller | quorum lost or electing | admin and elections stall |

AWS alarm set for MSK (O3; same skill, reference file `monitor-and-alarm.md`): `OfflinePartitionsCount` Sum > 0; `UnderMinIsrPartitionCount` average >= 1;
`UnderReplicatedPartitions` Sum > 0 for 15 minutes; `ActiveControllerCount` Max < 1 for 5 minutes.
Maintenance rules (O2): do not restart more brokers while partitions are under-replicated, do not reassign while URP > 0, do not lower min ISR.

Diagnosis order for a producer failure: (1) is there a leader (`--unavailable-partitions`), (2) is the ISR at least min ISR (`--under-min-isr-partitions`),
(3) is there a controller (`describe --status`), (4) only then look at the client config.

## Lab

Follow `labs/day01/README.md`. About 100 minutes, 7 experiments, each with a prediction you write first. Answers and a symptom table in `labs/day01/SOLUTION.md`.
Status: run end to end once on 2026-11-30; see the lab README. Image `apache/kafka:3.9.2` exists for amd64 and arm64 (V5).
If a command in the lab does not behave as the README says, write down what you saw; that is data for the author, not a failure of yours.

## Exercises

1. A topic has RF 3, min ISR 2, ISR is {1,2} for partition 0. A producer uses `acks=all`. Broker 2 now dies. What does the producer see, and what does a consumer see?
   **Hint:** compute the ISR size after broker 2 leaves and compare with the floor. Is anything already committed affected?
   **Solution sketch:** ISR becomes {1}; 1 < 2, so `acks=all` writes are refused (client sees timeouts). Committed data below the HW stays readable from the leader. Nothing is lost; availability for writers is.

2. Your team runs a topic with RF 3, min ISR 1, `acks=all`. The service owner says "we use `acks=all`, so we never lose data". Is that right?
   **Hint:** what does `acks=all` wait for when the ISR has one member?
   **Solution sketch:** No. With min ISR 1 and ISR {leader}, `acks=all` equals `acks=1`: the leader alone has the record. If that broker's disk dies the record is gone. Fix: min ISR 2 (and know writes will be refused when a second broker is lost).

3. Five-node cluster with 5 controller voters, RF 3 topics, min ISR 2. Two nodes die. Which of "writes", "elections", "topic creation" still work?
   **Hint:** two questions: is the quorum alive (majority of 5), and does each partition still have 2 replicas in its ISR?
   **Solution sketch:** The quorum is alive (3 of 5), so elections and topic creation work. Writes work for partitions that still have ISR >= 2; a partition whose replicas were both dead nodes plus one other may have ISR 1 and refuse. It depends on placement.

4. Write the three sentences you would send to a feature team that reports "producer timeouts since 14:00" before you know the cause.
   **Hint:** your first message should ask for facts and promise one read-only check, not a fix.
   **Solution sketch:** Which topic and which `acks`/timeouts; I am checking leader, ISR and quorum status now (read-only); do not restart producers yet, a restart hides the evidence and adds load.

5. Why is "lower min ISR to 1 until the broker returns" a bad emergency move?
   **Hint:** O2, and what an accepted write means after that.
   **Solution sketch:** It turns a visible refusal into silent single-copy writes; a second failure then loses data the producer was told was safe. O2 says not to lower it during maintenance.

## Common mistakes

| Mistake | How you notice | Instead |
|---|---|---|
| Treating `acks=all` as safe without a min ISR floor | Topic describe shows min ISR 1 or unset | Set min ISR 2 with RF 3; check the topic, not only the client |
| Reading "producer timeout" as a network problem | Timeout on one topic only, others fine | Check leader and ISR for that topic first |
| Stopping two nodes to demo min ISR on a combined 3-node cluster | Admin commands hang as well | Raise min ISR and stop one; do quorum loss separately |
| Using the default 3-broker list but a stopped first broker | Tool tries a dead host first and is slow | Give the whole list; use `k.sh`, which picks a running broker |
| Reading UnderReplicated as an outage | Alarm fires, clients are fine | Under-min-ISR and offline are outages; URP is a warning |
| Turning on unclean election to get a partition online | A partition returns, a few acknowledged records are gone | Bring the right broker back; keep it off |

## Done when

- You wrote P1 to P7 before running each step, and you can say which ones you got wrong and why.
- You can say in two sentences why the min-ISR demo and the quorum-loss drill are different experiments.
- You can read `describe` output and name leader, ISR size, and whether `acks=all` will be accepted.
- The decision table in `labs/day01/SOLUTION.md` is in your own words in the ops notebook.
- All three brokers are running and nothing is under-replicated.

## Teardown

If the lab ended with all three nodes running, leave it for Day 2. Otherwise `labs/local/lab.sh down` keeps data; `labs/local/lab.sh wipe` removes data and the volumes.
Check `labs/local/lab.sh ps` shows what you expect.

## Ops-notebook page for today

Create `ops-notebook/01-durability-triage.md` (your own folder, not shipped filled in). Three parts, no more than one page:
1. Your decision table: symptom, likely cause, first safe command, in your words.
2. The "can we lose a broker" rule for the cluster you inherited: RF, min ISR, quorum size, and the answer for 1 and 2 nodes lost. Mark every value you do not know yet as "ask".
3. Three topics or connectors you will check for RF 1 or min ISR 1 on Day 3.

## Depth if you want it

- `../../content/day01.md`, sections "Replication: leader, followers, and what 'in sync' really means" and "KRaft: metadata management without ZooKeeper".
- `../../content/day04.md`, sections "`min.insync.replicas` + `acks=all`: what durability guarantee you actually get" and "Unclean leader election: why it's off by default".
- `../../content/day04.md`, section "What a log segment actually is" for how the log is stored on disk.
