# Offline proof of the service layer contract. No AWS calls.
# Run: terraform init -backend=false && terraform test

# Mocks need syntactically valid ARNs where the provider validates them.
mock_provider "aws" {
  mock_resource "aws_lb" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
      arn_suffix = "app/opslab-alb/0123456789abcdef"
      dns_name   = "opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
    }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_lb_listener_rule" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener-rule/app/opslab-alb/0123456789abcdef/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:targetgroup/opslab-tg/0123456789abcdef"
      arn_suffix = "targetgroup/opslab-tg/0123456789abcdef"
    }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::opslab-alb-logs" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:ap-southeast-1:111111111111:task-definition/opslab-app:1" }
  }
  mock_resource "aws_appautoscaling_policy" {
    defaults = { arn = "arn:aws:autoscaling:ap-southeast-1:111111111111:scalingPolicy:00000000-0000-0000-0000-000000000000:resource/ecs/service/opslab/opslab-app:policyName/p" }
  }
}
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
      vpc_a_id                      = "vpc-aaaa"
      vpc_a_cidr                    = "10.60.0.0/16"
      public_subnet_ids             = ["subnet-pub0", "subnet-pub1"]
      private_subnet_ids            = ["subnet-prv0", "subnet-prv1"]
      ecr_repo_url                  = "111111111111.dkr.ecr.ap-southeast-1.amazonaws.com/opslab/app"
      diag_role_arn_a               = "arn:aws:iam::111111111111:role/opslab-diag"
      ecs_execution_role_arn_a      = "arn:aws:iam::111111111111:role/opslab-ecs-execution"
      ecs_task_role_arn_a           = "arn:aws:iam::111111111111:role/opslab-ecs-task"
      ecs_infrastructure_role_arn_a = "arn:aws:iam::111111111111:role/opslab-ecs-infrastructure"
      vpc_b_id                      = "vpc-bbbb"
      subnets_b                     = ["subnet-b0", "subnet-b1"]
      ecs_execution_role_arn_b      = "arn:aws:iam::222222222222:role/opslab-b-ecs-execution"
      ecs_task_role_arn_b           = "arn:aws:iam::222222222222:role/opslab-b-ecs-task"
    }
  }
}

variables {
  profile_a    = "x"
  account_a_id = "111111111111"
  image_tag    = "v1"
  allow_cidrs  = ["203.0.113.7/32"]
}

run "defaults_rolling_no_scaling_no_b" {
  command = apply

  assert {
    condition = alltrue([
      output.alb_arn != null, output.alb_dns_name != null, output.alb_sg_id != null,
      output.listener_arn != null, output.prod_rule_arn != null,
      output.tg_blue_arn != null, output.tg_green_arn != null,
      output.cluster_name == "opslab", output.service_name == "opslab-app",
      output.task_family == "opslab-app", output.task_sg_id != null,
      output.app_log_group == "/opslab/app", output.alb_logs_bucket != null,
    ])
    error_message = "A-side contract outputs must exist"
  }
  assert {
    condition     = output.test_rule_arn == null && output.scalable_resource_id == null
    error_message = "test rule and scalable target are absent for ROLLING with no scaling"
  }
  assert {
    condition     = output.partner_cluster == null && output.partner_service == null && output.partner_sg_id == null
    error_message = "partner outputs must be null with B off"
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.public) == 1 && length(aws_vpc_security_group_ingress_rule.cloudfront) == 0 && length(aws_vpc_security_group_ingress_rule.test) == 0
    error_message = "public mode: one allow_cidrs rule on 80, no prefix list, no test rule"
  }
  assert {
    condition     = aws_lb.main.internal == false && aws_lb_listener.main.port == 80 && length(aws_lb_listener.redirect) == 0 && length(aws_lb_listener.test) == 0
    error_message = "public HTTP ALB with a single listener"
  }
  assert {
    condition     = aws_s3_bucket.logs.force_destroy && aws_s3_bucket_lifecycle_configuration.logs.rule[0].expiration[0].days == 1
    error_message = "log bucket needs force_destroy and 1-day expiry"
  }
  assert {
    condition     = strcontains(aws_s3_bucket_policy.logs.policy, "logdelivery.elasticloadbalancing.amazonaws.com") && strcontains(aws_s3_bucket_policy.logs.policy, "AWSLogs/111111111111/")
    error_message = "bucket policy must use the log-delivery principal and the account path"
  }
  assert {
    condition     = aws_iam_role_policy.diag_logs.role == "opslab-diag" && jsondecode(aws_iam_role_policy.diag_logs.policy).Statement[0].Action == "s3:GetObject"
    error_message = "diag role gets S3 read on the log prefix"
  }
}

run "app_environment" {
  command = apply
  variables {
    image_tag         = "v7"
    app_keepalive     = 90
    drain_seconds     = 10
    app_port_override = 9090
  }

  assert {
    condition     = strcontains(module.app.task_family, "opslab")
    error_message = "module output sanity"
  }
  assert {
    condition = alltrue([
      local.app_env.PORT == "9090", local.app_env.VERSION == "v7",
      local.app_env.KEEPALIVE_SECONDS == "90", local.app_env.DRAIN_SECONDS == "10",
      local.app_env.TARGETS == "partner=http://partner.opslab.internal,team=http://team.opslab.internal,overlap=http://overlap.opslab.internal,self=http://127.0.0.1:9090/healthz",
      local.partner_env.TARGETS == "partner=http://partner.opslab.internal,team=http://team.opslab.internal,overlap=http://overlap.opslab.internal,self=http://127.0.0.1:8080/healthz",
    ])
    error_message = "app env wiring"
  }
  assert {
    condition     = aws_lb_target_group.blue.port == 8080 && aws_lb_target_group.blue.health_check[0].port == "traffic-port"
    error_message = "app_port_override must not move the target group"
  }
}

run "rolling_scaling_cpu" {
  command = apply
  variables {
    scaling_mode = "cpu"
  }
  assert {
    condition     = output.scalable_resource_id == "service/opslab/opslab-app" && length(aws_appautoscaling_policy.cpu) == 1 && length(aws_appautoscaling_policy.cpu_highres) == 0
    error_message = "cpu creates only the standard policy"
  }
}

run "rolling_scaling_cpu_highres" {
  command = apply
  variables {
    scaling_mode = "cpu_highres"
  }
  assert {
    condition     = length(aws_appautoscaling_policy.cpu_highres) == 1 && length(aws_appautoscaling_policy.cpu) == 0
    error_message = "cpu_highres creates only the HighResolution policy"
  }
}

run "rolling_scaling_requests" {
  command = apply
  variables {
    scaling_mode = "requests"
  }
  assert {
    condition     = length(aws_appautoscaling_policy.requests) == 1
    error_message = "requests is legal with ROLLING"
  }
}

run "rolling_scaling_step" {
  command = apply
  variables {
    scaling_mode = "step"
  }
  assert {
    condition     = length(aws_appautoscaling_policy.step_out) == 1 && length(aws_appautoscaling_policy.step_in) == 1 && length(aws_cloudwatch_metric_alarm.step_high) == 1
    error_message = "step creates out/in policies and alarms"
  }
}

run "blue_green_none" {
  command = apply
  variables {
    deployment_strategy = "BLUE_GREEN"
  }
  assert {
    condition     = output.test_rule_arn != null && length(aws_lb_listener.test) == 1 && aws_lb_listener.test[0].port == 9001
    error_message = "BLUE_GREEN adds the test listener on 9001 and its rule"
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.test) == 1
    error_message = "test listener SG rule from allow_cidrs"
  }
}

run "blue_green_cpu" {
  command = apply
  variables {
    deployment_strategy = "BLUE_GREEN"
    scaling_mode        = "cpu"
  }
  assert {
    condition     = length(aws_appautoscaling_policy.cpu) == 1
    error_message = "cpu is legal with BLUE_GREEN"
  }
}

run "blue_green_cpu_highres" {
  command = apply
  variables {
    deployment_strategy = "BLUE_GREEN"
    scaling_mode        = "cpu_highres"
  }
  assert {
    condition     = length(aws_appautoscaling_policy.cpu_highres) == 1
    error_message = "cpu_highres is legal with BLUE_GREEN"
  }
}

run "blue_green_step" {
  command = apply
  variables {
    deployment_strategy = "BLUE_GREEN"
    scaling_mode        = "step"
  }
  assert {
    condition     = length(aws_appautoscaling_policy.step_out) == 1
    error_message = "step is legal with BLUE_GREEN"
  }
}

run "blue_green_requests_is_illegal" {
  command = plan
  variables {
    deployment_strategy = "BLUE_GREEN"
    scaling_mode        = "requests"
  }
  expect_failures = [aws_appautoscaling_policy.requests]
}

run "partner_on" {
  command = apply
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
  }
  assert {
    condition = alltrue([
      output.partner_cluster == "opslab-b-partner", output.partner_service == "opslab-b-partner",
      output.partner_sg_id != null, strcontains(output.partner_cluster, "-b-"),
    ])
    error_message = "partner outputs exist and carry -b- in the name"
  }
  assert {
    condition     = length(module.partner) == 1
    error_message = "partner module expected"
  }
}

run "partner_off_explicit" {
  command = apply
  variables {
    enable_account_b = false
  }
  assert {
    condition     = length(module.partner) == 0 && output.partner_sg_id == null
    error_message = "no partner module when B is off"
  }
}

run "probe_on_in_a_and_b" {
  command = apply
  variables {
    enable_probe     = true
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
  }
  assert {
    condition     = module.app.probe_rule_count == 1 && module.partner[0].probe_rule_count == 1
    error_message = "enable_probe opens allow_cidrs to the tasks in A and B"
  }
}

run "probe_off_by_default" {
  command = apply
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
  }
  assert {
    condition     = module.app.probe_rule_count == 0 && module.partner[0].probe_rule_count == 0
    error_message = "no probe rules unless enable_probe"
  }
}

run "ingress_cloudfront_prefix_list" {
  command = apply
  variables {
    ingress_mode = "cloudfront_prefix_list"
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.cloudfront) == 1 && aws_vpc_security_group_ingress_rule.cloudfront[0].from_port == 80 && aws_vpc_security_group_ingress_rule.cloudfront[0].to_port == 80 && length(aws_vpc_security_group_ingress_rule.public) == 0
    error_message = "prefix list on exactly port 80 without a cert, no cidr rules"
  }
}

run "ingress_cloudfront_prefix_list_with_cert" {
  command = apply
  variables {
    ingress_mode = "cloudfront_prefix_list"
    cert_arn     = "arn:aws:acm:ap-southeast-1:111111111111:certificate/00000000-0000-0000-0000-000000000000"
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.cloudfront) == 1 && aws_vpc_security_group_ingress_rule.cloudfront[0].from_port == 443 && aws_vpc_security_group_ingress_rule.cloudfront[0].to_port == 443
    error_message = "prefix list on exactly port 443 with a cert"
  }
  assert {
    condition     = aws_lb_listener.main.port == 443 && aws_lb_listener.main.protocol == "HTTPS" && length(aws_lb_listener.redirect) == 0
    error_message = "HTTPS listener, no redirect listener in prefix-list mode"
  }
}

run "ingress_vpc_origin_internal" {
  command = apply
  variables {
    ingress_mode = "vpc_origin"
    alb_internal = true
  }
  assert {
    condition     = aws_lb.main.internal == true && length(aws_vpc_security_group_ingress_rule.cloudfront) == 1 && aws_vpc_security_group_ingress_rule.cloudfront[0].from_port == 80
    error_message = "vpc_origin: internal ALB, prefix list on 80"
  }
}

run "internal_blue_green_test_listener_uses_vpc_cidr" {
  command = apply
  variables {
    ingress_mode        = "vpc_origin"
    alb_internal        = true
    deployment_strategy = "BLUE_GREEN"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.test["10.60.0.0/16"].from_port == 9001
    error_message = "internal ALB test listener opens to the VPC CIDR, not allow_cidrs"
  }
}

run "public_with_cert" {
  command = apply
  variables {
    cert_arn = "arn:aws:acm:ap-southeast-1:111111111111:certificate/00000000-0000-0000-0000-000000000000"
  }
  assert {
    condition     = aws_lb_listener.main.port == 443 && length(aws_lb_listener.redirect) == 1 && length(aws_vpc_security_group_ingress_rule.public) == 2
    error_message = "HTTPS listener, 80 redirect, allow_cidrs on 80 and 443"
  }
}

run "public_and_internal_is_illegal" {
  command = plan
  variables {
    ingress_mode = "public"
    alb_internal = true
  }
  expect_failures = [aws_lb.main]
}

run "vpc_origin_needs_internal" {
  command = plan
  variables {
    ingress_mode = "vpc_origin"
    alb_internal = false
  }
  expect_failures = [aws_lb.main]
}

run "prefix_list_needs_public_alb" {
  command = plan
  variables {
    ingress_mode = "cloudfront_prefix_list"
    alb_internal = true
  }
  expect_failures = [aws_lb.main]
}

run "rejects_open_world_cidr" {
  command = plan
  variables {
    allow_cidrs = ["0.0.0.0/0"]
  }
  expect_failures = [var.allow_cidrs]
}

run "rejects_bad_scaling_mode" {
  command = plan
  variables {
    scaling_mode = "magic"
  }
  expect_failures = [var.scaling_mode]
}

run "every_output_present_when_everything_is_on" {
  command = apply
  variables {
    enable_account_b    = true
    profile_b           = "y"
    account_b_id        = "222222222222"
    deployment_strategy = "BLUE_GREEN"
    scaling_mode        = "cpu"
  }
  assert {
    condition = alltrue([
      output.alb_arn != null, output.alb_dns_name != null, output.alb_sg_id != null,
      output.listener_arn != null, output.prod_rule_arn != null, output.test_rule_arn != null,
      output.tg_blue_arn != null, output.tg_green_arn != null,
      output.cluster_name != null, output.service_name != null, output.task_family != null,
      output.task_sg_id != null, output.app_log_group != null, output.alb_logs_bucket != null,
      output.scalable_resource_id != null,
      output.partner_cluster != null, output.partner_service != null, output.partner_sg_id != null,
    ])
    error_message = "all 18 contract outputs must be non-null with everything enabled"
  }
}

run "health_path_and_ready_defaults" {
  command = apply
  assert {
    condition     = aws_lb_target_group.blue.health_check[0].path == "/readyz" && aws_lb_target_group.green.health_check[0].path == "/readyz" && local.app_env.READY == "true"
    error_message = "health check defaults to /readyz and READY to true"
  }
}

run "health_path_and_ready_overridden" {
  command = apply
  variables {
    health_path = "/healthz"
    app_ready   = false
  }
  assert {
    condition     = aws_lb_target_group.blue.health_check[0].path == "/healthz" && local.app_env.READY == "false"
    error_message = "health_path and app_ready are exposed"
  }
}

run "advanced_configuration_sent_for_rolling" {
  command = apply
  assert {
    condition     = length(one(module.app.load_balancer).advanced_configuration) == 1 && one(module.app.load_balancer).advanced_configuration[0].test_listener_rule == null
    error_message = "ROLLING still sends advanced_configuration, with no test rule"
  }
  assert {
    condition     = module.app.circuit_breaker[0].enable == true && module.app.circuit_breaker[0].rollback == true
    error_message = "breaker on for ROLLING"
  }
  assert {
    condition     = module.app.keeps_old_revisions == true
    error_message = "skip_destroy must be true: a rollback needs the old task definition revision ACTIVE"
  }
}

run "advanced_configuration_sent_for_blue_green" {
  command = apply
  variables {
    deployment_strategy = "BLUE_GREEN"
  }
  assert {
    condition     = length(one(module.app.load_balancer).advanced_configuration) == 1 && one(module.app.load_balancer).advanced_configuration[0].test_listener_rule != null
    error_message = "BLUE_GREEN sends advanced_configuration with the test rule"
  }
  assert {
    condition     = module.app.circuit_breaker[0].enable == false
    error_message = "breaker off for BLUE_GREEN"
  }
}

run "partner_nlb_and_env" {
  command = apply
  variables {
    enable_account_b  = true
    profile_b         = "y"
    account_b_id      = "222222222222"
    app_port_override = 9090
    drain_seconds     = 5
    app_keepalive     = 99
    app_ready         = false
  }
  assert {
    condition = alltrue([
      output.partner_nlb_arn != null, output.partner_nlb_dns_name != null,
      output.partner_nlb_zone_id != null, output.partner_nlb_sg_id != null,
    ])
    error_message = "partner NLB outputs exist with B on"
  }
  assert {
    condition     = aws_lb.partner[0].load_balancer_type == "network" && aws_lb.partner[0].internal && length(aws_lb.partner[0].security_groups) == 1 && aws_lb.partner[0].enable_cross_zone_load_balancing == true
    error_message = "internal NLB with its own SG, cross-zone on by default"
  }
  assert {
    condition     = aws_lb_listener.partner[0].port == 80 && aws_lb_listener.partner[0].protocol == "TCP" && aws_lb_target_group.partner[0].port == 8080 && aws_lb_target_group.partner[0].target_type == "ip" && aws_lb_target_group.partner[0].health_check[0].path == "/readyz" && aws_lb_target_group.partner[0].health_check[0].port == "8080"
    error_message = "TCP 80 -> 8080 ip targets, HTTP /readyz on 8080"
  }
  assert {
    condition     = local.partner_env.PORT == "8080" && local.partner_env.DRAIN_SECONDS == "20" && local.partner_env.KEEPALIVE_SECONDS == "75" && local.partner_env.READY == "true"
    error_message = "partner env is independent of app overrides"
  }
  assert {
    condition     = strcontains("/opslab-b-partner", "-b-") && module.partner[0].log_group == "/opslab-b-partner" && strcontains(module.partner[0].log_group, "-b-")
    error_message = "partner log group name must contain -b-"
  }
  assert {
    condition     = length(aws_vpc_security_group_egress_rule.partner_nlb_to_tasks) == 1 && length(one(module.partner[0].load_balancer).advanced_configuration) == 0
    error_message = "NLB egress to tasks; partner sends no advanced_configuration"
  }
}

run "partner_cross_zone_variable" {
  command = apply
  variables {
    enable_account_b   = true
    profile_b          = "y"
    account_b_id       = "222222222222"
    partner_cross_zone = false
  }
  assert {
    condition     = aws_lb.partner[0].enable_cross_zone_load_balancing == false
    error_message = "partner_cross_zone is wired"
  }
}

run "partner_outputs_null_when_b_off" {
  command = apply
  assert {
    condition     = output.partner_nlb_arn == null && output.partner_nlb_dns_name == null && output.partner_nlb_zone_id == null && output.partner_nlb_sg_id == null
    error_message = "partner NLB outputs null with B off"
  }
}

run "b_enabled_with_base_b_keys_omitted_fails_with_precondition" {
  command = plan
  variables {
    enable_account_b = true
    profile_b        = "y"
    account_b_id     = "222222222222"
  }
  override_data {
    target = data.terraform_remote_state.base
    values = {
      outputs = {
        vpc_a_id                      = "vpc-aaaa"
        vpc_a_cidr                    = "10.60.0.0/16"
        public_subnet_ids             = ["subnet-pub0", "subnet-pub1"]
        private_subnet_ids            = ["subnet-prv0", "subnet-prv1"]
        ecr_repo_url                  = "111111111111.dkr.ecr.ap-southeast-1.amazonaws.com/opslab/app"
        diag_role_arn_a               = "arn:aws:iam::111111111111:role/opslab-diag"
        ecs_execution_role_arn_a      = "arn:aws:iam::111111111111:role/opslab-ecs-execution"
        ecs_task_role_arn_a           = "arn:aws:iam::111111111111:role/opslab-ecs-task"
        ecs_infrastructure_role_arn_a = "arn:aws:iam::111111111111:role/opslab-ecs-infrastructure"
        # B keys OMITTED, as Terraform stores a base applied with B off
      }
    }
  }
  expect_failures = [aws_security_group.partner_nlb]
}

run "redirect_listener_waits_for_main" {
  command = apply
  variables {
    cert_arn = "arn:aws:acm:ap-southeast-1:111111111111:certificate/00000000-0000-0000-0000-000000000000"
  }
  assert {
    condition     = length(aws_lb_listener.redirect) == 1
    error_message = "redirect listener present with cert (ordering is in depends_on)"
  }
}

run "rejects_wide_cidr" {
  command = plan
  variables {
    allow_cidrs = ["10.0.0.0/16"]
  }
  expect_failures = [var.allow_cidrs]
}

run "accepts_slash_24" {
  command = plan
  variables {
    allow_cidrs = ["203.0.113.0/24"]
  }
}

run "rejects_half_internet_pair" {
  command = plan
  variables {
    allow_cidrs = ["0.0.0.0/1", "128.0.0.0/1"]
  }
  expect_failures = [var.allow_cidrs]
}

run "rejects_stop_timeout_over_120" {
  command = plan
  variables {
    stop_timeout = 300
  }
  expect_failures = [var.stop_timeout]
}

run "rejects_fractional_bake" {
  command = plan
  variables {
    bake_minutes = 2.5
  }
  expect_failures = [var.bake_minutes]
}

run "rejects_bad_health_path" {
  command = plan
  variables {
    health_path = "readyz"
  }
  expect_failures = [var.health_path]
}

run "b_off_with_base_b_keys_omitted" {
  command = apply
  override_data {
    target = data.terraform_remote_state.base
    values = {
      outputs = {
        vpc_a_id                      = "vpc-aaaa"
        vpc_a_cidr                    = "10.60.0.0/16"
        public_subnet_ids             = ["subnet-pub0", "subnet-pub1"]
        private_subnet_ids            = ["subnet-prv0", "subnet-prv1"]
        ecr_repo_url                  = "111111111111.dkr.ecr.ap-southeast-1.amazonaws.com/opslab/app"
        diag_role_arn_a               = "arn:aws:iam::111111111111:role/opslab-diag"
        ecs_execution_role_arn_a      = "arn:aws:iam::111111111111:role/opslab-ecs-execution"
        ecs_task_role_arn_a           = "arn:aws:iam::111111111111:role/opslab-ecs-task"
        ecs_infrastructure_role_arn_a = "arn:aws:iam::111111111111:role/opslab-ecs-infrastructure"
      }
    }
  }
  assert {
    condition     = output.partner_cluster == null && output.partner_nlb_arn == null && output.alb_arn != null
    error_message = "B off must work when the base state has no B keys at all"
  }
}
