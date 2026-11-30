# Transit Gateway in A, shared to B with RAM, explicit accepts, explicit route
# table. Non-organization path (the spec keeps RAM org sharing OFF), so the
# receiver gets an invitation and must accept it (7 days for transit gateways).
# Org alternative: with RAM sharing enabled in Organizations and B in the org,
# there is no invitation: drop aws_ram_resource_share_accepter and the principal
# becomes the org or OU ARN. Not used here.
# https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html
#
# OVERLAP VPC: it reuses A's CIDR, so it cannot be attached usefully: a CIDR
# that overlaps an attached VPC is NOT propagated (silent: no error, no route).
# There is deliberately no attachment for it. Use Lattice (lattice.tf).
# https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html
#
# Subnets: one per AZ, in the SAME AZ IDs in both accounts (the guard checks).
# A's attachment uses the private subnets (ENIs only); B's uses its subnets.
#
# SG referencing over TGW (sg_mode = reference) is an EXPERIMENT. It needs
# the flag on the gateway AND on both attachments, supports inbound rules only,
# and is unsupported in AZ use1-az3, with PrivateLink endpoints, etc.
# The two flags are "enable" only when sg_mode = reference, never by default.
# https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html

locals {
  t       = local.tgw ? 1 : 0
  tgw_sgr = local.by_ref ? "enable" : "disable"
  tgw_arn = one(aws_ec2_transit_gateway.this[*].arn)
  tgw_id  = one(aws_ec2_transit_gateway.this[*].id)
}

resource "aws_ec2_transit_gateway" "this" {
  count       = local.t
  description = "${var.name_prefix} lab TGW (A), shared to B by RAM"

  # Explicit control: nothing is associated or propagated by default, and B's
  # attachment is not accepted automatically (the learner sees pending-acceptance).
  auto_accept_shared_attachments     = "disable"
  default_route_table_association    = "disable"
  default_route_table_propagation    = "disable"
  dns_support                        = "enable"
  security_group_referencing_support = local.tgw_sgr

  tags = { Name = "${var.name_prefix}-tgw" }

  depends_on = [terraform_data.guard]
}

resource "aws_ec2_transit_gateway_route_table" "this" {
  count              = local.t
  transit_gateway_id = aws_ec2_transit_gateway.this[0].id
  tags               = { Name = "${var.name_prefix}-tgw" }
}

# --- RAM share A -> B (explicit accept in B) -----------------------------------

resource "aws_ram_resource_share" "tgw" {
  count                     = local.t
  name                      = "${var.name_prefix}-tgw"
  allow_external_principals = true # organization sharing is off in RAM, so B is invited like a standalone account
}

resource "aws_ram_resource_association" "tgw" {
  count              = local.t
  resource_arn       = aws_ec2_transit_gateway.this[0].arn
  resource_share_arn = aws_ram_resource_share.tgw[0].arn
}

resource "aws_ram_principal_association" "tgw" {
  count              = local.t
  principal          = var.account_b_id
  resource_share_arn = aws_ram_resource_share.tgw[0].arn
}

resource "aws_ram_resource_share_accepter" "tgw" {
  provider  = aws.partner
  count     = local.t
  share_arn = aws_ram_principal_association.tgw[0].resource_share_arn

  depends_on = [aws_ram_resource_association.tgw]
}

# --- Attachments ----------------------------------------------------------------

resource "aws_ec2_transit_gateway_vpc_attachment" "a" {
  count              = local.t
  transit_gateway_id = aws_ec2_transit_gateway.this[0].id
  vpc_id             = local.vpc_a_id
  subnet_ids         = local.a_private
  dns_support        = "enable"

  # Table association and propagation are explicit below.
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
  security_group_referencing_support              = local.tgw_sgr

  tags = { Name = "${var.name_prefix}-a" }
}

# B creates its own attachment on the shared TGW. Creating it needs the share
# accepted first, and the consumer needs iam:CreateServiceLinkedRole
# (AWSServiceRoleForVPCTransitGateway) on first use.
# https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account
resource "aws_ec2_transit_gateway_vpc_attachment" "b" {
  provider           = aws.partner
  count              = local.t
  transit_gateway_id = aws_ec2_transit_gateway.this[0].id
  vpc_id             = local.vpc_b_id
  subnet_ids         = local.b_subnets
  dns_support        = "enable"

  # No default_route_table_* arguments here: for a TGW owned by another account
  # the provider reads them back as true and every plan would show drift (the
  # TGW defaults are already disabled, so they would do nothing anyway).
  security_group_referencing_support = local.tgw_sgr

  tags = { Name = "${var.name_prefix}-b-attach" }

  depends_on = [aws_ram_resource_share_accepter.tgw]
}

# The TGW owner accepts: pending-acceptance -> pending -> available.
resource "aws_ec2_transit_gateway_vpc_attachment_accepter" "b" {
  count                         = local.t
  transit_gateway_attachment_id = aws_ec2_transit_gateway_vpc_attachment.b[0].id

  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false

  tags = { Name = "${var.name_prefix}-b-accepted" }
}

# --- Route table: associate and propagate both, explicitly ------------------------

resource "aws_ec2_transit_gateway_route_table_association" "a" {
  count                          = local.t
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.a[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.this[0].id
}

resource "aws_ec2_transit_gateway_route_table_association" "b" {
  count                          = local.t
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment_accepter.b[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.this[0].id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "a" {
  count                          = local.t
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.a[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.this[0].id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "b" {
  count                          = local.t
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment_accepter.b[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.this[0].id
}

