locals {
  ecs_tasks_trust_a = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = var.account_a_id } }
    }]
  })
  ecs_tasks_trust_b = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = var.account_b_id } }
    }]
  })
  exec_policy = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# --- Account A ECS roles --------------------------------------------------

resource "aws_iam_role" "ecs_execution_a" {
  name               = "${var.name_prefix}-ecs-execution"
  assume_role_policy = local.ecs_tasks_trust_a
}

resource "aws_iam_role_policy_attachment" "ecs_execution_a" {
  role       = aws_iam_role.ecs_execution_a.name
  policy_arn = local.exec_policy
}

# Task role: what the app itself may call. Starts with no permissions.
resource "aws_iam_role" "ecs_task_a" {
  name               = "${var.name_prefix}-ecs-task"
  assume_role_policy = local.ecs_tasks_trust_a
}

# Infrastructure role: lets ECS manage the ALB for blue/green deployments. No aws:SourceAccount condition: the AWS
# pages show this trust without one, and none says ECS sends it. A refused AssumeRole would stop deployments.
# https://docs.aws.amazon.com/AmazonECS/latest/developerguide/AmazonECSInfrastructureRolePolicyForLoadBalancers.html
resource "aws_iam_role" "ecs_infrastructure_a" {
  name = "${var.name_prefix}-ecs-infrastructure"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_infrastructure_a" {
  role       = aws_iam_role.ecs_infrastructure_a.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonECSInfrastructureRolePolicyForLoadBalancers"
}

# --- Account B ECS roles --------------------------------------------------

resource "aws_iam_role" "ecs_execution_b" {
  provider           = aws.partner
  count              = local.b_count
  name               = "${var.name_prefix}-b-ecs-execution"
  assume_role_policy = local.ecs_tasks_trust_b
}

resource "aws_iam_role_policy_attachment" "ecs_execution_b" {
  provider   = aws.partner
  count      = local.b_count
  role       = aws_iam_role.ecs_execution_b[0].name
  policy_arn = local.exec_policy
}

resource "aws_iam_role" "ecs_task_b" {
  provider           = aws.partner
  count              = local.b_count
  name               = "${var.name_prefix}-b-ecs-task"
  assume_role_policy = local.ecs_tasks_trust_b
}

# --- diag: read-only role for troubleshooting -----------------------------
# A trusts exactly the configured principals and demands the external ID.
# B trusts the A diag role (so the learner chains A -> B; chains last 1 hour).

resource "aws_iam_role" "diag_a" {
  name = "${var.name_prefix}-diag"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = var.diag_principal_arns }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "sts:ExternalId" = var.diag_external_id } }
    }]
  })
}

# Narrow describe/get/list set. No S3 object, SSM/Secrets Manager, DynamoDB
# item or SQS message reads (ReadOnlyAccess grants those). Residual exposure:
# describe/get calls can still show ECS task-definition env values, log
# contents, EC2 user data, and CloudFront origin custom headers and function
# code. Never put secrets in task env, user data or origin headers. S3 object read is not granted here; a
# later layer can attach it for its own log bucket.
locals {
  diag_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "DiagnoseReadOnly"
      Effect   = "Allow"
      Resource = "*"
      Action = [
        "ec2:Describe*",
        "ec2:SearchTransitGatewayRoutes",
        "ec2:GetTransitGatewayRouteTableAssociations",
        "ec2:GetTransitGatewayRouteTablePropagations",
        "ec2:GetManagedPrefixListEntries",
        "elasticloadbalancing:Describe*",
        "ecs:Describe*",
        "ecs:List*",
        "application-autoscaling:Describe*",
        "cloudwatch:Describe*",
        "cloudwatch:GetMetricData",
        "cloudwatch:GetMetricStatistics",
        "cloudwatch:ListMetrics",
        "logs:Describe*",
        "logs:FilterLogEvents",
        "logs:GetLogEvents",
        "logs:StartQuery",
        "logs:GetQueryResults",
        "logs:StopQuery",
        "ecr:DescribeRepositories",
        "ecr:DescribeImages",
        "ecr:ListImages",
        "ecr:GetRepositoryPolicy",
        "route53:Get*",
        "route53:List*",
        "route53resolver:Get*",
        "route53resolver:List*",
        "acm:DescribeCertificate",
        "acm:ListCertificates",
        "cloudfront:Get*",
        "cloudfront:List*",
        "wafv2:GetWebACL",
        "wafv2:GetWebACLForResource",
        "wafv2:GetRuleGroup",
        "wafv2:GetIPSet",
        "wafv2:GetRegexPatternSet",
        "wafv2:GetLoggingConfiguration",
        "wafv2:GetSampledRequests",
        "wafv2:GetRateBasedStatementManagedKeys",
        "wafv2:ListWebACLs",
        "wafv2:ListRuleGroups",
        "wafv2:ListIPSets",
        "wafv2:ListRegexPatternSets",
        "wafv2:ListResourcesForWebACL",
        "wafv2:ListLoggingConfigurations",
        "wafv2:ListAvailableManagedRuleGroups",
        "wafv2:DescribeManagedRuleGroup",
        "vpc-lattice:Get*",
        "vpc-lattice:List*",
        "ram:Get*",
        "ram:List*",
        "iam:Get*",
        "iam:List*",
        "iam:SimulatePrincipalPolicy",
        "sts:DecodeAuthorizationMessage",
        "cloudtrail:LookupEvents",
      ]
    }]
  })
}

resource "aws_iam_policy" "diag_a" {
  name   = "${var.name_prefix}-diag"
  policy = local.diag_policy
}

resource "aws_iam_role_policy_attachment" "diag_a" {
  role       = aws_iam_role.diag_a.name
  policy_arn = aws_iam_policy.diag_a.arn
}

# Lets the A diag role take the A -> B hop; exactly the B diag role.
resource "aws_iam_role_policy" "diag_a_assume_b" {
  count = local.b_count
  name  = "assume-diag-b"
  role  = aws_iam_role.diag_a.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "sts:AssumeRole"
      Resource = aws_iam_role.diag_b[0].arn
    }]
  })
}

resource "aws_iam_role" "diag_b" {
  provider = aws.partner
  count    = local.b_count
  name     = "${var.name_prefix}-b-diag"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = aws_iam_role.diag_a.arn }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "sts:ExternalId" = var.diag_external_id } }
    }]
  })
}

resource "aws_iam_policy" "diag_b" {
  provider = aws.partner
  count    = local.b_count
  name     = "${var.name_prefix}-b-diag"
  policy   = local.diag_policy
}

resource "aws_iam_role_policy_attachment" "diag_b" {
  provider   = aws.partner
  count      = local.b_count
  role       = aws_iam_role.diag_b[0].name
  policy_arn = aws_iam_policy.diag_b[0].arn
}
