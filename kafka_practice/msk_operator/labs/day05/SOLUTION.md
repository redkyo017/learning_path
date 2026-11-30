# Day 5 lab - solution notes

Status: not run by anyone as of 2026-11-30. These are reasoned answers, not captured output.

## The paper table

| Connector | Running | Moving | Keeping up | Losing |
|---|---|---|---|---|
| `orders-s3-sink` | RunningTaskCount Minimum < 6 for 10 min, missing = breaching; ErroredTaskCount Maximum > 0 | **opt in**: SinkRecordReadRate Maximum <= 0 for 15 min, missing = breaching (traffic is steady all day) | EstimatedMaxTimeLag Maximum > 600 s on topic `orders`, 5 min | DLQ alarm on a watcher group (inference L3), optional |
| `customers-cdc-source` | RunningTaskCount Minimum < 1; Errored > 0 | **off**: quiet at night is normal. Revisit with a business-hours-only alarm if you need one | none: a source has no consumer group. Use the database's own change-log lag, outside this module | no DLQ for sources (K6); watch ErroredTaskCount |
| `audit-http-sink` | RunningTaskCount Minimum < **4**; Errored > 0 | **off**: hours of silence are normal | lag on `audit-a` and `audit-b`, threshold 1800 s | optional DLQ if it gets one |
| `metrics-es-sink` | RunningTaskCount Minimum < 2; Errored > 0 | **on**: SinkRecordReadRate <= 0 for 5 min | EstimatedMaxTimeLag Maximum > 60 s | optional |

## Predictions

- **P1: 4.** A sink cannot use more tasks than partitions, and autoscaling overrides `tasks.max`, so the 6 means nothing (M14). On 2.7.x the default RangeAssignor limits active sink tasks to the partition count of the **largest single topic**: 4, not 4+2 (M14). So `expected_tasks = 4`. "Expected" is what you can prove, not what the config says.
- **P2:** Safe: `orders-s3-sink` and `metrics-es-sink`. Nightly pages: `customers-cdc-source` (no change, no record) and `audit-http-sink` (hours of silence). That is why the throughput alarm is opt-in per connector.
- **P3:** The source has no lag alarm: nothing consumes a topic (Day 2). For it you watch the outside system's own lag and ErroredTaskCount. The other three are sinks and have lag alarms (O4).
- **P4:** The running-tasks alarm with `treat_missing_data = "breaching"`. A deleted connector stops publishing RunningTaskCount; with the default `missing` the alarm would sit in INSUFFICIENT_DATA and never page. The worker-count alarm does the same.
- **P5:** My assert on `expected_tasks`/threshold would fail, because the threshold of the running-tasks alarm follows `expected_tasks`. With 6 expected, the connector would alarm forever at 4 running: a permanent false alarm that teaches people to ignore the page.

## Filled variables

```
name_prefix   = "lab"
sns_topic_arn = "arn:aws:sns:eu-west-1:000000000000:placeholder"
cluster = {
  name       = "demo"
  broker_ids = [1, 2, 3]
}
connectors = {
  orders = {
    name                  = "orders-s3-sink"
    expected_tasks        = 6
    kind                  = "sink"
    consumer_group        = "connect-orders-s3-sink"
    topics                = ["orders"]
    lag_seconds           = 600
    no_throughput_minutes = 15
    dlq_topic             = "orders-dlq"
    dlq_consumer_group    = "dlq-watch-orders"
  }
  customers = {
    name           = "customers-cdc-source"
    expected_tasks = 1
    kind           = "source"
  }
  audit = {
    name           = "audit-http-sink"
    expected_tasks = 4
    kind           = "sink"
    consumer_group = "connect-audit-http-sink"
    topics         = ["audit-a", "audit-b"]
    lag_seconds    = 1800
  }
  metrics = {
    name                  = "metrics-es-sink"
    expected_tasks        = 2
    kind                  = "sink"
    consumer_group        = "connect-metrics-es-sink"
    topics                = ["metrics"]
    lag_seconds           = 60
    no_throughput_minutes = 5
  }
}
```

Expected counts: 4 errored, 4 running, 4 worker, 4 paused, 2 throughput (orders, metrics), 1 DLQ, 4 lag alarms (orders 1, audit 2, metrics 1), and 3 brokers x 4 per-broker alarms = 12 plus 2 cluster alarms.
`orders-s3-sink` with `tasks.max=6` and 6 partitions: 6 expected tasks is right here because capacity is fixed and partitions match (M14). Check it against the real RunningTaskCount before you trust it (check).

## Step d - what to write down

If `Namespace` is not `AWS/KafkaConnect`, N1 is settled the other way: set `connector_namespace` and write the value in your ops-notebook page. If no `ConnectorName` dimension shows, the free metrics (M11) are not where this module looks: stop and report. Either way, update FACTS N1 (ask the controller).
