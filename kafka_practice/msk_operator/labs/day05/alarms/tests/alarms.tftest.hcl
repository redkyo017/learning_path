# Not run by the author: terraform test needs a provider download, which the author may not do.
# mock_provider means no AWS call and no credentials.
mock_provider "aws" {}

variables {
  name_prefix   = "t"
  sns_topic_arn = "arn:aws:sns:eu-west-1:000000000000:alerts"
  cluster = {
    name       = "demo"
    broker_ids = [1, 2, 3]
  }
  connectors = {
    s3 = {
      name                  = "orders-s3-sink"
      expected_tasks        = 3
      kind                  = "sink"
      consumer_group        = "connect-orders-s3-sink"
      topics                = ["orders", "refunds"]
      lag_seconds           = 600
      no_throughput_minutes = 15
      dlq_topic             = "orders-dlq"
      dlq_consumer_group    = "dlq-watch-orders"
    }
    cdc = {
      name           = "orders-cdc-source"
      expected_tasks = 1
      kind           = "source"
    }
  }
}

run "alarm_counts" {
  command = plan

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.errored_tasks) == 2 && length(aws_cloudwatch_metric_alarm.running_tasks) == 2
    error_message = "every connector needs errored and running alarms"
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.lag) == 2
    error_message = "one lag alarm per sink topic, none for the source"
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.no_throughput) == 1 && length(aws_cloudwatch_metric_alarm.dlq_lag) == 1
    error_message = "throughput and DLQ alarms are opt-in"
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.cpu) == 3 && length(aws_cloudwatch_metric_alarm.disk_used) == 3
    error_message = "broker alarms are per broker id"
  }
}

run "missing_data_is_deliberate" {
  command = plan

  assert {
    condition     = aws_cloudwatch_metric_alarm.running_tasks["s3"].treat_missing_data == "breaching"
    error_message = "missing RunningTaskCount must not be fine"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.worker_count["s3"].treat_missing_data == "breaching"
    error_message = "missing WorkerCount must not be fine"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.running_tasks["s3"].threshold == 3 && aws_cloudwatch_metric_alarm.running_tasks["s3"].statistic == "Minimum"
    error_message = "running tasks alarm uses expected_tasks and Minimum"
  }
}

run "lag_uses_maximum_and_o4_dimensions" {
  command = plan

  assert {
    condition     = aws_cloudwatch_metric_alarm.lag["s3|orders"].statistic == "Maximum" && aws_cloudwatch_metric_alarm.lag["s3|orders"].metric_name == "EstimatedMaxTimeLag"
    error_message = "lag must be EstimatedMaxTimeLag with Maximum"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.lag["s3|orders"].dimensions["Consumer Group"] == "connect-orders-s3-sink" && aws_cloudwatch_metric_alarm.lag["s3|orders"].dimensions["Topic"] == "orders" && aws_cloudwatch_metric_alarm.lag["s3|orders"].dimensions["Cluster Name"] == "demo"
    error_message = "dimension names or values wrong"
  }
}

run "throughput_metric_follows_kind" {
  command = plan
  variables {
    connectors = {
      src = { name = "a-source", expected_tasks = 1, kind = "source", no_throughput_minutes = 10 }
      snk = { name = "b-sink", expected_tasks = 1, kind = "sink", consumer_group = "connect-b-sink", topics = ["t"], no_throughput_minutes = 10 }
    }
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.no_throughput["src"].metric_name == "SourceRecordPollRate" && aws_cloudwatch_metric_alarm.no_throughput["snk"].metric_name == "SinkRecordReadRate"
    error_message = "wrong throughput metric for kind"
  }
}

run "defaults_are_off_and_unconfirmed_namespace_is_visible" {
  command = plan
  variables {
    connectors = {
      snk = { name = "b-sink", expected_tasks = 1, kind = "sink", consumer_group = "connect-b-sink", topics = ["t"] }
    }
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.no_throughput) == 0 && length(aws_cloudwatch_metric_alarm.dlq_lag) == 0
    error_message = "idle-topic alarms must be opt-in"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.errored_tasks["snk"].namespace == "AWS/KafkaConnect"
    error_message = "default namespace changed"
  }
}

run "cpu_is_metric_math" {
  command = plan

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.cpu["1"].metric_query) == 3
    error_message = "cpu alarm needs the sum plus the two metrics"
  }
}

run "sink_without_group_is_rejected" {
  command = plan
  variables {
    connectors = {
      bad = { name = "x", expected_tasks = 1, kind = "sink" }
    }
  }
  expect_failures = [var.connectors]
}

run "unknown_kind_is_rejected" {
  command = plan
  variables {
    connectors = {
      bad = { name = "x", expected_tasks = 1, kind = "both" }
    }
  }
  expect_failures = [var.connectors]
}

run "dlq_on_source_is_rejected" {
  command = plan
  variables {
    connectors = {
      bad = { name = "x", expected_tasks = 1, kind = "source", dlq_topic = "d", dlq_consumer_group = "g" }
    }
  }
  expect_failures = [var.connectors]
}
