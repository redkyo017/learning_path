locals {
  image = "${local.base.ecr_repo_url}:${var.image_tag}"

  # Peer names come from xacct's private zones (<name>.<name_prefix>.internal);
  # this layer only builds the strings and never reads xacct state.
  targets = join(",", [for n in ["partner", "team", "overlap"] : "${n}=http://${n}.${var.name_prefix}.internal"])

  # `self` calls the app's own /healthz on localhost, so /call/self is a dependency that is healthy
  # on every day (the other names exist only once xacct creates their private zones).
  app_targets     = "${local.targets},self=http://127.0.0.1:${var.app_port_override}/healthz"
  partner_targets = "${local.targets},self=http://127.0.0.1:8080/healthz"

  app_env = {
    PORT              = tostring(var.app_port_override) # only the app moves; the ALB still checks 8080
    VERSION           = var.image_tag
    KEEPALIVE_SECONDS = tostring(var.app_keepalive)
    DRAIN_SECONDS     = tostring(var.drain_seconds)
    READY             = tostring(var.app_ready)
    TARGETS           = local.app_targets
  }

  # The partner gets its own env: no app_port_override, drain, keepalive or
  # readiness toggles, so Day 2 drills never touch account B.
  partner_env = {
    PORT              = "8080"
    VERSION           = var.image_tag
    KEEPALIVE_SECONDS = "75"
    DRAIN_SECONDS     = "20"
    READY             = "true"
    TARGETS           = local.partner_targets
  }
}

# Tasks run in the PUBLIC subnets with public IPs (image pull without NAT).
# Rolling deployments register in blue only; BLUE_GREEN adds green + the rules.
module "app" {
  source = "./modules/ecs_service"

  cluster_name       = local.cluster_name
  service_name       = local.service_name
  family             = "${var.name_prefix}-app"
  log_group_name     = "/${var.name_prefix}/app"
  task_sg_name       = "${var.name_prefix}-task"
  region             = var.region
  image              = local.image
  env                = local.app_env
  vpc_id             = local.base.vpc_a_id
  subnet_ids         = local.base.public_subnet_ids
  execution_role_arn = local.base.ecs_execution_role_arn_a
  task_role_arn      = local.base.ecs_task_role_arn_a

  desired_count = var.desired_count
  stop_timeout  = var.stop_timeout
  grace         = var.grace
  strategy      = var.deployment_strategy
  bake_minutes  = var.bake_minutes
  alarm_names   = [aws_cloudwatch_metric_alarm.target_5xx.alarm_name, aws_cloudwatch_metric_alarm.p95_latency.alarm_name]

  ingress_sg_ids = [aws_security_group.alb.id]
  probe_cidrs    = var.enable_probe ? var.allow_cidrs : []

  enable_lb                  = true
  target_group_arn           = aws_lb_target_group.blue.arn
  alternate_target_group_arn = aws_lb_target_group.green.arn
  production_rule_arn        = aws_lb_listener_rule.prod.arn
  test_rule_arn              = one(aws_lb_listener_rule.test[*].arn)
  infrastructure_role_arn    = local.base.ecs_infrastructure_role_arn_a

  # The target groups must be attached to the ALB before the service exists.
  depends_on = [aws_lb_listener_rule.prod, aws_lb_listener_rule.test]
}
