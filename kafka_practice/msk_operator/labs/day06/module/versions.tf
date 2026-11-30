terraform {
  # 1.9 or newer: a variable validation may read another variable (used by the guardrails).
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # Constraint only. The arguments used here were read against provider 6.74.0
      # (published 2026-11-23). Nothing was downloaded or validated by the author.
      version = "~> 6.0"
    }
  }
}
