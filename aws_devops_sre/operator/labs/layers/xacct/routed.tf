# Routes and security-group rules shared by the routed options (peering, TGW)
# and the A -> B rule that PrivateLink also needs. xacct owns every A <-> B rule:
# base and service ship none. All standalone rules.
#
# ONE resource per rule or route, with a conditional value, so swapping toggles
# (peering -> PrivateLink -> TGW, cidr -> reference) in a single apply updates or
# replaces the same address and can never create two identical rules in parallel
# (EC2 rejects a duplicate rule). A cidr <-> reference switch is a replace: EC2
# cannot change a rule's source type in place.
#
# A swap between connections (peering <-> TGW) deletes the old connection first,
# so BOTH directions are down until the new one is up. A reference rule goes
# stale when its connection is deleted (AWS), and the same address would not be
# recreated by a reference -> reference swap: terraform_data.conn_key changes with
# the connection and replace_triggered_by recreates the reference rules then.
#
# sg_mode = cidr (default): source is the peer VPC CIDR.
# sg_mode = reference: source is the peer's task SG written "<account>/<sg-id>".
#   - Peering: documented. https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html
#   - TGW: EXPERIMENT, inbound rules only, needs the flag on TGW and attachments.
#   - Provider 6.74.0 accepts the "<account>/<sg-id>" form (brief 07, settled).
#   - A reference needs an ACTIVE peering / available TGW attachment, so the rules
#     depend on the accepters. On destroy the rules go first.
#   - PrivateLink has no SG reference: it always uses the CIDR.

resource "terraform_data" "conn_key" {
  # cidr rules do not depend on the connection; reference rules do.
  input = local.by_ref && local.routed ? (local.peering ? "peering" : "tgw") : "cidr"
}

locals {
  r = local.routed ? 1 : 0

  # Tasks run in the PUBLIC subnets; the private tables hold the internal
  # ALB/NLB/endpoint ENIs.
  rt_a_all = local.routed ? concat([local.rt_pub_a], local.rt_priv_a) : []

  a_ref         = local.routed && local.by_ref
  a_to_b_src_sg = local.a_ref ? "${var.account_a_id}/${local.task_sg_a}" : null
  b_to_a_src_sg = local.a_ref ? "${var.account_b_id}/${local.partner_sg_b}" : null
}

# --- Routes (one per table; the target switches with the toggle) ---------------------

resource "aws_route" "a_to_b" {
  count                     = length(local.rt_a_all)
  route_table_id            = local.rt_a_all[count.index]
  destination_cidr_block    = local.vpc_b_cidr
  vpc_peering_connection_id = local.peering ? aws_vpc_peering_connection.this[0].id : null
  transit_gateway_id        = local.tgw ? aws_ec2_transit_gateway.this[0].id : null

  # A route to a pending connection or an unavailable attachment is rejected.
  depends_on = [
    aws_vpc_peering_connection_accepter.this,
    aws_ec2_transit_gateway_vpc_attachment.a,
    aws_ec2_transit_gateway_vpc_attachment_accepter.b,
  ]
}

resource "aws_route" "b_to_a" {
  provider                  = aws.partner
  count                     = local.r
  route_table_id            = local.rt_b
  destination_cidr_block    = local.vpc_a_cidr
  vpc_peering_connection_id = local.peering ? aws_vpc_peering_connection_accepter.this[0].id : null
  transit_gateway_id        = local.tgw ? aws_ec2_transit_gateway.this[0].id : null

  depends_on = [
    aws_vpc_peering_connection_accepter.this,
    aws_ec2_transit_gateway_vpc_attachment_accepter.b,
  ]
}

# --- SG rules -----------------------------------------------------------------------

# A -> B: the partner NLB SG (service layer) admits A's clients on the NLB listener (80).
# Routed: A's clients; PrivateLink: the client IP (or endpoint ENI) in A, also vpc_a_cidr.
resource "aws_vpc_security_group_ingress_rule" "partner_nlb_from_a" {
  provider          = aws.partner
  count             = local.routed || local.privlink ? 1 : 0
  security_group_id = local.nlb_sg_id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = local.a_ref ? null : local.vpc_a_cidr

  referenced_security_group_id = local.a_to_b_src_sg
  description                  = "A to partner NLB (${local.privlink ? "cidr" : var.sg_mode})"

  depends_on = [
    aws_vpc_peering_connection_accepter.this,
    aws_ec2_transit_gateway_vpc_attachment.a,
    aws_ec2_transit_gateway_vpc_attachment_accepter.b,
  ]

  lifecycle {
    replace_triggered_by = [terraform_data.conn_key]
  }
}

# B -> A: the (internal) ALB SG admits B's partner tasks on the ALB listener port.
resource "aws_vpc_security_group_ingress_rule" "alb_from_b" {
  count             = local.r
  security_group_id = local.alb_sg_id
  ip_protocol       = "tcp"
  from_port         = local.alb_port
  to_port           = local.alb_port
  cidr_ipv4         = local.a_ref ? null : local.vpc_b_cidr

  referenced_security_group_id = local.b_to_a_src_sg
  description                  = "B to ALB (${var.sg_mode})"

  depends_on = [
    aws_vpc_peering_connection_accepter.this,
    aws_ec2_transit_gateway_vpc_attachment.a,
    aws_ec2_transit_gateway_vpc_attachment_accepter.b,
  ]

  lifecycle {
    replace_triggered_by = [terraform_data.conn_key]
  }
}
