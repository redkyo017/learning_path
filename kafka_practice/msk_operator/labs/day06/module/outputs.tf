output "connector_arn" {
  description = "ARN of the connector."
  value       = aws_mskconnect_connector.this.arn
}

output "connector_version" {
  description = "Current version of the connector (the provider's `version` attribute)."
  value       = aws_mskconnect_connector.this.version
}

output "role_arn" {
  description = "Service execution role of this connector."
  value       = aws_iam_role.this.arn
}

output "worker_configuration_arn" {
  description = "Worker configuration created for this connector."
  value       = aws_mskconnect_worker_configuration.this.arn
}

output "log_group_name" {
  description = "CloudWatch log group of the connector."
  value       = aws_cloudwatch_log_group.this.name
}

output "consumer_group_name" {
  description = "Sink consumer group the role allows (K7: connect-<name> is inferred). Null for a source. Use it as consumer_group in the Day 5 alarm module."
  value       = local.is_sink ? local.sink_group : null
}

output "role_policy_json" {
  description = "The data-plane policy as JSON, for review in a pull request."
  value       = local.policy_json
}
