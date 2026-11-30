# VPC Lattice RESOURCE path: A reaches a TCP service in the overlap VPC (B),
# which reuses A's CIDR and has NO route to A (do not add one: that is the point).
#
#   overlap tasks (ECS, B) <- internal NLB <- resource gateway (overlap VPC)
#   resource configuration (domain-name target = NLB DNS name)
#   -> RAM share B -> A (explicit accept) -> resource endpoint in A
#
# LATTICE SERVICE (enable_lattice_service) IS NOT IMPLEMENTED HERE. It needs a
# service network, service, listener, target group, VPC association with the
# Lattice prefix list in the SGs, a RAM share and acceptance. Several of those
# have open "check" items in brief 08 and cannot be proven offline, so it is a
# manual Day 8 stretch and the toggle fails a precondition (main.tf).
#
# Sources: https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-gateway.html
#          https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-configuration.html
#          https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-resource-gateways-implementation-patterns-and-use-cases/

locals {
  l = local.lattice_r ? 1 : 0

  overlap_env = {
    PORT              = "8080"
    VERSION           = var.image_tag
    KEEPALIVE_SECONDS = "75"
    DRAIN_SECONDS     = "20"
    READY             = "true"
    TARGETS           = ""
  }
}

# --- Overlap workload: same task module as the service layer, B roles --------------

resource "aws_security_group" "ov_nlb" {
  provider    = aws.partner
  count       = local.l
  name        = "${var.name_prefix}-b-overlap-nlb"
  description = "Overlap NLB: ingress from the resource gateway, egress to tasks"
  vpc_id      = local.ov_vpc_id
  tags        = { Name = "${var.name_prefix}-b-overlap-nlb" }

  depends_on = [terraform_data.guard]
}

resource "aws_security_group" "ov_gw" {
  provider    = aws.partner
  count       = local.l
  name        = "${var.name_prefix}-b-overlap-gw"
  description = "Resource gateway: outbound only (SGs on a gateway filter outbound)"
  vpc_id      = local.ov_vpc_id
  tags        = { Name = "${var.name_prefix}-b-overlap-gw" }
}

# Whether an SG reference works for Lattice ENIs is not stated in brief 08
# (check), so both rules use the overlap VPC CIDR.
resource "aws_vpc_security_group_egress_rule" "ov_gw_to_nlb" {
  provider          = aws.partner
  count             = local.l
  security_group_id = aws_security_group.ov_gw[0].id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = local.ov_cidr
  description       = "gateway to the overlap NLB"
}

resource "aws_vpc_security_group_ingress_rule" "ov_nlb_from_gw" {
  provider          = aws.partner
  count             = local.l
  security_group_id = aws_security_group.ov_nlb[0].id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = local.ov_cidr
  description       = "resource gateway ENIs (overlap VPC) to the NLB"
}

resource "aws_vpc_security_group_egress_rule" "ov_nlb_to_tasks" {
  provider                     = aws.partner
  count                        = local.l
  security_group_id            = aws_security_group.ov_nlb[0].id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
  referenced_security_group_id = module.overlap[0].task_sg_id
  description                  = "NLB to overlap tasks (traffic and health checks)"
}

resource "aws_lb" "overlap" {
  provider                         = aws.partner
  count                            = local.l
  name                             = "${var.name_prefix}-b-overlap"
  internal                         = true
  load_balancer_type               = "network"
  subnets                          = local.ov_subnets
  security_groups                  = [aws_security_group.ov_nlb[0].id]
  enable_cross_zone_load_balancing = true # one task: keep both NLB nodes useful
}

resource "aws_lb_target_group" "overlap" {
  provider             = aws.partner
  count                = local.l
  name                 = "${var.name_prefix}-b-overlap"
  port                 = 8080
  protocol             = "TCP"
  target_type          = "ip"
  vpc_id               = local.ov_vpc_id
  deregistration_delay = "30"

  health_check {
    protocol            = "HTTP"
    path                = var.health_path
    port                = "8080"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "overlap" {
  provider          = aws.partner
  count             = local.l
  load_balancer_arn = aws_lb.overlap[0].arn
  port              = 80
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.overlap[0].arn
  }
}

module "overlap" {
  count  = local.l
  source = "../service/modules/ecs_service"
  providers = {
    aws = aws.partner
  }

  cluster_name       = "${var.name_prefix}-b-overlap"
  service_name       = "${var.name_prefix}-b-overlap"
  family             = "${var.name_prefix}-b-overlap"
  log_group_name     = "/${var.name_prefix}-b-overlap"
  task_sg_name       = "${var.name_prefix}-b-overlap-task"
  region             = var.region
  image              = "${local.ecr_url}:${var.image_tag}"
  env                = local.overlap_env
  vpc_id             = local.ov_vpc_id
  subnet_ids         = local.ov_subnets
  execution_role_arn = local.exec_b
  task_role_arn      = local.task_b

  desired_count = 1

  # Tasks admit only the NLB SG.
  ingress_sg_ids = [aws_security_group.ov_nlb[0].id]

  enable_lb        = true
  advanced_config  = false
  target_group_arn = aws_lb_target_group.overlap[0].arn

  depends_on = [aws_lb_listener.overlap]
}

# --- Resource gateway + configuration (B, overlap VPC) -----------------------------

resource "aws_vpclattice_resource_gateway" "overlap" {
  provider           = aws.partner
  count              = local.l
  name               = "${var.name_prefix}-b-overlap"
  vpc_id             = local.ov_vpc_id
  subnet_ids         = local.ov_subnets
  security_group_ids = [aws_security_group.ov_gw[0].id]
  ip_address_type    = "IPV4"

  # PUBLIC resolves an internal NLB name (internal LB names resolve publicly to
  # private IPs). The user guide says the setting can be changed later, in a request of its own:
  # https://docs.aws.amazon.com/vpc-lattice/latest/ug/update-resource-gateway.html
  # Whether provider 6.74.0 does that in place was not checked, so read the plan before changing it.
  resource_config_dns_resolution = "PUBLIC"
}

# Domain-name target on the NLB's DNS name. The user guide's example uses a load balancer name
# (my-alb-....elb.amazonaws.com) but does not say it is internal; the lab proves it for an internal NLB.
# https://docs.aws.amazon.com/vpc-lattice/latest/ug/create-resource-configuration.html
resource "aws_vpclattice_resource_configuration" "overlap" {
  provider                    = aws.partner
  count                       = local.l
  name                        = "${var.name_prefix}-b-overlap"
  type                        = "SINGLE"
  protocol                    = "TCP"
  port_ranges                 = ["80"]
  resource_gateway_identifier = aws_vpclattice_resource_gateway.overlap[0].id

  # Stops the owner's resource being shared onward through a service network.
  allow_association_to_shareable_service_network = false

  resource_configuration_definition {
    dns_resource {
      domain_name     = aws_lb.overlap[0].dns_name
      ip_address_type = "IPV4"
    }
  }
}

# --- RAM B -> A, explicit accept ------------------------------------------------------
# VPC Lattice types are NOT on RAM's 7-day invitation list, so a non-org
# invitation lives 12 HOURS; after that the principal is disassociated and the
# invitation cannot be accepted (re-share). One apply does both steps within
# seconds; the window matters only if you split them by hand.
# https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html
# Whether RAM takes this ARN type through Terraform: check (brief 08 section 8).

resource "aws_ram_resource_share" "overlap" {
  provider                  = aws.partner
  count                     = local.l
  name                      = "${var.name_prefix}-b-overlap-rc"
  allow_external_principals = true
}

resource "aws_ram_resource_association" "overlap" {
  provider           = aws.partner
  count              = local.l
  resource_arn       = aws_vpclattice_resource_configuration.overlap[0].arn
  resource_share_arn = aws_ram_resource_share.overlap[0].arn
}

resource "aws_ram_principal_association" "overlap" {
  provider           = aws.partner
  count              = local.l
  principal          = var.account_a_id
  resource_share_arn = aws_ram_resource_share.overlap[0].arn
}

resource "aws_ram_resource_share_accepter" "overlap" {
  count     = local.l
  share_arn = aws_ram_principal_association.overlap[0].resource_share_arn

  depends_on = [aws_ram_resource_association.overlap]
}

# --- Resource endpoint in A -----------------------------------------------------------

resource "aws_security_group" "ep_lattice" {
  count       = local.l
  name        = "${var.name_prefix}-ep-overlap"
  description = "Resource endpoint to the overlap service: clients in A"
  vpc_id      = local.vpc_a_id
  tags        = { Name = "${var.name_prefix}-ep-overlap" }
}

resource "aws_vpc_security_group_ingress_rule" "ep_lattice_from_a" {
  count             = local.l
  security_group_id = aws_security_group.ep_lattice[0].id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = local.vpc_a_cidr
  description       = "clients in A to the overlap resource endpoint"
}

# Consumer subnets share an AZ ID with the gateway (at least one must overlap).
# vpc_endpoint_type = "Resource" is from the CloudFormation reference; the
# provider schema does not list the value set (check on validate/apply).
resource "aws_vpc_endpoint" "overlap" {
  count                      = local.l
  vpc_id                     = local.vpc_a_id
  vpc_endpoint_type          = "Resource"
  resource_configuration_arn = aws_vpclattice_resource_configuration.overlap[0].arn
  subnet_ids                 = local.a_ep_subnets_lt
  security_group_ids         = [aws_security_group.ep_lattice[0].id]
  private_dns_enabled        = false
  tags                       = { Name = "${var.name_prefix}-overlap" }

  # The configuration is visible in A only after the share is accepted.
  depends_on = [aws_ram_resource_share_accepter.overlap]
}
