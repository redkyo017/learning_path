terraform {
  required_version = ">= 1.7.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # Constraint only. The arguments used here were read against provider 6.74.0
      # (published 2026-11-23). Nothing was downloaded or validated by the author.
      version = "~> 6.0"
    }
  }
}
