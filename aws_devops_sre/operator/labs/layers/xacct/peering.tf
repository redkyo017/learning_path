# VPC peering, A (requester) <-> B (accepter). Both directions.
# Source: https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html
# A cross-account request stays pending-acceptance until B accepts and expires
# after 7 days; the accepter below is that step, kept as its own resource.

locals {
  p = local.peering ? 1 : 0
}

resource "aws_vpc_peering_connection" "this" {
  count         = local.p
  vpc_id        = local.vpc_a_id
  peer_vpc_id   = local.vpc_b_id
  peer_owner_id = var.account_b_id
  # auto_accept stays false: it only works inside one account. B accepts below.
  auto_accept = false
  tags        = { Name = "${var.name_prefix}-a-to-b" }

  depends_on = [terraform_data.guard]
}

resource "aws_vpc_peering_connection_accepter" "this" {
  provider                  = aws.partner
  count                     = local.p
  vpc_peering_connection_id = aws_vpc_peering_connection.this[0].id
  auto_accept               = true # this resource IS the accept step in B
  tags                      = { Name = "${var.name_prefix}-b-from-a" }
}

# Each owner sets its own side, and only when the connection is active.
# Needed only if a hostname must resolve to a PRIVATE IP across the link; the
# friendly names (dns.tf) do not need it. Both VPCs have DNS support + hostnames.
# https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-dns.html
resource "aws_vpc_peering_connection_options" "requester" {
  count                     = local.p
  vpc_peering_connection_id = aws_vpc_peering_connection_accepter.this[0].id

  requester {
    allow_remote_vpc_dns_resolution = true
  }
}

resource "aws_vpc_peering_connection_options" "accepter" {
  provider                  = aws.partner
  count                     = local.p
  vpc_peering_connection_id = aws_vpc_peering_connection_accepter.this[0].id

  accepter {
    allow_remote_vpc_dns_resolution = true
  }
}

