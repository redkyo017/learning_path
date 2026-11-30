variable "name_prefix" {
  description = "Prefix for every alarm name, for example the team or environment."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9-]{1,40}$", var.name_prefix))
    error_message = "name_prefix: 1 to 40 characters, letters, digits and hyphen only."
  }
}

variable "sns_topic_arn" {
  description = "SNS topic that receives ALARM notifications. An input: this module does not create it."
  type        = string
}

variable "ok_actions_enabled" {
  description = "Also notify the SNS topic when an alarm returns to OK."
  type        = bool
  default     = true
}

variable "connector_namespace" {
  description = <<-EOT
    CloudWatch namespace of the MSK Connect metrics (ConnectorName dimension).
    NOT CONFIRMED (FACTS N1): no page read states it. "AWS/KafkaConnect" is the expected value.
    Confirm on a test account with a read-only call BEFORE trusting any connector alarm:
      aws cloudwatch list-metrics --profile PROFILE --region REGION --metric-name RunningTaskCount
    and read the Namespace and Dimensions of the result.
  EOT
  type        = string
  default     = "AWS/KafkaConnect"
}

variable "cluster_namespace" {
  description = <<-EOT
    CloudWatch namespace of the MSK cluster metrics (O3, O4). The namespace itself is not stated in FACTS
    either. Expected "AWS/Kafka". Confirm with:
      aws cloudwatch list-metrics --profile PROFILE --region REGION --metric-name EstimatedMaxTimeLag
  EOT
  type        = string
  default     = "AWS/Kafka"
}

variable "cluster" {
  description = "The one cluster to alarm on. name is the Cluster Name dimension. broker_ids are the Broker ID dimension values."
  type = object({
    name       = string
    broker_ids = list(number)
  })

  validation {
    condition     = length(var.cluster.broker_ids) > 0
    error_message = "cluster.broker_ids must list at least one broker id."
  }
}

variable "connectors" {
  description = <<-EOT
    Map of connectors to alarm on. The map key is only a label.
      name                  Connector name: the ConnectorName dimension. Must match exactly, case included.
      expected_tasks        Tasks that should be RUNNING in steady state. With autoscaling this is NOT tasks.max (M14).
      kind                  "source" or "sink".
      consumer_group        Sink only. Expected "connect-<name>" (K7, inferred, not confirmed: list the groups first).
      topics                Sink only. One lag alarm per topic (O4 dimension Topic). A topics.regex sink cannot be listed here.
      lag_seconds           Sink only. EstimatedMaxTimeLag threshold in seconds.
      no_throughput_minutes 0 = off (default). N > 0 = alarm when the rate is 0 for N minutes. Opt in only
                            for connectors whose input is never idle: an idle topic is normal.
      dlq_topic             Optional. Sink only.
      dlq_consumer_group    Optional. Needed with dlq_topic. A group YOU run on the DLQ topic (inference L3).
  EOT
  type = map(object({
    name                  = string
    expected_tasks        = number
    kind                  = string
    consumer_group        = optional(string, "")
    topics                = optional(list(string), [])
    lag_seconds           = optional(number, 300)
    no_throughput_minutes = optional(number, 0)
    dlq_topic             = optional(string, "")
    dlq_consumer_group    = optional(string, "")
  }))
  default = {}

  validation {
    condition     = alltrue([for c in values(var.connectors) : contains(["source", "sink"], c.kind)])
    error_message = "connectors: kind must be \"source\" or \"sink\"."
  }

  validation {
    condition     = alltrue([for c in values(var.connectors) : c.expected_tasks >= 1 && c.lag_seconds > 0 && c.no_throughput_minutes >= 0])
    error_message = "connectors: expected_tasks >= 1, lag_seconds > 0, no_throughput_minutes >= 0."
  }

  validation {
    condition     = alltrue([for c in values(var.connectors) : c.kind != "sink" || (c.consumer_group != "" && length(c.topics) > 0)])
    error_message = "connectors: a sink needs consumer_group and at least one topic, or it has no lag alarm."
  }

  validation {
    condition     = alltrue([for c in values(var.connectors) : c.dlq_topic == "" || (c.kind == "sink" && c.dlq_consumer_group != "")])
    error_message = "connectors: dlq_topic is sink-only (K6) and needs dlq_consumer_group."
  }
}

variable "task_alarm_minutes" {
  description = <<-EOT
    Minutes RunningTaskCount must stay below expected before the alarm fires. Default 10: after a worker is
    lost, tasks wait for the rebalance delay, five minutes by Apache default (K6), and MSK Connect does not let
    you change it (W1). A shorter window would page on every worker restart.
  EOT
  type        = number
  default     = 10
}

variable "lag_eval_minutes" {
  description = "Minutes EstimatedMaxTimeLag must stay above lag_seconds."
  type        = number
  default     = 5
}

variable "dlq_max_lag_messages" {
  description = "DLQ alarm: SumOffsetLag of the DLQ monitoring group above this fires."
  type        = number
  default     = 0
}

variable "cpu_percent_threshold" {
  description = "Broker CpuUser + CpuSystem threshold (O3: 60)."
  type        = number
  default     = 60
}

variable "disk_percent_threshold" {
  description = "KafkaDataLogsDiskUsed threshold (O3: 85)."
  type        = number
  default     = 85
}

variable "notify_on_insufficient_data" {
  description = "Cluster alarms use treat_missing_data = missing. With true, INSUFFICIENT_DATA also notifies, so a silent metric is not silent."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags for every alarm."
  type        = map(string)
  default     = {}
}

variable "runbook_url" {
  description = "Optional. Appended to every alarm description, so the page that wakes someone links to the runbook (ops-notebook or wiki)."
  type        = string
  default     = ""
}
