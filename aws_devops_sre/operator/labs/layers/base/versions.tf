terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74.0"
    }
  }
}

provider "aws" {
  region              = var.region
  profile             = var.profile_a
  allowed_account_ids = [var.account_a_id]

  default_tags {
    tags = {
      Project   = var.name_prefix
      ManagedBy = "terraform"
      Layer     = "base"
    }
  }
}

# Account B provider. Terraform configures every provider block it finds, and
# a stateful provider is also used to refresh and destroy resources already in
# state. So when enable_account_b = false it must FAIL CLOSED: it has no
# profile, only a dummy static key, no account pinning, and skips the STS
# calls. Any API call through it fails instead of silently hitting account A.
# With no B resource planned it is never called, so the default (A-only) path
# needs no B credentials. Consequence: to remove B, destroy the B resources
# while enable_account_b is still true, then flip the flag (see README).
provider "aws" {
  alias  = "partner"
  region = var.region

  profile    = var.enable_account_b ? var.profile_b : null
  access_key = var.enable_account_b ? null : "disabled"
  secret_key = var.enable_account_b ? null : "disabled"

  allowed_account_ids         = var.enable_account_b ? [var.account_b_id] : null
  skip_credentials_validation = !var.enable_account_b
  skip_requesting_account_id  = !var.enable_account_b
  skip_metadata_api_check     = !var.enable_account_b

  default_tags {
    tags = {
      Project   = var.name_prefix
      ManagedBy = "terraform"
      Layer     = "base"
    }
  }
}
