# ------------------------------------------------------------- what a feature team chooses

variable "name" {
  description = "Connector name. Lower case, digits, hyphen, at most 40 characters: it ends up in role names, ARNs and the sink group name, so the blueprint keeps it simple (no underscore, which also keeps the internal-topic patterns unambiguous)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,38}$", var.name))
    error_message = "name: 2 to 39 characters, lower case letters, digits and hyphen, starting with a letter or digit."
  }
}

variable "kind" {
  description = "\"source\" writes to Kafka, \"sink\" reads from Kafka. Decides the IAM statements."
  type        = string

  validation {
    condition     = contains(["source", "sink"], var.kind)
    error_message = "kind must be \"source\" or \"sink\"."
  }
}

variable "topics" {
  description = "Business topics, exact names. Sink: read. Source: written. No wildcard is accepted, because the role is built from this list."
  type        = list(string)

  validation {
    condition     = length(var.topics) > 0 && alltrue([for t in var.topics : can(regex("^[a-zA-Z0-9._-]+$", t))])
    error_message = "topics: at least one, exact names only (letters, digits, dot, underscore, hyphen). No wildcard, no regex."
  }
}

variable "dlq_topic_name" {
  description = "Sink only. Dead letter topic, must already exist (the role may write to it, not create it). Required when errors.tolerance=all."
  type        = string
  default     = null

  validation {
    condition     = var.dlq_topic_name == null || var.kind == "sink"
    error_message = "dlq_topic_name: a DLQ is a sink-connector setting only (K6)."
  }

  validation {
    condition     = var.dlq_topic_name == null || can(regex("^[a-zA-Z0-9._-]+$", coalesce(var.dlq_topic_name, "x")))
    error_message = "dlq_topic_name: an exact topic name, no wildcard."
  }
}

variable "offset_storage_topic" {
  description = "Source only, required. Value of offset.storage.topic in the worker configuration, so a replacement connector with the same name can reuse the offsets (M8)."
  type        = string
  default     = null

  validation {
    condition     = var.kind != "source" || var.offset_storage_topic != null
    error_message = "offset_storage_topic is required for a source (M8, W1), or its position is lost when the connector is replaced."
  }
}

variable "connector_configuration" {
  description = "Connector properties. The module adds topics (sinks), the DLQ keys and config.action.reload; it rejects keys it owns, and plaintext secrets."
  type        = map(string)

  validation {
    condition     = try(length(var.connector_configuration["connector.class"]), 0) > 0
    error_message = "connector_configuration must contain a non-empty connector.class."
  }

  validation {
    condition = alltrue([
      for k, v in var.connector_configuration :
      startswith(k, "config.providers") || startswith(v, "$${") || !can(regex("(?i)(passw|secret|token|credential|api[._-]?key|access[._-]?key|private[._-]?key)", k))
    ])
    error_message = "connector_configuration: a key that looks like a secret (password, secret, token, credential, api/access/private key) must have a value starting with \"$${\" (a config provider reference). connector_configuration is not sensitive: it is printed in plans and stored in state. Rename a false positive or ask the platform team."
  }

  validation {
    condition     = var.kind != "sink" || lookup(var.connector_configuration, "errors.tolerance", "none") != "all" || var.dlq_topic_name != null
    error_message = "A sink with errors.tolerance=all needs dlq_topic_name: otherwise bad records vanish and the connector stays green (K5)."
  }

  validation {
    condition     = !anytrue([for k in keys(var.connector_configuration) : startswith(k, "errors.deadletterqueue.")])
    error_message = "Do not set errors.deadletterqueue.* directly: set dlq_topic_name, so the role and the connector cannot disagree."
  }

  validation {
    condition     = var.kind != "sink" || !anytrue([for k in ["topics", "topics.regex"] : contains(keys(var.connector_configuration), k)])
    error_message = "A sink reads exactly var.topics: do not set topics or topics.regex (a regex would bypass the role)."
  }
}

variable "key_converter" {
  description = "Class name for key.converter. Required in a worker configuration (W1). Default on MSK Connect is StringConverter (M9)."
  type        = string
}

variable "value_converter" {
  description = "Class name for value.converter. Required (W1)."
  type        = string
}

variable "worker_properties" {
  description = "Extra worker properties. Only a subset of W1's unsupported list is checked: the full rule is on the AWS page, 'among others'."
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for k in keys(var.worker_properties) :
      !contains(["bootstrap.servers", "group.id", "config.storage.topic", "status.storage.topic", "offset.storage.topic", "plugin.path", "connector.client.config.override.policy", "scheduled.rebalance.max.delay.ms", "key.converter", "value.converter"], k)
      && !anytrue([for p in ["rest.", "admin.", "sasl.", "ssl.", "security.", "client.", "metrics.", "log4j"] : startswith(k, p)])
    ])
    error_message = "worker_properties: key not supported or owned by the module (W1 subset: bootstrap.servers, group.id, config/status/offset.storage.topic, plugin.path, connector.client.config.override.policy, scheduled.rebalance.max.delay.ms, and the prefixes rest. admin. sasl. ssl. security. client. metrics. log4j; converters have their own variables)."
  }
}

# ---------------------------------------------------------------- capacity

variable "workers" {
  description = "Provisioned capacity: number of workers. Ignored when autoscaling is set."
  type        = number
  default     = 1
}

variable "mcu_count" {
  description = "MCUs per worker; 1 MCU = 1 vCPU and 4 GiB (C1). Provider allows 1, 2, 4, 8."
  type        = number
  default     = 1

  validation {
    condition     = contains([1, 2, 4, 8], var.mcu_count)
    error_message = "mcu_count must be 1, 2, 4 or 8."
  }
}

variable "autoscaling" {
  description = "Optional. When set it replaces provisioned capacity. Autoscaled capacity overrides tasks.max (M14). The optional maxAutoscalingTaskCount (C1) is not in the provider docs read, so not exposed."
  type = object({
    min_workers   = number
    max_workers   = number
    mcu_count     = optional(number, 1)
    scale_in_cpu  = optional(number, 20)
    scale_out_cpu = optional(number, 80)
  })
  default = null
}

# ------------------------------------------------------------- what the platform fixes or defaults

variable "kafkaconnect_version" {
  description = "Connect version. 3.7.x or 3.9.x only: 2.7.1 is not offered to new connectors by this blueprint (M1)."
  type        = string
  default     = "3.9.x"

  validation {
    condition     = contains(["3.7.x", "3.9.x"], var.kafkaconnect_version)
    error_message = "kafkaconnect_version must be \"3.7.x\" or \"3.9.x\" (M1). Changing it later means a new connector (M2, inferred)."
  }
}

variable "cluster" {
  description = "The MSK cluster. bootstrap_servers is the IAM listener string of the cluster (not read in the provider pages downloaded: take it from the cluster's bootstrap broker output)."
  type = object({
    arn                = string
    bootstrap_servers  = string
    security_group_ids = list(string)
    subnet_ids         = list(string)
  })

  validation {
    condition     = can(regex("^arn:[a-z-]+:kafka:[a-z0-9-]+:[0-9]{12}:cluster/[^/]+/[^/]+$", var.cluster.arn))
    error_message = "cluster.arn must look like arn:aws:kafka:REGION:ACCOUNT:cluster/NAME/UUID (I1: topic and group ARNs are derived from name and uuid)."
  }
}

variable "plugin" {
  description = "Custom plugin ARN and revision."
  type = object({
    arn      = string
    revision = number
  })
}

variable "log_retention_days" {
  description = "Retention of the connector's CloudWatch log group. Logs may contain secrets (M12), so keep it short."
  type        = number
  default     = 30

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be a value CloudWatch Logs accepts, for example 14, 30 or 90."
  }
}

variable "config_action_reload" {
  description = <<-EOT
    Added to the connector configuration ONLY when the configuration uses a config provider.
    Decision (M15): with providers, MSK Connect restarts connectors often by default; "none" stops that.
    Default "none": no surprise restarts. Cost: a rotated secret is not picked up until someone restarts the
    connector on purpose, so rotation needs a runbook step. Use "restart" only if you want pickup on reload.
  EOT
  type        = string
  default     = "none"

  validation {
    condition     = contains(["none", "restart"], var.config_action_reload)
    error_message = "config_action_reload must be \"none\" or \"restart\"."
  }
}

variable "consumer_group_name" {
  description = "Sink consumer group. Default connect-<name> (K7: inferred, not confirmed). Set it if the real group differs, or the role will not cover it."
  type        = string
  default     = null
}

variable "internal_topics_wide" {
  description = "true (default): __amazon_msk_connect_* as M13 documents; it also covers other connectors' internal topics. false: limited to __amazon_msk_connect_*_<name>_*, a tightening inferred from the M7 naming and not tested. Set false only after a throwaway connector has run with it."
  type        = bool
  default     = true
}

variable "extra_policy_json" {
  description = "Extra IAM policy documents (JSON strings) for the external system, for example S3 write on one bucket prefix. Reviewed by the platform team: this is where wildcards sneak in."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for p in var.extra_policy_json : can(jsondecode(p))])
    error_message = "extra_policy_json: every element must be valid JSON."
  }
}

variable "tags" {
  description = "Tags on everything. owner and team are required."
  type        = map(string)

  validation {
    condition     = alltrue([for k in ["owner", "team"] : try(length(var.tags[k]), 0) > 0])
    error_message = "tags must contain non-empty owner and team."
  }
}
