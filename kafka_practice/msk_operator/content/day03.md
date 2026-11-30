# Day 3 - Legacy inventory and risk register

| Block | Min |
|---|---|
| Recall gate | 5 |
| Core concepts (read, then redraw the risk table yourself) | 30 |
| Lab: `labs/day03/README.md` (offline 90, live step only when access exists) | 110 |
| Exercises | 15 |
| Ops-notebook page | 15 |
| Teardown | 5 |
| **Total** | **180** |

## Why this matters

Feature teams made the legacy connectors. You inherit them, you must move the clusters to 3.9.x KRaft, and you do not know what runs, who owns it, or what breaks if you touch it. Changing before mapping is the mistake that turns an unknown owner into an incident.
Today you build the map from read-only calls: an inventory (what exists), a risk register (what could hurt, ranked), an owner column (who to ask), and a "do not touch" list. It runs offline first on fixtures, so you can trust it before it meets the company test account, which is read-only.
By tonight you should be able to hand a team lead a ranked list and say what you will change, in which order, and what you will not.

## Recall gate

Answer from memory, no notes. Check against Day 2.
1. A sink shows RUNNING with its only task FAILED. Does a plain restart help? Why?
2. What does `errors.tolerance=all` without a DLQ do to bad records?
3. Which Connect version restarts only the connector instance, not its tasks, and what happens to `--only-failed-tasks` there?
4. Where do MSK Connect internal topics live, and what happens to them when a connector is deleted?
5. Autoscaled capacity is on and `tasks.max=8`. What does the 8 mean?

## Core concepts

Facts are quoted by id from `docs/superpowers/research/FACTS.md`. Status I (inferred), K (check) and B (blog) are said aloud: "not confirmed". Sources on first use: AWS MSK developer guide https://docs.aws.amazon.com/msk/latest/developerguide/ (M, R, W, C ids), MSK Connect API reference https://docs.aws.amazon.com/MSKC/latest/mskc/ (D1, M2), Apache Kafka 3.9 docs https://kafka.apache.org/39/ (K ids), Terraform provider code https://github.com/hashicorp/terraform-provider-aws/blob/v6.74.0/internal/service/kafkaconnect/connector.go (T2).

### 1. What the read-only API gives you, and what it does not

`DescribeConnector` returns the connector's state, `currentVersion`, `kafkaConnectVersion`, capacity, cluster, client authentication, encryption in transit, log delivery, plugins, role ARN, worker configuration and the whole `connectorConfiguration` as a plain map (D1). That is almost everything the rules below need.
What it does not give you:
- **Cluster metadata mode** (ZooKeeper or KRaft) is not in the list output the script reads. The script writes `ask`, or `kraft` if the version string says so (inferred from Z1's `3.9.x.kraft` target, not confirmed for the list output).
- **Owner.** Nothing in the describe output names a team. Tags are a separate call that the script does not make: whether tags exist at all here is not confirmed. Owner is a column you fill from people.
- **Topics, groups, lag, ACLs.** Those are Kafka data plane. They need a network path and a client credential, which this script deliberately does not have. Day 4 reads them locally.

**`connectorConfiguration` holds secrets.** Anything not typed PASSWORD can print into logs (M12), and feature teams paste passwords into plain keys. So the script never writes a configuration value to disk or screen except an allow-list: `connector.class`, `tasks.max`, `topics`, `topics.regex`, the three `errors.*` keys, `config.action.reload`, and the two converters. Whether a value contains `${` (a config provider reference) is computed inside `jq` as a boolean; the value is dropped. Raw responses stay in a temp directory that a trap deletes. Worker configuration properties arrive base64 encoded: the script decodes them in the pipeline and keeps only the key names and whether `offset.storage.topic` is present.
Your own habit matters more than the script: do not paste describe output into chat or tickets.

### 2. The rules and why each one is on the list

| Rule | Fires when | Why it matters | Facts |
|---|---|---|---|
| `K271` | Connect version 2.7.1 | Restart does not restart tasks and rejects `--only-failed-tasks` (R1). `UpdateConnector` has no version field, so a newer version means a new connector (M2, inferred). Whether it survives the KRaft move: unknown (Z9, Z6 says clients 3.0+) | R1, M2, Z6, Z9 |
| `NO_LOGS` | no log destination enabled | You cannot read task errors (M12). Logs are also rate limited, so even with logs a missing line is not proof. `UpdateConnector` has no log field either (M2 inferred; Terraform treats log delivery as replace-only, T2): fixing it means a new connector | M12, M2, T2 |
| `TOLERANCE_NO_DLQ` | `errors.tolerance=all`, no DLQ topic, and the connector is a sink | Bad records are skipped, the connector stays green: silent loss (K5, K6). A sink here means "has `topics` or `topics.regex`" (a judgment, because DLQ settings are sink settings, K6) | K5, K6 |
| `AUTOSCALED` | autoscaled capacity and `tasks.max` set | `tasks.max` is ignored; a sink cannot use more tasks than partitions (M14). Low risk, high confusion | M14 |
| `SHARED_ROLE` | one service execution role on two or more connectors | One role must allow every connector's topics and groups (M13), so it tends to be wide, and one change affects all. Splitting is least-privilege work for Day 6 | M13 |
| `NO_OFFSET_TOPIC` | a source connector, and its worker configuration has no `offset.storage.topic`, or it uses the default worker configuration | Its offsets sit in an MSK-named internal topic (M7). A replacement connector can reuse them only if the worker configuration names the offsets topic and the name is the same (M8). Without that, a rebuild re-reads from the start or skips | M7, M8 |
| `PLAINTEXT_OR_NOAUTH` | encryption `PLAINTEXT`, or client authentication `NONE` | Traffic or identity unprotected; a later cluster change can lock it out | D1 |
| `STATE_NOT_RUNNING` | state is not RUNNING | FAILED is an incident already. PAUSED still bills and loses records past retention (R4, M6) | D1, M6, R4 |
| `RELOAD_DEFAULT` | a value contains `${` and `config.action.reload` is not `none` | Config providers make MSK Connect restart connectors often by default (M15) | M15 |
| `DESCRIBE_FAILED` | describe returned an error | You know nothing about it: treat as unknown, ask | D1 |

A row means "look", not "broken". `NO_OFFSET_TOPIC` on a source that you will never rebuild is a smaller problem than the table suggests, and only the owner knows.

### 3. Risk = likelihood x blast radius x reversibility

A severity word is not enough to order work. Score each risk 1 to 3 on three axes and multiply (1 to 27). The scale is a judgment, not a Kafka fact; write yours in the register so others can argue with it.
- **Likelihood:** 1 not this quarter, 2 could happen, 3 happening or certain on the planned move.
- **Blast radius:** 1 one connector, one team; 2 several feeds or teams; 3 shared platform, or data lost.
- **Reversibility:** 1 undo in minutes; 2 undo with work; 3 cannot undo (records past retention, a deleted topic). Think "what do I do at 3 a.m. if the fix goes wrong".
A hard-to-reverse item with low likelihood can outrank an easy one: a connector that skips records (3 x 2 x 3) beats a role you can split later (2 x 2 x 1).
Score the **risk of leaving it** and the **risk of fixing it** separately. A rebuild of a source connector can have a bigger score than the fault it cures. That gap is why you talk to owners first.

### 4. Owner mapping

Fill the owner column from evidence, in this order: (1) a naming prefix agreed in the old blueprint, if any; (2) the plugin or worker configuration name; (3) the role name, and who has `iam:PassRole` on it; (4) the topic names, and who produces to or reads them; (5) the log group, if any; (6) tags, if the tag call is available to you (not confirmed here); (7) ask the platform team and the cluster's previous owner.
Write `ask` in the cell until a human confirms. Never guess an owner into the register: a wrong name sends the incident to the wrong person.
Do not "find the owner" by pausing the connector and waiting for complaints. A paused connector still bills (R4), and records past topic retention are lost to the sink (M6).

### 5. What not to touch

| Action | Why not yet | Fact |
|---|---|---|
| Delete a connector "that looks dead" | Offsets and internal topics outlive it, but a source's position is only reusable under the rules of M8; a sink that is quiet may be quiet by design | M7, M8 |
| Delete internal topics `__amazon_msk_connect_*` | Not removed on delete, so they look like clutter. Deleted topics make a running connector fail with `NotFound` (R7) | M7, R7 |
| Pause to "see who shouts" | See section 4 | M6, R4 |
| Update with `skipHealthValidation` | Health validation rolls back updates that break tasks (R6); skipping hides the damage | R6, M4 |
| Edit a worker configuration or role shared by several connectors | One change, many connectors | M13 |
| Change a connector in subnets without free IPs | Old and new workers coexist, one IP each (M4); errors like `InsufficientFreeAddressesInSubnet` (R7) | M4, R7 |
| Anything not through the company change process | The test account is read-only for you | spec |

### 6. Orphan internal topics

Each connector has three internal topics named `__amazon_msk_connect_<offsets|status|configs>_<connector>_<id>`, with 25, 5 and 1 partitions (M7). They are not removed when a connector is deleted (M7). So a cluster that has seen connectors come and go carries topics for connectors that no longer exist. They cost partitions and clutter, and they hold offsets that someone may still want (M8).
To find them you compare the topic list (data plane, which you read later, with a client) with the connector names (this script). A topic whose connector name is not in `connectors.csv` is an **orphan candidate**, not an orphan: the connector may live in another cluster, or an owner may want its offsets. The topic name has the form `<connector>_<id>`; treating the last `_` segment as the id is an assumption, not confirmed. Report candidates, never delete them from this track.

### 7. From register to an ordered plan, and a talk

Order by rule, not only by score:
1. **Read-only first:** owners, which feeds matter, who is on call. Zero risk, unblocks everything.
2. **In-place, reversible changes the owner agrees to:** add a DLQ and an alarm, set `config.action.reload=none`. A configuration update is a separate request from a worker change (M3) and rolls back if health fails (R6).
3. **Blockers of the move:** source connectors without an offsets topic (M8). Settle how to keep offsets before anything is rebuilt.
4. **One rebuild per connector, batched:** version (M2), logs (M2, T2), role split, encryption. Each of these needs a new connector, so do them together, once, with the owner.
5. **Cluster move to KRaft last,** when 2.7.1 connectors are either rebuilt or tested against the target: Z9 is not confirmed, and Z6 says clients 3.0+.
The talk with a feature team has five lines: what I saw (the row, in plain words), why it matters (one fact), what I will do and when, what I need from you (a decision, a test window, an owner), and what I will not do without you. Bring the score, not the severity word. Offer the change as a small, reversible step, and say what you will watch afterwards (Day 5 metrics).

## Lab

Follow `labs/day03/README.md`: about 110 minutes. Offline on fixtures (run the test, read the CSVs, write your register and plan), then a live read-only run only if you have access to the company test account. Answers in `labs/day03/SOLUTION.md`.
Status: not run by anyone as of 2026-11-30 (`test-inventory.sh` passes on the author's machine; the live mode has never met a real account). Needs `jq`. If a command does not behave as written, write down what you saw.

## Exercises

1. A connector row has `TOLERANCE_NO_DLQ` and `K271`. Which do you raise with the owner first, and why?
   **Hint:** reversibility, section 3.
   **Solution sketch:** `TOLERANCE_NO_DLQ`. It may be losing records now and past retention they cannot be recovered; it is an in-place configuration change. `K271` needs a rebuild that you will batch later.
2. A source connector uses the default worker configuration. Your plan says "recreate it on 3.9.x". What do you check first?
   **Hint:** M7, M8.
   **Solution sketch:** Where its offsets are, and whether a worker configuration with `offset.storage.topic` plus the same connector name can reuse them (M8). Without that, a recreate may re-read from the start or skip data.
3. The inventory shows 14 connectors and the topic list shows 20 `__amazon_msk_connect_offsets_*` topics. What do you report?
   **Hint:** section 6.
   **Solution sketch:** Six orphan candidates (or fewer, if a connector lives in another cluster or has several revisions). Report names to owners; do not delete.
4. Two connectors share a role. One is FAILED. Someone wants to widen the role "to fix it". What do you say?
   **Hint:** M13, R7.
   **Solution sketch:** Read the failure cause first (BrokerAuthenticationFailure is different from a missing topic permission, R7). A wider shared role also widens the other connector; change only through the change process.
5. Describe fails for one connector. The script goes on. What do you do with that row?
   **Hint:** `DESCRIBE_FAILED`.
   **Solution sketch:** Keep it in the register as unknown, score it as likelihood 2 and reversibility 3 by default (you know nothing), and ask who owns it and why the read role cannot see it.

## Common mistakes

| Mistake | How you notice | Instead |
|---|---|---|
| Treating the register as a fix list | You start changing connectors on day one | Register, owner, score, plan, then change with the owner |
| Writing a guessed owner | The wrong person gets the page | `ask` until confirmed |
| Ranking by severity word | Ten "high" rows, no order | Score likelihood x blast x reversibility; break ties by what blocks the move |
| Pasting describe output into a ticket | Passwords in the ticket | Share the three CSVs only; they hold no configuration values |
| Reading "no risk row" as healthy | A connector has no rows | The rules cover only what the API shows; ask about data and consumers |
| Deleting orphan candidates | An owner asks where their offsets went (M8) | Report names; the owner decides |

## Done when

- `labs/day03/test-inventory.sh` printed only `ok` lines, and you can say what each assertion proves.
- You can explain why `risks.csv` and `connectors.csv` contain no configuration values, and you found the fake secret absent with `grep`.
- Your risk register has a score, an owner (or `ask`) and a first action for each fixture connector.
- Your plan has an order you can defend and a five-line talk for one connector.
- If you had access: the live run printed the masked account you expected, and you wrote down what differs from the fixtures.

## Spaced review

Answer tomorrow, no notes: (1) Day 2: what does a plain restart touch, and what does it not? (2) Which two rules need a new connector to fix? (3) Why does `NO_OFFSET_TOPIC` block a rebuild?

## Teardown

Nothing runs. Delete `ops-notebook/03-inventory-fixture` if you do not need it. Keep `ops-notebook/03-inventory-live` outside any shared or synced location, and delete it when the register is written: connector names are company data.

## Ops-notebook page for today

Create `ops-notebook/03-risk-register.md` (your own folder, not shipped filled in). One page: the register table (connector, rule, owner or `ask`, L, B, R, score, first action, who approves), the ordered plan in five lines, the "do not touch" list in your words, and the questions you will ask owners.

## Depth if you want it

- `../../content/day03.md`, section "Consumer lag, precisely", for what Day 4 builds on.
- `../../content/day07.md`, sections on source and sink connectors. The older path may carry facts that are now stale: check against FACTS.md.
