# Day 0 - Pre-flight

| Block | Min |
|---|---|
| Fix tools, run `doctor.sh` | 15 |
| Pull the image | 5 |
| Write the access request and send it | 10 |
| Safety rules, profiles, spend cap | 5 |
| First ops-notebook page and ten questions | 10 |
| **Total** | **45** |

## Why this matters

Two things hurt new operators most: waiting days for access, and touching the wrong account. Today you start the access request (it has a delay you do not control),
get the local stack ready, and fix the rules you will follow. Nothing today needs a production cluster.

## Core concepts

### Warning: the older path's Day 6 is not safe to copy

If you also use the older 15-day path, its Day 6 (MSK on AWS) is out of date in three places. Do not copy its commands.

| In the older Day 6 | Why it is wrong now | Fact |
|---|---|---|
| Kafka 3.7.x | Support for 3.7.x ended 2026-09-01; 3.9.x is the recommended version | V1 (https://docs.aws.amazon.com/msk/latest/developerguide/supported-kafka-versions.html) |
| Public access turned on when the cluster is created | Public access cannot be turned on at creation; it is a later change | I2 (https://docs.aws.amazon.com/msk/latest/developerguide/public-access.html) |
| An IAM policy that names only the cluster ARN | Data-plane actions need topic, group and transactional-id ARNs, each with name and uuid | I1 (https://docs.aws.amazon.com/msk/latest/developerguide/kafka-actions.html) |

Also: the in-place KRaft migration is refused when Public Access **and** Open Monitoring are both on (Z3; https://docs.aws.amazon.com/msk/latest/developerguide/zk-to-kraft-migration.html). That matters on Day 8.

### Tools

You need: Docker Desktop, the Compose plugin, `jq`, `curl`, and a working AWS CLI. `labs/day00/doctor.sh` checks all of them and changes nothing.

Known problem for you: your AWS CLI is an Intel build and does not run on an arm64 Mac. Reinstall the arm64 macOS package from AWS's install page and
open a new terminal. Docker Desktop was off: start it and wait for the daemon.

### Images

The local stack uses `apache/kafka:3.9.2` (published 2026-02-21, for amd64 and arm64: V5). Day 7 uses `apache/kafka:4.2.2` (2026-09-28, same platforms: V5) for the upgrade drill.
Pull 3.9.2 now. Pull 4.2.2 on Day 7, or today if you are on a good network; it is about the same size again.
Source for V5: https://hub.docker.com/v2/repositories/apache/kafka/tags

`doctor.sh` also checks that Kafka scripts and the `connect-file` jar sit at `/opt/kafka/bin` and `/opt/kafka/libs` in the image. That layout is not documented on any
page we read (K10, not confirmed). If doctor reports it FAIL, the lab author must fix the lab; do not work around it.

### Access request for the company test account

Ask for read-only. Send this list to whoever owns access (ask the handover team who that is; question 7 below):

| Service | Actions (read-only) |
|---|---|
| Kafka (control plane) | Describe*, List*, Get* (includes bootstrap broker lookup) |
| MSK Connect | Describe*, List* |
| CloudWatch | metrics and alarms: Get*, List*, Describe* |
| CloudWatch Logs | Describe*, Get*, FilterLogEvents, and queries on the connector log groups |
| IAM | Get* and List* only on the roles connectors use (service execution roles) |

Careful: `describe-connector` returns the connector configuration, which may hold secrets if the owner did not externalise them. Do not save its raw output in a repo.
Not requested on purpose: Kafka data-plane access (reading or writing messages) and anything that changes a resource. Changes go through the company's change process, not through your profile.
Note: connector logs can contain secrets if a plugin setting is not typed as a password (M12; source https://docs.aws.amazon.com/msk/latest/developerguide/msk-connect-logging.html). Do not paste log text into notes.
Also ask for: the region(s), how to sign in (SSO or keys), and the name of the person who approves changes.

### Safety rules

1. Two profiles, always named in the command: a personal one for experiments, a company one that is read-only. Never rely on the default profile. Before any AWS call, run `aws sts get-caller-identity` with the profile and read which account it is. Do not copy the account id into notes.
2. Read-only first: `List*`, `Describe*`, `Get*` calls only on the company account. The track's scripts refuse accounts not in their guard list.
3. Spend cap for personal AWS: 5 USD in total across the whole track. Create a budget alert in the console first. Prices you will see (P1; source https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonMSK/current/ap-southeast-1/index.json, published 2026-11-26):
   `kafka.t3.small` 0.0578 USD per hour, MSK Connect 0.138 USD per MCU-hour, EBS 0.12 USD per GB-month. Three `t3.small` brokers is about 0.17 USD per hour for brokers alone, so 5 USD is roughly 28 hours of that, before storage, transfer and Connect. Delete when done.
4. The KRaft migration does not support `t3.small` (Z3), so you cannot rehearse it cheaply. Rehearse the rolling restart locally on Day 7 and the real migration in the company test environment on Day 8.
5. Nothing with secrets, account ids or company names goes in files in this repo.

### The first ops-notebook page: who do I ask, what do I own

`ops-notebook/` is your own folder (outside the shipped track). Page 0 answers two questions on one sheet. Template:

```
# 00 Who do I ask, what do I own
## What I own (confirmed by name, date)
- clusters:
- connectors / blueprint:
- alarms and dashboards:
## What I do not own (and who does)
- feature team connectors:
- networking / IAM:
- change approval:
## Contacts
| topic | person or channel | how fast | confirmed on |
## Open questions (see the ten)
```

### Ten questions for the team that handed the estate over

1. Which accounts, regions and clusters exist, which Kafka version and mode (ZooKeeper or KRaft) each runs, and which are production?
2. For each connector: which team owns it, who is on call for it, and how critical is it?
3. Where is the connector blueprint (repository), how does a feature team request a connector, and who reviews it?
4. Which connectors are sources (they keep offsets) and which are sinks; has any ever been deleted and recreated, and what happened to its data?
5. What alarms exist, where do they page, and what were the last three incidents and the fixes?
6. Which topics have RF 1 or min ISR 1, and which clients use `acks=1`?
7. How is access granted (IAM, SCRAM, mTLS), who holds the secrets, and who approves my read-only request?
8. What is the change process: windows, approvals, freezes; is the test account like production?
9. Is any upgrade work planned or half done? Are any of these in use: `t3.small` brokers, dynamic `advertised.listeners`, or Public Access together with Open Monitoring? Each blocks the KRaft move (Z3).
10. What did you promise feature teams, what is only in someone's head, and what keeps you awake? Does a connector on Connect 2.7.1 survive the migration? (Z9: no source says; not confirmed, so ask and then test.)

## Lab

Run from the `msk_operator` folder. No comments inside blocks, safe in zsh and bash.

1. Start Docker Desktop and wait for it:

```
open -a Docker
until docker info >/dev/null 2>&1; do sleep 3; done; echo docker is up
```

2. Pull the image:

```
docker pull apache/kafka:3.9.2
```

3. Check the AWS CLI runs (should print a version, not "bad CPU type"):

```
aws --version
```

4. Run the checker. Every line should say PASS, memory may WARN under 4 GB:

```
labs/day00/doctor.sh
```

You should see something like: `PASS docker daemon answers`, `PASS image apache/kafka:3.9.2 present`, `PASS aws cli runs`, `PASS port 18083 free`, and exit code 0.
Fix every FAIL before Day 1. Status: `doctor.sh` was run on 2026-11-30.

5. When the company test account access arrives, first calls (read-only). Set your own names once per terminal:

```
export COMPANY_PROFILE=company-test
export COMPANY_REGION=your-region
```

```
aws sts get-caller-identity --profile "$COMPANY_PROFILE"
aws kafka list-clusters-v2 --profile "$COMPANY_PROFILE" --region "$COMPANY_REGION"
aws kafkaconnect list-connectors --profile "$COMPANY_PROFILE" --region "$COMPANY_REGION"
```

Replace `company-test` and `your-region` with your real profile name and region. Do not paste the output into this repo.

6. Create the notebook page 0 from the template above and answer what you already know. Send the access request and the ten questions today.

## Exercises

1. A colleague gives you a command with `--profile prod` and a `delete` verb "just to clean up". What do you do?
   **Hint:** rules 1 and 2.
   **Solution sketch:** Do not run it. Run `get-caller-identity` to see the account, say that your profile is read-only and changes go through the change process, and ask for a ticket.

2. Doctor fails with "aws cli does not run". What is the cause on your machine and the fix?
   **Hint:** CPU architecture.
   **Solution sketch:** An Intel build on arm64 cannot run. Reinstall the arm64 macOS package, open a new terminal, rerun doctor.

3. The older Day 6 says "create the cluster with public access". Write the corrected two lines.
   **Hint:** I2.
   **Solution sketch:** Public access cannot be on at creation; create the cluster private and change public access later only if needed. Public Access together with Open Monitoring also blocks the KRaft migration (Z3).

4. A 5 USD cap and three `t3.small` brokers: how many hours before you hit it on brokers alone?
   **Hint:** 3 x 0.0578.
   **Solution sketch:** About 0.17 USD per hour, so about 28 hours; less after storage and transfer. Delete the cluster the same day.

## Common mistakes

| Mistake | How you notice | Instead |
|---|---|---|
| Using the default AWS profile | `get-caller-identity` shows an unexpected account | Always pass `--profile`; run `get-caller-identity` first |
| Asking for admin "to save time" | Access is slow or refused | Ask for the read-only list above |
| Copying older Day 6 | Cluster on 3.7.x, wrong IAM, public access error | Use today's facts (V1, I2, I1) |
| Pasting connector logs into notes | Secrets in the file | Quote the error line only (M12) |
| Starting the lab with Docker Desktop off | `doctor.sh` says daemon not reachable | `open -a Docker` and wait |

## Done when

- `labs/day00/doctor.sh` exits 0, or every FAIL is explained.
- The access request and the ten questions are sent.
- Notebook page 0 exists with what you know and what you do not.
- You can state the three safety rules and the spend cap without notes.

## Teardown

Nothing is running except the Docker daemon. Quit Docker Desktop if you want the memory back. No AWS resources were created today.

## Depth if you want it

- `../../content/day01.md`, section "Theory" (the log, replication, KRaft) for tomorrow.
- `../../content/day04.md`, section "`min.insync.replicas` + `acks=all`: what durability guarantee you actually get".
