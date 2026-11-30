# Day 3 lab - inventory and risk register (about 110 minutes; 90 offline)

Status: `test-inventory.sh` was run on 2026-11-30 and passed (24 checks); `inventory.sh` has never met a real AWS account. Every output below is "you should see something like", never a captured run.

Run all commands from the `msk_operator` folder. Needs `bash`, `jq` (1.6 or newer, for `@base64d`), and for the live step the AWS CLI. The script is bash 3.2 safe (macOS default).
The fixtures in `labs/day03/fixtures/` are made-up AWS response shapes (D1): 6 connectors plus one that fails to describe, 2 clusters, 2 plugins, 2 worker configurations, account digits `000000000000`. One connector carries a fake secret `FIXTURE-SECRET-DO-NOT-PRINT` on purpose.
Before each **Predict**, write your answer on paper. Compare with `SOLUTION.md` afterwards.

| Step | What | Min |
|---|---|---|
| a | Run the test, read what it proves | 10 |
| b | Offline run, read the three CSVs | 20 |
| c | Prove nothing secret is written | 10 |
| d | Orphan internal topic candidates | 15 |
| e | Write the risk register | 25 |
| f | Ordered plan and the talk | 10 |
| g | Live read-only run (only with access) | 20 |

## Step a - run the test

```
jq --version
labs/day03/test-inventory.sh
```

You should see something like: about 25 lines starting with `ok`, none starting with `FAIL`, the last ones about wrong account and allowed verbs. The test makes a fake `aws` on its `PATH`, so no real call is possible.
**Predict P1:** the test asserts that a disallowed verb exits with code 3 and that a wrong account exits non-zero. Why must both checks happen before any data is read? Which line of `inventory.sh` is the only place that calls `aws`?

```
/usr/bin/grep -n 'aws_ro()' labs/day03/inventory.sh
/usr/bin/grep -n '^ *aws --profile' labs/day03/inventory.sh
```

## Step b - offline run

Look at the fixture shape, keys only (a habit: never print values of a real configuration).

```
jq -r '.connectorConfiguration | keys | join(" ")' labs/day03/fixtures/describe-connector-payments-jdbc-sink.json
jq -c '{state: .connectorState, version: .kafkaConnectVersion, auth: .kafkaClusterClientAuthentication, enc: .kafkaClusterEncryptionInTransit}' labs/day03/fixtures/describe-connector-audit-sink-failed.json
```

**Predict P2:** from the rules in `content/day03.md` section 2 and these keys, which rule rows will each of the 7 listed connectors get? Write a table connector -> rules before you run.

```
mkdir -p ops-notebook
labs/day03/inventory.sh --fixtures labs/day03/fixtures --out ops-notebook/03-inventory-fixture
awk -F'","' '{print $1 " | " $2 " | " $3 " | " $5}' ops-notebook/03-inventory-fixture/risks.csv | tr -d '"'
cut -d, -f1-4,7-10 ops-notebook/03-inventory-fixture/connectors.csv
cat ops-notebook/03-inventory-fixture/clusters.csv
```

You should see something like: first `account: ****0000  mode: fixtures`, then a count line (2 clusters, 7 connectors, 12 risk rows, 2 plugins, 2 worker configurations), then the three tables. One connector shows `DESCRIBE_FAILED` and blanks. One cluster name starts with `'` (the script prefixes a quote to values that start with `=`, `+`, `-` or `@`, so a spreadsheet will not run them as formulas). The cluster `metadata_mode` column says `ask`.
**Predict P3:** the connector `metrics-source-clean` has no risk row. Does that mean it is healthy? Name two things the rules cannot see.

## Step c - prove nothing secret is written

```
/usr/bin/grep -rl FIXTURE-SECRET labs/day03/fixtures ops-notebook/03-inventory-fixture
labs/day03/inventory.sh --fixtures labs/day03/fixtures --out ops-notebook/03-inventory-fixture | /usr/bin/grep -c FIXTURE-SECRET
/usr/bin/grep -n '^ALLOW=' labs/day03/inventory.sh | cut -c1-260
```

You should see something like: only files under `labs/day03/fixtures` listed by the first command, `0` from the second, and the allow-list of eleven key names from the third.
**Predict P4:** the fixture `payments-jdbc-sink` has `${secretsmanager:...}` inside a value and no `config.action.reload`. Which column or row tells you this, and where is the value itself? Another fixture has `config.action.reload=none` and a `${` value: why is it not flagged?

## Step d - orphan internal topic candidates

The script cannot read topics. You will get a topic list later (with a Kafka client, from the cluster owner). Here is a made-up list: the ids at the end are invented, M7 only gives the pattern.

```
printf '%s\n' __amazon_msk_connect_offsets_orders-s3-sink_a1b2 __amazon_msk_connect_status_orders-s3-sink_a1b2 __amazon_msk_connect_configs_orders-s3-sink_a1b2 __amazon_msk_connect_offsets_old-crm-source_c3d4 __amazon_msk_connect_status_old-crm-source_c3d4 __amazon_msk_connect_configs_old-crm-source_c3d4 > ops-notebook/03-inventory-fixture/topics.txt
cut -d'"' -f2 ops-notebook/03-inventory-fixture/connectors.csv | tail -n +2 | sort -u > ops-notebook/03-inventory-fixture/names.txt
sed -E 's/^__amazon_msk_connect_(offsets|status|configs)_//; s/_[^_]*$//' ops-notebook/03-inventory-fixture/topics.txt | sort -u | /usr/bin/grep -vxFf ops-notebook/03-inventory-fixture/names.txt
```

**Predict P5:** which connector name is printed, and what do you write next to it: "orphan" or "orphan candidate"? What would make you wrong (give two cases)?

## Step e - write the risk register

Create `ops-notebook/03-risk-register.md`. One row per (connector, rule). Columns: connector, rule, owner (`ask` until known), L, B, R (each 1 to 3, definitions in `content/day03.md` section 3), score (L x B x R), first action, who approves.
Score both the risk of leaving it and, for any rebuild, the risk of the fix. Mark every owner `ask`: the fixtures carry no tags and you must not guess.
**Predict P6:** which single row gets your highest score, and which row would you not touch before talking to someone, even though its score is lower?

## Step f - ordered plan and the talk

Under the register, write the plan in five lines (read-only, in-place reversible, blockers, rebuild batch, cluster move; section 7). Then write the five-line talk for `orders-s3-sink` to its owner: what I saw, why it matters (one fact id), what I will do and when, what I need, what I will not do without you.
**Predict P7:** which two rule rows can only be fixed by creating a new connector, and why does that make you batch them?

## Step g - live, read-only, only with access

Skip this unless you have a profile for the company test account that is read-only, you know the region, and you know the last four digits of the account number from your own records (do not paste them into any file in this repo).
The script calls only: `sts get-caller-identity`, `kafka list-clusters-v2`, and `kafkaconnect` `list-connectors`, `describe-connector`, `list-custom-plugins`, `list-worker-configurations`, `describe-worker-configuration`. Anything else exits 3. The IAM actions those calls need are named after the calls; confirm with the account owner (not confirmed here).
Replace the three upper-case words.

```
labs/day03/inventory.sh --profile YOUR_PROFILE --region YOUR_REGION --expect-account LAST4 --out ops-notebook/03-inventory-live
```

You should see something like: `account: ****NNNN  mode: live read-only` with your last four, then the count line, then the three paths. If the last four differ from `--expect-account` the script prints a mismatch line and stops with exit code 4 before reading anything else. Do not pass the number you see; find out why.
Then compare with the fixtures: new rule rows, connectors with `DESCRIBE_FAILED` (a permission gap or a deleted connector), cluster `metadata_mode` rows that say `ask`. Append your findings to the register with `ask` owners. Stop and ask for help if the output shows anything that looks like a secret.

## Clean up

See `content/day03.md`, Teardown.
