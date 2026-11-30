# Day 6 lab - the connector blueprint (about 90 minutes)

Status: on 2026-11-30 `terraform init`, `validate` and `test` ran on this module (Terraform 1.16.1, mock provider, no AWS): valid, 19 of 19 tests passed, and the example validates. `test-plan-gate.sh` passed. It was never planned or applied against AWS. Every other output below is "you should see something like", never a captured run.

Run from the `msk_operator` folder. You need Terraform 1.9 or newer, `jq`, and bash. `terraform init` downloads the AWS provider; `terraform test` uses `mock_provider`, so it makes no AWS call and needs no credentials.
**No `terraform apply` and no `terraform plan` against any company account in this lab.** The optional AWS run is **not scripted in this phase**: there is no script for it and this lab does not need one. The only price in FACTS is an MSK Connect MCU at 0.138 USD per hour (P1), so one worker with 1 MCU (the module default) is about 0.138 USD per hour while it exists; other costs are not priced here.

| Step | What | Min |
|---|---|---|
| a | Read the module, predict | 15 |
| b | `init`, `validate`, `test` | 15 |
| c | The policy on paper, then compare | 15 |
| d | The plan gate | 10 |
| e | The replacement trap, on paper and with fixtures | 15 |
| f | Migration plan 2.7.1 to 3.9.x, on paper | 10 |
| g | Onboarding checklist for a real team | 10 |

## Step a - read, predict (15 min)

Open `labs/day06/module/variables.tf` and `main.tf`. Do not open `tests/` yet. Write down before going on:

**Predict P1:** which seven guardrails reject input at plan time? List them from the variable files, not from memory of the day file.
**Predict P2:** a source connector `orders-cdc` with topics `["orders"]` and no `offset_storage_topic`: what happens, and at which stage?
**Predict P3:** which arguments of `aws_mskconnect_connector` in `main.tf` would force replacement if you edited them (T2)? Which would not?
**Predict P4:** why is `lifecycle { prevent_destroy = true }` in the file as a literal and not `var.allow_destroy`?

## Step b - init, validate, test (15 min)

```
cd labs/day06/module
terraform init -backend=false
terraform validate
terraform test
```

You should see something like: `Success!` from validate and a list of `run "..." ... pass` lines, ending with `19 passed, 0 failed`.
If `validate` fails, the message names an argument or a function. Compare it with https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/mskconnect_connector; a newer provider may have changed it. The weak points a mock cannot show are noted in `SOLUTION.md` ("Where it may break").
If `terraform test` shows a run failing, read which assert: a failed `expect_failures` means a guardrail did not fire, which is a real finding.

**Predict P5:** which guardrail run is the one most likely to pass for the wrong reason (a different error than the one intended)? Look at the `reject_*` runs and say why.

## Step c - the policy on paper (15 min)

Given the cluster ARN `arn:aws:kafka:eu-west-1:000000000000:cluster/demo/00000000-0000-0000-0000-000000000000-1` and a sink `invoices-s3-sink` reading topics `invoices` and `credit-notes` with DLQ `invoices-dlq`:
1. Write the exact resource ARNs for each statement (ClusterAccess, SinkReadTopics, DlqWriteTopic, InternalTopics, ConsumerGroups).
2. Write the role's trust condition for `aws:SourceArn`.
3. List what the role can NOT do that a lazy role (`topic/*`) could.

Then see the module's answer: add a run to `tests/` that prints it, or run

```
terraform test -verbose -filter=tests/blueprint.tftest.hcl
```

and search the output for `role_policy_json`. You should see something like a JSON string with `Sid` values in the order ClusterAccess, SinkReadTopics, DlqWriteTopic, IdempotentWrite, InternalTopics, ConsumerGroups. Compare with your paper answer. (If `-verbose` does not show outputs on your Terraform version, assert on parts of it instead.)
**Predict P6:** which of your paper ARNs differ from the module's, and is it your mistake or a design choice of the module?

## Step d - the plan gate (10 min)

```
bash labs/day06/test-plan-gate.sh
```

You should see something like: four `ok` lines (create-only, update-only, replace, delete) and `all passed`.
Now read `labs/day06/plan-gate.sh` and answer on paper: **P7:** why does it test for `delete` in the actions, and not for the word `replace`? What would a `create_before_destroy` replacement look like in the actions array?
Then make a fixture by hand: copy the replace case from `test-plan-gate.sh` into a new file (for example `labs/day06/mine-plan.json`), add a second connector with `["update"]`, run `bash labs/day06/plan-gate.sh labs/day06/mine-plan.json`, and check that the exit code (`echo $?`) is 2 and only the replaced address is printed.
A real plan file looks like this on your machine, in your own sandbox only:

```
terraform plan -out=tfplan
terraform show -json tfplan > plan.json
bash ../plan-gate.sh plan.json
```

## Step e - the replacement trap (15 min)

1. In `labs/day06/module/main.tf`, find every place where a change in your inputs leads to a replaced connector. Include the indirect one through the worker configuration.
2. Write the steps a person follows to remove a connector on purpose: which line, which review, which commands, and what to put back afterwards.
3. Write the T4 route (not confirmed) as numbered steps, and mark the step you are least sure of.
4. Decide on paper: you must change `value.converter` of a live sink. Which route, and what do you check first?

## Step f - migration plan (10 min)

A source `crm-cdc` and a sink `crm-s3` both run on Connect 2.7.1. Write the plan to move each to 3.9.x with this module: what is recorded, what is created, in what order, what you verify, what you do not know. Mark every step that depends on a "not confirmed" fact (M2, K7, and whether names must be unique).

## Step g - onboarding checklist (10 min)

Take a real feature team you know and fill the checklist from `content/day06.md` section 7 with names and dates. Mark any item you cannot answer: those are your questions to them.

## Teardown

Delete `labs/day06/mine-plan.json` and the `.terraform` folders and lock files you created. Nothing was created in AWS.
