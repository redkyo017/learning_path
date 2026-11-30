locals {
  base    = data.terraform_remote_state.base.outputs
  service = one(data.terraform_remote_state.service[*].outputs) # null when origin_mode = none

  # try(): service state may be empty (applied once and destroyed). A missing
  # state file is handled by fileexists() in versions.tf.
  alb_arn      = try(local.service.alb_arn, null)
  alb_dns_name = try(local.service.alb_dns_name, null)

  # With a domain the origin leg is HTTPS on 443 to origin.<domain> (regional
  # certificate); without one it is HTTP on 80 to the ALB's DNS name (brief 04
  # section 3.4: one ALB port only, 55 of 60 SG rules).
  origin_https       = local.has_domain
  origin_domain_name = local.has_domain ? local.origin_name : local.alb_dns_name
  origin_policy      = local.origin_https ? "https-only" : "http-only"

  # Placeholder for origin_mode = none. .invalid is reserved by RFC 2606 and never
  # resolves, so no third party can receive the traffic. A request through this
  # origin fails with 502 or 504. CloudFront is not known to resolve the name at
  # create time: CHECK on the first apply; if the API rejects it, use another
  # reserved name such as origin.example.
  placeholder_origin = "origin-not-configured.invalid"

  origin_id = "app"

  # Managed policy IDs, brief 04 section 3.2 (URLs there).
  cache_policy_disabled     = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # Managed-CachingDisabled
  origin_policy_all_no_host = "b689b0a8-53d0-40ab-baf2-68738e2966ac" # Managed-AllViewerExceptHostHeader
}

data "aws_lb" "origin" {
  count = var.origin_mode != "none" && local.alb_arn != null ? 1 : 0
  arn   = local.alb_arn
}

# The service listener must speak what this layer's origin leg speaks: HTTP 80
# without a domain, HTTPS 443 with one. Without this a domain added while
# the service still listens on 80 gives 502/504 that no plan shows.
data "aws_lb_listener" "origin" {
  count = var.origin_mode != "none" && try(local.service.listener_arn, null) != null ? 1 : 0
  arn   = local.service.listener_arn
}

locals {
  alb_internal      = one(data.aws_lb.origin[*].internal) # null when absent
  alb_vpc_id        = one(data.aws_lb.origin[*].vpc_id)
  listener_port     = one(data.aws_lb_listener.origin[*].port)
  listener_protocol = one(data.aws_lb_listener.origin[*].protocol)
  want_port         = local.origin_https ? 443 : 80
  want_protocol     = local.origin_https ? "HTTPS" : "HTTP"
}

# All origin_mode preconditions in one place, so the VPC origin and the
# distribution can depend on it and nothing is created against a wrong ALB.
resource "terraform_data" "origin_guard" {
  input = var.origin_mode

  lifecycle {
    precondition {
      condition     = var.origin_mode == "none" || local.alb_arn != null
      error_message = "origin_mode = ${var.origin_mode} needs the service layer applied first (../service/terraform.tfstate with output alb_arn). Use origin_mode = none until then."
    }
    precondition {
      condition     = var.origin_mode != "vpc_origin" || local.alb_arn == null || local.alb_internal == true
      error_message = "origin_mode = vpc_origin needs an INTERNAL ALB: apply the service layer with alb_internal = true (Day 6 order: edge none -> service -> edge vpc_origin)."
    }
    precondition {
      condition     = var.origin_mode != "public_alb" || local.alb_arn == null || local.alb_internal == false
      error_message = "origin_mode = public_alb needs an internet-facing ALB: the service layer has alb_internal = true. Use vpc_origin, or set alb_internal = false."
    }
    precondition {
      condition     = local.alb_vpc_id == null || try(local.base.vpc_a_id, null) == null || local.alb_vpc_id == local.base.vpc_a_id
      error_message = "The service ALB is not in VPC A (base output vpc_a_id). CloudFront VPC origins here are same-account, same-VPC only."
    }
    precondition {
      condition     = local.listener_port == null || (local.listener_port == local.want_port && local.listener_protocol == local.want_protocol)
      error_message = "The service listener is ${coalesce(local.listener_protocol, "?")}:${coalesce(local.listener_port, 0)} but this layer's origin leg is ${local.want_protocol}:${local.want_port} (${local.has_domain ? "domain set" : "no domain"}). Apply service with cert_arn = cert_arn_regional when a domain is set, and with cert_arn = \"\" when it is not (see the README matrix)."
    }
  }
}

# --- VPC origin ---------------------------------------------------------------
# Targets the ALB by ARN. CloudFront makes service-managed ENIs and a service-managed
# SG in the ALB's subnets; the ALB SG admits the CloudFront prefix list (service layer).
# Deploy takes up to 15 minutes (brief 06 section 3.3), hence the timeouts.
#
# DELETE / REPLACE ORDER (read before changing origin_mode or the ALB):
#  * DeleteVpcOrigin returns 409 CannotDeleteEntityWhileInUse while any
#    distribution origin uses it, and the provider does not retry it.
#  * Terraform deletes a resource that has left the configuration BEFORE it
#    updates the resources that referenced it. So with origin_mode vpc_origin -> none
#    (count 1 -> 0) the VPC origin delete would run first and fail with 409, and
#    the distribution update that would free it waits behind it (verified with
#    terraform graph on a plan). create_before_destroy reverses the edge: the
#    delete waits for the distribution update (which waits for deployment).
#    A FULL destroy is different: dependents are destroyed first anyway.
#  * NAME: create_before_destroy briefly needs two VPC origins with the same name.
#    Nothing in the drills replaces this resource (a changed ALB ARN is an
#    update), but if one ever did, change name first.
#  * Changing the ALB (service alb_internal true<->false REPLACES the ALB, new ARN)
#    makes this resource an in-place update. AWS says an origin must be
#    disassociated from every distribution before it is edited (brief 06 section
#    3.3). Whether the provider does that for you is: CHECK. Plan order
#    avoids relying on it: edge to none (this resource removed) -> service replaces
#    the ALB -> edge to vpc_origin (created against the new ARN).
resource "aws_cloudfront_vpc_origin" "alb" {
  count = var.origin_mode == "vpc_origin" ? 1 : 0

  vpc_origin_endpoint_config {
    name                   = "${var.name_prefix}-alb"
    arn                    = local.alb_arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = local.origin_policy

    origin_ssl_protocols {
      quantity = 1
      items    = ["TLSv1.2"]
    }
  }

  timeouts {
    create = "30m"
    update = "30m"
    delete = "30m"
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [terraform_data.origin_guard]
}

# --- Cache policy for /cache/* -------------------------------------------------
# Honour the origin's Cache-Control and key nothing: no headers, no cookies, no
# query string. The managed UseOriginCacheControlHeaders policy would also work
# for TTLs but keys Host and ALL cookies (brief 04 section 3.2), which fragments
# the cache and forwards the viewer Host. min 0 so Cache-Control: no-store is
# honoured (CachingOptimized has min 1 and caches anyway). default 0 so a response
# without Cache-Control is not cached. max 86400 is a ceiling, not a target
# (design choice, not an AWS recommendation).
resource "aws_cloudfront_cache_policy" "origin_headers" {
  name        = "${var.name_prefix}-honour-origin-cache-control"
  comment     = "TTL from origin Cache-Control, 0 to 86400 s; keys no header, cookie or query string."
  min_ttl     = 0
  default_ttl = 0
  max_ttl     = 86400

  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_gzip   = true
    enable_accept_encoding_brotli = true

    cookies_config {
      cookie_behavior = "none"
    }
    headers_config {
      header_behavior = "none"
    }
    query_strings_config {
      query_string_behavior = "none"
    }
  }
}

# --- Distribution -------------------------------------------------------------
resource "aws_cloudfront_distribution" "main" {
  enabled         = true
  is_ipv6_enabled = true
  comment         = "${var.name_prefix} edge, origin ${var.origin_mode}"
  aliases         = local.has_domain ? [var.domain_name] : []

  # web_acl_id takes the WAFv2 web ACL ARN (not the id). null = no web ACL.
  # DELETE ORDER: a web ACL cannot be deleted while a distribution uses it
  # (WAFAssociatedItemException). On a full destroy the distribution goes first.
  # On the enable_waf true -> false toggle Terraform would delete the ACL BEFORE
  # updating the distribution that references it, so create_before_destroy is set
  # on aws_wafv2_web_acl.main (waf.tf): that makes the ACL delete wait for this
  # distribution update. Keep web_acl_id a direct reference to the ACL.
  web_acl_id = one(aws_wafv2_web_acl.main[*].arn)

  origin {
    origin_id   = local.origin_id
    domain_name = var.origin_mode == "none" ? local.placeholder_origin : local.origin_domain_name

    dynamic "custom_origin_config" {
      for_each = var.origin_mode == "vpc_origin" ? [] : [1]
      content {
        http_port              = 80
        https_port             = 443
        origin_protocol_policy = var.origin_mode == "none" ? "http-only" : local.origin_policy
        origin_ssl_protocols   = ["TLSv1.2"]
      }
    }

    dynamic "vpc_origin_config" {
      for_each = var.origin_mode == "vpc_origin" ? [1] : []
      content {
        vpc_origin_id = aws_cloudfront_vpc_origin.alb[0].id
      }
    }
  }

  # Default: never cache. /echo reflects request headers and /nocache, /readyz and
  # friends must reach the app every time. All methods allowed so POST bodies reach
  # the origin (the WAF size-rule exercise). The viewer Host is NOT forwarded
  # (AllViewerExceptHostHeader): CloudFront sets Host to the origin domain, which
  # is the name on the ALB certificate. Everything else is forwarded, not keyed.
  default_cache_behavior {
    target_origin_id         = local.origin_id
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods           = ["GET", "HEAD"]
    compress                 = true
    cache_policy_id          = local.cache_policy_disabled
    origin_request_policy_id = local.origin_policy_all_no_host
  }

  ordered_cache_behavior {
    path_pattern             = "/cache/*"
    target_origin_id         = local.origin_id
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["GET", "HEAD", "OPTIONS"]
    cached_methods           = ["GET", "HEAD"]
    compress                 = true
    cache_policy_id          = aws_cloudfront_cache_policy.origin_headers.id
    origin_request_policy_id = local.origin_policy_all_no_host
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    # Without a domain: the default *.cloudfront.net certificate. CloudFront then
    # forces the minimum protocol to TLSv1 whatever is set here (brief 04 section
    # 3.4), so no minimum_protocol_version is passed.
    cloudfront_default_certificate = local.has_domain ? null : true

    # With a domain: ACM certificate from us-east-1, SNI only (no per-IP fee).
    # TLSv1.2_2021 is an INFERENCE from the list of valid values (highest value
    # that is not one of the 2025 additions): brief 04 section 3.4. CHECK the
    # current "supported protocols and ciphers" page before teaching it as the
    # recommended value.
    acm_certificate_arn      = local.has_domain ? one(aws_acm_certificate_validation.use1[*].certificate_arn) : null
    ssl_support_method       = local.has_domain ? "sni-only" : null
    minimum_protocol_version = local.has_domain ? "TLSv1.2_2021" : null
  }

  depends_on = [terraform_data.origin_guard]
}
