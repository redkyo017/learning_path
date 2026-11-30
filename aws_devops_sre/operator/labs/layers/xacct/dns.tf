# Friendly names: one private hosted zone <name_prefix>.internal PER VPC, each
# created in the account that owns the VPC, so no cross-account association is
# needed. The contents differ per direction. A name whose toggle is off has no
# record and resolves to nothing (NXDOMAIN).
#
#   toggle                  zone in A (vpc A)                      zone in B (vpc B)
#   peering / tgw           partner -> partner NLB DNS name        team -> ALB DNS name (internal ALB)
#   privatelink             partner -> endpoint (A) DNS name       team -> endpoint (B) DNS name
#   lattice_resource        overlap -> resource endpoint DNS name  (no zone)
#   none                    (no zone)                              (no zone)
#
# Peering and TGW need no zone association: each zone is attached to its own VPC.
# A TGW does not resolve a peer VPC's private zone names, and a zone is not
# resolvable from a VPC it is not associated with, which is why both exist.
# https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html
# CNAMEs target internal load balancer names, which resolve to private IPs.

locals {
  a_zone_id = one(aws_route53_zone.a[*].zone_id)
  b_zone_id = one(aws_route53_zone.b[*].zone_id)

  partner_target = (
    local.routed ? local.nlb_dns :
    local.privlink ? try(data.aws_vpc_endpoint.partner[0].dns_entry[0].dns_name, "") :
    null
  )
  team_target = (
    local.routed ? local.alb_dns :
    local.privlink ? try(data.aws_vpc_endpoint.team[0].dns_entry[0].dns_name, "") :
    null
  )
  overlap_target = local.lattice_r ? try(data.aws_vpc_endpoint_associations.overlap[0].associations[0].dns_entry[0].dns_name, "") : null
}

# The postconditions and the locals below tolerate a null or empty list on
# purpose: the provider returns null when nothing is there, and a bare length()
# or [0] would make `terraform destroy` fail while resources keep billing. The
# "" fallback is never written: a normal apply stops at the postcondition.
#
# PrivateLink names are read AFTER the connection is accepted: a pending
# endpoint may have no DNS entries yet (check), and an empty list must stop the
# apply with a clear message rather than write a null record.
data "aws_vpc_endpoint" "partner" {
  count      = local.privlink ? 1 : 0
  id         = aws_vpc_endpoint.partner[0].id
  depends_on = [aws_vpc_endpoint_connection_accepter.partner]

  lifecycle {
    postcondition {
      condition     = try(length(self.dns_entry) > 0, false)
      error_message = "The A-side endpoint to the partner service has no DNS entries (state ${self.state}). Check that the connection was accepted."
    }
  }
}

data "aws_vpc_endpoint" "team" {
  provider   = aws.partner
  count      = local.privlink ? 1 : 0
  id         = aws_vpc_endpoint.team[0].id
  depends_on = [aws_vpc_endpoint_connection_accepter.team]

  lifecycle {
    postcondition {
      condition     = try(length(self.dns_entry) > 0, false)
      error_message = "The B-side endpoint to the team service has no DNS entries (state ${self.state}). Check that the connection was accepted."
    }
  }
}

# A resource endpoint's DNS name is read at the association level (describe-vpc-endpoint-associations),
# not from describe-vpc-endpoints.
# https://aws.amazon.com/blogs/networking-and-content-delivery/managing-dns-resolution-with-amazon-vpc-lattice-and-vpc-resources/
data "aws_vpc_endpoint_associations" "overlap" {
  count           = local.lattice_r ? 1 : 0
  vpc_endpoint_id = aws_vpc_endpoint.overlap[0].id

  lifecycle {
    postcondition {
      condition     = try(length(self.associations[0].dns_entry) > 0, false)
      error_message = "The Lattice resource endpoint has no association DNS entry yet. Wait for the endpoint to be available and apply again."
    }
  }
}

resource "aws_route53_zone" "a" {
  count         = local.zone_a ? 1 : 0
  name          = local.zone_name
  comment       = "${var.name_prefix} friendly names seen from VPC A"
  force_destroy = true

  vpc {
    vpc_id = local.vpc_a_id
  }

  depends_on = [terraform_data.guard]
}

resource "aws_route53_zone" "b" {
  provider      = aws.partner
  count         = local.zone_b ? 1 : 0
  name          = local.zone_name
  comment       = "${var.name_prefix} friendly names seen from VPC B"
  force_destroy = true

  vpc {
    vpc_id = local.vpc_b_id
  }

  depends_on = [terraform_data.guard]
}

resource "aws_route53_record" "partner" {
  count   = local.routed || local.privlink ? 1 : 0
  zone_id = local.a_zone_id
  name    = "partner.${local.zone_name}"
  type    = "CNAME"
  ttl     = 30
  records = [local.partner_target]
}

resource "aws_route53_record" "overlap" {
  count   = local.lattice_r ? 1 : 0
  zone_id = local.a_zone_id
  name    = "overlap.${local.zone_name}"
  type    = "CNAME"
  ttl     = 30
  records = [local.overlap_target]
}

resource "aws_route53_record" "team" {
  provider = aws.partner
  count    = local.routed || local.privlink ? 1 : 0
  zone_id  = local.b_zone_id
  name     = "team.${local.zone_name}"
  type     = "CNAME"
  ttl      = 30
  records  = [local.team_target]
}
