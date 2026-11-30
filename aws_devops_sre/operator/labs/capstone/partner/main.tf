# The partner side of the Day 9 capstone: the small service in account B behind an internal NLB, applied with
# ./up.sh day9 BEFORE the clock starts. It reuses the module the service layer uses. Every resource is on the
# aws.partner provider and every name contains "-b-".
# The NLB security group has NO ingress here: the cross-account connection you build opens it.

locals {
  b_vpc_id   = try(data.terraform_remote_state.base.outputs.vpc_b_id, null)
  b_subnets  = try(data.terraform_remote_state.base.outputs.subnets_b, null)
  b_exec_arn = try(data.terraform_remote_state.base.outputs.ecs_execution_role_arn_b, null)
  b_task_arn = try(data.terraform_remote_state.base.outputs.ecs_task_role_arn_b, null)
  ecr_url    = try(data.terraform_remote_state.base.outputs.ecr_repo_url, null)

  tag     = var.image_tag != "" ? var.image_tag : try(trimspace(split("\n", file("${path.module}/${var.image_tag_file}"))[0]), "")
  image   = "${local.ecr_url}:${local.tag}"
  b_on    = var.enable_account_b ? 1 : 0
  b_ready = local.b_vpc_id != null && local.b_subnets != null && local.b_exec_arn != null && local.b_task_arn != null && local.ecr_url != null && local.tag != ""
  b_run   = var.enable_account_b && local.b_ready ? 1 : 0

  targets = join(",", [for n in ["partner", "team", "overlap"] : "${n}=http://${n}.${var.name_prefix}.internal"])

  partner_env = {
    PORT              = "8080"
    VERSION           = local.tag
    KEEPALIVE_SECONDS = "75"
    DRAIN_SECONDS     = "20"
    READY             = "true"
    TARGETS           = "${local.targets},self=http://127.0.0.1:8080/healthz"
  }
}

resource "aws_security_group" "partner_nlb" {
  provider    = aws.partner
  count       = local.b_on
  name        = "${var.name_prefix}-b-partner-nlb"
  description = "Partner NLB: ingress is added by the cross-account connection; egress to tasks only"
  vpc_id      = local.b_vpc_id
  tags        = { Name = "${var.name_prefix}-b-partner-nlb" }

  lifecycle {
    precondition {
      condition     = local.b_ready
      error_message = "enable_account_b = true but base has no account B outputs, no ECR URL, or there is no image tag. Apply base with enable_account_b = true, run build-push.sh, then retry."
    }
  }
}

resource "aws_vpc_security_group_egress_rule" "partner_nlb_to_tasks" {
  provider                     = aws.partner
  count                        = local.b_run
  security_group_id            = aws_security_group.partner_nlb[0].id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
  referenced_security_group_id = module.partner[0].task_sg_id
  description                  = "NLB to partner tasks (traffic and health checks)"
}

resource "aws_lb" "partner" {
  provider                         = aws.partner
  count                            = local.b_run
  name                             = "${var.name_prefix}-b-partner"
  internal                         = true
  load_balancer_type               = "network"
  subnets                          = local.b_subnets
  security_groups                  = [aws_security_group.partner_nlb[0].id]
  enable_cross_zone_load_balancing = var.partner_cross_zone
}

resource "aws_lb_target_group" "partner" {
  provider             = aws.partner
  count                = local.b_run
  name                 = "${var.name_prefix}-b-partner"
  port                 = 8080
  protocol             = "TCP"
  target_type          = "ip"
  vpc_id               = local.b_vpc_id
  deregistration_delay = tostring(var.dereg_delay)

  health_check {
    protocol            = "HTTP"
    path                = "/readyz"
    port                = "8080"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "partner" {
  provider          = aws.partner
  count             = local.b_run
  load_balancer_arn = aws_lb.partner[0].arn
  port              = 80
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.partner[0].arn
  }
}

module "partner" {
  count  = local.b_run
  source = "../../layers/service/modules/ecs_service"
  providers = {
    aws = aws.partner
  }

  cluster_name       = "${var.name_prefix}-b-partner"
  service_name       = "${var.name_prefix}-b-partner"
  family             = "${var.name_prefix}-b-partner"
  log_group_name     = "/${var.name_prefix}-b-partner"
  task_sg_name       = "${var.name_prefix}-b-partner-task"
  region             = var.region
  image              = local.image
  env                = local.partner_env
  vpc_id             = local.b_vpc_id
  subnet_ids         = local.b_subnets
  execution_role_arn = local.b_exec_arn
  task_role_arn      = local.b_task_arn

  desired_count = 1
  stop_timeout  = var.stop_timeout
  grace         = var.grace

  ingress_sg_ids = [aws_security_group.partner_nlb[0].id]
  probe_cidrs    = var.probe_cidrs

  enable_lb        = true
  advanced_config  = false
  target_group_arn = aws_lb_target_group.partner[0].arn

  depends_on = [aws_lb_listener.partner]
}
