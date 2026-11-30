# Locals shared by every file, and the guard that turns illegal toggle
# combinations and missing upstream outputs into one clear error each.
#
# Terraform does not store null root outputs, so optional upstream outputs
# can be ABSENT (not null). Every read below goes through try(..., null).

locals {
  base    = data.terraform_remote_state.base.outputs
  service = one(data.terraform_remote_state.service[*].outputs)

  zone_name = "${var.name_prefix}.internal"

  # --- Toggles as requested. Raw values feed the guard and the data lookups. ---
  b_on        = var.enable_account_b
  want_peer   = local.b_on && var.enable_peering
  want_tgw    = local.b_on && var.enable_tgw
  want_pl     = local.b_on && var.enable_privatelink
  want_lat    = local.b_on && var.enable_lattice_resource
  want_routed = local.want_peer || local.want_tgw
  want_any    = local.want_routed || local.want_pl || local.want_lat

  # service state is needed for the ALB (B -> A) and the partner NLB (A -> B)
  need_service = local.want_routed || local.want_pl

  # --- Toggles as built. Everything is off unless every guard check passes, so
  # a failed check shows ONE clear message and no half-built plan. ---
  peering   = local.want_peer && local.ok
  tgw       = local.want_tgw && local.ok
  privlink  = local.want_pl && local.ok
  lattice_r = local.want_lat && local.ok
  routed    = local.peering || local.tgw
  any_on    = local.routed || local.privlink || local.lattice_r

  # a friendly name exists in each VPC only when some toggle writes into it
  zone_a = local.any_on
  zone_b = local.routed || local.privlink

  # --- Base outputs (A and B) ---
  vpc_a_id   = try(local.base.vpc_a_id, null)
  vpc_a_cidr = try(local.base.vpc_a_cidr, null)
  a_private  = try(local.base.private_subnet_ids, [])
  rt_pub_a   = try(local.base.rt_public_a_id, null)
  rt_priv_a  = try(local.base.rt_private_a_ids, [])
  ecr_url    = try(local.base.ecr_repo_url, null)
  vpc_b_id   = try(local.base.vpc_b_id, null)
  vpc_b_cidr = try(local.base.vpc_b_cidr, null)
  b_subnets  = try(local.base.subnets_b, [])
  rt_b       = try(local.base.rt_b_id, null)
  ov_vpc_id  = try(local.base.vpc_overlap_id, null)
  ov_cidr    = try(local.base.vpc_overlap_cidr, null)
  ov_subnets = try(local.base.subnets_overlap, [])
  exec_b     = try(local.base.ecs_execution_role_arn_b, null)
  task_b     = try(local.base.ecs_task_role_arn_b, null)

  # --- Service outputs (null unless the service state was read) ---
  alb_arn      = try(local.service.alb_arn, null)
  alb_dns      = try(local.service.alb_dns_name, null)
  alb_sg_id    = try(local.service.alb_sg_id, null)
  listener_arn = try(local.service.listener_arn, null)
  task_sg_a    = try(local.service.task_sg_id, null)
  partner_sg_b = try(local.service.partner_sg_id, null)
  nlb_arn      = try(local.service.partner_nlb_arn, null)
  nlb_dns      = try(local.service.partner_nlb_dns_name, null)
  nlb_sg_id    = try(local.service.partner_nlb_sg_id, null)

  # ALB facts read from AWS (only when the ALB exists in state)
  have_alb     = local.need_service && local.alb_arn != null
  alb_internal = local.have_alb ? data.aws_lb.alb[0].internal : null
  alb_port     = local.have_alb ? data.aws_lb_listener.alb[0].port : null
  alb_proto    = local.have_alb ? data.aws_lb_listener.alb[0].protocol : null

  # --- AZ IDs (names differ per account; IDs do not) ---
  a_az = { for i, s in data.aws_subnet.a_private : s.id => s.availability_zone_id }
  b_az = { for i, s in data.aws_subnet.b : s.id => s.availability_zone_id }
  o_az = { for i, s in data.aws_subnet.overlap : s.id => s.availability_zone_id }

  # Endpoint subnets: only AZs that the provider side serves (PrivateLink and
  # Lattice consumers cannot use any other AZ).
  a_ep_subnets_pl = [for id, az in local.a_az : id if contains(values(local.b_az), az)]
  b_ep_subnets_pl = [for id, az in local.b_az : id if contains(values(local.a_az), az)]
  a_ep_subnets_lt = [for id, az in local.a_az : id if contains(values(local.o_az), az)]

  # --- Allowed sources for the A <-> B ingress rules (sg_mode) ---
  by_ref = var.sg_mode == "reference"

  # Guard checks, one boolean each; messages are on the guard below.
  checks = {
    needs_b         = local.b_on || !(var.enable_peering || var.enable_tgw || var.enable_privatelink || var.enable_lattice_resource || var.enable_lattice_service)
    lattice_service = !var.enable_lattice_service
    single          = length([for t in [local.want_peer, local.want_tgw, local.want_pl, local.want_lat] : t if t]) <= 1
    base            = !local.want_any || (local.vpc_a_id != null && local.vpc_b_id != null && local.vpc_a_cidr != null && local.vpc_b_cidr != null && length(local.a_private) > 0 && length(local.b_subnets) > 0)
    partner_nlb     = !local.need_service || (local.nlb_arn != null && local.nlb_dns != null && local.nlb_sg_id != null)
    alb             = !local.need_service || (local.alb_arn != null && local.alb_dns != null && local.alb_sg_id != null && local.listener_arn != null)
    http_listener   = !local.need_service || (local.alb_port == 80 && local.alb_proto == "HTTP")
    internal_alb    = !local.want_routed || local.alb_internal == true
    sg_ids          = !local.by_ref || !(local.want_routed) || (local.task_sg_a != null && local.partner_sg_b != null)
    tgw_az          = !local.want_tgw || toset(values(local.a_az)) == toset(values(local.b_az))
    pl_az           = !local.want_pl || (length(local.a_ep_subnets_pl) > 0 && length(local.b_ep_subnets_pl) > 0)
    overlap_base    = !local.want_lat || (local.ov_vpc_id != null && local.ov_cidr != null && length(local.ov_subnets) > 0 && local.exec_b != null && local.task_b != null && local.ecr_url != null)
    image_tag       = !local.want_lat || var.image_tag != ""
    lattice_az      = !local.want_lat || length(local.a_ep_subnets_lt) > 0
  }
  ok = alltrue(values(local.checks))
}

# AZ-ID lookups. Counts come from state (known at plan time) and are 0 when no
# toggle is on, so a layer with everything off makes no AWS calls.
data "aws_subnet" "a_private" {
  count = local.want_any ? length(local.a_private) : 0
  id    = local.a_private[count.index]
}

data "aws_subnet" "b" {
  provider = aws.partner
  count    = local.want_any ? length(local.b_subnets) : 0
  id       = local.b_subnets[count.index]
}

data "aws_subnet" "overlap" {
  provider = aws.partner
  count    = local.want_lat ? length(local.ov_subnets) : 0
  id       = local.ov_subnets[count.index]
}

data "aws_lb" "alb" {
  count = local.have_alb ? 1 : 0
  arn   = local.alb_arn
}

data "aws_lb_listener" "alb" {
  count = local.have_alb && local.listener_arn != null ? 1 : 0
  arn   = local.listener_arn
}

resource "terraform_data" "guard" {
  lifecycle {
    precondition {
      condition     = local.checks.needs_b
      error_message = "Every toggle in this layer needs account B. Set enable_account_b = true, or turn all enable_* toggles off."
    }

    precondition {
      condition     = local.checks.lattice_service
      error_message = "enable_lattice_service is not implemented in this layer. The Lattice service path is the Day 8 stretch: build it by hand (service network, service, listener, target group, VPC association, RAM share) and tear it down yourself."
    }

    precondition {
      condition     = local.checks.single
      error_message = "Choose at most one of enable_peering, enable_tgw, enable_privatelink and the Lattice pair. enable_lattice_resource (and the unimplemented enable_lattice_service) may be combined with each other only."
    }

    precondition {
      condition     = local.checks.base
      error_message = "The base layer state has no account A/B outputs (vpc_a_id, vpc_b_id, vpc_*_cidr, private_subnet_ids, subnets_b). Apply base with enable_account_b = true first."
    }

    precondition {
      condition     = local.checks.partner_nlb
      error_message = "The service layer has no partner_nlb_arn / partner_nlb_dns_name / partner_nlb_sg_id. Apply the service layer with enable_account_b = true first."
    }

    precondition {
      condition     = local.checks.alb
      error_message = "The service layer has no alb_arn / alb_dns_name / alb_sg_id / listener_arn. Apply the service layer first."
    }

    # Days 7-9 run the service with cert_arn = "" so the ALB has an HTTP:80
    # listener. With a certificate the main listener is HTTPS 443 (an internal
    # ALB has no port-80 redirect), and the app calls http://team.<prefix>.internal.
    precondition {
      condition     = local.checks.http_listener
      error_message = "Every B -> A toggle (peering, TGW, PrivateLink) needs the service ALB's main listener to be HTTP on port 80. Set cert_arn = \"\" in the service layer for Days 7-9 (edge origin_mode none first, then service): the app calls http://team.<name_prefix>.internal and a public certificate cannot cover .internal."
    }

    precondition {
      condition     = local.checks.internal_alb
      error_message = "Routed B -> A (peering or TGW) needs an INTERNAL ALB. Set alb_internal = true in the service layer (it replaces the ALB; follow the Day 6 order)."
    }

    precondition {
      condition     = local.checks.sg_ids
      error_message = "sg_mode = reference needs task_sg_id and partner_sg_id from the service layer state. Use sg_mode = cidr or apply the service layer with B on."
    }

    precondition {
      condition     = local.checks.tgw_az
      error_message = "TGW attachment subnets must cover the same AZ IDs in A and B. A and B subnets are in different AZ IDs: fix az_ids in base."
    }

    precondition {
      condition     = local.checks.pl_az
      error_message = "No AZ ID in common between A's private subnets and B's subnets, so no PrivateLink endpoint can be placed. Compare AZ IDs, not names (apse1-azN)."
    }

    precondition {
      condition     = local.checks.overlap_base
      error_message = "Lattice resource needs base outputs vpc_overlap_id, vpc_overlap_cidr, subnets_overlap, ecr_repo_url and the B ECS roles. Apply base with enable_account_b = true first."
    }

    precondition {
      condition     = local.checks.image_tag
      error_message = "image_tag is required with enable_lattice_resource (the overlap workload pulls it from A's ECR repo)."
    }

    precondition {
      condition     = local.checks.lattice_az
      error_message = "No AZ ID in common between A's private subnets and the overlap subnets: the Lattice resource endpoint and resource gateway need at least one shared AZ ID."
    }
  }
}
