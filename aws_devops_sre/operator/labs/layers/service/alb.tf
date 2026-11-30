locals {
  base = data.terraform_remote_state.base.outputs

  blue_green      = var.deployment_strategy == "BLUE_GREEN"
  https           = var.cert_arn != ""
  origin_port     = local.https ? 443 : 80 # the ONE port opened to the CloudFront list
  alb_name        = "${var.name_prefix}-alb"
  cluster_name    = var.name_prefix
  service_name    = "${var.name_prefix}-app"
  alb_subnets     = var.alb_internal ? local.base.private_subnet_ids : local.base.public_subnet_ids
  test_cidrs      = var.alb_internal ? [local.base.vpc_a_cidr] : var.allow_cidrs
  public_ports    = local.https ? [80, 443] : [80]
  public_rule_map = { for p in setproduct(var.allow_cidrs, local.public_ports) : "${p[0]}-${p[1]}" => { cidr = p[0], port = p[1] } }
}

# CloudFront origin-facing managed prefix list: it weighs 55 rules in the SG
# quota (default 60), so only one port may use it. Never hard-code the id.
data "aws_ec2_managed_prefix_list" "cloudfront" {
  count = var.ingress_mode == "public" ? 0 : 1
  name  = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-alb"
  description = "ALB ingress by ingress_mode; egress only to the task SG"
  vpc_id      = local.base.vpc_a_id
  tags        = { Name = "${var.name_prefix}-alb" }
}

resource "aws_vpc_security_group_ingress_rule" "public" {
  for_each          = var.ingress_mode == "public" ? local.public_rule_map : {}
  security_group_id = aws_security_group.alb.id
  ip_protocol       = "tcp"
  from_port         = each.value.port
  to_port           = each.value.port
  cidr_ipv4         = each.value.cidr
  description       = "allow_cidrs ${each.value.port}"
}

resource "aws_vpc_security_group_ingress_rule" "cloudfront" {
  count             = var.ingress_mode == "public" ? 0 : 1
  security_group_id = aws_security_group.alb.id
  ip_protocol       = "tcp"
  from_port         = local.origin_port
  to_port           = local.origin_port
  prefix_list_id    = data.aws_ec2_managed_prefix_list.cloudfront[0].id
  description       = "CloudFront origin-facing prefix list, one port only"
}

# Test listener (blue/green): allow_cidrs, or the VPC CIDR when the ALB is internal.
resource "aws_vpc_security_group_ingress_rule" "test" {
  for_each          = local.blue_green ? toset(local.test_cidrs) : toset([])
  security_group_id = aws_security_group.alb.id
  ip_protocol       = "tcp"
  from_port         = 9001
  to_port           = 9001
  cidr_ipv4         = each.value
  description       = "blue/green test listener"
}

resource "aws_vpc_security_group_egress_rule" "to_tasks" {
  security_group_id            = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
  referenced_security_group_id = module.app.task_sg_id
  description                  = "ALB to tasks"
}

# --- Access logs ---------------------------------------------------------------
# Name is unique per account and Region. Delivery uses the current service
# principal (not the legacy per-Region ELB account); SSE-S3 only; same Region.

resource "aws_s3_bucket" "logs" {
  bucket        = "${var.name_prefix}-alb-logs-${var.account_a_id}-${var.region}"
  force_destroy = true
  tags          = { Name = "${var.name_prefix}-alb-logs" }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id
  rule {
    id     = "expire-1-day"
    status = "Enabled"
    filter {}
    expiration {
      days = 1
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_policy" "logs" {
  bucket     = aws_s3_bucket.logs.id
  depends_on = [aws_s3_bucket_public_access_block.logs]
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AlbLogDelivery"
      Effect    = "Allow"
      Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "arn:aws:s3:::${aws_s3_bucket.logs.id}/alb/AWSLogs/${var.account_a_id}/*"
      Condition = {
        ArnLike = {
          "aws:SourceArn" = "arn:aws:elasticloadbalancing:${var.region}:${var.account_a_id}:loadbalancer/app/${local.alb_name}/*"
        }
      }
    }]
  })
}

# the diag role may read this bucket's log prefix (and only that).
resource "aws_iam_role_policy" "diag_logs" {
  name = "${var.name_prefix}-alb-logs-read"
  role = element(split("/", local.base.diag_role_arn_a), length(split("/", local.base.diag_role_arn_a)) - 1)
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.logs.arn}/alb/*"
      },
      {
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = aws_s3_bucket.logs.arn
        Condition = { StringLike = { "s3:prefix" = ["alb/*"] } }
      },
    ]
  })
}

# --- Load balancer -------------------------------------------------------------
# CHANGES THAT REPLACE THE ALB (new DNS name, new ARN; listeners and rules are
# recreated, the CloudFront origin must be repointed):
#   - alb_internal (true <-> false): the scheme cannot be changed in place.
#     CloudFormation lists Scheme as "Update requires: Replacement", and the
#     6.74.0 plan shows `internal ... # forces replacement`.
#     The service is also updated (new production rule ARN).
#   - name (name_prefix), load_balancer_type.
# In-place: subnets (which also move with alb_internal), security groups,
# idle_timeout, access_logs, deletion protection.

resource "aws_lb" "main" {
  name               = local.alb_name
  internal           = var.alb_internal
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = local.alb_subnets
  idle_timeout       = 60

  access_logs {
    bucket  = aws_s3_bucket.logs.id
    prefix  = "alb"
    enabled = true
  }

  depends_on = [aws_s3_bucket_policy.logs]

  lifecycle {
    precondition {
      condition     = !(var.ingress_mode == "public" && var.alb_internal)
      error_message = "ingress_mode = public needs alb_internal = false: an internal ALB is not reachable from allow_cidrs on the internet."
    }
    precondition {
      condition     = !(var.ingress_mode == "vpc_origin" && !var.alb_internal)
      error_message = "ingress_mode = vpc_origin needs alb_internal = true (CloudFront VPC origins reach private ALBs only)."
    }
    precondition {
      condition     = !(var.ingress_mode == "cloudfront_prefix_list" && var.alb_internal)
      error_message = "ingress_mode = cloudfront_prefix_list needs a public ALB (alb_internal = false); use vpc_origin for an internal ALB."
    }
  }
}

# Two target groups for blue/green; ROLLING only ever registers tasks in blue.
# Health-check numbers are explicit because provider and AWS defaults differ.
# A name change replaces the target group.
resource "aws_lb_target_group" "blue" {
  name                 = "${var.name_prefix}-blue"
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = local.base.vpc_a_id
  deregistration_delay = tostring(var.dereg_delay)

  health_check {
    path                = var.health_path
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_target_group" "green" {
  name                 = "${var.name_prefix}-green"
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = local.base.vpc_a_id
  deregistration_delay = tostring(var.dereg_delay)

  health_check {
    path                = var.health_path
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

# Main listener: HTTPS 443 with cert_arn, else HTTP 80. Default action is a 404;
# traffic reaches the targets only through the production rule.
resource "aws_lb_listener" "main" {
  load_balancer_arn = aws_lb.main.arn
  port              = local.https ? 443 : 80
  protocol          = local.https ? "HTTPS" : "HTTP"
  ssl_policy        = local.https ? "ELBSecurityPolicy-TLS13-1-2-2021-06" : null
  certificate_arn   = local.https ? var.cert_arn : null

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "no rule matched"
      status_code  = "404"
    }
  }
}

# With a certificate and a public ALB, port 80 redirects to 443.
resource "aws_lb_listener" "redirect" {
  count             = local.https && var.ingress_mode == "public" ? 1 : 0
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"
  depends_on        = [aws_lb_listener.main] # main moves 80 -> 443 first

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

# Production rule: forward with BOTH target groups (blue 100, green 0), as
# blue/green requires. ECS rewrites the weights during a deployment, so the
# action is ignored for drift (research brief 03).
resource "aws_lb_listener_rule" "prod" {
  listener_arn = aws_lb_listener.main.arn
  priority     = 100

  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.blue.arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.green.arn
        weight = 0
      }
    }
  }

  condition {
    path_pattern {
      values = ["/*"]
    }
  }

  lifecycle {
    ignore_changes = [action]
  }
}

# Test listener 9001 (blue/green only): reachable from allow_cidrs only
# (VPC CIDR when internal), forwards to the alternate (green) target group.
resource "aws_lb_listener" "test" {
  count             = local.blue_green ? 1 : 0
  load_balancer_arn = aws_lb.main.arn
  port              = 9001
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "no rule matched"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "test" {
  count        = local.blue_green ? 1 : 0
  listener_arn = aws_lb_listener.test[0].arn
  priority     = 100

  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.green.arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.blue.arn
        weight = 0
      }
    }
  }

  condition {
    path_pattern {
      values = ["/*"]
    }
  }

  lifecycle {
    ignore_changes = [action] # ECS also rewrites this one (research brief 03: check)
  }
}
