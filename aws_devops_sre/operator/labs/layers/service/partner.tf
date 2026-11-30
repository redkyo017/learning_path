# Partner service in account B: same module, fronted by an internal NLB.
# Tasks pull the image from account A's ECR (base grants B pull) with the same
# image_tag, which must already exist in ECR. Names contain "-b-".
# xacct owns every A -> B / B -> A ingress rule: the NLB SG has NO ingress here.

# Terraform does not store null root outputs, so the base layer's B
# outputs are ABSENT (not null) while B is off. try() turns absence into null.
locals {
  b_vpc_id   = try(local.base.vpc_b_id, null)
  b_subnets  = try(local.base.subnets_b, null)
  b_exec_arn = try(local.base.ecs_execution_role_arn_b, null)
  b_task_arn = try(local.base.ecs_task_role_arn_b, null)

  b_on    = var.enable_account_b ? 1 : 0
  b_ready = local.b_vpc_id != null && local.b_subnets != null && local.b_exec_arn != null && local.b_task_arn != null
  # Everything except the SG waits for base B outputs, so a learner who enabled
  # B here before applying base sees only the SG precondition message.
  b_run = var.enable_account_b && local.b_ready ? 1 : 0
}

resource "aws_security_group" "partner_nlb" {
  provider    = aws.partner
  count       = local.b_on
  name        = "${var.name_prefix}-b-partner-nlb"
  description = "Partner NLB: ingress rules are added by xacct; egress to tasks only"
  vpc_id      = local.b_vpc_id
  tags        = { Name = "${var.name_prefix}-b-partner-nlb" }

  lifecycle {
    precondition {
      condition     = local.b_ready
      error_message = "enable_account_b = true but the base layer has no account B outputs. Apply base with enable_account_b = true first."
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

# The SG is attached at creation: an NLB made without one cannot get one later.
# Cross-zone is on by default (partner_cross_zone); see the variable.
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
  source = "./modules/ecs_service"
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

  # Tasks admit only the NLB SG (plus the probe drill); never A's CIDR.
  ingress_sg_ids = [aws_security_group.partner_nlb[0].id]
  probe_cidrs    = var.enable_probe ? var.allow_cidrs : []

  enable_lb        = true
  advanced_config  = false
  target_group_arn = aws_lb_target_group.partner[0].arn

  # The service must wait for the listener, or ECS rejects the target group.
  depends_on = [aws_lb_listener.partner]
}
