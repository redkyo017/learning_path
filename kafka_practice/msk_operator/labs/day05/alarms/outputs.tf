output "connector_alarm_arns" {
  description = "Alarm ARNs per connector map key, by kind of alarm."
  value = {
    for k, c in var.connectors : k => compact([
      aws_cloudwatch_metric_alarm.errored_tasks[k].arn,
      aws_cloudwatch_metric_alarm.running_tasks[k].arn,
      aws_cloudwatch_metric_alarm.worker_count[k].arn,
      aws_cloudwatch_metric_alarm.paused_tasks[k].arn,
      try(aws_cloudwatch_metric_alarm.no_throughput[k].arn, ""),
      try(aws_cloudwatch_metric_alarm.dlq_lag[k].arn, ""),
    ])
  }
}

output "lag_alarm_names" {
  description = "Names of the lag alarms (one per sink topic)."
  value       = [for a in aws_cloudwatch_metric_alarm.lag : a.alarm_name]
}

output "cluster_alarm_names" {
  description = "Names of every cluster alarm."
  value = concat(
    [aws_cloudwatch_metric_alarm.offline_partitions.alarm_name, aws_cloudwatch_metric_alarm.active_controller.alarm_name],
    [for a in aws_cloudwatch_metric_alarm.under_min_isr : a.alarm_name],
    [for a in aws_cloudwatch_metric_alarm.under_replicated : a.alarm_name],
    [for a in aws_cloudwatch_metric_alarm.disk_used : a.alarm_name],
    [for a in aws_cloudwatch_metric_alarm.cpu : a.alarm_name],
  )
}

output "unconfirmed" {
  description = "Facts this module assumes and has not confirmed."
  value = [
    "Connector namespace ${var.connector_namespace} (N1 not confirmed)",
    "Cluster namespace ${var.cluster_namespace} (not in FACTS)",
    "DLQ lag alarm is an inference (L3)",
    "Sink group name connect-<name> is inferred (K7)",
  ]
}
