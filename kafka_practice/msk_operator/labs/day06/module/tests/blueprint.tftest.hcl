# Not run by the author: terraform test needs a provider download, which the author may not do.
# mock_provider means no AWS call and no credentials. Every run uses command = plan, so nothing is
# created and prevent_destroy never gets in the way.
mock_provider "aws" {}

variables {
  name = "orders-s3-sink"
  kind = "sink"
  cluster = {
    arn                = "arn:aws:kafka:eu-west-1:000000000000:cluster/demo/00000000-0000-0000-0000-000000000000-1"
    bootstrap_servers  = "b-1.demo.example:9098,b-2.demo.example:9098"
    security_group_ids = ["sg-00000000"]
    subnet_ids         = ["subnet-00000000", "subnet-11111111"]
  }
  plugin = {
    arn      = "arn:aws:kafkaconnect:eu-west-1:000000000000:custom-plugin/example/00000000-0000-0000-0000-000000000000-1"
    revision = 1
  }
  topics          = ["orders"]
  key_converter   = "org.apache.kafka.connect.storage.StringConverter"
  value_converter = "org.apache.kafka.connect.storage.StringConverter"
  connector_configuration = {
    "connector.class" = "com.example.SinkConnector"
    "tasks.max"       = "3"
  }
  tags = {
    owner = "platform"
    team  = "data"
  }
}

run "happy_sink_defaults" {
  command = plan

  assert {
    condition     = aws_mskconnect_connector.this.kafkaconnect_version == "3.9.x"
    error_message = "default Connect version is 3.9.x"
  }
  assert {
    condition     = aws_mskconnect_connector.this.kafka_cluster_client_authentication[0].authentication_type == "IAM" && aws_mskconnect_connector.this.kafka_cluster_encryption_in_transit[0].encryption_type == "TLS"
    error_message = "IAM and TLS are fixed"
  }
  assert {
    condition     = aws_mskconnect_connector.this.capacity[0].provisioned_capacity[0].worker_count == 1 && aws_mskconnect_connector.this.capacity[0].provisioned_capacity[0].mcu_count == 1
    error_message = "default capacity is 1 worker, 1 MCU"
  }
  assert {
    condition     = aws_mskconnect_connector.this.connector_configuration["topics"] == "orders"
    error_message = "the module sets topics for a sink"
  }
  assert {
    condition     = !contains(keys(aws_mskconnect_connector.this.connector_configuration), "config.action.reload")
    error_message = "no config provider, so no reload setting"
  }
  assert {
    condition     = aws_cloudwatch_log_group.this.retention_in_days == 30
    error_message = "logs have retention"
  }
}

run "sink_policy_has_no_wildcard_on_business_topics" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(output.role_policy_json).Statement :
      !contains(["SinkReadTopics", "SourceWriteTopics", "DlqWriteTopic"], s.Sid) || !anytrue([for r in s.Resource : strcontains(r, "*")])
    ])
    error_message = "a business or DLQ topic ARN contains a wildcard"
  }
  assert {
    condition     = anytrue([for s in jsondecode(output.role_policy_json).Statement : s.Sid == "SinkReadTopics" && contains(s.Resource, "arn:aws:kafka:eu-west-1:000000000000:topic/demo/00000000-0000-0000-0000-000000000000-1/orders")])
    error_message = "topic ARN must carry cluster name and uuid (I1)"
  }
  assert {
    condition     = alltrue([for s in jsondecode(output.role_policy_json).Statement : s.Sid != "SourceWriteTopics"])
    error_message = "a sink must not get write on business topics"
  }
  assert {
    condition     = output.consumer_group_name == "connect-orders-s3-sink"
    error_message = "sink group is connect-<name> by default (K7, inferred)"
  }
}

run "source_policy_and_offsets" {
  command = plan
  variables {
    name                 = "customers-cdc-source"
    kind                 = "source"
    topics               = ["customers"]
    offset_storage_topic = "customers-cdc-source-offsets"
  }

  assert {
    condition     = anytrue([for s in jsondecode(output.role_policy_json).Statement : s.Sid == "SourceWriteTopics"]) && alltrue([for s in jsondecode(output.role_policy_json).Statement : s.Sid != "SinkReadTopics"])
    error_message = "a source writes, never reads, business topics"
  }
  assert {
    condition     = strcontains(aws_mskconnect_worker_configuration.this.properties_file_content, "offset.storage.topic=customers-cdc-source-offsets")
    error_message = "worker configuration must carry offset.storage.topic for a source (M8)"
  }
  assert {
    condition     = !contains(keys(aws_mskconnect_connector.this.connector_configuration), "topics")
    error_message = "the module sets topics only for sinks"
  }
}

run "config_provider_sets_reload_none" {
  command = plan
  variables {
    connector_configuration = {
      "connector.class"                       = "com.example.SinkConnector"
      "config.providers"                      = "secretsmanager"
      "config.providers.secretsmanager.class" = "com.example.Provider"
      "db.password"                           = "$${secretsmanager:db:password}"
    }
  }

  assert {
    condition     = aws_mskconnect_connector.this.connector_configuration["config.action.reload"] == "none"
    error_message = "with a config provider the default reload is none (M15)"
  }
}

run "dlq_adds_statement_and_keys" {
  command = plan
  variables {
    dlq_topic_name = "orders-dlq"
    connector_configuration = {
      "connector.class"  = "com.example.SinkConnector"
      "errors.tolerance" = "all"
    }
  }

  assert {
    condition     = aws_mskconnect_connector.this.connector_configuration["errors.deadletterqueue.topic.name"] == "orders-dlq"
    error_message = "DLQ name must reach the connector configuration"
  }
  assert {
    condition     = anytrue([for s in jsondecode(output.role_policy_json).Statement : s.Sid == "DlqWriteTopic"])
    error_message = "role must be able to write the DLQ"
  }
}

run "autoscaling_replaces_provisioned" {
  command = plan
  variables {
    autoscaling = {
      min_workers = 1
      max_workers = 3
    }
  }

  assert {
    condition     = length(aws_mskconnect_connector.this.capacity[0].provisioned_capacity) == 0 && length(aws_mskconnect_connector.this.capacity[0].autoscaling) == 1
    error_message = "autoscaling must replace provisioned capacity"
  }
}

run "extra_policy_is_attached" {
  command = plan
  variables {
    extra_policy_json = ["{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"s3:PutObject\",\"Resource\":\"arn:aws:s3:::example-bucket/orders/*\"}]}"]
  }

  assert {
    condition     = length(aws_iam_role_policy.extra) == 1
    error_message = "extra policy not attached"
  }
}

run "reject_old_connect_version" {
  command = plan
  variables {
    kafkaconnect_version = "2.7.1"
  }
  expect_failures = [var.kafkaconnect_version]
}

run "reject_missing_connector_class" {
  command = plan
  variables {
    connector_configuration = { "tasks.max" = "1" }
  }
  expect_failures = [var.connector_configuration]
}

run "reject_plaintext_secret" {
  command = plan
  variables {
    connector_configuration = {
      "connector.class" = "com.example.SinkConnector"
      "db.password"     = "hunter2"
    }
  }
  expect_failures = [var.connector_configuration]
}

run "reject_tolerance_all_without_dlq" {
  command = plan
  variables {
    connector_configuration = {
      "connector.class"  = "com.example.SinkConnector"
      "errors.tolerance" = "all"
    }
  }
  expect_failures = [var.connector_configuration]
}

run "reject_direct_dlq_keys" {
  command = plan
  variables {
    connector_configuration = {
      "connector.class"                   = "com.example.SinkConnector"
      "errors.deadletterqueue.topic.name" = "x"
    }
  }
  expect_failures = [var.connector_configuration]
}

run "reject_topics_regex_on_sink" {
  command = plan
  variables {
    connector_configuration = {
      "connector.class" = "com.example.SinkConnector"
      "topics.regex"    = ".*"
    }
  }
  expect_failures = [var.connector_configuration]
}

run "reject_wildcard_topic" {
  command = plan
  variables {
    topics = ["orders*"]
  }
  expect_failures = [var.topics]
}

run "reject_dlq_on_source" {
  command = plan
  variables {
    kind                 = "source"
    offset_storage_topic = "x-offsets"
    dlq_topic_name       = "x-dlq"
  }
  expect_failures = [var.dlq_topic_name]
}

run "reject_source_without_offset_topic" {
  command = plan
  variables {
    kind = "source"
  }
  expect_failures = [var.offset_storage_topic]
}

run "reject_unsupported_worker_property" {
  command = plan
  variables {
    worker_properties = { "scheduled.rebalance.max.delay.ms" = "30000" }
  }
  expect_failures = [var.worker_properties]
}

run "reject_worker_prefix" {
  command = plan
  variables {
    worker_properties = { "sasl.mechanism" = "PLAIN" }
  }
  expect_failures = [var.worker_properties]
}

run "reject_missing_owner_tag" {
  command = plan
  variables {
    tags = { team = "data" }
  }
  expect_failures = [var.tags]
}
