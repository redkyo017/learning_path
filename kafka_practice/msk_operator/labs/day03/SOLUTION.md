# Day 3 lab - solution and reasoning

Status: not run by anyone as of 2026-11-30 for the live step. The offline outputs below were produced by `test-inventory.sh` runs on the author's machine; scores and plan order are judgment, not facts.
If your observation differs, trust the observation, then find out why.

## P1 - why both guards come first

The allow-list sits in the one function `aws_ro` and runs before any call, so a coding mistake elsewhere cannot send a mutating verb: it exits 3 instead. The account check runs right after `sts get-caller-identity` and before any list or describe call, so a profile that points at the wrong account leaks nothing and changes nothing: exit 4. The only `aws` call is the line `aws --profile "$PROFILE" --region "$REGION" ...` in the live branch of `aws_ro`. In fixture mode the same function reads files and never reaches that line. The test's fake `aws` logs every call; the log stays empty in fixture mode.

## P2 - rules per connector

| Connector | Rows |
|---|---|
| `orders-s3-sink` | `K271`, `NO_LOGS`, `TOLERANCE_NO_DLQ`, `AUTOSCALED`, `SHARED_ROLE` |
| `payments-jdbc-sink` | `SHARED_ROLE`, `RELOAD_DEFAULT` (tolerance is `all` but it has a DLQ, so no `TOLERANCE_NO_DLQ`) |
| `cdc-pg-source` | `NO_OFFSET_TOPIC` (default worker configuration) |
| `audit-sink-failed` | `PLAINTEXT_OR_NOAUTH`, `STATE_NOT_RUNNING` (FAILED, so severity high) |
| `clickstream-source` | `NO_OFFSET_TOPIC` (its worker configuration `wc-plain` has no `offset.storage.topic`); not `RELOAD_DEFAULT` because `config.action.reload=none` |
| `metrics-source-clean` | none (worker configuration has `offset.storage.topic`) |
| `legacy-ghost` | `DESCRIBE_FAILED` (no describe fixture on purpose) |

That is 12 rows. If you predicted `TOLERANCE_NO_DLQ` on `audit-sink-failed`: its tolerance is `none`, which is the default (K5) and fails fast, so nothing is skipped.

## P3 - "no row" is not "healthy"

No. The rules read only what the control plane API shows (D1). They cannot see: lag or stuck records (Day 4), topic health and ACLs, whether the target system accepts data, whether logs actually contain errors (M12 rate limits), who owns it, tags, and what the consumers downstream need. A connector can be RUNNING, rule-clean and still be sending nothing.

## P4 - where the `${` fact lives

Only in `risks.csv`: a `RELOAD_DEFAULT` row on `payments-jdbc-sink`. `connectors.csv` has no column for it and the value was reduced to a boolean inside `jq` and dropped, so no configuration value, not even a reference, is on disk. `clickstream-source` has a `${` value but `config.action.reload=none`, which stops the frequent restarts (M15), so no `RELOAD_DEFAULT` row.

## P5 - orphan candidates

`old-crm-source`. Write "orphan candidate". You could be wrong if: the connector lives in another region, account or cluster that this run did not cover; an owner is keeping the offsets on purpose for a rebuild (M8); the name pattern differs from your assumption (the id after the last `_` is inferred, not confirmed); or the connector's name has changed since the topics were created.

## P6 - a worked register for the fixtures (judgment)

Scale: L = likelihood, B = blast radius, R = reversibility, each 1 to 3, score = L x B x R. All owners `ask`.

| Connector | Rule | L | B | R | Score | First action | Approver |
|---|---|---|---|---|---|---|---|
| `cdc-pg-source` | `NO_OFFSET_TOPIC` | 2 | 3 | 3 | 18 | Read-only: find where its offsets live; do not rebuild before M8 is settled with the owner | owner + platform |
| `clickstream-source` | `NO_OFFSET_TOPIC` | 2 | 2 | 3 | 12 | Same, smaller feed | owner |
| `orders-s3-sink` | `TOLERANCE_NO_DLQ` | 2 | 2 | 3 | 12 | Ask if records are missing; plan DLQ with headers plus alarm (in place) | owner |
| `orders-s3-sink` | `K271` | 3 | 2 | 2 | 12 | Schedule a rebuild in the batch; test restart behaviour on a copy | owner + change board |
| `audit-sink-failed` | `STATE_NOT_RUNNING` | 3 | 2 | 2 | 12 | Read the failure cause (state description, metrics); no restart before that | owner |
| `audit-sink-failed` | `PLAINTEXT_OR_NOAUTH` | 3 | 2 | 2 | 12 | Plan in the rebuild batch (encryption is replace-only in Terraform, T2; API not confirmed) | owner + security |
| `legacy-ghost` | `DESCRIBE_FAILED` | 2 | 2 | 3 | 12 | Ask who owns it; check the read role's permissions | platform |
| `orders-s3-sink` | `NO_LOGS` | 2 | 2 | 2 | 8 | Batch with the rebuild (M2, T2) | owner |
| `orders-s3-sink`, `payments-jdbc-sink` | `SHARED_ROLE` | 2 | 2 | 1 | 4 | Day 6: one role per connector in the blueprint | platform |
| `payments-jdbc-sink` | `RELOAD_DEFAULT` | 3 | 1 | 1 | 3 | Set `config.action.reload=none` in an agreed window | owner |
| `orders-s3-sink` | `AUTOSCALED` | 1 | 1 | 1 | 1 | Note it; compare running tasks with partitions, not `tasks.max` | none |

Highest: `cdc-pg-source` / `NO_OFFSET_TOPIC` (18): a rebuild that loses source position re-reads or skips data. The row to leave alone until a human answers is `SHARED_ROLE` (score 4): its score is low, but editing a role used by two connectors changes both at once and the owners are unknown.
Your numbers may differ. What matters is that ties were broken by reversibility and that the "risk of fixing" was written down for rebuilds.

## P7 - which rows need a new connector

`K271` (no version field in `UpdateConnector`, M2, inferred) and `NO_LOGS` (no log field in the update request, M2 inferred; Terraform treats log delivery as replace-only, T2). `PLAINTEXT_OR_NOAUTH` probably joins them (T2 lists encryption and authentication as replace-only in Terraform; the API behaviour is not confirmed). A rebuild carries its own risks: offsets for sources (M8), free subnet IPs (M4), grants on a role (M13), a change window. So you rebuild once, with the owner, carrying every replace-only fix with you.

## The ordered plan (example)

1. Read-only: confirm owners and on-call for 7 connectors; get the topic list and find orphan candidates; read the failure cause on `audit-sink-failed`.
2. In place, reversible, agreed: DLQ with context headers and an alarm on `orders-s3-sink`; `config.action.reload=none` on `payments-jdbc-sink`.
3. Blockers: for `cdc-pg-source` and `clickstream-source`, settle offset reuse (M8) on a test copy before any rebuild.
4. Rebuild batch, one connector at a time with its owner: version 3.9.x, logs, TLS and IAM, own role.
5. Cluster move to KRaft (Day 8) only when no 2.7.1 connector is left, or each one was tested (Z9 not confirmed).

## The talk, for `orders-s3-sink`

1. I saw: your sink skips bad records without keeping them, and it has no logs. 2. Why it matters: with `errors.tolerance=all` and no DLQ, skipped records are gone and the connector stays green (K5, K6). 3. I will: propose adding a DLQ and an alarm, and plan a rebuild on 3.9.x with logs on, in a window you choose. 4. I need: your name as owner, your retention needs for the topic, and one test window. 5. I will not: pause, delete or restart it without you.

## Test and script notes

- If `test-inventory.sh` fails on `jq`: version 1.6 or newer is needed for `@base64d`.
- If a CSV opens oddly in a spreadsheet: the script quotes every value and prefixes `'` when a value starts with `=`, `+`, `-` or `@`.
- AWS CLI auto-pagination is on by default, so `list-connectors` returns all connectors in one document; an empty list gives headers-only CSVs.
- Known limits: the connector's worker configuration revision is the latest one, not necessarily the revision it uses; the script does not read tags; `kind` (sink or source) is judged from `topics` or `topics.regex` only.
