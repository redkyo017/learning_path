# Two certificates, both only when a domain is set.
#
#   use1      domain_name          us-east-1   served by CloudFront to viewers
#   regional  origin.<domain_name> var.region  served by the ALB to CloudFront
#
# A CloudFront certificate must be in us-east-1; an ALB certificate must be in the
# ALB's Region. The regional certificate is NOT for domain_name:
# that name points at CloudFront. CloudFront -> ALB over HTTPS needs a name that
# matches the certificate the ALB returns, and an *.elb.amazonaws.com name never
# matches an ACM public certificate (brief 04 section 3.3), so the origin leg uses
# origin.<domain_name> (a CNAME to the ALB, see dns.tf). Pass cert_arn_regional to
# the service layer's cert_arn variable.
#
# TEARDOWN: the service ALB listener holds the regional certificate and ACM
# refuses to delete a certificate in use (the provider retries ~20 min, then fails),
# while the VPC origin must go before the ALB. With a domain: edge origin_mode =
# none -> destroy service (or cert_arn = "") -> destroy edge. See the README.

locals {
  has_domain  = var.domain_name != ""
  origin_name = local.has_domain ? "origin.${var.domain_name}" : ""
}

data "aws_route53_zone" "this" {
  count   = local.has_domain ? 1 : 0
  zone_id = var.hosted_zone_id

  # private_zone is an input filter here, not a result (the schema marks it
  # optional only), so the layer cannot read it back to refuse a private zone.
  # Asking for a public zone is the best this data source offers. CHECK on the
  # first apply what the provider does when zone_id names a private zone: ACM
  # cannot validate through one (brief 04 section 3.1).
  private_zone = false
}

resource "aws_acm_certificate" "use1" {
  count    = local.has_domain ? 1 : 0
  provider = aws.use1

  domain_name       = var.domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = var.domain_name == trimsuffix(one(data.aws_route53_zone.this[*].name), ".") || endswith(var.domain_name, ".${trimsuffix(one(data.aws_route53_zone.this[*].name), ".")}")
      error_message = "domain_name is not inside the hosted zone hosted_zone_id. Records created there would never resolve."
    }
  }
}

resource "aws_acm_certificate" "regional" {
  count = local.has_domain ? 1 : 0

  domain_name       = local.origin_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

# One validation CNAME per certificate. Map KEYS are static (viewer, origin) and
# only the values come from ACM, so for_each is known at plan time whatever the
# provider reports. The two certificates have different names, so the records do
# not collide. allow_overwrite lets a re-created certificate (same token) reuse a
# leftover record. KEEP the records while the certificates are in use: ACM renews
# through them.
locals {
  validation_options = local.has_domain ? {
    viewer = one([for o in aws_acm_certificate.use1[0].domain_validation_options : o if o.domain_name == var.domain_name])
    origin = one([for o in aws_acm_certificate.regional[0].domain_validation_options : o if o.domain_name == local.origin_name])
  } : {}
}

resource "aws_route53_record" "validation" {
  for_each = local.validation_options

  zone_id         = var.hosted_zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

# These wait until ACM reports ISSUED. DNS validation can take hours and times
# out after 72 h (brief 04 section 3.1).
resource "aws_acm_certificate_validation" "use1" {
  count    = local.has_domain ? 1 : 0
  provider = aws.use1

  certificate_arn         = aws_acm_certificate.use1[0].arn
  validation_record_fqdns = [aws_route53_record.validation["viewer"].fqdn]
}

resource "aws_acm_certificate_validation" "regional" {
  count = local.has_domain ? 1 : 0

  certificate_arn         = aws_acm_certificate.regional[0].arn
  validation_record_fqdns = [aws_route53_record.validation["origin"].fqdn]
}
