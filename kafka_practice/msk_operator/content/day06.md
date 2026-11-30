# Day 6 - The connector blueprint in Terraform

| Block | Min |
|---|---|
| Recall gate | 5 |
| Core concepts (read, then explain the T2 trap aloud) | 45 |
| Lab: `labs/day06/README.md` | 90 |
| Exercises | 20 |
| Ops-notebook page | 15 |
| Teardown | 5 |
| **Total** | **180** |

## Why this matters

Your team owns the blueprint that feature teams use to create connectors. Whatever it gets wrong, it gets wrong for every connector built from it: a role that is too wide, a secret in state, a plan that quietly recreates a production connector.
So the blueprint is mostly about **what it refuses**. By tonight you should have a module whose defaults are safe, whose guardrails fail at plan time with a clear message, and a clear rule for the one dangerous thing Terraform does here: replacing a connector.

## Recall gate

Answer from memory, no notes. Check against Day 5 and Day 2.
1. Which statistic for lag, and which `treat_missing_data` for RunningTaskCount?
2. Why is `expected_tasks` not `tasks.max`?
3. Where do the internal topics go when a connector is deleted?
4. What does `errors.tolerance=all` without a DLQ do?
5. Which call changes a connector's Connect version, and why is the answer "none"?

## Core concepts

Facts are quoted by id from `docs/superpowers/research/FACTS.md`. Status I (inferred) or K (check) is said aloud: "not confirmed". Sources on first use: AWS MSK developer guide https://docs.aws.amazon.com/msk/latest/developerguide/ (M, I, R, W, C ids), Terraform provider `hashicorp/aws` 6.74.0 docs and source https://github.com/hashicorp/terraform-provider-aws/blob/v6.74.0/internal/service/kafkaconnect/connector.go (T ids), AWS pricing file (P1).
The module was validated and tested with a mock provider on 2026-11-30 (19 of 19). It was **never planned or applied against AWS**: IAM sufficiency is not confirmed.

### 1. What a team chooses, what the platform fixes

| Feature team chooses (variables) | Platform fixes or defaults (module) |
|---|---|
| name, kind (source or sink), topics (exact names) | IAM auth and TLS to the cluster, always |
| `connector.class` and the plugin's own properties | Connect version: 3.7.x or 3.9.x only, default 3.9.x (M1) |
| DLQ topic name, `tasks.max` and the other connector properties | Per-connector service execution role, built from the lists above |
| Converters (required, no default: M9 default is StringConverter and that is rarely what a team means) | Worker configuration generated from the converters; unsupported properties rejected (W1) |
| Capacity: workers and MCUs (1 MCU = 1 vCPU, 4 GiB: C1); autoscaling if wanted | Default 1 worker, 1 MCU; autoscaling optional |
| Extra IAM policy for the external system | CloudWatch log group with retention; `owner` and `team` tags required |
| Source: the offset topic name | `prevent_destroy = true`; `config.action.reload` default when a config provider is used (M15) |

A rule of thumb: a team may choose anything that only affects its own data, and may not choose anything that widens access or hides loss.

### 2. Least privilege, statement by statement

MSK IAM data-plane ARNs carry the cluster name and uuid: `cluster/NAME/UUID`, `topic/NAME/UUID/TOPIC`, `group/NAME/UUID/GROUP` (I1, https://docs.aws.amazon.com/msk/latest/developerguide/kafka-actions.html). The module derives the topic and group prefixes from the cluster ARN by swapping the resource type, so a feature team passes one ARN and cannot get the others wrong.
The service execution role needs topic and group ARNs for `__amazon_msk_connect_*` and `connect-*` (M13, https://docs.aws.amazon.com/msk/latest/developerguide/msk-connect-service-execution-role.html), and its trust names `kafkaconnect.amazonaws.com` with SourceAccount and SourceArn conditions. The module's trust condition: `aws:SourceAccount` equals the account, `aws:SourceArn` matches `connector/NAME/*` with ArnLike. The wildcard after the name is needed because the real ARN ends with a generated id.

| Statement | Applies to | Resource | Why |
|---|---|---|---|
| ClusterAccess | all | the cluster ARN | connect and describe the cluster |
| SinkReadTopics | sink | each business topic, exact | read what it must write out |
| SourceWriteTopics | source | each business topic, exact | write what it reads in |
| DlqWriteTopic | sink with a DLQ | the DLQ topic, exact | write failed records; no create right: the topic must exist |
| IdempotentWrite | source, or sink with DLQ | the cluster ARN | idempotent producers need it; **action name not in FACTS: not confirmed** |
| InternalTopics | all | `__amazon_msk_connect_*` (M13), plus the source's offset topic | It also covers other connectors' internal topics. `internal_topics_wide = false` narrows it to `__amazon_msk_connect_*_NAME_*` (M7 name shape, not confirmed): opt in after a throwaway test |
| ConsumerGroups | all | `connect-NAME` and `__amazon_msk_connect_*` | K7: the sink group `connect-<name>` is inferred; not confirmed |

**IMPORTANT: there is no wildcard on any business topic.** A test asserts it. The only `*` in the policy are the internal topics and groups that M13 itself names. The action names (`kafka-cluster:ReadData` and so on) are written from the IAM action list on the page above and are not in FACTS: treat them as to be checked against that page before the first real apply.
The external system's permissions (an S3 bucket, a database secret) come in as `extra_policy_json`, one document per need. That input is where wildcards sneak back in, so the platform team reviews it in the pull request. The module prints the whole data-plane policy (`role_policy_json` output) to make that review easy.

### 3. Secrets: config providers, not config values

`connector_configuration` is a plain map (D1: DescribeConnector returns it as a plain map) and in Terraform it is **not marked sensitive**: it appears in plans and is stored in state. A password written there is in the plan, in the state file and in every CI log.
So the module rejects a key that looks like a secret (password, secret, token, credential, api, access or private key) unless its value starts with `${`, the reference form of a config provider. Config providers are Kafka Connect's way to read a value at runtime from outside (the reference syntax and the provider plugin come from the provider's own documentation, not from FACTS).
Two traps:
- **Restart storm (M15).** By default MSK Connect restarts connectors often when a config provider is used; `config.action.reload=none` stops that. The module sets `none` by default, only when the configuration uses a provider (M15; that it is a connector-level key is part of the same page, check on first use). The cost is real: a rotated secret is not picked up until someone restarts the connector. The runbook for a rotation must say so.
- **Logs (M12).** Plugin settings not typed PASSWORD can print secrets into the connector log, and the log is rate limited, so you cannot count on it for audit either. Short retention, restricted read access, and do not log at debug level in production.
The check is a regex: false positives exist (a key named `tokenizer.class`). The error message says to rename or ask; the platform team decides, the module does not offer a bypass.

### 4. Versioning the blueprint

The blueprint is a module with a release tag. Feature teams pin `?ref=vX.Y.Z` and bump it on purpose.
- **Patch**: a fix that changes nothing in a plan for an existing connector.
- **Minor**: a new optional variable, a new guardrail that existing, valid inputs pass.
- **Major**: anything that makes an existing connector's plan show a change to an argument that forces replacement (section 5), or a guardrail that rejects inputs that used to pass.
Every release runs `terraform test` and the plan gate (section 5) against a frozen example. A changelog line says "plan shows: nothing / update / replace". Feature teams read the plan on a bump; "replace" means stop and talk to the platform team.

### 5. The replacement trap (T2)

In provider 6.74.0 only `capacity`, `connector_configuration` and tags update in place. `name`, `kafkaconnect_version`, `plugin`, `worker_configuration`, `log_delivery`, `service_execution_role_arn`, `kafka_cluster`, the authentication and encryption blocks and `description` are ForceNew: a change **destroys and recreates the connector** (T2, code read, https://github.com/hashicorp/terraform-provider-aws/blob/v6.74.0/internal/service/kafkaconnect/connector.go). The worker configuration and custom plugin resources force a new resource on name, content and description changes (T3, https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/mskconnect_worker_configuration). And the chain is silent: edit one worker property, the worker configuration is replaced, the connector refers to it, so the connector is replaced too.
This is the more dangerous because the AWS API can now update the plugin and worker configuration in place and keeps offsets (M4, launched 2026-10): the provider does not use that, so Terraform would replace what AWS could have updated.

What a replacement means for data: sink, a new consumer group state if the name or group differs, possible re-reads; source, the old internal topics are not removed (M7) and the new connector starts from nothing unless it reuses offsets (M8).

What the module does:
1. `lifecycle { prevent_destroy = true }` on the connector. Terraform accepts only a literal there, never a variable (lifecycle meta-arguments are read before variables exist), so a `var.allow_destroy` is impossible. The module sets it to true for everyone. When a replacement is truly intended, a human changes that one line to `false` in a reviewed change, applies, and puts it back. The plan fails loudly with the message "Instance cannot be destroyed" before anything happens.
2. `plan-gate.sh` reads `terraform show -json PLANFILE` and exits 2 if any `aws_mskconnect_connector` has `delete` among its actions (a replace is delete plus create). It prints only addresses, never configuration values (those would contain whatever the team typed). Put it in the pipeline between `plan` and `apply`.
3. A rule for humans: **if a plan shows a replacement of a connector, do not apply.**

The safe route for a plugin or worker configuration change today is **not confirmed (T4)**: create the new plugin or worker configuration with Terraform, call `aws kafkaconnect update-connector` for the connector, then bring state in line (change the arguments and plan; expect no replacement only if the state was refreshed). It is an inference from M4 and T2. Rehearse it on a throwaway connector, in your own account or the test account's sandbox, before it is a runbook. Also know R6: an update rolls back if tasks fail that did not fail before, or fewer tasks run than before, unless `skipHealthValidation`; M3: connector configuration and worker settings go in separate requests.
`lifecycle { ignore_changes }` is the tempting shortcut: it hides drift. Do not use it as a fix for a replacement.

### 6. Moving from 2.7.1 to 3.9.x means a new connector

`UpdateConnector` has no Connect version field, so a version change means creating a new connector (M2, inferred from the request body: not confirmed). Plan, per inherited 2.7.1 connector (Day 3):
1. Record: configuration (never paste values anywhere), converters, tasks, capacity, internal topics, the sink's group.
2. **Source.** Offsets live in the offsets topic. Put `offset.storage.topic` in the new worker configuration and give the new connector the **same name** (M8). The old connector must be gone first if names must be unique (inferred, check). The module requires `offset_storage_topic` for every source, so this route exists from day one.
3. **Sink.** Progress is the consumer group `connect-<name>` (K7: inferred). If the new connector has the same name it reuses the group and continues; with a new name it starts a new group, and where it starts depends on a default you must set deliberately. Whether the same-name group carries over cleanly is not confirmed: test on a throwaway.
4. Pause the old one only if you accept M6: paused still bills in full (R4), and records that pass retention while paused are lost to the sink.
5. Converters: M9 default is StringConverter. The new worker configuration must reproduce what the old one used, or the data format silently changes.
6. Expect duplicates around the switch (Day 2 section 3). Verify with counts at the target, not with connector state.
7. Whether a 2.7.1 connector survives the KRaft migration is not confirmed (Z9); that is a Day 8 question, and a reason to move connectors **before** it.

### 7. Onboarding a feature team

Before they get the module:
- [ ] Owner and team named; an on-call alias exists.
- [ ] Topics exist; names exact; partitions known (a sink cannot use more tasks than partitions: M14).
- [ ] Sink: DLQ topic exists, someone is named to read it; `errors.tolerance` decided.
- [ ] Source: offset topic name chosen; replacement route understood.
- [ ] Secrets in a secret store; config provider named; rotation owner named.
- [ ] External system's policy written as small JSON documents, no wildcards.
- [ ] Plugin built and uploaded by the team; plugin ARN and revision known; Connect version chosen (3.9.x unless the plugin forbids it).
- [ ] Alarms: an entry for the Day 5 module with `expected_tasks` worked out, and a runbook URL.
- [ ] They have read section 5 and know "replacement: do not apply".
- [ ] First deploy is to the test account, through the pipeline with the plan gate.

## Lab

Follow `labs/day06/README.md`: about 90 minutes, 7 steps (a to g), mostly on paper and in your own terminal. Steps b and d run on your machine. Answers in `labs/day06/SOLUTION.md`.
Status: `terraform test` and `labs/day06/test-plan-gate.sh` passed on 2026-11-30; nothing ran against AWS.
**The optional AWS run is not scripted in this phase.** The only price in FACTS: an MSK Connect MCU costs 0.138 USD per hour (P1), so one worker with 1 MCU, the module default, is about 0.138 USD per hour while it exists. Cluster, NAT, storage and logs are not priced here. Nothing in this day needs AWS.

## Exercises

1. A feature team wants `errors.tolerance=all` and no DLQ "for now". What does the module do, and what do you tell them?
   **Hint:** Day 2, K5.
   **Solution sketch:** The `connector_configuration` validation fails the plan. Silent loss with a green connector; give a DLQ and an alarm (Day 5).
2. Someone bumps the module to a new tag and the plan shows `aws_mskconnect_worker_configuration` replaced and the connector replaced. What do you do?
   **Hint:** section 5, T2 and T3.
   **Solution sketch:** Do not apply. Find what changed in the generated properties, decide whether it is an intended change, and take the T4 route (not confirmed, rehearsed) or a planned replacement with offsets in hand. Then fix the release: a change that does this is a major version.
3. A team asks for read access to `orders-*` "because we add topics often". Answer.
   **Hint:** how the role is built.
   **Solution sketch:** No wildcard. Add topics to the list: it is a plan with an in-place IAM change, a review and a deploy. Access follows review, not naming.
4. Why can `prevent_destroy` not be a variable, and what is the cost of fixing it at true?
   **Hint:** when lifecycle is read.
   **Solution sketch:** Lifecycle settings are evaluated before variable values are known. The cost: legitimate removals need a one-line reviewed edit. That friction is the point.
5. A source on 2.7.1 has no `offset.storage.topic`. You must move it to 3.9.x. What is the first question?
   **Hint:** M8.
   **Solution sketch:** Where is its position now? Reuse needs `offset.storage.topic` in the worker configuration and the same name (M8); without it the new connector may start from nothing. Read the internal offsets topic names first (M7), do not delete anything.

## Common mistakes

| Mistake | How you notice | Instead |
|---|---|---|
| Applying a plan that shows a connector replaced | Connector gone for minutes, duplicates or gap | Plan gate in the pipeline; "replace: do not apply" |
| `ignore_changes` to silence a replacement | Config in AWS differs from code, nobody knows | Fix the cause or take the update route |
| Wildcard topic ARN "to save trouble" | A review finds `topic/.../*` | Exact names, an owner who adds a topic by pull request |
| Secrets in `connector_configuration` | The plan or state contains them | Config provider reference `${...}`, module guardrail |
| Leaving config reload at its default with a provider | Connector restarts unprompted | `config.action.reload=none` and a rotation runbook (M15) |
| New connector for a migration without offsets | Source restarts from the beginning or sink from the wrong place | M8 for sources; test the group for sinks (K7) |
| Treating mock tests as proof | First apply fails on a permission | It never met AWS: try it in a sandbox first |

## Done when

- You wrote your predictions for the lab before running anything, and know which you got wrong.
- `terraform test` in `labs/day06/module` and `bash labs/day06/test-plan-gate.sh` ran on your machine, or you wrote down exactly where they failed.
- You can explain, without notes, why the module sets `prevent_destroy = true` and how a person removes it.
- Your onboarding checklist for one real feature team has names, not blanks.
- Your ops-notebook page exists.

## Spaced review

Answer tomorrow, no notes: (1) Which connector arguments update in place? (2) Name two things the role must not have. (3) Which route moves a source from 2.7.1 to 3.9.x and keeps its position?

## Teardown

Nothing was created in AWS. Delete `labs/day06/example/terraform.tfvars` if you made it, and the `.terraform` folders you created. Keep `labs/day06/` for Day 10.

## Ops-notebook page for today

Create `ops-notebook/06-blueprint-rules.md` (your own folder, not shipped filled in). One page: what a team may choose and what is fixed (your version), the "replacement: do not apply" rule with the exact steps for removing `prevent_destroy`, the secret-rotation steps (with the reload decision), your 2.7.1 to 3.9.x plan for the first inherited connector you would move, and every item marked "not confirmed" that must be checked on a test account.

## Depth if you want it

- `../../content/day06.md` is the older MSK-on-AWS day; its Day 0 banner explains why it must not be copied. Facts there may be stale: check against FACTS.md.
- `../../content/day07.md`, the section on worker configuration and converters, for how converters interact with plugins.
