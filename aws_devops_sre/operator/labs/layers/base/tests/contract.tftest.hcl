# Offline proof that every contract output exists with and without account B.
# Run: terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::111111111111:policy/mock-a" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock-a" }
  }
}
mock_provider "aws" {
  alias = "partner"
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::222222222222:policy/mock-b" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::222222222222:role/mock-b" }
  }
}

variables {
  profile_a           = "x"
  account_a_id        = "111111111111"
  diag_principal_arns = ["arn:aws:iam::111111111111:user/learner"]
}

run "without_b" {
  command = apply
  variables {
    enable_account_b = false
    account_b_id     = ""
    profile_b        = ""
  }

  assert {
    condition = alltrue([
      output.vpc_a_id != null, output.vpc_a_cidr != null,
      output.public_subnet_ids != null, output.private_subnet_ids != null,
      output.rt_public_a_id != null, output.rt_private_a_ids != null,
      output.ecr_repo_url != null, output.diag_role_arn_a != null,
    ])
    error_message = "A-side contract outputs must exist"
  }
  assert {
    condition = alltrue([
      output.vpc_b_id == null, output.vpc_b_cidr == null, output.subnets_b == null,
      output.rt_b_id == null, output.vpc_overlap_id == null,
      output.subnets_overlap == null, output.diag_role_arn_b == null,
    ])
    error_message = "B-side outputs must be null when disabled"
  }
  assert {
    condition = alltrue([for s in jsondecode(aws_iam_role.ecs_infrastructure_a.assume_role_policy).Statement :
    !can(s.Condition) && s.Principal.Service == "ecs.amazonaws.com" && s.Action == "sts:AssumeRole"])
    error_message = "the infrastructure role trusts ECS with no condition, as on the AWS page"
  }
  assert {
    condition = alltrue([for r in [aws_iam_role.ecs_execution_a, aws_iam_role.ecs_task_a] :
    jsondecode(r.assume_role_policy).Statement[0].Condition.StringEquals["aws:SourceAccount"] == "111111111111"])
    error_message = "the ecs-tasks roles keep aws:SourceAccount"
  }
  assert {
    condition     = length(aws_ecr_repository_policy.b_pull) == 0
    error_message = "No ECR policy for B when disabled"
  }
  assert {
    condition     = length(aws_iam_role_policy.diag_a_assume_b) == 0
    error_message = "No assume-B policy when disabled"
  }
}

run "with_b" {
  command = apply
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
  }

  assert {
    condition = alltrue([
      output.vpc_b_id != null, output.vpc_b_cidr == "10.61.0.0/16",
      length(output.subnets_b) == 2, output.rt_b_id != null,
      output.vpc_overlap_id != null, length(output.subnets_overlap) == 2,
      output.diag_role_arn_b != null,
    ])
    error_message = "B-side contract outputs must exist when enabled"
  }
  assert {
    condition     = length(aws_ecr_repository_policy.b_pull) == 1
    error_message = "ECR pull policy for B expected"
  }
  assert {
    condition     = length(aws_iam_role_policy.diag_a_assume_b) == 1 && jsondecode(aws_iam_role_policy.diag_a_assume_b[0].policy).Statement[0].Resource == aws_iam_role.diag_b[0].arn && jsondecode(aws_iam_role_policy.diag_a_assume_b[0].policy).Statement[0].Action == "sts:AssumeRole"
    error_message = "diag_a must be allowed sts:AssumeRole on exactly the B diag role"
  }
  assert {
    condition     = aws_iam_role.diag_b[0].name != aws_iam_role.diag_a.name && aws_iam_role.ecs_task_b[0].name != aws_iam_role.ecs_task_a.name && aws_iam_role.ecs_execution_b[0].name != aws_iam_role.ecs_execution_a.name
    error_message = "B roles need names distinct from A roles"
  }
  assert {
    condition     = aws_iam_policy.diag_b[0].policy == aws_iam_policy.diag_a.policy
    error_message = "A and B diag policies must be the same document"
  }
}

run "diag_policy_is_narrow" {
  command = apply
  variables {
    enable_account_b = false
  }

  assert {
    condition = alltrue([
      for bad in ["ssm:", "secretsmanager:", "kms:Decrypt", "s3:", "dynamodb:", "sqs:", "lambda:"] :
      !strcontains(aws_iam_policy.diag_a.policy, bad)
    ])
    error_message = "diag policy must not grant data-plane or secret reads"
  }
  assert {
    condition = alltrue([
      for a in jsondecode(aws_iam_policy.diag_a.policy).Statement[0].Action :
      a != "*" && !endswith(a, ":*")
    ])
    error_message = "no full or service-wide wildcard actions"
  }
}

run "diag_policy_has_needed_actions" {
  command = apply
  variables {
    enable_account_b = false
  }

  assert {
    condition = alltrue([
      for need in [
        "ec2:SearchTransitGatewayRoutes", "ec2:GetTransitGatewayRouteTableAssociations",
        "ec2:GetTransitGatewayRouteTablePropagations", "ec2:GetManagedPrefixListEntries",
        "sts:DecodeAuthorizationMessage", "iam:SimulatePrincipalPolicy",
        "ec2:Describe*", "logs:StartQuery", "logs:GetQueryResults", "cloudtrail:LookupEvents",
        "wafv2:GetWebACL", "wafv2:GetSampledRequests",
      ] : contains(jsondecode(aws_iam_policy.diag_a.policy).Statement[0].Action, need)
    ])
    error_message = "diag policy is missing a needed action"
  }
  assert {
    condition     = !strcontains(aws_iam_policy.diag_a.policy, "GetDecryptedAPIKey") && !contains(jsondecode(aws_iam_policy.diag_a.policy).Statement[0].Action, "wafv2:Get*")
    error_message = "wafv2 must use named actions and exclude GetDecryptedAPIKey"
  }
}

run "enabled_needs_account_b_id" {
  command = plan
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = ""
  }
  expect_failures = [var.account_b_id]
}

run "enabled_b_must_differ_from_a" {
  command = plan
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "111111111111"
  }
  expect_failures = [var.account_b_id]
}

run "enabled_needs_profile_b" {
  command = plan
  variables {
    enable_account_b = true
    profile_b        = ""
    account_b_id     = "222222222222"
  }
  expect_failures = [var.profile_b]
}
