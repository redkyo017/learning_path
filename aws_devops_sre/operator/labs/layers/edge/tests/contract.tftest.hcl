# Offline proof of the edge layer contract. No AWS calls.
# Run: terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:ap-southeast-1:111111111111:certificate/00000000-0000-0000-0000-000000000002"
      domain_validation_options = [{
        domain_name           = "origin.lab.example.com"
        resource_record_name  = "_b.origin.lab.example.com."
        resource_record_type  = "CNAME"
        resource_record_value = "_b.acm-validations.aws."
      }]
    }
  }
  mock_resource "aws_acm_certificate_validation" {
    defaults = { certificate_arn = "arn:aws:acm:ap-southeast-1:111111111111:certificate/00000000-0000-0000-0000-000000000002" }
  }
  mock_resource "aws_cloudfront_vpc_origin" {
    defaults = {
      arn = "arn:aws:cloudfront::111111111111:vpcorigin/vo-0123456789abcdef"
      id  = "vo-0123456789abcdef"
    }
  }
  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      arn            = "arn:aws:cloudfront::111111111111:distribution/E1ABCDEFGHIJKL"
      id             = "E1ABCDEFGHIJKL"
      domain_name    = "d111111abcdef8.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
    }
  }
  mock_resource "aws_cloudfront_cache_policy" {
    defaults = { id = "11111111-2222-3333-4444-555555555555" }
  }
  mock_resource "aws_route53_record" {
    defaults = { fqdn = "lab.example.com" }
  }
}

mock_provider "aws" {
  alias = "use1"
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:us-east-1:111111111111:certificate/00000000-0000-0000-0000-000000000001"
      domain_validation_options = [{
        domain_name           = "lab.example.com"
        resource_record_name  = "_a.lab.example.com."
        resource_record_type  = "CNAME"
        resource_record_value = "_a.acm-validations.aws."
      }]
    }
  }
  mock_resource "aws_acm_certificate_validation" {
    defaults = { certificate_arn = "arn:aws:acm:us-east-1:111111111111:certificate/00000000-0000-0000-0000-000000000001" }
  }
  mock_resource "aws_wafv2_web_acl" {
    defaults = {
      arn = "arn:aws:wafv2:us-east-1:111111111111:global/webacl/opslab-edge/00000000-0000-0000-0000-000000000003"
      id  = "00000000-0000-0000-0000-000000000003"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:111111111111:log-group:aws-waf-logs-opslab-edge" }
  }
}

override_data {
  target = data.terraform_remote_state.base
  values = {
    outputs = { vpc_a_id = "vpc-aaaa" }
  }
}

override_data {
  target = data.aws_route53_zone.this[0]
  values = {
    name = "example.com."
  }
}

# The service state file must exist for the data source to be counted in; the
# fixture is never read (override_data replaces its outputs).
variables {
  profile_a          = "x"
  account_a_id       = "111111111111"
  service_state_path = "tests/service-fixture.json"
}

# --- origin_mode none: no service state at all ----------------------------------

run "none_no_domain_no_service_state_no_waf" {
  command = apply

  assert {
    condition     = length(data.terraform_remote_state.service) == 0
    error_message = "service state must not be read with origin_mode none"
  }
  assert {
    condition = alltrue([
      output.distribution_id != null, output.distribution_domain != null,
      output.web_acl_arn == null, output.web_acl_name == null, output.web_acl_id == null,
      output.vpc_origin_id == null, output.cert_arn_use1 == null, output.cert_arn_regional == null,
    ])
    error_message = "contract outputs: distribution exists, everything else null"
  }
  assert {
    condition = alltrue([
      length(aws_cloudfront_distribution.main.origin) == 1,
      one(aws_cloudfront_distribution.main.origin).domain_name == "origin-not-configured.invalid",
      length(one(aws_cloudfront_distribution.main.origin).custom_origin_config) == 1,
      length(one(aws_cloudfront_distribution.main.origin).vpc_origin_config) == 0,
    ])
    error_message = "none uses the placeholder custom origin"
  }
  assert {
    condition = alltrue([
      one(aws_cloudfront_distribution.main.viewer_certificate).cloudfront_default_certificate == true,
      one(aws_cloudfront_distribution.main.viewer_certificate).acm_certificate_arn == null,
      length(aws_cloudfront_distribution.main.aliases) == 0,
      length(aws_route53_record.alias_a) == 0, length(aws_route53_record.validation) == 0,
    ])
    error_message = "no domain: default certificate, no alias, no DNS"
  }
}

run "behaviours_default_uncached_cache_path_cached" {
  command = plan

  assert {
    condition = alltrue([
      one(aws_cloudfront_distribution.main.default_cache_behavior).cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad",
      one(aws_cloudfront_distribution.main.default_cache_behavior).viewer_protocol_policy == "redirect-to-https",
      one(aws_cloudfront_distribution.main.default_cache_behavior).origin_request_policy_id == "b689b0a8-53d0-40ab-baf2-68738e2966ac",
    ])
    error_message = "default behaviour: CachingDisabled, redirect to https, AllViewerExceptHostHeader"
  }
  assert {
    condition = alltrue([
      length(aws_cloudfront_distribution.main.ordered_cache_behavior) == 1,
      [for b in aws_cloudfront_distribution.main.ordered_cache_behavior : b.path_pattern][0] == "/cache/*",
      [for b in aws_cloudfront_distribution.main.ordered_cache_behavior : b.viewer_protocol_policy][0] == "redirect-to-https",
    ])
    error_message = "one ordered behaviour for /cache/*"
  }
  assert {
    condition = alltrue([
      aws_cloudfront_cache_policy.origin_headers.min_ttl == 0,
      aws_cloudfront_cache_policy.origin_headers.default_ttl == 0,
      one(aws_cloudfront_cache_policy.origin_headers.parameters_in_cache_key_and_forwarded_to_origin).cookies_config[0].cookie_behavior == "none",
      one(aws_cloudfront_cache_policy.origin_headers.parameters_in_cache_key_and_forwarded_to_origin).headers_config[0].header_behavior == "none",
      one(aws_cloudfront_cache_policy.origin_headers.parameters_in_cache_key_and_forwarded_to_origin).query_strings_config[0].query_string_behavior == "none",
    ])
    error_message = "cache policy: min 0, default 0, keys no Host/headers/cookies/query"
  }
}

run "none_with_domain" {
  command = apply
  variables {
    domain_name    = "lab.example.com"
    hosted_zone_id = "Z0000000000000000000"
  }

  assert {
    condition = alltrue([
      output.cert_arn_use1 == "arn:aws:acm:us-east-1:111111111111:certificate/00000000-0000-0000-0000-000000000001",
      output.cert_arn_regional == "arn:aws:acm:ap-southeast-1:111111111111:certificate/00000000-0000-0000-0000-000000000002",
      output.vpc_origin_id == null,
    ])
    error_message = "both certificates exist with a domain (regional one is needed before service)"
  }
  assert {
    condition     = aws_acm_certificate.use1[0].domain_name == "lab.example.com" && aws_acm_certificate.regional[0].domain_name == "origin.lab.example.com"
    error_message = "viewer cert for the domain, regional cert for origin.<domain>"
  }
  assert {
    condition = alltrue([
      one(aws_cloudfront_distribution.main.viewer_certificate).acm_certificate_arn == output.cert_arn_use1,
      one(aws_cloudfront_distribution.main.viewer_certificate).ssl_support_method == "sni-only",
      one(aws_cloudfront_distribution.main.viewer_certificate).minimum_protocol_version == "TLSv1.2_2021",
      contains(aws_cloudfront_distribution.main.aliases, "lab.example.com"),
    ])
    error_message = "domain: ACM cert, sni-only, TLSv1.2_2021, alias"
  }
  assert {
    condition     = length(aws_route53_record.alias_a) == 1 && length(aws_route53_record.alias_aaaa) == 1 && length(aws_route53_record.validation) == 2 && length(aws_route53_record.origin) == 0
    error_message = "alias A/AAAA, two validation records, no origin CNAME while origin_mode is none"
  }
}

# --- public_alb ----------------------------------------------------------------

run "public_alb_no_domain" {
  command = apply
  variables {
    origin_mode = "public_alb"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 80
      protocol = "HTTP"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = false
      vpc_id   = "vpc-aaaa"
    }
  }

  assert {
    condition = alltrue([
      one(aws_cloudfront_distribution.main.origin).domain_name == "opslab-alb-1.ap-southeast-1.elb.amazonaws.com",
      one(one(aws_cloudfront_distribution.main.origin).custom_origin_config).origin_protocol_policy == "http-only",
      one(one(aws_cloudfront_distribution.main.origin).custom_origin_config).http_port == 80,
      length(aws_cloudfront_vpc_origin.alb) == 0, output.vpc_origin_id == null,
    ])
    error_message = "public_alb without domain: custom origin at the ALB DNS name over HTTP 80"
  }
}

run "public_alb_with_domain" {
  command = apply
  variables {
    origin_mode    = "public_alb"
    domain_name    = "lab.example.com"
    hosted_zone_id = "Z0000000000000000000"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 443
      protocol = "HTTPS"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = false
      vpc_id   = "vpc-aaaa"
    }
  }

  assert {
    condition = alltrue([
      one(aws_cloudfront_distribution.main.origin).domain_name == "origin.lab.example.com",
      one(one(aws_cloudfront_distribution.main.origin).custom_origin_config).origin_protocol_policy == "https-only",
      one(one(aws_cloudfront_distribution.main.origin).custom_origin_config).https_port == 443,
    ])
    error_message = "public_alb with domain: HTTPS to origin.<domain>"
  }
  assert {
    condition     = aws_route53_record.origin[0].type == "CNAME" && aws_route53_record.origin[0].name == "origin.lab.example.com" && contains(aws_route53_record.origin[0].records, "opslab-alb-1.ap-southeast-1.elb.amazonaws.com")
    error_message = "origin.<domain> must CNAME to the ALB DNS name"
  }
}

# --- vpc_origin ----------------------------------------------------------------

run "vpc_origin_no_domain" {
  command = apply
  variables {
    origin_mode = "vpc_origin"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 80
      protocol = "HTTP"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = true
      vpc_id   = "vpc-aaaa"
    }
  }

  assert {
    condition = alltrue([
      output.vpc_origin_id == "vo-0123456789abcdef",
      one(aws_cloudfront_vpc_origin.alb[0].vpc_origin_endpoint_config).arn == "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef",
      one(aws_cloudfront_vpc_origin.alb[0].vpc_origin_endpoint_config).origin_protocol_policy == "http-only",
      one(aws_cloudfront_vpc_origin.alb[0].vpc_origin_endpoint_config).http_port == 80,
    ])
    error_message = "VPC origin targets the ALB ARN, HTTP 80 without a domain"
  }
  assert {
    condition = alltrue([
      length(one(aws_cloudfront_distribution.main.origin).vpc_origin_config) == 1,
      length(one(aws_cloudfront_distribution.main.origin).custom_origin_config) == 0,
      one(aws_cloudfront_distribution.main.origin).domain_name == "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com",
    ])
    error_message = "distribution origin uses vpc_origin_config only"
  }
}

run "vpc_origin_with_domain" {
  command = apply
  variables {
    origin_mode    = "vpc_origin"
    domain_name    = "lab.example.com"
    hosted_zone_id = "Z0000000000000000000"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 443
      protocol = "HTTPS"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = true
      vpc_id   = "vpc-aaaa"
    }
  }

  assert {
    condition = alltrue([
      one(aws_cloudfront_vpc_origin.alb[0].vpc_origin_endpoint_config).origin_protocol_policy == "https-only",
      one(aws_cloudfront_vpc_origin.alb[0].vpc_origin_endpoint_config).https_port == 443,
      one(aws_cloudfront_distribution.main.origin).domain_name == "origin.lab.example.com",
    ])
    error_message = "VPC origin with domain: https-only 443, origin domain origin.<domain>"
  }
}

# --- WAF -----------------------------------------------------------------------

run "waf_off_creates_nothing" {
  command = plan

  assert {
    condition     = length(aws_wafv2_web_acl.main) == 0 && length(aws_cloudwatch_log_group.waf) == 0 && length(aws_wafv2_web_acl_logging_configuration.main) == 0
    error_message = "enable_waf = false: no web ACL, log group or logging config"
  }
  assert {
    condition     = aws_cloudfront_distribution.main.web_acl_id == null
    error_message = "distribution has no web ACL"
  }
}

run "waf_count_mode" {
  command = apply
  variables {
    enable_waf = true
    rate_limit = 250
  }

  assert {
    condition = alltrue([
      output.web_acl_arn == "arn:aws:wafv2:us-east-1:111111111111:global/webacl/opslab-edge/00000000-0000-0000-0000-000000000003",
      output.web_acl_name == "opslab-edge", output.web_acl_id == "00000000-0000-0000-0000-000000000003",
      aws_cloudfront_distribution.main.web_acl_id == output.web_acl_arn,
    ])
    error_message = "web ACL outputs, attached by ARN"
  }
  assert {
    condition = alltrue([
      aws_wafv2_web_acl.main[0].scope == "CLOUDFRONT",
      length(aws_wafv2_web_acl.main[0].rule) == 3,
      alltrue([for r in aws_wafv2_web_acl.main[0].rule : one(r.visibility_config).sampled_requests_enabled && one(r.visibility_config).cloudwatch_metrics_enabled]),
      length(toset([for r in aws_wafv2_web_acl.main[0].rule : one(r.visibility_config).metric_name])) == 3,
      one(aws_wafv2_web_acl.main[0].visibility_config).sampled_requests_enabled,
    ])
    error_message = "CLOUDFRONT scope, 3 rules, sampled requests and a distinct metric per rule"
  }
  assert {
    condition = alltrue([
      length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "rate-per-ip" && length(one(r.action).count) == 1 && length(one(r.action).block) == 0]) == 1,
      length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "core-rule-set" && length(one(r.override_action).none) == 1 && length(one(r.override_action).count) == 0]) == 1,
      length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "known-bad-inputs" && length(one(r.override_action).none) == 1 && length(one(r.override_action).count) == 0]) == 1,
    ])
    error_message = "count mode: rate rule counts, managed groups keep override_action none"
  }
  assert {
    condition = alltrue([
      length(local.crs_rules) == 22, length(local.kbi_rules) == 20,
      length(toset([for r in aws_wafv2_web_acl.main[0].rule : [for o in one(one(r.statement).managed_rule_group_statement[*]).rule_action_override : o.name] if r.name == "core-rule-set"][0])) == 22,
      length(toset([for r in aws_wafv2_web_acl.main[0].rule : [for o in one(one(r.statement).managed_rule_group_statement[*]).rule_action_override : o.name] if r.name == "known-bad-inputs"][0])) == 20,
      alltrue([for r in aws_wafv2_web_acl.main[0].rule : alltrue([for o in one(one(r.statement).managed_rule_group_statement[*]).rule_action_override : length(one(o.action_to_use).count) == 1]) if r.name == "core-rule-set"]),
    ])
    error_message = "count mode: every rule of both managed groups is overridden to Count"
  }
  assert {
    condition = alltrue([
      can(regex("^[\\w+=:#@/\\-,\\.][\\w+=:#@/\\-,\\.\\s]+[\\w+=:#@/\\-,\\.]$", aws_wafv2_web_acl.main[0].description)),
      can(regex("^[\\w\\-]+$", aws_wafv2_web_acl.main[0].name)),
      alltrue([for r in aws_wafv2_web_acl.main[0].rule : can(regex("^[\\w\\-]+$", r.name)) && can(regex("^[\\w#:\\.\\-/]+$", one(r.visibility_config).metric_name))]),
      can(regex("^[\\w#:\\.\\-/]+$", one(aws_wafv2_web_acl.main[0].visibility_config).metric_name)),
      can(regex("^[\\.\\-_/#A-Za-z0-9]+$", aws_cloudwatch_log_group.waf[0].name)),
    ])
    error_message = "name, description, metric and log group names must match the WAFv2 and CloudWatch API patterns (the provider checks only length)"
  }
  assert {
    condition = alltrue([
      one([for r in aws_wafv2_web_acl.main[0].rule : one(one(r.statement).rate_based_statement).limit if r.name == "rate-per-ip"]) == 250,
      one([for r in aws_wafv2_web_acl.main[0].rule : one(one(r.statement).rate_based_statement).aggregate_key_type if r.name == "rate-per-ip"]) == "IP",
    ])
    error_message = "rate rule: limit from variable, aggregated by IP"
  }
  assert {
    condition = alltrue([
      aws_cloudwatch_log_group.waf[0].name == "aws-waf-logs-opslab-edge",
      aws_cloudwatch_log_group.waf[0].retention_in_days == 1,
      startswith(aws_cloudwatch_log_group.waf[0].name, "aws-waf-logs-"),
      contains(aws_wafv2_web_acl_logging_configuration.main[0].log_destination_configs, "arn:aws:logs:us-east-1:111111111111:log-group:aws-waf-logs-opslab-edge"),
    ])
    error_message = "log group aws-waf-logs-*, 1-day retention, wired to the logging config"
  }
}

run "waf_block_mode" {
  command = plan
  variables {
    enable_waf = true
    waf_mode   = "block"
  }

  assert {
    condition = alltrue([
      length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "rate-per-ip" && length(one(r.action).block) == 1 && length(one(r.action).count) == 0]) == 1,
      length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "core-rule-set" && length(one(r.override_action).none) == 1 && length(one(r.override_action).count) == 0]) == 1,
      length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "known-bad-inputs" && length(one(r.override_action).none) == 1 && length(one(one(r.statement).managed_rule_group_statement).rule_action_override) == 0]) == 1,
    ])
    error_message = "block mode: rate rule blocks, managed groups enforce, no per-rule overrides"
  }
}

run "waf_exception_off" {
  command = plan
  variables {
    enable_waf = true
    waf_mode   = "block"
  }
  assert {
    condition     = length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "size-body-outside-exception"]) == 0 && length(one([for r in aws_wafv2_web_acl.main[0].rule : one(one(r.statement).managed_rule_group_statement).rule_action_override if r.name == "core-rule-set"])) == 0
    error_message = "exception off, block mode: no exception rule, no rule override"
  }
}

run "waf_exception_on" {
  command = plan
  variables {
    enable_waf        = true
    waf_mode          = "block"
    exception_enabled = true
    exception_path    = "/echo"
  }

  assert {
    condition = alltrue([
      length(aws_wafv2_web_acl.main[0].rule) == 4,
      one([for r in aws_wafv2_web_acl.main[0].rule : r.priority if r.name == "size-body-outside-exception"]) > one([for r in aws_wafv2_web_acl.main[0].rule : r.priority if r.name == "core-rule-set"]),
    ])
    error_message = "exception rule exists and runs AFTER the CRS group (labels exist only for later rules)"
  }
  assert {
    condition = alltrue([
      length(one([for r in aws_wafv2_web_acl.main[0].rule : one(one(r.statement).managed_rule_group_statement).rule_action_override if r.name == "core-rule-set"])) == 1,
      one([for r in aws_wafv2_web_acl.main[0].rule : one(one(r.statement).managed_rule_group_statement).rule_action_override[*].name if r.name == "core-rule-set"])[0] == "SizeRestrictions_BODY",
    ])
    error_message = "block mode + exception: only CRS rule SizeRestrictions_BODY (upper-case rule name) is Count"
  }
  assert {
    condition     = jsonencode([for r in aws_wafv2_web_acl.main[0].rule : one(one(r.statement).and_statement).statement if r.name == "size-body-outside-exception"]) != "" && strcontains(jsonencode([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "size-body-outside-exception"]), "NORMALIZE_PATH") && strcontains(jsonencode([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "size-body-outside-exception"]), "EXACTLY")
    error_message = "exception path is an exact match after NORMALIZE_PATH"
  }
  assert {
    condition     = strcontains(jsonencode([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "size-body-outside-exception"]), "awswaf:managed:aws:core-rule-set:SizeRestrictions_Body") && strcontains(jsonencode([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "size-body-outside-exception"]), "/echo")
    error_message = "exception rule matches the core-rule-set label and the exception path"
  }
}

run "waf_exception_on_count_mode" {
  command = plan
  variables {
    enable_waf        = true
    waf_mode          = "count"
    exception_enabled = true
  }
  assert {
    condition = alltrue([
      contains([for o in one([for r in aws_wafv2_web_acl.main[0].rule : one(one(r.statement).managed_rule_group_statement[*]).rule_action_override if r.name == "core-rule-set"]) : o.name], "SizeRestrictions_BODY"),
      length([for r in aws_wafv2_web_acl.main[0].rule : r if r.name == "size-body-outside-exception" && length(one(r.action).count) == 1]) == 1,
    ])
    error_message = "count mode + exception: SizeRestrictions_BODY is Count and the exception rule counts"
  }
}

# --- illegal variables and preconditions ----------------------------------------

run "bad_origin_mode" {
  command = plan
  variables {
    origin_mode = "internet"
  }
  expect_failures = [var.origin_mode]
}

run "bad_waf_mode" {
  command = plan
  variables {
    waf_mode = "allow"
  }
  expect_failures = [var.waf_mode]
}

run "rate_limit_below_minimum" {
  command = plan
  variables {
    rate_limit = 5
  }
  expect_failures = [var.rate_limit]
}

run "exception_path_without_slash" {
  command = plan
  variables {
    exception_path = "echo"
  }
  expect_failures = [var.exception_path]
}

run "domain_without_zone" {
  command = plan
  variables {
    domain_name = "lab.example.com"
  }
  expect_failures = [var.hosted_zone_id]
}

run "zone_without_domain" {
  command = plan
  variables {
    hosted_zone_id = "Z0000000000000000000"
  }
  expect_failures = [var.hosted_zone_id]
}

run "domain_not_a_hostname" {
  command = plan
  variables {
    domain_name    = "Not A Domain"
    hosted_zone_id = "Z0000000000000000000"
  }
  expect_failures = [var.domain_name]
}

run "domain_outside_zone" {
  command = plan
  variables {
    domain_name    = "lab.other.org"
    hosted_zone_id = "Z0000000000000000000"
  }
  expect_failures = [aws_acm_certificate.use1]
}

run "vpc_origin_with_public_alb_refused" {
  command = plan
  variables {
    origin_mode = "vpc_origin"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 80
      protocol = "HTTP"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = false
      vpc_id   = "vpc-aaaa"
    }
  }
  expect_failures = [terraform_data.origin_guard]
}

run "public_alb_with_internal_alb_refused" {
  command = plan
  variables {
    origin_mode = "public_alb"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 80
      protocol = "HTTP"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = true
      vpc_id   = "vpc-aaaa"
    }
  }
  expect_failures = [terraform_data.origin_guard]
}

run "alb_in_other_vpc_refused" {
  command = plan
  variables {
    origin_mode = "vpc_origin"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 80
      protocol = "HTTP"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = true
      vpc_id   = "vpc-other"
    }
  }
  expect_failures = [terraform_data.origin_guard]
}

run "public_alb_without_service_state_refused" {
  command = plan
  variables {
    origin_mode = "public_alb"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {}
    }
  }
  expect_failures = [terraform_data.origin_guard]
}

run "public_alb_with_missing_service_state_file_refused" {
  command = plan
  variables {
    origin_mode        = "public_alb"
    service_state_path = "tests/does-not-exist.tfstate"
  }
  expect_failures = [terraform_data.origin_guard]
}

run "none_with_missing_service_state_file_ok" {
  command = plan
  variables {
    service_state_path = "tests/does-not-exist.tfstate"
  }
  assert {
    condition     = length(data.terraform_remote_state.service) == 0
    error_message = "none must not touch service state"
  }
}

run "listener_http_but_domain_set_refused" {
  command = plan
  variables {
    origin_mode    = "public_alb"
    domain_name    = "lab.example.com"
    hosted_zone_id = "Z0000000000000000000"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 80
      protocol = "HTTP"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = false
      vpc_id   = "vpc-aaaa"
    }
  }
  expect_failures = [terraform_data.origin_guard]
}

run "listener_https_but_no_domain_refused" {
  command = plan
  variables {
    origin_mode = "public_alb"
  }
  override_data {
    target = data.terraform_remote_state.service[0]
    values = {
      outputs = {
        alb_arn      = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab-alb/0123456789abcdef"
        listener_arn = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:listener/app/opslab-alb/0123456789abcdef/0123456789abcdef"
        alb_dns_name = "opslab-alb-1.ap-southeast-1.elb.amazonaws.com"
      }
    }
  }
  override_data {
    target = data.aws_lb_listener.origin[0]
    values = {
      port     = 443
      protocol = "HTTPS"
    }
  }
  override_data {
    target = data.aws_lb.origin[0]
    values = {
      internal = false
      vpc_id   = "vpc-aaaa"
    }
  }
  expect_failures = [terraform_data.origin_guard]
}
