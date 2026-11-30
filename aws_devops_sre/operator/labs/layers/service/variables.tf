variable "name_prefix" {
  description = "Prefix for every resource name."
  type        = string
  default     = "opslab"
}

variable "region" {
  description = "Region for all resources in this layer."
  type        = string
  default     = "ap-southeast-1"
}

variable "profile_a" {
  description = "AWS CLI profile for account A."
  type        = string
}

variable "profile_b" {
  description = "AWS CLI profile for account B. Required only when enable_account_b is true."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_account_b || var.profile_b != ""
    error_message = "profile_b must be set when enable_account_b is true."
  }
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
  description = "Account B ID (placeholder 222222222222). May be empty while enable_account_b is false."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_account_b || (can(regex("^[0-9]{12}$", var.account_b_id)) && var.account_b_id != var.account_a_id)
    error_message = "When enable_account_b is true, account_b_id must be 12 digits and differ from account_a_id."
  }
}

variable "enable_account_b" {
  description = "Create the partner service in account B."
  type        = bool
  default     = false
}

# --- Service -----------------------------------------------------------------

variable "image_tag" {
  description = "Tag of the app image in account A's ECR repo. ECR tags are immutable and the tag must already be pushed BEFORE apply, or tasks never start and the circuit breaker trips. Also sent to the app as VERSION."
  type        = string

  validation {
    condition     = length(var.image_tag) > 0
    error_message = "image_tag must not be empty."
  }
}

variable "desired_count" {
  description = "Initial task count. Applied at creation only: ECS ignores later changes of this value in Terraform (autoscaling owns it); change it with `aws ecs update-service --desired-count`."
  type        = number
  default     = 2
}

variable "deployment_strategy" {
  description = "ROLLING (circuit breaker, blue target group only) or BLUE_GREEN (two target groups, test listener on 9001)."
  type        = string
  default     = "ROLLING"

  validation {
    condition     = contains(["ROLLING", "BLUE_GREEN"], var.deployment_strategy)
    error_message = "deployment_strategy must be ROLLING or BLUE_GREEN."
  }
}

variable "bake_minutes" {
  description = "BLUE_GREEN only: minutes blue is kept after the traffic shift."
  type        = number
  default     = 2

  validation {
    condition     = var.bake_minutes >= 0 && floor(var.bake_minutes) == var.bake_minutes
    error_message = "bake_minutes must be a whole number of minutes (0 or more)."
  }
}

variable "dereg_delay" {
  description = "Target-group deregistration delay, seconds."
  type        = number
  default     = 30
}

variable "grace" {
  description = "ECS health check grace period, seconds."
  type        = number
  default     = 30
}

variable "stop_timeout" {
  description = "Container stopTimeout, seconds (Fargate 2-120). Keep it above drain_seconds + the longest expected request, or ECS SIGKILLs the task mid-drain. Not enforced, so you can break it on purpose."
  type        = number
  default     = 30

  validation {
    condition     = var.stop_timeout >= 2 && var.stop_timeout <= 120
    error_message = "stop_timeout must be 2-120 seconds on Fargate."
  }
}

variable "drain_seconds" {
  description = "App DRAIN_SECONDS: how long the app keeps serving after SIGTERM. Rule: stop_timeout > drain_seconds + longest request. Not enforced."
  type        = number
  default     = 20
}

variable "app_keepalive" {
  description = "App KEEPALIVE_SECONDS. Keep it above the ALB idle timeout (60 s) or idle connections produce 502."
  type        = number
  default     = 75
}

variable "app_ready" {
  description = "App READY env. false makes /readyz return 503 (the ALB health check reads /readyz), so every target goes unhealthy."
  type        = bool
  default     = true
}

variable "health_path" {
  description = "ALB target-group health check path. /readyz sees the app's readiness; /healthz would always be 200."
  type        = string
  default     = "/readyz"

  validation {
    condition     = startswith(var.health_path, "/")
    error_message = "health_path must start with /."
  }
}

variable "partner_cross_zone" {
  description = "Cross-zone load balancing on the partner NLB. Default on: lab stability with one task; traffic is tiny so inter-AZ data charges are negligible. Off + one task leaves one AZ node without a target (check how clients are affected: an NLB may also withdraw that zone's IP from its DNS name)."
  type        = bool
  default     = true
}

variable "app_port_override" {
  description = "Changes only the app's PORT env (app service only, never the partner). The container port, target group and security group stay on 8080, so a value other than 8080 is the Day 2 fault drill (nothing listens where the ALB looks). Follow the order in the README or you will see 200s, not 502."
  type        = number
  default     = 8080
}

# --- Ingress -------------------------------------------------------------------

variable "alb_internal" {
  description = "true puts the ALB in the private subnets. CHANGING THIS REPLACES THE ALB (new DNS name; see alb.tf)."
  type        = bool
  default     = false
}

variable "allow_cidrs" {
  description = "(Prefix /24 or narrower: 256 addresses is the widest range one person or office needs.) CIDRs allowed to reach the ALB in public mode, the test listener (9001) and, with enable_probe, the tasks on 8080. Your own /32, never 0.0.0.0/0."
  type        = list(string)

  validation {
    condition     = length(var.allow_cidrs) > 0 && alltrue([for c in var.allow_cidrs : can(cidrnetmask(c)) && tonumber(split("/", c)[1]) >= 24])
    error_message = "allow_cidrs needs valid IPv4 CIDRs of /24 or narrower (a /32 for you, at most a /24 office range). Wider ranges, 0.0.0.0/0 and /1 pairs are refused."
  }
}

variable "ingress_mode" {
  description = "public: allow_cidrs on 80 (and 443 with cert_arn). cloudfront_prefix_list: CloudFront origin-facing prefix list on ONE port (80, or 443 with cert_arn). vpc_origin: same rule, requires alb_internal = true."
  type        = string
  default     = "public"

  validation {
    condition     = contains(["public", "cloudfront_prefix_list", "vpc_origin"], var.ingress_mode)
    error_message = "ingress_mode must be public, cloudfront_prefix_list or vpc_origin."
  }
}

variable "cert_arn" {
  description = "Regional ACM certificate ARN (ap-southeast-1) for an HTTPS listener on 443. Empty = HTTP on 80 only."
  type        = string
  default     = ""

  validation {
    condition     = var.cert_arn == "" || can(regex("^arn:aws:acm:[a-z0-9-]+:[0-9]{12}:certificate/", var.cert_arn))
    error_message = "cert_arn must be empty or a regional ACM certificate ARN."
  }
}

variable "enable_probe" {
  description = "Open allow_cidrs to task port 8080 directly, in A and (if enabled) B, for one drill. Turn off afterwards."
  type        = bool
  default     = false
}

# --- Scaling -------------------------------------------------------------------

variable "scaling_mode" {
  description = "none | cpu | cpu_highres | requests | step. cpu_highres creates only the HighResolution policy; enable 20-second metrics with the Day 3 CLI step first. requests is illegal with BLUE_GREEN."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["none", "cpu", "cpu_highres", "requests", "step"], var.scaling_mode)
    error_message = "scaling_mode must be none, cpu, cpu_highres, requests or step."
  }
}

variable "min_capacity" {
  description = "Autoscaling minimum tasks."
  type        = number
  default     = 2
}

variable "max_capacity" {
  description = "Autoscaling maximum tasks."
  type        = number
  default     = 6

  validation {
    condition     = var.max_capacity >= var.min_capacity
    error_message = "max_capacity must be >= min_capacity."
  }
}
