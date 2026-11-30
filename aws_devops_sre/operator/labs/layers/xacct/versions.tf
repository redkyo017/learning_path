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
      Layer     = "xacct"
    }
  }
}

# Account B provider: fails closed when enable_account_b = false (dummy key, no
# profile, no fallback to A). Teardown rule: destroy the B resources while
# the flag is still true, then flip it.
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
      Layer     = "xacct"
    }
  }
}

# Local remote state of the layers below. xacct reads base always and service
# only when a routed or PrivateLink toggle needs the ALB or the partner NLB.
# Nothing reads xacct state.
data "terraform_remote_state" "base" {
  backend = "local"
  config = {
    path = "${path.module}/../base/terraform.tfstate"
  }
}

data "terraform_remote_state" "service" {
  count   = local.need_service ? 1 : 0
  backend = "local"
  config = {
    path = "${path.module}/../service/terraform.tfstate"
  }
}
