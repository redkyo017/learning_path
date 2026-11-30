# Example use of the blueprint with placeholder values only. Validates; never planned or applied against AWS.
# Copy terraform.tfvars.example to terraform.tfvars and put your own values there (that file is yours, not shipped).

terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "region" {
  type = string
}

variable "cluster" {
  type = object({
    arn                = string
    bootstrap_servers  = string
    security_group_ids = list(string)
    subnet_ids         = list(string)
  })
}

variable "plugin" {
  type = object({
    arn      = string
    revision = number
  })
}

variable "owner" {
  type = string
}

variable "team" {
  type = string
}

provider "aws" {
  region = var.region
}

module "orders_sink" {
  source = "../module"

  name    = "orders-sink"
  kind    = "sink"
  topics  = ["orders"]
  cluster = var.cluster
  plugin  = var.plugin

  key_converter   = "org.apache.kafka.connect.storage.StringConverter"
  value_converter = "org.apache.kafka.connect.json.JsonConverter"

  dlq_topic_name = "orders-sink-dlq"

  connector_configuration = {
    "connector.class"  = "com.example.PlaceholderSinkConnector"
    "tasks.max"        = "3"
    "errors.tolerance" = "all"
    "target.password"  = "$${secretsmanager:placeholder-secret:password}"

    "config.providers"                      = "secretsmanager"
    "config.providers.secretsmanager.class" = "com.example.PlaceholderConfigProvider"
  }

  extra_policy_json = [
    jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = ["arn:aws:s3:::placeholder-bucket/orders/*"]
      }]
    })
  ]

  tags = {
    owner = var.owner
    team  = var.team
  }
}

output "connector_arn" {
  value = module.orders_sink.connector_arn
}

output "consumer_group_for_alarms" {
  value = module.orders_sink.consumer_group_name
}
