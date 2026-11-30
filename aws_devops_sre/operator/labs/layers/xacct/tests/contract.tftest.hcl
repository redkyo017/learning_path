# Offline proof of the xacct layer. No AWS calls: mocked providers and
# overridden state/data. Run: terraform init -backend=false && terraform test
#
# Covers: each toggle alone in both sg_modes, illegal combinations, B off, base
# and service state missing or with optional keys omitted, internal vs
# public ALB, outputs per toggle and null when off. Fixtures are inline.

mock_provider "aws" {
  mock_data "aws_vpc_endpoint" {
    defaults = {
      state     = "available"
      dns_entry = [{ dns_name = "vpce-0123-abcd.vpce-svc-0123.ap-southeast-1.vpce.amazonaws.com", hosted_zone_id = "Z7HUB22UULQXV" }]
    }
  }
  mock_data "aws_vpc_endpoint_associations" {
    defaults = {
      associations = [{
        associated_resource_accessibility = "Accessible"
        associated_resource_arn           = "arn:aws:vpc-lattice:ap-southeast-1:222222222222:resourceconfiguration/rcfg-0123456789abcdef0"
        dns_entry                         = [{ dns_name = "vpce-0789.rcfg-0123.vpc-lattice-rsc.ap-southeast-1.on.aws", hosted_zone_id = "Z0000000000" }]
        id                                = "vpce-assoc-0123"
        private_dns_entry                 = []
        resource_configuration_group_arn  = ""
        service_network_arn               = ""
        service_network_name              = ""
        tags                              = {}
      }]
    }
  }
  mock_resource "aws_ec2_transit_gateway" {
    defaults = {
      arn = "arn:aws:ec2:ap-southeast-1:111111111111:transit-gateway/tgw-0123456789abcdef0"
      id  = "tgw-0123456789abcdef0"
    }
  }
  mock_resource "aws_ram_resource_share" {
    defaults = { arn = "arn:aws:ram:ap-southeast-1:111111111111:resource-share/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_ram_principal_association" {
    defaults = { resource_share_arn = "arn:aws:ram:ap-southeast-1:111111111111:resource-share/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_lb" {
    defaults = {
      arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/net/opslab-team/0123456789abcdef"
      dns_name = "opslab-team-1.elb.ap-southeast-1.amazonaws.com"
    }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:targetgroup/opslab-team-alb/0123456789abcdef" }
  }
  mock_resource "aws_vpc_endpoint" {
    defaults = {
      dns_entry = [{ dns_name = "resource-level-A.ignored", hosted_zone_id = "Z7HUB22UULQXV" }]
    }
  }
  mock_resource "aws_vpc_endpoint_service" {
    defaults = { service_name = "com.amazonaws.vpce.ap-southeast-1.vpce-svc-0123456789abcdef0" }
  }
  mock_resource "aws_vpclattice_resource_configuration" {
    defaults = { arn = "arn:aws:vpc-lattice:ap-southeast-1:222222222222:resourceconfiguration/rcfg-0123456789abcdef0" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:ap-southeast-1:222222222222:task-definition/opslab-b-overlap:1" }
  }
}

mock_provider "aws" {
  alias = "partner"
  mock_data "aws_vpc_endpoint" {
    defaults = {
      state     = "available"
      dns_entry = [{ dns_name = "vpce-0456-efgh.vpce-svc-0456.ap-southeast-1.vpce.amazonaws.com", hosted_zone_id = "Z7HUB22UULQXV" }]
    }
  }
  mock_data "aws_vpc_endpoint_associations" {
    defaults = {
      associations = [{
        associated_resource_accessibility = "Accessible"
        associated_resource_arn           = "arn:aws:vpc-lattice:ap-southeast-1:222222222222:resourceconfiguration/rcfg-0123456789abcdef0"
        dns_entry                         = [{ dns_name = "vpce-0789.rcfg-0123.vpc-lattice-rsc.ap-southeast-1.on.aws", hosted_zone_id = "Z0000000000" }]
        id                                = "vpce-assoc-0123"
        private_dns_entry                 = []
        resource_configuration_group_arn  = ""
        service_network_arn               = ""
        service_network_name              = ""
        tags                              = {}
      }]
    }
  }
  mock_resource "aws_lb" {
    defaults = {
      arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:loadbalancer/net/opslab-b-overlap/0123456789abcdef"
      dns_name = "opslab-b-overlap-1.elb.ap-southeast-1.amazonaws.com"
    }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:targetgroup/opslab-b-overlap/0123456789abcdef" }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:listener/net/opslab-b-overlap/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_ram_resource_share" {
    defaults = { arn = "arn:aws:ram:ap-southeast-1:222222222222:resource-share/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_ram_principal_association" {
    defaults = { resource_share_arn = "arn:aws:ram:ap-southeast-1:222222222222:resource-share/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_vpc_endpoint" {
    defaults = {
      dns_entry = [{ dns_name = "resource-level-B.ignored", hosted_zone_id = "Z7HUB22UULQXV" }]
    }
  }
  mock_resource "aws_vpc_endpoint_service" {
    defaults = { service_name = "com.amazonaws.vpce.ap-southeast-1.vpce-svc-0456789abcdef0123" }
  }
  mock_resource "aws_vpclattice_resource_configuration" {
    defaults = { arn = "arn:aws:vpc-lattice:ap-southeast-1:222222222222:resourceconfiguration/rcfg-0123456789abcdef0" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:ap-southeast-1:222222222222:task-definition/opslab-b-overlap:1" }
  }
}

override_data {
  target = data.terraform_remote_state.base
  values = {
    outputs = {
      vpc_a_id                 = "vpc-aaaa"
      vpc_a_cidr               = "10.60.0.0/16"
      private_subnet_ids       = ["subnet-prv0", "subnet-prv1"]
      rt_public_a_id           = "rtb-pubA"
      rt_private_a_ids         = ["rtb-prv0", "rtb-prv1"]
      ecr_repo_url             = "111111111111.dkr.ecr.ap-southeast-1.amazonaws.com/opslab/app"
      vpc_b_id                 = "vpc-bbbb"
      vpc_b_cidr               = "10.61.0.0/16"
      subnets_b                = ["subnet-b0", "subnet-b1"]
      rt_b_id                  = "rtb-b"
      vpc_overlap_id           = "vpc-ovov"
      vpc_overlap_cidr         = "10.60.0.0/16"
      subnets_overlap          = ["subnet-ov0", "subnet-ov1"]
      ecs_execution_role_arn_b = "arn:aws:iam::222222222222:role/opslab-b-ecs-execution"
      ecs_task_role_arn_b      = "arn:aws:iam::222222222222:role/opslab-b-ecs-task"
    }
  }
}

override_data {
  target = data.terraform_remote_state.service[0]
  values = {
    outputs = {
      alb_arn              = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
      alb_dns_name         = "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      alb_sg_id            = "sg-alb"
      listener_arn         = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
      task_sg_id           = "sg-taskA"
      partner_sg_id        = "sg-taskB"
      partner_nlb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:loadbalancer/net/opslab-b-partner/0123456789abcdef"
      partner_nlb_dns_name = "opslab-b-partner-1.elb.ap-southeast-1.amazonaws.com"
      partner_nlb_sg_id    = "sg-nlbB"
    }
  }
}

# AZ IDs: the same two in both accounts.
override_data {
  target = data.aws_subnet.a_private[0]
  values = { availability_zone_id = "apse1-az1" }
}
override_data {
  target = data.aws_subnet.a_private[1]
  values = { availability_zone_id = "apse1-az2" }
}
override_data {
  target = data.aws_subnet.b[0]
  values = { availability_zone_id = "apse1-az1" }
}
override_data {
  target = data.aws_subnet.b[1]
  values = { availability_zone_id = "apse1-az2" }
}
override_data {
  target = data.aws_subnet.overlap[0]
  values = { availability_zone_id = "apse1-az1" }
}
override_data {
  target = data.aws_subnet.overlap[1]
  values = { availability_zone_id = "apse1-az2" }
}

override_data {
  target = data.aws_lb.alb[0]
  values = { internal = true }
}
override_data {
  target = data.aws_lb_listener.alb[0]
  values = {
    port     = 80
    protocol = "HTTP"
  }
}

variables {
  profile_a        = "x"
  profile_b        = "y"
  account_a_id     = "111111111111"
  account_b_id     = "222222222222"
  enable_account_b = true
}

# --- Everything off -------------------------------------------------------------------

run "b_off_everything_off_outputs_null" {
  command = apply
  variables {
    enable_account_b = false
  }

  assert {
    condition     = output.connection_type == null && output.connection_id == null && output.a_to_b_url == null && output.b_to_a_url == null
    error_message = "B off: all four outputs are null"
  }
  assert {
    condition     = length(aws_route53_zone.a) == 0 && length(aws_route53_zone.b) == 0 && length(data.terraform_remote_state.service) == 0
    error_message = "nothing exists and no service state is read with everything off"
  }
}

run "b_on_no_toggle_outputs_null" {
  command = apply

  assert {
    condition     = output.connection_type == null && output.connection_id == null && output.a_to_b_url == null && output.b_to_a_url == null
    error_message = "no toggle: outputs are null"
  }
  assert {
    condition     = length(aws_route53_zone.a) == 0 && length(aws_route53_zone.b) == 0 && length(aws_vpc_endpoint.partner) == 0 && length(aws_ec2_transit_gateway.this) == 0 && length(aws_vpc_peering_connection.this) == 0
    error_message = "cost guard: nothing billable without a toggle"
  }
}

# base B outputs are ABSENT (not null) while B is off; nothing may error.
run "b_off_base_keys_omitted" {
  command = apply
  variables {
    enable_account_b = false
  }
  override_data {
    target = data.terraform_remote_state.base
    values = {
      outputs = {
        vpc_a_id           = "vpc-aaaa"
        vpc_a_cidr         = "10.60.0.0/16"
        private_subnet_ids = ["subnet-prv0", "subnet-prv1"]
      }
    }
  }

  assert {
    condition     = output.connection_type == null && output.b_to_a_url == null
    error_message = "absent B outputs must not break the all-off plan"
  }
}

run "toggle_without_b_fails_closed" {
  command = plan
  variables {
    enable_account_b = false
    enable_peering   = true
  }
  expect_failures = [terraform_data.guard]
}

run "b_off_dummy_partner_resources_absent" {
  command = apply
  variables {
    enable_account_b = false
  }

  assert {
    condition     = length(aws_vpc_endpoint_service.partner) == 0 && length(aws_route53_zone.b) == 0 && length(module.overlap) == 0
    error_message = "no B resource may exist with enable_account_b = false"
  }
}

# --- Peering --------------------------------------------------------------------------

run "peering_cidr" {
  command = apply
  variables {
    enable_peering = true
  }

  assert {
    condition     = output.connection_type == "peering" && output.connection_id != null
    error_message = "peering outputs"
  }
  assert {
    condition     = output.a_to_b_url == "http://partner.opslab.internal" && output.b_to_a_url == "http://team.opslab.internal"
    error_message = "friendly URLs"
  }
  assert {
    condition     = aws_vpc_peering_connection.this[0].auto_accept == false && aws_vpc_peering_connection.this[0].peer_owner_id == "222222222222" && aws_vpc_peering_connection_accepter.this[0].auto_accept == true
    error_message = "requester A, separate accepter in B"
  }
  assert {
    condition     = length(aws_route.a_to_b) == 3 && aws_route.b_to_a[0].route_table_id == "rtb-b" && aws_route.b_to_a[0].destination_cidr_block == "10.60.0.0/16" && aws_route.a_to_b[0].destination_cidr_block == "10.61.0.0/16"
    error_message = "routes: public + both private tables in A, rt_b in B"
  }
  assert {
    condition     = aws_route.a_to_b[0].route_table_id == "rtb-pubA" && aws_route.a_to_b[1].route_table_id == "rtb-prv0" && aws_route.a_to_b[2].route_table_id == "rtb-prv1"
    error_message = "A route tables"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == "10.60.0.0/16" && aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].referenced_security_group_id == null && aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].security_group_id == "sg-nlbB"
    error_message = "A -> B rule by CIDR on the partner NLB SG"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.alb_from_b[0].cidr_ipv4 == "10.61.0.0/16" && aws_vpc_security_group_ingress_rule.alb_from_b[0].security_group_id == "sg-alb" && aws_vpc_security_group_ingress_rule.alb_from_b[0].from_port == 80
    error_message = "B -> A rule by CIDR on the ALB SG"
  }
  assert {
    condition     = aws_route53_record.partner[0].name == "partner.opslab.internal" && aws_route53_record.partner[0].records == toset(["opslab-b-partner-1.elb.ap-southeast-1.amazonaws.com"]) && aws_route53_record.team[0].records == toset(["internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"])
    error_message = "partner and team records for routed options"
  }
  assert {
    condition     = length(aws_route53_record.overlap) == 0 && length(aws_ec2_transit_gateway.this) == 0 && length(aws_vpc_endpoint.partner) == 0 && length(module.overlap) == 0
    error_message = "no overlap record, no TGW, no endpoints with peering alone"
  }
  assert {
    condition     = length(aws_route53_zone.a) == 1 && length(aws_route53_zone.b) == 1 && aws_route53_zone.a[0].name == "opslab.internal"
    error_message = "one zone per VPC"
  }
}

run "peering_reference" {
  command = apply
  variables {
    enable_peering = true
    sg_mode        = "reference"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].referenced_security_group_id == "111111111111/sg-taskA" && aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == null
    error_message = "A -> B rule references A's task SG"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.alb_from_b[0].referenced_security_group_id == "222222222222/sg-taskB" && aws_vpc_security_group_ingress_rule.alb_from_b[0].cidr_ipv4 == null
    error_message = "B -> A rule references B's partner SG"
  }
  assert {
    condition     = output.connection_type == "peering"
    error_message = "type unchanged"
  }
}

run "peering_public_alb_fails" {
  command = plan
  variables {
    enable_peering = true
  }
  override_data {
    target = data.aws_lb.alb[0]
    values = { internal = false }
  }
  expect_failures = [terraform_data.guard]
}

# with a certificate the main listener is HTTPS 443 and there is no port-80
# listener on an internal ALB: every B -> A toggle must refuse, for all three.
run "peering_https_listener_fails" {
  command = plan
  variables {
    enable_peering = true
  }
  override_data {
    target = data.aws_lb_listener.alb[0]
    values = {
      port     = 443
      protocol = "HTTPS"
    }
  }
  expect_failures = [terraform_data.guard]
}

run "privatelink_https_listener_fails" {
  command = plan
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.aws_lb_listener.alb[0]
    values = {
      port     = 443
      protocol = "HTTPS"
    }
  }
  expect_failures = [terraform_data.guard]
}

run "tgw_https_listener_fails" {
  command = plan
  variables {
    enable_tgw = true
  }
  override_data {
    target = data.aws_lb_listener.alb[0]
    values = {
      port     = 443
      protocol = "HTTPS"
    }
  }
  expect_failures = [terraform_data.guard]
}

# --- Transit Gateway ---------------------------------------------------------------------

run "tgw_cidr" {
  command = apply
  variables {
    enable_tgw = true
  }

  assert {
    condition     = output.connection_type == "tgw" && output.connection_id == "tgw-0123456789abcdef0"
    error_message = "tgw outputs"
  }
  assert {
    condition     = output.a_to_b_url == "http://partner.opslab.internal" && output.b_to_a_url == "http://team.opslab.internal"
    error_message = "friendly URLs"
  }
  assert {
    condition = alltrue([
      aws_ec2_transit_gateway.this[0].auto_accept_shared_attachments == "disable",
      aws_ec2_transit_gateway.this[0].default_route_table_association == "disable",
      aws_ec2_transit_gateway.this[0].default_route_table_propagation == "disable",
      aws_ec2_transit_gateway.this[0].security_group_referencing_support == "disable",
    ])
    error_message = "explicit routing, no auto accept, SG referencing off by default"
  }
  assert {
    condition = alltrue([
      aws_ec2_transit_gateway_vpc_attachment.a[0].security_group_referencing_support == "disable",
      aws_ec2_transit_gateway_vpc_attachment.b[0].security_group_referencing_support == "disable",
      aws_ec2_transit_gateway_vpc_attachment.a[0].transit_gateway_default_route_table_association == false,
      aws_ec2_transit_gateway_vpc_attachment.b[0].transit_gateway_default_route_table_propagation == false,
    ])
    error_message = "attachment flags off in cidr mode"
  }
  assert {
    condition     = aws_ram_resource_share.tgw[0].allow_external_principals == true && aws_ram_principal_association.tgw[0].principal == "222222222222" && length(aws_ram_resource_share_accepter.tgw) == 1
    error_message = "RAM share to B with an explicit accepter"
  }
  assert {
    condition     = length(aws_ec2_transit_gateway_vpc_attachment_accepter.b) == 1 && length(aws_ec2_transit_gateway_route_table_association.a) == 1 && length(aws_ec2_transit_gateway_route_table_association.b) == 1 && length(aws_ec2_transit_gateway_route_table_propagation.a) == 1 && length(aws_ec2_transit_gateway_route_table_propagation.b) == 1
    error_message = "owner accept plus explicit association and propagation for both"
  }
  assert {
    condition     = length(aws_route.a_to_b) == 3 && aws_route.b_to_a[0].route_table_id == "rtb-b" && aws_route.b_to_a[0].destination_cidr_block == "10.60.0.0/16"
    error_message = "VPC routes in A (3 tables) and B"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == "10.60.0.0/16" && aws_vpc_security_group_ingress_rule.alb_from_b[0].cidr_ipv4 == "10.61.0.0/16"
    error_message = "CIDR rules"
  }
  assert {
    condition     = length(aws_vpc_peering_connection.this) == 0 && length(aws_vpc_endpoint.partner) == 0
    error_message = "tgw alone creates no peering or endpoints"
  }
}

run "tgw_reference_experiment" {
  command = apply
  variables {
    enable_tgw = true
    sg_mode    = "reference"
  }

  assert {
    condition = alltrue([
      aws_ec2_transit_gateway.this[0].security_group_referencing_support == "enable",
      aws_ec2_transit_gateway_vpc_attachment.a[0].security_group_referencing_support == "enable",
      aws_ec2_transit_gateway_vpc_attachment.b[0].security_group_referencing_support == "enable",
    ])
    error_message = "SG referencing flags on gateway and both attachments only in reference mode"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].referenced_security_group_id == "111111111111/sg-taskA" && aws_vpc_security_group_ingress_rule.alb_from_b[0].referenced_security_group_id == "222222222222/sg-taskB"
    error_message = "rules reference the peer SGs"
  }
}

run "tgw_az_mismatch_fails" {
  command = plan
  variables {
    enable_tgw = true
  }
  override_data {
    target = data.aws_subnet.b[1]
    values = { availability_zone_id = "apse1-az3" }
  }
  expect_failures = [terraform_data.guard]
}

# --- PrivateLink -----------------------------------------------------------------------------

run "privatelink_cidr" {
  command = apply
  variables {
    enable_privatelink = true
  }

  assert {
    condition     = output.connection_type == "privatelink" && output.connection_id != null
    error_message = "privatelink outputs"
  }
  assert {
    condition     = output.a_to_b_url == "http://partner.opslab.internal" && output.b_to_a_url == "http://team.opslab.internal"
    error_message = "friendly URLs"
  }
  assert {
    condition     = aws_vpc_endpoint_service.partner[0].acceptance_required == true && aws_vpc_endpoint_service.team[0].acceptance_required == true
    error_message = "acceptance required on both services"
  }
  assert {
    condition     = aws_vpc_endpoint_service.partner[0].allowed_principals == toset(["arn:aws:iam::111111111111:root"]) && aws_vpc_endpoint_service.team[0].allowed_principals == toset(["arn:aws:iam::222222222222:root"])
    error_message = "allowed principal is the consumer account root, never *"
  }
  assert {
    condition     = length(aws_vpc_endpoint_connection_accepter.partner) == 1 && length(aws_vpc_endpoint_connection_accepter.team) == 1
    error_message = "explicit accepters in both directions"
  }
  assert {
    condition     = aws_vpc_endpoint.partner[0].private_dns_enabled == false && aws_vpc_endpoint.team[0].private_dns_enabled == false && aws_vpc_endpoint.partner[0].subnet_ids == toset(["subnet-prv0", "subnet-prv1"]) && aws_vpc_endpoint.team[0].subnet_ids == toset(["subnet-b0", "subnet-b1"])
    error_message = "no private DNS; endpoints in AZ-ID-matched subnets"
  }
  assert {
    condition     = aws_lb_target_group.team[0].target_type == "alb" && aws_lb_target_group.team[0].protocol == "TCP" && aws_lb_target_group.team[0].port == 80 && one(aws_lb_target_group.team[0].health_check).protocol == "HTTP" && one(aws_lb_target_group.team[0].health_check).path == "/readyz"
    error_message = "ALB-type target group with an explicit HTTP health check"
  }
  assert {
    condition     = aws_lb_listener.team[0].protocol == "TCP" && aws_lb_listener.team[0].port == 80 && aws_lb.team[0].internal == true && aws_lb.team[0].load_balancer_type == "network"
    error_message = "TCP listener on an internal NLB"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == "10.60.0.0/16" && aws_vpc_security_group_ingress_rule.alb_from_team_nlb[0].security_group_id == "sg-alb"
    error_message = "A -> B rule on the partner NLB SG; NLB SG admitted on the ALB SG"
  }
  assert {
    condition     = aws_route53_record.partner[0].records == toset(["vpce-0123-abcd.vpce-svc-0123.ap-southeast-1.vpce.amazonaws.com"]) && aws_route53_record.team[0].records == toset(["vpce-0456-efgh.vpce-svc-0456.ap-southeast-1.vpce.amazonaws.com"])
    error_message = "names point at the endpoint DNS names"
  }
  assert {
    condition     = length(aws_route.a_to_b) == 0 && length(aws_route.a_to_b) == 0 && length(aws_vpc_security_group_ingress_rule.alb_from_b) == 0
    error_message = "no routes and no routed rules with PrivateLink"
  }
}

run "privatelink_reference_same_as_cidr" {
  command = apply
  variables {
    enable_privatelink = true
    sg_mode            = "reference"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == "10.60.0.0/16" && aws_vpc_security_group_ingress_rule.team_nlb_from_b[0].cidr_ipv4 == "10.61.0.0/16"
    error_message = "no SG reference exists across PrivateLink: sg_mode is ignored"
  }
}

# A public ALB is fine behind an NLB (PrivateLink does not route to it).
run "privatelink_public_alb_ok" {
  command = apply
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.aws_lb.alb[0]
    values = { internal = false }
  }

  assert {
    condition     = output.connection_type == "privatelink"
    error_message = "PrivateLink does not need an internal ALB"
  }
}

run "privatelink_one_shared_az_ok" {
  command = apply
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.aws_subnet.b[1]
    values = { availability_zone_id = "apse1-az3" }
  }

  assert {
    condition     = aws_vpc_endpoint.partner[0].subnet_ids == toset(["subnet-prv0"]) && aws_vpc_endpoint.team[0].subnet_ids == toset(["subnet-b0"])
    error_message = "only AZ-ID-matched subnets are used for endpoints"
  }
}

run "privatelink_no_common_az_fails" {
  command = plan
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.aws_subnet.b[0]
    values = { availability_zone_id = "apse1-az3" }
  }
  override_data {
    target = data.aws_subnet.b[1]
    values = { availability_zone_id = "apse1-az4" }
  }
  expect_failures = [terraform_data.guard]
}

# --- Lattice resource ------------------------------------------------------------------------

run "lattice_resource" {
  command = apply
  variables {
    enable_lattice_resource = true
    image_tag               = "v1"
  }

  assert {
    condition     = output.connection_type == "lattice" && output.connection_id != null
    error_message = "lattice outputs"
  }
  assert {
    condition     = output.a_to_b_url == "http://overlap.opslab.internal" && output.b_to_a_url == null
    error_message = "A -> overlap only"
  }
  assert {
    condition     = length(data.terraform_remote_state.service) == 0
    error_message = "Lattice resource does not read the service state"
  }
  assert {
    condition     = aws_vpclattice_resource_gateway.overlap[0].vpc_id == "vpc-ovov" && aws_vpclattice_resource_gateway.overlap[0].resource_config_dns_resolution == "PUBLIC"
    error_message = "gateway lives in the overlap VPC"
  }
  assert {
    condition     = aws_vpclattice_resource_configuration.overlap[0].protocol == "TCP" && aws_vpclattice_resource_configuration.overlap[0].port_ranges == toset(["80"]) && aws_vpclattice_resource_configuration.overlap[0].allow_association_to_shareable_service_network == false
    error_message = "TCP/80 resource configuration, not reshareable"
  }
  assert {
    condition     = aws_ram_resource_share.overlap[0].allow_external_principals == true && aws_ram_principal_association.overlap[0].principal == "111111111111" && length(aws_ram_resource_share_accepter.overlap) == 1
    error_message = "RAM share to A with an explicit accepter"
  }
  assert {
    condition     = aws_vpc_endpoint.overlap[0].vpc_endpoint_type == "Resource" && aws_vpc_endpoint.overlap[0].vpc_id == "vpc-aaaa" && aws_vpc_endpoint.overlap[0].subnet_ids == toset(["subnet-prv0", "subnet-prv1"])
    error_message = "resource endpoint in A"
  }
  assert {
    condition     = aws_route53_record.overlap[0].records == toset(["vpce-0789.rcfg-0123.vpc-lattice-rsc.ap-southeast-1.on.aws"])
    error_message = "overlap CNAME is the association DNS name (describe-vpc-endpoint-associations), not the endpoint dns_entry"
  }
  assert {
    condition     = aws_route53_record.overlap[0].name == "overlap.opslab.internal" && length(aws_route53_record.partner) == 0 && length(aws_route53_record.team) == 0 && length(aws_route53_zone.b) == 0 && length(aws_route53_zone.a) == 1
    error_message = "only the overlap name exists, only in A's zone"
  }
  assert {
    condition     = module.overlap[0].task_sg_id != null && aws_lb.overlap[0].internal == true && aws_lb_listener.overlap[0].protocol == "TCP"
    error_message = "overlap workload behind an internal NLB"
  }
  assert {
    condition     = length(aws_route.a_to_b) == 0 && length(aws_route.a_to_b) == 0 && length(aws_vpc_peering_connection.this) == 0 && length(aws_ec2_transit_gateway.this) == 0
    error_message = "the overlap VPC gets no route to A"
  }
}

run "lattice_resource_sg_mode_reference_ignored" {
  command = apply
  variables {
    enable_lattice_resource = true
    image_tag               = "v1"
    sg_mode                 = "reference"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.ov_nlb_from_gw[0].cidr_ipv4 == "10.60.0.0/16"
    error_message = "Lattice rules always use CIDRs"
  }
}

run "lattice_resource_needs_image_tag" {
  command = plan
  variables {
    enable_lattice_resource = true
  }
  expect_failures = [terraform_data.guard]
}

run "lattice_service_not_implemented" {
  command = plan
  variables {
    enable_lattice_service = true
  }
  expect_failures = [terraform_data.guard]
}

run "lattice_service_with_resource_still_fails" {
  command = plan
  variables {
    enable_lattice_service  = true
    enable_lattice_resource = true
    image_tag               = "v1"
  }
  expect_failures = [terraform_data.guard]
}

# --- Illegal combinations ----------------------------------------------------------------------

run "peering_and_tgw_fails" {
  command = plan
  variables {
    enable_peering = true
    enable_tgw     = true
  }
  expect_failures = [terraform_data.guard]
}

run "peering_and_privatelink_fails" {
  command = plan
  variables {
    enable_peering     = true
    enable_privatelink = true
  }
  expect_failures = [terraform_data.guard]
}

run "tgw_and_privatelink_fails" {
  command = plan
  variables {
    enable_tgw         = true
    enable_privatelink = true
  }
  expect_failures = [terraform_data.guard]
}

run "privatelink_and_lattice_resource_fails" {
  command = plan
  variables {
    enable_privatelink      = true
    enable_lattice_resource = true
    image_tag               = "v1"
  }
  expect_failures = [terraform_data.guard]
}

run "peering_and_lattice_resource_fails" {
  command = plan
  variables {
    enable_peering          = true
    enable_lattice_resource = true
    image_tag               = "v1"
  }
  expect_failures = [terraform_data.guard]
}

# --- Missing state / omitted keys --------------------------------------------------------

run "base_state_empty_fails" {
  command = plan
  variables {
    enable_peering = true
  }
  override_data {
    target = data.terraform_remote_state.base
    values = { outputs = {} }
  }
  expect_failures = [terraform_data.guard]
}

run "service_state_empty_fails" {
  command = plan
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = { outputs = {} }
  }
  expect_failures = [terraform_data.guard]
}

# Service applied with B off: partner_* keys omitted. A -> B must say so.
run "service_without_partner_nlb_fails" {
  command = plan
  variables {
    enable_peering = true
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        alb_dns_name = "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
        alb_sg_id    = "sg-alb"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
      }
    }
  }
  expect_failures = [terraform_data.guard]
}

run "service_without_alb_fails" {
  command = plan
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        partner_nlb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:loadbalancer/net/opslab-b-partner/0123456789abcdef"
        partner_nlb_dns_name = "opslab-b-partner-1.elb.ap-southeast-1.amazonaws.com"
        partner_nlb_sg_id    = "sg-nlbB"
      }
    }
  }
  expect_failures = [terraform_data.guard]
}

run "base_without_b_outputs_fails" {
  command = plan
  variables {
    enable_tgw = true
  }
  override_data {
    target = data.terraform_remote_state.base
    values = {
      outputs = {
        vpc_a_id           = "vpc-aaaa"
        vpc_a_cidr         = "10.60.0.0/16"
        private_subnet_ids = ["subnet-prv0", "subnet-prv1"]
      }
    }
  }
  expect_failures = [terraform_data.guard]
}

run "lattice_resource_without_overlap_outputs_fails" {
  command = plan
  variables {
    enable_lattice_resource = true
    image_tag               = "v1"
  }
  override_data {
    target = data.terraform_remote_state.base
    values = {
      outputs = {
        vpc_a_id           = "vpc-aaaa"
        vpc_a_cidr         = "10.60.0.0/16"
        private_subnet_ids = ["subnet-prv0", "subnet-prv1"]
        vpc_b_id           = "vpc-bbbb"
        vpc_b_cidr         = "10.61.0.0/16"
        subnets_b          = ["subnet-b0", "subnet-b1"]
      }
    }
  }
  expect_failures = [terraform_data.guard]
}

run "reference_mode_needs_sg_ids" {
  command = plan
  variables {
    enable_peering = true
    sg_mode        = "reference"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn              = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        alb_dns_name         = "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
        alb_sg_id            = "sg-alb"
        listener_arn         = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        partner_nlb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:222222222222:loadbalancer/net/opslab-b-partner/0123456789abcdef"
        partner_nlb_dns_name = "opslab-b-partner-1.elb.ap-southeast-1.amazonaws.com"
        partner_nlb_sg_id    = "sg-nlbB"
      }
    }
  }
  expect_failures = [terraform_data.guard]
}

run "bad_sg_mode_rejected" {
  command = plan
  variables {
    sg_mode = "both"
  }
  expect_failures = [var.sg_mode]
}

# --- Toggle swaps in ONE apply each (I2): runs share state in order -------------------
# One resource per rule/route, so a swap updates or replaces the same address.
# The mock cannot reject a duplicate rule; the assertion is that exactly one
# resource owns each rule, route and record at every step.

run "swap_1_peering" {
  command = apply
  variables {
    enable_peering = true
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.partner_nlb_from_a) == 1 && length(aws_route.a_to_b) == 3 && aws_route.a_to_b[0].vpc_peering_connection_id != null && aws_route.a_to_b[0].transit_gateway_id == null
    error_message = "peering: one rule, three routes via the peering connection"
  }
}

run "swap_2_peering_to_privatelink" {
  command = apply
  variables {
    enable_privatelink = true
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.partner_nlb_from_a) == 1 && aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == "10.60.0.0/16"
    error_message = "the same single rule resource serves PrivateLink"
  }
  assert {
    condition     = length(aws_route.a_to_b) == 0 && length(aws_route.b_to_a) == 0 && length(aws_vpc_peering_connection.this) == 0 && length(aws_vpc_security_group_ingress_rule.alb_from_b) == 0 && length(aws_vpc_endpoint.partner) == 1
    error_message = "peering routes and rules are gone, endpoints exist"
  }
}

run "swap_3_privatelink_to_tgw" {
  command = apply
  variables {
    enable_tgw = true
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.partner_nlb_from_a) == 1 && length(aws_route.a_to_b) == 3 && aws_route.a_to_b[0].transit_gateway_id != null && aws_route.a_to_b[0].vpc_peering_connection_id == null && length(aws_vpc_endpoint.partner) == 0
    error_message = "tgw takes over the same rule and routes; endpoints are gone"
  }
}

run "swap_4_tgw_cidr_to_reference" {
  command = apply
  variables {
    enable_tgw = true
    sg_mode    = "reference"
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.partner_nlb_from_a) == 1 && aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].referenced_security_group_id == "111111111111/sg-taskA" && aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == null && length(aws_vpc_security_group_ingress_rule.alb_from_b) == 1
    error_message = "cidr -> reference is the same rule resources with a different source"
  }
}

run "swap_5_tgw_reference_to_peering_cidr" {
  command = apply
  variables {
    enable_peering = true
  }
  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.partner_nlb_from_a) == 1 && aws_vpc_security_group_ingress_rule.partner_nlb_from_a[0].cidr_ipv4 == "10.60.0.0/16" && length(aws_ec2_transit_gateway.this) == 0 && length(aws_route.a_to_b) == 3
    error_message = "back to peering with cidr rules"
  }
}

# Ordering (I1): reference rules wait for the accepters/attachments.
run "reference_rules_depend_on_accepters" {
  command = plan
  variables {
    enable_peering = true
    sg_mode        = "reference"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.alb_from_b[0].referenced_security_group_id == "222222222222/sg-taskB"
    error_message = "reference rule planned (ordering is declared by depends_on in routed.tf and checked by terraform graph)"
  }
}

# --- Empty / null DNS lists (NB1): apply stops with the postcondition, never a
# raw function error, and the locals tolerate null so destroy plans still work. ---

run "pl_partner_endpoint_empty_dns_fails" {
  command = apply
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.aws_vpc_endpoint.partner[0]
    values = { dns_entry = [] }
  }
  expect_failures = [data.aws_vpc_endpoint.partner[0]]
}

run "pl_team_endpoint_empty_dns_fails" {
  command = plan
  variables {
    enable_privatelink = true
  }
  override_data {
    target = data.aws_vpc_endpoint.team[0]
    values = { dns_entry = [] }
  }
  expect_failures = [data.aws_vpc_endpoint.team[0]]
}

run "lattice_associations_empty_fails" {
  command = apply
  variables {
    enable_lattice_resource = true
    image_tag               = "v1"
  }
  override_data {
    target = data.aws_vpc_endpoint_associations.overlap[0]
    values = { associations = [] }
  }
  expect_failures = [data.aws_vpc_endpoint_associations.overlap[0]]
}

run "lattice_association_without_dns_fails" {
  command = plan
  variables {
    enable_lattice_resource = true
    image_tag               = "v1"
  }
  override_data {
    target = data.aws_vpc_endpoint_associations.overlap[0]
    values = {
      associations = [{
        associated_resource_accessibility = "Accessible"
        associated_resource_arn           = "arn:aws:vpc-lattice:ap-southeast-1:222222222222:resourceconfiguration/rcfg-0123456789abcdef0"
        dns_entry                         = []
        id                                = "vpce-assoc-0123"
        private_dns_entry                 = []
        resource_configuration_group_arn  = ""
        service_network_arn               = ""
        service_network_name              = ""
        tags                              = {}
      }]
    }
  }
  expect_failures = [data.aws_vpc_endpoint_associations.overlap[0]]
}

# reference -> reference across connections: the key changes, so the rules are replaced.
run "conn_key_reference_tgw" {
  command = apply
  variables {
    enable_tgw = true
    sg_mode    = "reference"
  }
  assert {
    condition     = terraform_data.conn_key.input == "tgw"
    error_message = "conn_key follows the connection in reference mode"
  }
}

run "conn_key_reference_peering" {
  command = apply
  variables {
    enable_peering = true
    sg_mode        = "reference"
  }
  assert {
    condition     = terraform_data.conn_key.input == "peering"
    error_message = "conn_key changes with the connection, which replaces the reference rules"
  }
}

run "conn_key_cidr_is_stable" {
  command = apply
  variables {
    enable_tgw = true
  }
  assert {
    condition     = terraform_data.conn_key.input == "cidr"
    error_message = "cidr rules do not depend on the connection"
  }
}
