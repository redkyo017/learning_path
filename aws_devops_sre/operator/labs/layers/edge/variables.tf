variable "name_prefix" {
  description = "Prefix for every resource name."
  type        = string
  default     = "opslab"
}

variable "region" {
  description = "Region of the default provider (the regional certificate lives here). CloudFront-only resources use us-east-1 through aws.use1."
  type        = string
  default     = "ap-southeast-1"
}

variable "profile_a" {
  description = "AWS CLI profile for account A."
  type        = string
}

variable "profile_b" {
  description = "Unused in this layer (no partner provider); kept so one shared tfvars file works for every layer."
  type        = string
  default     = ""
}

variable "account_a_id" {
  description = "Account A ID (placeholder 111111111111 in the example)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_a_id))
    error_message = "account_a_id must be 12 digits."
  }
}

variable "account_b_id" {
  description = "Unused in this layer; kept for the shared tfvars file."
  type        = string
  default     = ""
}

variable "enable_account_b" {
  description = "Unused in this layer; kept for the shared tfvars file."
  type        = bool
  default     = false
}

# --- Origin ------------------------------------------------------------------

variable "origin_mode" {
  description = "none = placeholder origin that always fails (no service needed); public_alb = custom origin at the service ALB (must be internet-facing); vpc_origin = CloudFront VPC origin at the service ALB (must be internal)."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["none", "public_alb", "vpc_origin"], var.origin_mode)
    error_message = "origin_mode must be none, public_alb or vpc_origin."
  }
}

variable "service_state_path" {
  description = "Path of the service layer's local state, relative to this layer. Change it only in tests."
  type        = string
  default     = "../service/terraform.tfstate"
}

# --- Domain (optional) -------------------------------------------------------

variable "domain_name" {
  description = "Public domain served by CloudFront (for example lab.example.com). Empty = no domain: default *.cloudfront.net certificate and an HTTP origin leg."
  type        = string
  default     = ""

  validation {
    condition     = var.domain_name == "" || can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", var.domain_name))
    error_message = "domain_name must be empty or a lower-case DNS name such as lab.example.com."
  }
}

variable "hosted_zone_id" {
  description = "ID of the PUBLIC Route 53 hosted zone that contains domain_name. Set both domain_name and hosted_zone_id, or neither."
  type        = string
  default     = ""

  validation {
    condition     = (var.domain_name == "") == (var.hosted_zone_id == "")
    error_message = "Set both domain_name and hosted_zone_id, or neither."
  }
}

# --- WAF ---------------------------------------------------------------------

variable "enable_waf" {
  description = "Create the CLOUDFRONT-scope web ACL (us-east-1), its log group and logging configuration, and attach it to the distribution."
  type        = bool
  default     = false
}

variable "waf_mode" {
  description = "count = every rule of both managed groups, the rate rule and the exception rule only count (tune first); block = they enforce."
  type        = string
  default     = "count"

  validation {
    condition     = contains(["count", "block"], var.waf_mode)
    error_message = "waf_mode must be count or block."
  }
}

variable "rate_limit" {
  description = "Requests per evaluation window (60 s) per source IP before the rate rule fires. Minimum 10 (AWS)."
  type        = number
  default     = 100

  validation {
    condition     = var.rate_limit >= 10 && var.rate_limit == floor(var.rate_limit)
    error_message = "rate_limit must be a whole number of at least 10."
  }
}

variable "exception_enabled" {
  description = "Day 5 false-positive fix: SizeRestrictions_BODY is counted instead of blocked, and a label-match rule re-applies it on every path except exception_path."
  type        = bool
  default     = false
}

variable "exception_path" {
  description = "The ONE exact path (after path normalisation) that may carry a request body larger than the CRS limit when exception_enabled is true. /echo is the app endpoint that reflects what it receives. /echo/ and /echo-x are not exempt."
  type        = string
  default     = "/echo"

  validation {
    condition     = startswith(var.exception_path, "/")
    error_message = "exception_path must start with /."
  }
}
