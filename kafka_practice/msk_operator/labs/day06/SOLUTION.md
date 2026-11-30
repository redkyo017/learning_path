# Day 6 lab - solution notes

Status: not run by anyone as of 2026-11-30. These are reasoned answers, not captured output.

## Step a

- **P1: the guardrails** (variable validations, all fail at plan time): `kafkaconnect_version` must be 3.7.x or 3.9.x; `connector.class` present; plaintext-secret-looking keys; `errors.tolerance=all` on a sink needs `dlq_topic_name`; `errors.deadletterqueue.*` keys not set directly; `topics` or `topics.regex` not set on a sink; topics exact names (no wildcard); DLQ only for sinks; `offset_storage_topic` required for sources; unsupported worker properties; `owner` and `team` tags; plus smaller ones (name shape, MCU values, log retention values, JSON validity of extra policies). Any seven of these is a full answer.
- **P2:** the plan fails in variable validation, before any resource is evaluated: `offset_storage_topic is required for a source (M8, W1)`. A source without it would lose its position when replaced.
- **P3:** Forcing replacement (T2): `name`, `kafkaconnect_version`, `plugin`, `worker_configuration` (including the worker configuration's own content through T3), `log_delivery`, `service_execution_role_arn`, `kafka_cluster`, the authentication and encryption blocks. In place: `capacity` and `connector_configuration` and tags. Caution: `connector_configuration` is in place, but the DLQ and topic keys come from variables, so changing `topics` is an in-place connector update plus an IAM change. The role ARN does not change when its policy changes.
- **P4:** `lifecycle` arguments are evaluated before variables have values: only literals are allowed. Setting it to true for everyone makes removal a reviewed one-line edit.

## Step b

- Expected: 19 runs: 7 positive (defaults, policy, source, provider reload, DLQ, autoscaling, extra policy) and 12 reject runs. If your count differs, count the `run` blocks in the file and use that number.
- **P5:** `reject_dlq_on_source`: it also sets `offset_storage_topic` so the source rule is not what fails; if you forget it, the run still "passes" with a failure of a different variable (an `expect_failures` on `var.dlq_topic_name` would then not be satisfied). Also `reject_missing_connector_class`: the map lacks `connector.class`; make sure no other validation on the same variable is what fires. A run passes only if the failure belongs to the named variable, not to the named reason: read the message in a `-verbose` run.

## Step c

- ClusterAccess: `arn:aws:kafka:eu-west-1:000000000000:cluster/demo/00000000-0000-0000-0000-000000000000-1`
- SinkReadTopics: `arn:aws:kafka:eu-west-1:000000000000:topic/demo/00000000-0000-0000-0000-000000000000-1/invoices` and the same prefix ending `/credit-notes`
- DlqWriteTopic: the same prefix ending `/invoices-dlq`
- InternalTopics: the same prefix ending `/__amazon_msk_connect_*` (with `internal_topics_wide = false`: `/__amazon_msk_connect_*_invoices-s3-sink_*`)
- ConsumerGroups: `arn:aws:kafka:eu-west-1:000000000000:group/demo/00000000-0000-0000-0000-000000000000-1/connect-invoices-s3-sink` and `.../__amazon_msk_connect_*`
- Trust: `arn:aws:kafkaconnect:<region>:<account>:connector/invoices-s3-sink/*` with ArnLike, plus `aws:SourceAccount` equal to the account.
- Cannot do that a lazy role could: read topics of other teams; write or read the DLQ-less topics; write to business topics from a sink; join other teams' consumer groups; create business topics.
- **P6:** the usual difference is the internal-topic pattern: the module uses M13's `__amazon_msk_connect_*`, which also covers other connectors' internal topics. `internal_topics_wide = false` narrows it to the connector name; that is inferred from M7's naming and not tested, so it is opt-in.

## Step d

- **P7:** a replacement is `["delete","create"]` (or `["create","delete"]` with `create_before_destroy`): the word "replace" is not an action. So the gate checks for `delete` in the array, whatever the order.
- Exit 2 and only the replaced address printed. An update-only connector is not mentioned.

## Step e

1. Replacement paths: any change to `name`, `kafkaconnect_version`, `plugin.arn` or `plugin.revision`, `kafka_cluster` inputs (bootstrap, security groups, subnets), the log group name, the role (a rename of `var.name` renames the role: that is also a replacement of the connector), **and** the worker configuration: any change to converters or worker properties changes `properties_file_content`, which forces a new worker configuration (T3), which forces a new connector (T2).
2. Removal: edit `prevent_destroy = true` to `false` in `main.tf` in a reviewed change; run the pipeline with the plan gate bypassed for this change by someone named in the change; apply; put `true` back in a second change. Before that, have the source offsets (M8) or the sink group offsets written down, and the internal topics are not removed (M7).
3. T4 (not confirmed): (1) create the new plugin or worker configuration with Terraform, without touching the connector; (2) call `aws kafkaconnect update-connector` with the new plugin or worker configuration (separate request from configuration changes, state RUNNING or PAUSED: M3); (3) wait for the operation to finish (R5); (4) change the arguments in the module to match what AWS now has; (5) refresh and plan: expect no replacement. **Least sure: step 4 to 5**, whether the provider reads the new revision as equal.
4. A converter change on a live sink changes how bytes are read: first check the data in the topic, a DLQ and alarms, and do it on a throwaway first. The route is T4 or a planned replacement; either way the plan gate must be consciously bypassed.

## Step f

Source `crm-cdc`: record config, offsets topic name, capacity, worker configuration. Add `offset.storage.topic` (M8). Plan a window; delete the old connector so the name is free (inferred); create the new one with the same name on 3.9.x via the module with `offset_storage_topic` set; verify the source position by counts in the outside system. Do not know: whether names must be unique among live connectors (assumed), and the delete-to-create gap.
Sink `crm-s3`: record group `connect-crm-s3` (K7, inferred) and its offsets; create the new connector with the same name (the module's group default is `connect-<name>`); check lag with a group describe; expect duplicates. Do not know: whether the group state carries over (test on a throwaway first). Pause the old one only if retention is longer than the pause (M6).
Order: sink first (position is a plain consumer group, easier to verify), then the source.
Both depend on M2 (inferred) and Z9 (2.7.1 and KRaft, not confirmed).

## Where it may break (author's list: items 1, 2, 5, 6 and 7 passed validate and mock tests on 2026-11-30; 3 and 4 need AWS)

1. `data.aws_region.current.region`: believed to be the attribute in provider 6.x (older provider versions used `name`). Not read in the downloaded pages.
2. Validations that read other variables need Terraform 1.9 (`versions.tf` says so).
3. `kafka-cluster:*` action names and `WriteDataIdempotently`: not in FACTS.
4. `cloudwatch_logs` delivery may need log-delivery permissions that the module does not grant: not confirmed.
5. Test assertions that index `capacity[0]` and `kafka_cluster_client_authentication[0]` assume these blocks plan as lists (the provider source shows TypeList), and `plugin` is a set, so tests do not index it.
6. Type unification in the `concat` of policy statements might need explicit `tolist()` on some Terraform versions.
7. `merge` with `{}` in conditionals: standard pattern, but unchecked here.
