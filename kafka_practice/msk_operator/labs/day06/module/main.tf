# MSK Connect connector blueprint. Validated and tested with a mock provider on 2026-11-30;
# never planned or applied against AWS. Read the README before the first real apply.

locals {
  is_sink = var.kind == "sink"
  tags    = merge(var.tags, { "managed-by" = "msk-connect-blueprint" })

  uses_provider = anytrue([
    for k, v in var.connector_configuration : startswith(k, "config.providers") || startswith(v, "$${")
  ])

  # Order matters: later maps win. The module owns topics (sink) and the DLQ keys; the team's own
  # keys beat the config.action.reload default.
  connector_configuration = merge(
    local.uses_provider ? { "config.action.reload" = var.config_action_reload } : {},
    var.connector_configuration,
    local.is_sink ? { "topics" = join(",", var.topics) } : {},
    var.dlq_topic_name == null ? {} : {
      "errors.deadletterqueue.topic.name"               = var.dlq_topic_name
      "errors.deadletterqueue.context.headers.enable"   = "true"
      "errors.deadletterqueue.topic.replication.factor" = "3"
    },
  )

  worker_properties = merge(
    var.worker_properties,
    {
      "key.converter"   = var.key_converter
      "value.converter" = var.value_converter
    },
    local.is_sink ? {} : { "offset.storage.topic" = var.offset_storage_topic },
  )
  worker_properties_file = join("\n", [for k in sort(keys(local.worker_properties)) : "${k}=${local.worker_properties[k]}"])
}

# Changing properties_file_content, name or description forces a NEW worker configuration (T3), and a
# new worker configuration forces a NEW connector (T2). See the README: plan, read, do not apply.
resource "aws_mskconnect_worker_configuration" "this" {
  name                    = "${var.name}-worker"
  properties_file_content = "${local.worker_properties_file}\n"
  tags                    = local.tags
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/msk-connect/${var.name}"
  retention_in_days = var.log_retention_days
  tags              = local.tags
}

resource "aws_mskconnect_connector" "this" {
  name                 = var.name
  kafkaconnect_version = var.kafkaconnect_version

  connector_configuration = local.connector_configuration

  capacity {
    dynamic "provisioned_capacity" {
      for_each = var.autoscaling == null ? [1] : []
      content {
        mcu_count    = var.mcu_count
        worker_count = var.workers
      }
    }

    dynamic "autoscaling" {
      for_each = var.autoscaling == null ? [] : [var.autoscaling]
      content {
        mcu_count        = autoscaling.value.mcu_count
        min_worker_count = autoscaling.value.min_workers
        max_worker_count = autoscaling.value.max_workers

        scale_in_policy {
          cpu_utilization_percentage = autoscaling.value.scale_in_cpu
        }

        scale_out_policy {
          cpu_utilization_percentage = autoscaling.value.scale_out_cpu
        }
      }
    }
  }

  kafka_cluster {
    apache_kafka_cluster {
      bootstrap_servers = var.cluster.bootstrap_servers

      vpc {
        security_groups = var.cluster.security_group_ids
        subnets         = var.cluster.subnet_ids
      }
    }
  }

  # Fixed by the platform, not a choice.
  kafka_cluster_client_authentication {
    authentication_type = "IAM"
  }

  kafka_cluster_encryption_in_transit {
    encryption_type = "TLS"
  }

  plugin {
    custom_plugin {
      arn      = var.plugin.arn
      revision = var.plugin.revision
    }
  }

  worker_configuration {
    arn      = aws_mskconnect_worker_configuration.this.arn
    revision = aws_mskconnect_worker_configuration.this.latest_revision
  }

  log_delivery {
    worker_log_delivery {
      cloudwatch_logs {
        enabled   = true
        log_group = aws_cloudwatch_log_group.this.name
      }
    }
  }

  service_execution_role_arn = aws_iam_role.this.arn

  tags = local.tags

  # The role policies must exist before the connector starts, or its first minutes are authorization errors.
  depends_on = [aws_iam_role_policy.data_plane, aws_iam_role_policy.extra]

  # Almost every argument of this resource forces replacement (T2), and replacement of a connector is
  # data-affecting (offsets, duplicates). So a stray plan must not be able to delete it.
  #
  # `prevent_destroy` is evaluated before variables exist: Terraform accepts only a literal true or false
  # there, never var.something. So the module sets it to true for everyone. To remove a connector or
  # to replace it on purpose, a human edits this one line to false in a reviewed change, applies, and
  # restores it. See labs/day06/README.md, step e.
  lifecycle {
    prevent_destroy = true
  }
}
