# Offline proof of the capstone partner root. No AWS calls.
# Run: terraform init -backend=false && terraform test

mock_provider "aws" {}
mock_provider "aws" {
  alias = "partner"
  mock_resource "aws_lb" {
    defaults = {
      arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:loadbalancer/net/opslab-b-partner/0123456789abcdef"
      dns_name = "opslab-b-partner-1.elb.ap-southeast-1.amazonaws.com"
      zone_id  = "ZXXXXXXXXXXXXX"
    }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:listener/net/opslab-b-partner/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:targetgroup/opslab-b-partner/0123456789abcdef" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:ap-southeast-1:222222222222:task-definition/opslab-b-partner:1" }
  }
}

override_data {
  target = data.terraform_remote_state.base
  values = {
    outputs = {
      ecr_repo_url             = "111111111111.dkr.ecr.ap-southeast-1.amazonaws.com/opslab/app"
      vpc_b_id                 = "vpc-bbbb"
      subnets_b                = ["subnet-b0", "subnet-b1"]
      ecs_execution_role_arn_b = "arn:aws:iam::222222222222:role/opslab-b-ecs-execution"
      ecs_task_role_arn_b      = "arn:aws:iam::222222222222:role/opslab-b-ecs-task"
    }
  }
}

variables {
  profile_a    = "x"
  account_a_id = "111111111111"
  image_tag    = "v1"
}

run "b_off_creates_nothing_and_outputs_null" {
  command = apply

  assert {
    condition     = length(aws_lb.partner) == 0 && length(aws_security_group.partner_nlb) == 0 && length(module.partner) == 0
    error_message = "B off: no resources"
  }
  assert {
    condition = alltrue([
      output.partner_cluster == null, output.partner_service == null, output.partner_sg_id == null,
      output.partner_nlb_arn == null, output.partner_nlb_dns_name == null, output.partner_nlb_zone_id == null,
      output.partner_nlb_sg_id == null,
    ])
    error_message = "B off: every output null"
  }
}

run "b_on_builds_partner_with_closed_nlb_sg" {
  command = apply
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
  }

  assert {
    condition = alltrue([
      output.partner_cluster == "opslab-b-partner", output.partner_service == "opslab-b-partner",
      output.partner_sg_id != null, output.partner_nlb_arn != null, output.partner_nlb_dns_name != null,
      output.partner_nlb_zone_id != null, output.partner_nlb_sg_id != null,
    ])
    error_message = "B on: contract outputs set, names contain -b-"
  }
  assert {
    condition     = aws_lb.partner[0].internal && aws_lb.partner[0].load_balancer_type == "network" && aws_lb_listener.partner[0].port == 80
    error_message = "internal NLB on port 80"
  }
  assert {
    condition     = strcontains(aws_security_group.partner_nlb[0].name, "-b-") && strcontains(aws_lb.partner[0].name, "-b-")
    error_message = "B names contain -b- (the teardown and the checks find account B resources by it)"
  }
  assert {
    condition     = strcontains(module.partner[0].task_family, "-b-")
    error_message = "task family carries -b-"
  }
}

run "probe_cidrs_reach_the_module_and_wide_ranges_are_refused" {
  command = apply
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
    probe_cidrs      = ["203.0.113.7/32"]
  }

  assert {
    condition     = module.partner[0].probe_rule_count == 1
    error_message = "one probe rule per CIDR"
  }
}

run "wide_probe_range_refused" {
  command = plan
  variables {
    probe_cidrs = ["0.0.0.0/0"]
  }
  expect_failures = [var.probe_cidrs]
}

run "no_image_tag_stops_with_the_message" {
  command = plan
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
    image_tag        = ""
    image_tag_file   = "no-such-file"
  }
  expect_failures = [aws_security_group.partner_nlb]
}

run "b_flag_needs_profile_and_distinct_account" {
  command = plan
  variables {
    enable_account_b = true
    account_b_id     = "111111111111"
  }
  expect_failures = [var.profile_b, var.account_b_id]
}
