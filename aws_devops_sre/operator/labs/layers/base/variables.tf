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
  description = "Create the account B and overlap VPCs, B roles and the ECR pull policy."
  type        = bool
  default     = false
}

variable "az_ids" {
  description = "Two AZ IDs used for every subnet in both accounts. AZ names map to different physical zones per account; IDs do not."
  type        = list(string)
  default     = ["apse1-az1", "apse1-az2"]

  validation {
    condition     = length(var.az_ids) == 2 && length(distinct(var.az_ids)) == 2
    error_message = "az_ids must hold exactly two distinct AZ IDs."
  }
}

variable "diag_principal_arns" {
  description = "Principal ARNs (users or roles, not :root) allowed to assume the read-only diag role in A."
  type        = list(string)

  validation {
    condition     = length(var.diag_principal_arns) > 0 && alltrue([for p in var.diag_principal_arns : can(regex("^arn:aws:iam::[0-9]{12}:(user|role)/", p))])
    error_message = "Give at least one user or role ARN."
  }
}

variable "diag_external_id" {
  description = "sts:ExternalId required by both diag roles. Not a secret; it teaches the third-party pattern."
  type        = string
  default     = "opslab-diag"
}
