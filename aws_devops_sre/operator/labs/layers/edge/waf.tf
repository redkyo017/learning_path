# CLOUDFRONT-scope web ACL. Must be created in us-east-1 (brief 05 section 3.1),
# so every resource here uses provider aws.use1. Attached to the distribution by
# web_acl_id (cloudfront.tf), not by a separate association resource.
#
# waf_mode = count : nothing blocks. Both managed groups keep override_action none
#                    and EVERY rule in them is overridden to Count with
#                    rule_action_override, so an early match cannot hide a later
#                    rule (a group-level Count override is not meant for testing:
#                    https://docs.aws.amazon.com/waf/latest/developerguide/web-acl-rule-group-override-options.html
#                    and brief 05 section 3.3). The rate rule and the exception rule
#                    count too.
# waf_mode = block : managed groups and custom rules enforce their own actions.
#                    8 of the 20 known-bad-inputs rules are Count BY DEFAULT in
#                    AWS's group (ApacheMod_HTTP2, Java4Shell_x4, Ruby2Shell_x3);
#                    block mode does not turn them into Block.
#
# Rule order (lower number runs first):
#   10 rate limit per source IP      (a terminating Allow later must not skip it)
#   20 AWSManagedRulesKnownBadInputsRuleSet
#   30 AWSManagedRulesCommonRuleSet  (CRS, 700 WCU)
#   40 size-body-outside-exception   (only with exception_enabled; needs the CRS label,
#                                     which exists only for rules AFTER the group)

locals {
  # Rule names of the two groups, from https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html
  # read 2026-11-29 (spelling and case exactly as the page). The groups are
  # unversioned here, so AWS may add rules: a new rule is not overridden (it
  # enforces even in count mode) until it is added below. A name AWS removed, or a
  # typo, is SILENTLY IGNORED by AWS WAF (API_RuleActionOverride): that rule keeps
  # its own action, usually Block, while the layer says "count". Nothing here can
  # detect it, so verify with `aws wafv2 describe-managed-rule-group` (read-only) or
  # per-rule CloudWatch metrics, and update the list from the page.
  crs_rules = [
    "NoUserAgent_HEADER", "UserAgent_BadBots_HEADER", "SizeRestrictions_QUERYSTRING",
    "SizeRestrictions_Cookie_HEADER", "SizeRestrictions_BODY", "SizeRestrictions_URIPATH",
    "EC2MetaDataSSRF_BODY", "EC2MetaDataSSRF_COOKIE", "EC2MetaDataSSRF_URIPATH",
    "EC2MetaDataSSRF_QUERYARGUMENTS", "GenericLFI_QUERYARGUMENTS", "GenericLFI_URIPATH",
    "GenericLFI_BODY", "RestrictedExtensions_URIPATH", "RestrictedExtensions_QUERYARGUMENTS",
    "GenericRFI_QUERYARGUMENTS", "GenericRFI_BODY", "GenericRFI_URIPATH",
    "CrossSiteScripting_COOKIE", "CrossSiteScripting_QUERYARGUMENTS", "CrossSiteScripting_BODY",
    "CrossSiteScripting_URIPATH",
  ]
  kbi_rules = [
    "JavaDeserializationRCE_HEADER", "JavaDeserializationRCE_BODY", "JavaDeserializationRCE_URIPATH",
    "JavaDeserializationRCE_QUERYSTRING", "Host_localhost_HEADER", "PROPFIND_METHOD",
    "ExploitablePaths_URIPATH", "Log4JRCE_HEADER", "Log4JRCE_QUERYSTRING", "Log4JRCE_BODY",
    "Log4JRCE_URIPATH", "ReactJSRCE_BODY", "ApacheMod_HTTP2", "Java4Shell_BODY",
    "Java4Shell_QUERYARGUMENTS", "Java4Shell_HEADER", "Java4Shell_AUTHORIZATION_HEADER",
    "Ruby2Shell_METHODOVERRIDE_HEADER", "Ruby2Shell_MethodOverride_BODY", "Ruby2Shell_MULTIPARTMETHOD",
  ]

  # Which rules are Count. Count mode: all of them. Block mode: only the CRS size
  # rule when the exception is on (the exception rule re-applies it, see below).
  crs_count = var.waf_mode == "count" ? local.crs_rules : (var.exception_enabled ? ["SizeRestrictions_BODY"] : [])
  kbi_count = var.waf_mode == "count" ? local.kbi_rules : []

  waf_block = var.waf_mode == "block"

  # Label added by CRS rule SizeRestrictions_BODY. The RULE name is upper-case
  # (SizeRestrictions_BODY), the LABEL is not. Spelling is core-rule-set (brief 05
  # section 3.3: an older whitepaper writes core-ruleset). Read the real label from
  # a log record's "labels" field before trusting this string.
  size_label = "awswaf:managed:aws:core-rule-set:SizeRestrictions_Body"
}

resource "aws_wafv2_web_acl" "main" {
  count    = var.enable_waf ? 1 : 0
  provider = aws.use1

  # create_before_destroy is for DELETE ORDER, not for replacement. On the
  # enable_waf true -> false toggle Terraform would otherwise delete the ACL before
  # updating the distribution that still references it, and DeleteWebACL fails with
  # WAFAssociatedItemException. With it the ACL delete waits for the distribution
  # update. A full destroy removes the distribution first regardless; the two paths
  # differ. NAME: the name is fixed and cannot be changed in place, so a REPLACEMENT
  # under create_before_destroy would try to create a second ACL with the same
  # name and fail. Nothing in the drills replaces the ACL; if you must, change
  # name_prefix or set enable_waf = false, apply, then true.
  lifecycle {
    create_before_destroy = true
  }

  name = "${var.name_prefix}-edge"
  # Description pattern in the WAFv2 API: ^[\w+=:#@/\-,\.][\w+=:#@/\-,\.\s]+[\w+=:#@/\-,\.]$
  # (no parentheses; the provider only checks the length, so validate cannot catch it).
  description = "${var.name_prefix} edge web ACL, ${var.waf_mode} mode"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.name_prefix}-edge"
    sampled_requests_enabled   = true
  }

  rule {
    name     = "rate-per-ip"
    priority = 10

    action {
      dynamic "block" {
        for_each = local.waf_block ? [1] : []
        content {}
      }
      dynamic "count" {
        for_each = local.waf_block ? [] : [1]
        content {}
      }
    }

    statement {
      # In a CLOUDFRONT-scope ACL the source IP IS the client IP, so plain IP
      # aggregation is right (brief 05 section 3.4). Do not use FORWARDED_IP here.
      rate_based_statement {
        limit              = var.rate_limit
        aggregate_key_type = "IP"
        # 60 s window so a curl loop can trip it during a lab (design choice).
        evaluation_window_sec = 60
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.name_prefix}-rate-per-ip"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "known-bad-inputs"
    priority = 20

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesKnownBadInputsRuleSet"

        dynamic "rule_action_override" {
          for_each = toset(local.kbi_count)
          content {
            name = rule_action_override.value
            action_to_use {
              count {}
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.name_prefix}-known-bad-inputs"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "core-rule-set"
    priority = 30

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesCommonRuleSet"

        # Per-rule Count overrides (never disable the group). Override
        # names are RULE names (upper-case BODY), not label spellings. In both modes
        # SizeRestrictions_BODY is Count when exception_enabled.
        dynamic "rule_action_override" {
          for_each = toset(local.crs_count)
          content {
            name = rule_action_override.value
            action_to_use {
              count {}
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.name_prefix}-core-rule-set"
      sampled_requests_enabled   = true
    }
  }

  # Exception rule (knowledge-centre pattern, brief 05 section 2): the CRS size rule
  # is counted, so a large body passes it. This rule gives that rule's label its
  # teeth everywhere EXCEPT exception_path: label present AND normalised uri path is
  # not exactly exception_path -> block (count in count mode).
  dynamic "rule" {
    for_each = var.exception_enabled ? [1] : []
    content {
      name     = "size-body-outside-exception"
      priority = 40

      action {
        dynamic "block" {
          for_each = local.waf_block ? [1] : []
          content {}
        }
        dynamic "count" {
          for_each = local.waf_block ? [] : [1]
          content {}
        }
      }

      statement {
        and_statement {
          statement {
            label_match_statement {
              scope = "LABEL"
              key   = local.size_label
            }
          }
          statement {
            not_statement {
              statement {
                byte_match_statement {
                  search_string         = var.exception_path
                  positional_constraint = "EXACTLY"
                  field_to_match {
                    uri_path {}
                  }
                  # Normalise first: /a/../echo and //echo both become /echo and ARE exempt (they
                  # are the same path to the app); /echo/ and /echo-x are not.
                  text_transformation {
                    priority = 0
                    type     = "NORMALIZE_PATH"
                  }
                }
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.name_prefix}-size-body-outside-exception"
        sampled_requests_enabled   = true
      }
    }
  }
}

# --- Logging -------------------------------------------------------------------
# The name MUST start with aws-waf-logs- and the group MUST be in us-east-1 for a
# CLOUDFRONT-scope ACL, or the logs do not arrive (what you see instead: check).
# 1-day retention (global constraint). No encryption key: lab data, 1 day.
resource "aws_cloudwatch_log_group" "waf" {
  count    = var.enable_waf ? 1 : 0
  provider = aws.use1

  name              = "aws-waf-logs-${var.name_prefix}-edge"
  retention_in_days = 1
}

# No aws_cloudwatch_log_resource_policy here: per brief 05 section 3.2
# PutLoggingConfiguration makes WAF create the policy itself (the caller needs
# logs:PutResourcePolicy). Account limit: 10 CloudWatch Logs resource policies per
# Region; if the apply fails with a resource-policy error, count them in us-east-1.
# CHECK on first apply that the provider needs no explicit policy.
#
# DELETE ORDER: on the enable_waf toggle the logging configuration is deleted with
# the ACL; the ACL delete waits for the distribution update (create_before_destroy
# on the ACL, see above).
resource "aws_wafv2_web_acl_logging_configuration" "main" {
  count    = var.enable_waf ? 1 : 0
  provider = aws.use1

  resource_arn = aws_wafv2_web_acl.main[0].arn
  # WAF wants the ARN without a trailing :* ; trimsuffix is safe either way
  # (whether provider 6.74.0 returns :* is a "check" in brief 05).
  log_destination_configs = [trimsuffix(aws_cloudwatch_log_group.waf[0].arn, ":*")]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }
  redacted_fields {
    single_header {
      name = "cookie"
    }
  }
}
