terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74.0"
    }
  }
}

# Default provider: account A, var.region. Holds the regional (ALB) certificate,
# the Route 53 records, the CloudFront distribution and the VPC origin
# (CloudFront and Route 53 are global APIs; any region works for them).
provider "aws" {
  region              = var.region
  profile             = var.profile_a
  allowed_account_ids = [var.account_a_id]

  default_tags {
    tags = {
      Project   = var.name_prefix
      ManagedBy = "terraform"
      Layer     = "edge"
    }
  }
}

# us-east-1, SAME account A, pinned like the default provider. Needed for the two
# things CloudFront can only use from us-east-1: the viewer ACM certificate and
# the CLOUDFRONT-scope web ACL (plus its aws-waf-logs-* log group).
# This layer has no account B provider.
provider "aws" {
  alias               = "use1"
  region              = "us-east-1"
  profile             = var.profile_a
  allowed_account_ids = [var.account_a_id]

  default_tags {
    tags = {
      Project   = var.name_prefix
      ManagedBy = "terraform"
      Layer     = "edge"
    }
  }
}

# Base layer outputs (local state). Read only for a sanity check on the origin
# ALB's VPC; it does not need service to exist.
data "terraform_remote_state" "base" {
  backend = "local"
  config = {
    path = "${path.module}/../base/terraform.tfstate"
  }
}

# Service layer outputs (local state), read ONLY when origin_mode != none, so
# the learner can apply this layer (origin_mode = "none") before service exists
# and again after service is destroyed. Never reads xacct.
data "terraform_remote_state" "service" {
  # fileexists(): with no state file at all the data source would fail before the
  # origin_guard could print its message. With count 0, alb_arn is null and the
  # guard explains what to apply first.
  count   = var.origin_mode == "none" || !fileexists("${path.module}/${var.service_state_path}") ? 0 : 1
  backend = "local"
  config = {
    path = "${path.module}/${var.service_state_path}"
  }
}
