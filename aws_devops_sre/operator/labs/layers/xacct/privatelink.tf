# PrivateLink in both directions. One endpoint service per provider; the consumer
# never gets a route to the provider VPC, so CIDRs may even overlap.
#
#   A -> B: partner NLB (service layer, B) -> endpoint service (B) -> endpoint in A
#   B -> A: NLB in A with an ALB-type target group -> endpoint service (A) -> endpoint in B
#
# Both services: acceptance_required = true plus an explicit accepter resource,
# allowed principal = the consumer account root (never "*").
# https://docs.aws.amazon.com/vpc/latest/privatelink/configure-endpoint-service.html
#
# AZs: a consumer can place an endpoint only in AZs the service is enabled in.
# AZ names differ per account, so subnets are matched by AZ ID (main.tf).
# https://docs.aws.amazon.com/vpc/latest/privatelink/create-endpoint-service.html
#
# Private DNS is NOT used on the endpoints: friendly names come from the private
# zones in dns.tf (CNAME to the endpoint's regional DNS name).
#
# sg_mode does not apply here: no SG reference exists across PrivateLink, so the
# rules always use CIDRs. With "enforce inbound rules on PrivateLink traffic" on
# (the default for an NLB with an SG) the NLB sees the CLIENT's private IP; with it
# off it sees the endpoint ENI IP, which lies in the same consumer CIDR. One
# CIDR rule covers both.
# https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html

locals {
  pl = local.privlink ? 1 : 0
}

# =========================== A -> B =================================================

resource "aws_vpc_endpoint_service" "partner" {
  provider                   = aws.partner
  count                      = local.pl
  acceptance_required        = true
  network_load_balancer_arns = [local.nlb_arn]
  allowed_principals         = ["arn:aws:iam::${var.account_a_id}:root"]
  tags                       = { Name = "${var.name_prefix}-b-partner" }

  depends_on = [terraform_data.guard]
}

resource "aws_security_group" "ep_a" {
  count       = local.pl
  name        = "${var.name_prefix}-ep-partner"
  description = "Interface endpoint to the partner service: clients in A"
  vpc_id      = local.vpc_a_id
  tags        = { Name = "${var.name_prefix}-ep-partner" }
}

resource "aws_vpc_security_group_ingress_rule" "ep_a_from_a" {
  count             = local.pl
  security_group_id = aws_security_group.ep_a[0].id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = local.vpc_a_cidr
  description       = "clients in A to the partner endpoint"
}

resource "aws_vpc_endpoint" "partner" {
  count               = local.pl
  vpc_id              = local.vpc_a_id
  service_name        = aws_vpc_endpoint_service.partner[0].service_name
  vpc_endpoint_type   = "Interface"
  subnet_ids          = local.a_ep_subnets_pl
  security_group_ids  = [aws_security_group.ep_a[0].id]
  private_dns_enabled = false
  # auto_accept only works when endpoint and service share an account.
  tags = { Name = "${var.name_prefix}-partner" }
}

# B accepts the connection. Until then the endpoint is pendingAcceptance and
# calls time out.
resource "aws_vpc_endpoint_connection_accepter" "partner" {
  provider                = aws.partner
  count                   = local.pl
  vpc_endpoint_service_id = aws_vpc_endpoint_service.partner[0].id
  vpc_endpoint_id         = aws_vpc_endpoint.partner[0].id
}

# The A -> B rule on the partner NLB SG is shared with the routed options: see
# partner_nlb_from_a in routed.tf (one resource, so toggle swaps cannot collide).

# =========================== B -> A =================================================

resource "aws_security_group" "team_nlb" {
  count       = local.pl
  name        = "${var.name_prefix}-team-nlb"
  description = "NLB in front of the ALB for PrivateLink from B"
  vpc_id      = local.vpc_a_id
  tags        = { Name = "${var.name_prefix}-team-nlb" }
}

resource "aws_vpc_security_group_ingress_rule" "team_nlb_from_b" {
  count             = local.pl
  security_group_id = aws_security_group.team_nlb[0].id
  ip_protocol       = "tcp"
  from_port         = local.alb_port
  to_port           = local.alb_port
  cidr_ipv4         = local.vpc_b_cidr
  description       = "clients in B via PrivateLink"
}

# NLB health checks are subject to the NLB's OUTBOUND rules, so this egress also
# lets targets go healthy.
resource "aws_vpc_security_group_egress_rule" "team_nlb_to_alb" {
  count                        = local.pl
  security_group_id            = aws_security_group.team_nlb[0].id
  ip_protocol                  = "tcp"
  from_port                    = local.alb_port
  to_port                      = local.alb_port
  referenced_security_group_id = local.alb_sg_id
  description                  = "NLB to ALB (traffic and health checks)"
}

# The ALB admits the NLB SG on the target port; target port = health-check port here.
resource "aws_vpc_security_group_ingress_rule" "alb_from_team_nlb" {
  count                        = local.pl
  security_group_id            = local.alb_sg_id
  ip_protocol                  = "tcp"
  from_port                    = local.alb_port
  to_port                      = local.alb_port
  referenced_security_group_id = aws_security_group.team_nlb[0].id
  description                  = "team NLB to ALB"
}

# The SG is attached at creation: an NLB made without one can never get one later.
# Cross-zone stays off (ALB-type targets: one ALB node per AZ).
resource "aws_lb" "team" {
  count                            = local.pl
  name                             = "${var.name_prefix}-team"
  internal                         = true
  load_balancer_type               = "network"
  subnets                          = local.a_private
  security_groups                  = [aws_security_group.team_nlb[0].id]
  enable_cross_zone_load_balancing = false
}

# ALB-type target group: protocol TCP, port = the ALB listener port, same VPC and
# account as the ALB, TCP listener only (a TLS listener cannot forward to an ALB).
# The health check must be HTTP or HTTPS for this type (brief 08, conflict section).
# https://docs.aws.amazon.com/elasticloadbalancing/latest/network/application-load-balancer-target.html
resource "aws_lb_target_group" "team" {
  count       = local.pl
  name        = "${var.name_prefix}-team-alb"
  target_type = "alb"
  protocol    = "TCP"
  port        = local.alb_port
  vpc_id      = local.vpc_a_id

  health_check {
    protocol = "HTTP"
    path     = var.health_path
    port     = "traffic-port"
    matcher  = "200-399"
  }
}

resource "aws_lb_target_group_attachment" "team" {
  count            = local.pl
  target_group_arn = aws_lb_target_group.team[0].arn
  target_id        = local.alb_arn
  port             = local.alb_port
}

resource "aws_lb_listener" "team" {
  count             = local.pl
  load_balancer_arn = aws_lb.team[0].arn
  port              = local.alb_port
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.team[0].arn
  }

  # The ALB cannot be deleted while it is registered in this target group.
  depends_on = [aws_lb_target_group_attachment.team]
}

resource "aws_vpc_endpoint_service" "team" {
  count                      = local.pl
  acceptance_required        = true
  network_load_balancer_arns = [aws_lb.team[0].arn]
  allowed_principals         = ["arn:aws:iam::${var.account_b_id}:root"]
  tags                       = { Name = "${var.name_prefix}-team" }

  depends_on = [aws_lb_listener.team]
}

resource "aws_security_group" "ep_b" {
  provider    = aws.partner
  count       = local.pl
  name        = "${var.name_prefix}-b-ep-team"
  description = "Interface endpoint to the team service: clients in B"
  vpc_id      = local.vpc_b_id
  tags        = { Name = "${var.name_prefix}-b-ep-team" }
}

resource "aws_vpc_security_group_ingress_rule" "ep_b_from_b" {
  provider          = aws.partner
  count             = local.pl
  security_group_id = aws_security_group.ep_b[0].id
  ip_protocol       = "tcp"
  from_port         = local.alb_port
  to_port           = local.alb_port
  cidr_ipv4         = local.vpc_b_cidr
  description       = "clients in B to the team endpoint"
}

resource "aws_vpc_endpoint" "team" {
  provider            = aws.partner
  count               = local.pl
  vpc_id              = local.vpc_b_id
  service_name        = aws_vpc_endpoint_service.team[0].service_name
  vpc_endpoint_type   = "Interface"
  subnet_ids          = local.b_ep_subnets_pl
  security_group_ids  = [aws_security_group.ep_b[0].id]
  private_dns_enabled = false
  tags                = { Name = "${var.name_prefix}-b-team" }
}

# A accepts B's connection.
resource "aws_vpc_endpoint_connection_accepter" "team" {
  count                   = local.pl
  vpc_endpoint_service_id = aws_vpc_endpoint_service.team[0].id
  vpc_endpoint_id         = aws_vpc_endpoint.team[0].id
}
