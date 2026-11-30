# Alarms for MSK Connect connectors and one MSK cluster. Validated and tested with a mock
# provider on 2026-11-30; never planned or applied against AWS.
#
# treat_missing_data, chosen alarm by alarm (the default "missing" would hide the worst case):
#   breaching     "no data" means the thing we watch is gone or not reporting. Used for
#                 RunningTaskCount, WorkerCount, throughput and ActiveControllerCount.
#   notBreaching  the metric only exists when there is something to report, and another alarm
#                 already covers the "gone" case. Used for ErroredTaskCount, PausedTaskCount,
#                 lag and DLQ lag (a dead connector shows up in RunningTaskCount instead).
#   missing       cluster metrics that are published as zero when healthy. No data there means
#                 the monitoring path is broken, not the cluster; the alarm goes INSUFFICIENT_DATA
#                 and, with notify_on_insufficient_data, still tells a human.

locals {
  rb            = var.runbook_url == "" ? "" : " Runbook: ${var.runbook_url}"
  alarm_actions = [var.sns_topic_arn]
  ok_actions    = var.ok_actions_enabled ? [var.sns_topic_arn] : []
  insufficient  = var.notify_on_insufficient_data ? [var.sns_topic_arn] : []

  sinks      = { for k, c in var.connectors : k => c if c.kind == "sink" }
  throughput = { for k, c in var.connectors : k => c if c.no_throughput_minutes > 0 }
  dlq        = { for k, c in local.sinks : k => c if c.dlq_topic != "" }

  lag = merge([
    for k, c in local.sinks : {
      for t in c.topics : "${k}|${t}" => { connector = c, topic = t }
    }
  ]...)

  brokers = { for id in var.cluster.broker_ids : tostring(id) => id }
}

# ---------------------------------------------------------------- connectors

# Is it running? Any errored task. A failed task stays failed until someone restarts it, so
# two datapoints in a row is enough and filters a single odd sample.
resource "aws_cloudwatch_metric_alarm" "errored_tasks" {
  for_each = var.connectors

  alarm_name          = "${var.name_prefix}-${each.value.name}-errored-tasks"
  alarm_description   = "At least one task of ${each.value.name} is FAILED. Read the task error in the logs before restarting.${local.rb}"
  namespace           = var.connector_namespace
  metric_name         = "ErroredTaskCount"
  dimensions          = { ConnectorName = each.value.name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.ok_actions
  tags                = var.tags
}

# Fewer running tasks than expected. Minimum, so one low sample counts. Missing data breaches:
# if the metric vanishes the connector is gone or not reporting, and that must never look fine.
resource "aws_cloudwatch_metric_alarm" "running_tasks" {
  for_each = var.connectors

  alarm_name          = "${var.name_prefix}-${each.value.name}-running-tasks"
  alarm_description   = "Fewer than ${each.value.expected_tasks} tasks of ${each.value.name} are RUNNING (or the metric is missing).${local.rb}"
  namespace           = var.connector_namespace
  metric_name         = "RunningTaskCount"
  dimensions          = { ConnectorName = each.value.name }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = var.task_alarm_minutes
  datapoints_to_alarm = var.task_alarm_minutes
  comparison_operator = "LessThanThreshold"
  threshold           = each.value.expected_tasks
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.ok_actions
  tags                = var.tags
}

# No workers at all (or no data). Faster than the task alarm: zero workers cannot recover alone.
resource "aws_cloudwatch_metric_alarm" "worker_count" {
  for_each = var.connectors

  alarm_name          = "${var.name_prefix}-${each.value.name}-no-workers"
  alarm_description   = "WorkerCount of ${each.value.name} is below 1 or missing.${local.rb}"
  namespace           = var.connector_namespace
  metric_name         = "WorkerCount"
  dimensions          = { ConnectorName = each.value.name }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.ok_actions
  tags                = var.tags
}

# A paused connector is billed and its sink falls behind (M6, R4). Warning only: pausing is
# sometimes deliberate, so this alarm has no OK notification noise and is meant for a ticket queue.
resource "aws_cloudwatch_metric_alarm" "paused_tasks" {
  for_each = var.connectors

  alarm_name          = "${var.name_prefix}-${each.value.name}-paused-WARNING"
  alarm_description   = "WARNING: ${each.value.name} has paused tasks. Intended? Records past topic retention are lost to a sink (M6).${local.rb}"
  namespace           = var.connector_namespace
  metric_name         = "PausedTaskCount"
  dimensions          = { ConnectorName = each.value.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  tags                = var.tags
}

# Is it moving? Opt in per connector (no_throughput_minutes > 0): an idle topic is normal and
# would page every night. Maximum, so any non-zero sample in a minute counts as movement.
# Missing data breaches: a connector that reports nothing is not moving anything.
resource "aws_cloudwatch_metric_alarm" "no_throughput" {
  for_each = local.throughput

  alarm_name          = "${var.name_prefix}-${each.value.name}-no-throughput"
  alarm_description   = "${each.value.name} moved no records for ${each.value.no_throughput_minutes} minutes. Only valid if its input is never idle.${local.rb}"
  namespace           = var.connector_namespace
  metric_name         = each.value.kind == "sink" ? "SinkRecordReadRate" : "SourceRecordPollRate"
  dimensions          = { ConnectorName = each.value.name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = each.value.no_throughput_minutes
  datapoints_to_alarm = each.value.no_throughput_minutes
  comparison_operator = "LessThanOrEqualToThreshold"
  threshold           = 0
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.ok_actions
  tags                = var.tags
}

# Is it keeping up? Sinks only: a source has no consumer group, so no lag number (Day 2).
# Maximum, never Average: an average over partitions hides the one that is stuck (O4).
# Dimensions exactly as O4 lists them. Missing data is notBreaching: no committed group means
# no lag series; a dead connector is caught by running_tasks, an idle one is not a fault.
resource "aws_cloudwatch_metric_alarm" "lag" {
  for_each = local.lag

  alarm_name        = "${var.name_prefix}-${each.value.connector.name}-lag-${each.value.topic}"
  alarm_description = "EstimatedMaxTimeLag of group ${each.value.connector.consumer_group} on ${each.value.topic} above ${each.value.connector.lag_seconds}s.${local.rb}"
  namespace         = var.cluster_namespace
  metric_name       = "EstimatedMaxTimeLag"
  dimensions = {
    "Cluster Name"   = var.cluster.name
    "Consumer Group" = each.value.connector.consumer_group
    "Topic"          = each.value.topic
  }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = var.lag_eval_minutes
  datapoints_to_alarm = var.lag_eval_minutes
  comparison_operator = "GreaterThanThreshold"
  threshold           = each.value.connector.lag_seconds
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.ok_actions
  tags                = var.tags
}

# Is it losing? OPTIONAL and an INFERENCE (L3): MSK Connect has no DLQ-rate metric (M11). The
# idea: run a dedicated consumer group on the DLQ topic that only commits when a human has
# triaged, and alarm on its lag (a free DEFAULT metric, O4). Not confirmed to work: try it on a
# test cluster first. A group that auto-commits would keep lag near 0 and the alarm would never fire.
resource "aws_cloudwatch_metric_alarm" "dlq_lag" {
  for_each = local.dlq

  alarm_name        = "${var.name_prefix}-${each.value.name}-dlq-has-records"
  alarm_description = "Unacknowledged records in DLQ ${each.value.dlq_topic} of ${each.value.name} (inferred metric, L3).${local.rb}"
  namespace         = var.cluster_namespace
  metric_name       = "SumOffsetLag"
  dimensions = {
    "Cluster Name"   = var.cluster.name
    "Consumer Group" = each.value.dlq_consumer_group
    "Topic"          = each.value.dlq_topic
  }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.dlq_max_lag_messages
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.ok_actions
  tags                = var.tags
}

# ------------------------------------------------------------------- cluster (O3)

resource "aws_cloudwatch_metric_alarm" "offline_partitions" {
  alarm_name                = "${var.name_prefix}-${var.cluster.name}-offline-partitions"
  alarm_description         = "OfflinePartitionsCount above 0: a partition has no leader, reads and writes stop for it.${local.rb}"
  namespace                 = var.cluster_namespace
  metric_name               = "OfflinePartitionsCount"
  dimensions                = { "Cluster Name" = var.cluster.name }
  statistic                 = "Sum"
  period                    = 60
  evaluation_periods        = 1
  datapoints_to_alarm       = 1
  comparison_operator       = "GreaterThanThreshold"
  threshold                 = 0
  treat_missing_data        = "missing"
  alarm_actions             = local.alarm_actions
  ok_actions                = local.ok_actions
  insufficient_data_actions = local.insufficient
  tags                      = var.tags
}

resource "aws_cloudwatch_metric_alarm" "active_controller" {
  alarm_name          = "${var.name_prefix}-${var.cluster.name}-no-active-controller"
  alarm_description   = "ActiveControllerCount Maximum below 1 for 5 minutes. Missing data breaches: no controller reporting is no controller.${local.rb}"
  namespace           = var.cluster_namespace
  metric_name         = "ActiveControllerCount"
  dimensions          = { "Cluster Name" = var.cluster.name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.ok_actions
  tags                = var.tags
}

resource "aws_cloudwatch_metric_alarm" "under_min_isr" {
  for_each = local.brokers

  alarm_name                = "${var.name_prefix}-${var.cluster.name}-broker${each.key}-under-min-isr"
  alarm_description         = "UnderMinIsrPartitionCount average at or above 1 on broker ${each.key}: acks=all writers are refused.${local.rb}"
  namespace                 = var.cluster_namespace
  metric_name               = "UnderMinIsrPartitionCount"
  dimensions                = { "Cluster Name" = var.cluster.name, "Broker ID" = each.key }
  statistic                 = "Average"
  period                    = 60
  evaluation_periods        = 1
  datapoints_to_alarm       = 1
  comparison_operator       = "GreaterThanOrEqualToThreshold"
  threshold                 = 1
  treat_missing_data        = "missing"
  alarm_actions             = local.alarm_actions
  ok_actions                = local.ok_actions
  insufficient_data_actions = local.insufficient
  tags                      = var.tags
}

# Under-replicated is expected for a short time during a rolling restart (O1), hence 15 minutes.
resource "aws_cloudwatch_metric_alarm" "under_replicated" {
  for_each = local.brokers

  alarm_name                = "${var.name_prefix}-${var.cluster.name}-broker${each.key}-under-replicated"
  alarm_description         = "UnderReplicatedPartitions above 0 on broker ${each.key} for 15 minutes.${local.rb}"
  namespace                 = var.cluster_namespace
  metric_name               = "UnderReplicatedPartitions"
  dimensions                = { "Cluster Name" = var.cluster.name, "Broker ID" = each.key }
  statistic                 = "Sum"
  period                    = 60
  evaluation_periods        = 15
  datapoints_to_alarm       = 15
  comparison_operator       = "GreaterThanThreshold"
  threshold                 = 0
  treat_missing_data        = "missing"
  alarm_actions             = local.alarm_actions
  ok_actions                = local.ok_actions
  insufficient_data_actions = local.insufficient
  tags                      = var.tags
}

resource "aws_cloudwatch_metric_alarm" "disk_used" {
  for_each = local.brokers

  alarm_name                = "${var.name_prefix}-${var.cluster.name}-broker${each.key}-disk-used"
  alarm_description         = "KafkaDataLogsDiskUsed above ${var.disk_percent_threshold} percent on broker ${each.key}.${local.rb}"
  namespace                 = var.cluster_namespace
  metric_name               = "KafkaDataLogsDiskUsed"
  dimensions                = { "Cluster Name" = var.cluster.name, "Broker ID" = each.key }
  statistic                 = "Maximum"
  period                    = 300
  evaluation_periods        = 2
  datapoints_to_alarm       = 2
  comparison_operator       = "GreaterThanThreshold"
  threshold                 = var.disk_percent_threshold
  treat_missing_data        = "missing"
  alarm_actions             = local.alarm_actions
  ok_actions                = local.ok_actions
  insufficient_data_actions = local.insufficient
  tags                      = var.tags
}

# CpuUser + CpuSystem as metric math: the two are separate metrics and O3 alarms on their sum.
resource "aws_cloudwatch_metric_alarm" "cpu" {
  for_each = local.brokers

  alarm_name                = "${var.name_prefix}-${var.cluster.name}-broker${each.key}-cpu"
  alarm_description         = "CpuUser + CpuSystem above ${var.cpu_percent_threshold} percent on broker ${each.key}.${local.rb}"
  evaluation_periods        = 5
  datapoints_to_alarm       = 5
  comparison_operator       = "GreaterThanThreshold"
  threshold                 = var.cpu_percent_threshold
  treat_missing_data        = "missing"
  alarm_actions             = local.alarm_actions
  ok_actions                = local.ok_actions
  insufficient_data_actions = local.insufficient
  tags                      = var.tags

  metric_query {
    id          = "total"
    expression  = "user + system"
    label       = "CpuUser + CpuSystem"
    return_data = true
  }

  metric_query {
    id = "user"
    metric {
      namespace   = var.cluster_namespace
      metric_name = "CpuUser"
      dimensions  = { "Cluster Name" = var.cluster.name, "Broker ID" = each.key }
      period      = 60
      stat        = "Average"
    }
  }

  metric_query {
    id = "system"
    metric {
      namespace   = var.cluster_namespace
      metric_name = "CpuSystem"
      dimensions  = { "Cluster Name" = var.cluster.name, "Broker ID" = each.key }
      period      = 60
      stat        = "Average"
    }
  }
}
