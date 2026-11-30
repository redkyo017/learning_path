terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "profile" {
  type = string
}

variable "account_id" {
  type = string
}

variable "role_name" {
  type = string
}

provider "aws" {
  region              = "ap-southeast-1"
  profile             = var.profile
  allowed_account_ids = [var.account_id]
}

# The role was built by hand (role-drill.sh create-target). This block adopts it.
# Step 1: ./day01/drill-tf.sh import plan -generate-config-out=generated.tf   (Terraform writes the resource)
# Step 2: prune generated.tf, then ./day01/drill-tf.sh import plan until it says "1 to import, 0 to add/change/destroy".
import {
  to = aws_iam_role.imported
  id = var.role_name
}
