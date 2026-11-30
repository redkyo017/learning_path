# Day 5 lab - alarms as code (about 60 minutes, optional part +10)

Status: on 2026-11-30 `terraform init`, `validate` and `test` ran on this module (Terraform 1.16.1, mock provider, no AWS): valid, 9 of 9 tests passed. It was never planned or applied against AWS. Every other output below is "you should see something like", never a captured run.

Run from the `msk_operator` folder. You need Terraform 1.7 or newer (mock providers). Everything runs on your own machine: `terraform init` downloads the AWS provider, and `terraform test` uses `mock_provider`, so it makes no AWS call and needs no credentials.
**No `terraform apply` and no `plan` against the company account. Ever, in this lab.** The only AWS call is the optional read-only listing in step d.

| Step | What | Min |
|---|---|---|
| a | Design alarms on paper for four connectors | 20 |
| b | Fill the module variables | 15 |
| c | `terraform init`, `validate`, `test` | 15 |
| d | Optional: read-only metric listing on the test account | 10 |

## The four connectors (the whole brief)

| Name | Kind | What it does | Facts you have |
|---|---|---|---|
| `orders-s3-sink` | sink | Reads topic `orders` (6 partitions) and writes files to S3, all day, steady traffic. Connect 3.9.x, `tasks.max=6`, fixed capacity. Has a DLQ `orders-dlq`. Finance reads the files at 08:00 and needs them at most 10 minutes late. | group `connect-orders-s3-sink` |
| `customers-cdc-source` | source | Reads a database change log into topic `customers`. Quiet at night: no change, no record. One task. | no consumer group |
| `audit-http-sink` | sink | Reads two topics, `audit-a` (4 partitions) and `audit-b` (2 partitions), and calls an HTTP API. Connect **2.7.1**, `tasks.max=6`, autoscaling 1 to 3 workers. Bursty: hours of silence. Lag of up to 30 minutes is fine. | groups `connect-audit-http-sink` |
| `metrics-es-sink` | sink | Reads topic `metrics` (2 partitions) into a search index. Traffic never stops, 24 hours a day. People watch it live: lag over 1 minute is visible to them. | group `connect-metrics-es-sink` |

One cluster, `demo`, brokers 1, 2, 3.

## Step a - on paper first (20 min)

Fill this table for each connector before you open any file:

| Question | Metric | Statistic | Threshold | Missing data means | Page or ticket |
|---|---|---|---|---|---|
| Is it running? | | | | | |
| Is it moving? | | | | | |
| Is it keeping up? | | | | | |
| Is it losing? | | | | | |

**Predict P1:** how many tasks do you expect RUNNING for `audit-http-sink`? (M14: two limits.)
**Predict P2:** for which of the four is a "no records for N minutes" alarm safe, and for which would it page every night?
**Predict P3:** which of the four have no lag alarm at all, and what do you use instead for them?
**Predict P4:** for `orders-s3-sink`, what is the alarm that fires if the connector has been deleted by mistake, and what `treat_missing_data` makes it fire?

## Step b - fill the variables (15 min)

Create `labs/day05/mine.tfvars` (your own file, not shipped). Skeleton:

```
name_prefix   = "lab"
sns_topic_arn = "arn:aws:sns:eu-west-1:000000000000:placeholder"
cluster = {
  name       = "demo"
  broker_ids = [1, 2, 3]
}
connectors = {
}
```

Add one entry per connector from your paper table. Fields: `name`, `expected_tasks`, `kind`, and for sinks `consumer_group`, `topics`, `lag_seconds`; optional `no_throughput_minutes`, `dlq_topic`, `dlq_consumer_group`. Keep the placeholder topic ARN: it is never called.

## Step c - init, validate, test (15 min)

```
cd labs/day05/alarms
terraform init -backend=false
terraform validate
terraform test
```

You should see something like: `Success!` from validate and a list of `run "..." ... pass` lines from the test, ending in `9 passed, 0 failed`.
If `validate` fails, the error names an argument. Compare it with https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm; a newer provider may have changed it.

Now test your own design. Create `labs/day05/alarms/tests/mine.tftest.hcl`:

```
mock_provider "aws" {}

variables {
  name_prefix   = "lab"
  sns_topic_arn = "arn:aws:sns:eu-west-1:000000000000:placeholder"
  cluster       = { name = "demo", broker_ids = [1, 2, 3] }
  connectors    = {}
}

run "mine" {
  command = plan
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.running_tasks) == 4
    error_message = "four connectors expected"
  }
}
```

Paste your `connectors = { ... }` value in place of `{}` and add one assert for each of P1 to P4. Run `terraform test` again.
**Predict P5:** which of your asserts fails first if you change `expected_tasks` of `audit-http-sink` to 6?

## Step d - optional, read-only, company test account only (10 min)

Only after Day 0 access is granted. Use the read-only profile from Day 0. This call lists metric names; it changes nothing and prints no connector configuration.

```
aws cloudwatch list-metrics --profile PROFILE --region REGION --metric-name RunningTaskCount
aws cloudwatch list-metrics --profile PROFILE --region REGION --metric-name EstimatedMaxTimeLag
```

Read `Namespace` and `Dimensions` of the first result. Write both down: the first call settles N1 (is it `AWS/KafkaConnect`?), the second tells you the cluster namespace. If a namespace differs from the module default, the default is wrong: set the variable and report it.
Also look: does a dimension named `ConnectorName` appear, and do lag metrics carry `Cluster Name`, `Consumer Group` and `Topic` (O4)?

## Teardown

Delete `labs/day05/mine.tfvars`, `tests/mine.tftest.hcl`, and the `.terraform` folder and `.terraform.lock.hcl` inside `labs/day05/alarms` if you do not want them. Nothing was created in AWS.
