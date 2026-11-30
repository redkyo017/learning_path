# Route 53 records for the domain. Only when domain_name and hosted_zone_id are set.
# (Certificate validation records are in acm.tf.)

# Alias to the distribution. Alias A/AAAA, never a CNAME at the apex.
# zone id and name come from the distribution, not from a literal.
resource "aws_route53_record" "alias_a" {
  count = local.has_domain ? 1 : 0

  zone_id = var.hosted_zone_id
  name    = var.domain_name
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.main.domain_name
    zone_id                = aws_cloudfront_distribution.main.hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "alias_aaaa" {
  count = local.has_domain ? 1 : 0

  zone_id = var.hosted_zone_id
  name    = var.domain_name
  type    = "AAAA"

  alias {
    name                   = aws_cloudfront_distribution.main.domain_name
    zone_id                = aws_cloudfront_distribution.main.hosted_zone_id
    evaluate_target_health = false
  }
}

# origin.<domain_name> -> the service ALB's DNS name, so the name CloudFront
# connects to matches the regional ACM certificate. For an INTERNAL ALB the DNS
# name is publicly resolvable and returns private IPs (brief 06 section 3.1):
# harmless, nothing outside the VPC can connect to them.
resource "aws_route53_record" "origin" {
  count = local.has_domain && var.origin_mode != "none" ? 1 : 0

  zone_id = var.hosted_zone_id
  name    = local.origin_name
  type    = "CNAME"
  ttl     = 60
  records = [local.alb_dns_name]

  depends_on = [terraform_data.origin_guard]
}
