data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region

  # I1: topic and group ARNs carry the cluster name and uuid: .../topic/NAME/UUID/TOPIC.
  # The cluster ARN is .../cluster/NAME/UUID, so swapping the resource type derives the prefixes.
  topic_prefix = replace(var.cluster.arn, ":cluster/", ":topic/")
  group_prefix = replace(var.cluster.arn, ":cluster/", ":group/")

  business_topic_arns = [for t in var.topics : "${local.topic_prefix}/${t}"]
  dlq_topic_arns      = var.dlq_topic_name == null ? [] : ["${local.topic_prefix}/${var.dlq_topic_name}"]

  # Default is the form M13 documents. The narrower one is opt-in until someone has tested it.
  # M7: __amazon_msk_connect_<offsets|status|configs>_<connector>_<id>. M13 shows __amazon_msk_connect_*.
  internal_topic_arns = concat(
    [var.internal_topics_wide ? "${local.topic_prefix}/__amazon_msk_connect_*" : "${local.topic_prefix}/__amazon_msk_connect_*_${var.name}_*"],
    var.kind == "source" && var.offset_storage_topic != null ? ["${local.topic_prefix}/${var.offset_storage_topic}"] : [],
  )

  sink_group = coalesce(var.consumer_group_name, "connect-${var.name}")
  group_arns = [
    "${local.group_prefix}/${local.sink_group}",
    "${local.group_prefix}/__amazon_msk_connect_*",
  ]

  needs_idempotent_write = !local.is_sink || var.dlq_topic_name != null

  # No wildcard on a business topic anywhere below: the only "*" are the internal topics and groups M13 names.
  policy_statements = concat(
    [{
      Sid      = "ClusterAccess"
      Effect   = "Allow"
      Action   = ["kafka-cluster:Connect", "kafka-cluster:DescribeCluster"]
      Resource = [var.cluster.arn]
    }],
    local.is_sink ? [{
      Sid      = "SinkReadTopics"
      Effect   = "Allow"
      Action   = ["kafka-cluster:DescribeTopic", "kafka-cluster:ReadData"]
      Resource = local.business_topic_arns
    }] : [],
    local.is_sink ? [] : [{
      Sid      = "SourceWriteTopics"
      Effect   = "Allow"
      Action   = ["kafka-cluster:DescribeTopic", "kafka-cluster:WriteData"]
      Resource = local.business_topic_arns
    }],
    var.dlq_topic_name == null ? [] : [{
      Sid      = "DlqWriteTopic"
      Effect   = "Allow"
      Action   = ["kafka-cluster:DescribeTopic", "kafka-cluster:WriteData"]
      Resource = local.dlq_topic_arns
    }],
    local.needs_idempotent_write ? [{
      Sid      = "IdempotentWrite"
      Effect   = "Allow"
      Action   = ["kafka-cluster:WriteDataIdempotently"]
      Resource = [var.cluster.arn]
    }] : [],
    [{
      Sid      = "InternalTopics"
      Effect   = "Allow"
      Action   = ["kafka-cluster:CreateTopic", "kafka-cluster:DescribeTopic", "kafka-cluster:ReadData", "kafka-cluster:WriteData"]
      Resource = local.internal_topic_arns
    }],
    [{
      Sid      = "ConsumerGroups"
      Effect   = "Allow"
      Action   = ["kafka-cluster:AlterGroup", "kafka-cluster:DescribeGroup"]
      Resource = local.group_arns
    }],
  )

  policy_json = jsonencode({
    Version   = "2012-10-17"
    Statement = local.policy_statements
  })
}

# M13: trust kafkaconnect.amazonaws.com, limited to this account and to connectors with this name.
resource "aws_iam_role" "this" {
  name = "${var.name}-msk-connect"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "kafkaconnect.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account_id }
        ArnLike      = { "aws:SourceArn" = "arn:${local.partition}:kafkaconnect:${local.region}:${local.account_id}:connector/${var.name}/*" }
      }
    }]
  })

  tags = local.tags
}

resource "aws_iam_role_policy" "data_plane" {
  name   = "kafka-data-plane"
  role   = aws_iam_role.this.id
  policy = local.policy_json
}

resource "aws_iam_role_policy" "extra" {
  for_each = { for i, p in var.extra_policy_json : tostring(i) => p }

  name   = "extra-${each.key}"
  role   = aws_iam_role.this.id
  policy = each.value
}
