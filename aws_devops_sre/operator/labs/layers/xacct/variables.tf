variable "name_prefix" {
  description = "Prefix for every resource name. The private zones are <name_prefix>.internal."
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
  description = "Required for everything in this layer. When false every toggle below must be off and every output is null."
  type        = bool
  default     = false
}

# --- Connection toggles (all default off: each one bills while it exists) ----

variable "enable_peering" {
  description = "VPC peering A <-> B (requester A, accepter B), both directions."
  type        = bool
  default     = false
}

variable "enable_tgw" {
  description = "Transit Gateway in A shared to B by RAM (non-organization path), both directions. Bills per attachment-hour."
  type        = bool
  default     = false
}

variable "enable_privatelink" {
  description = "PrivateLink both ways: partner NLB (B) -> endpoint in A, and NLB in A (ALB-type target) -> endpoint in B."
  type        = bool
  default     = false
}

variable "enable_lattice_service" {
  description = "NOT IMPLEMENTED in this layer (Day 8 stretch, done by hand). Setting it true fails a precondition."
  type        = bool
  default     = false
}

variable "enable_lattice_resource" {
  description = "VPC Lattice resource gateway + resource configuration in the overlap VPC (B), shared by RAM, resource endpoint in A."
  type        = bool
  default     = false
}

variable "sg_mode" {
  description = "cidr (default) or reference. reference makes the A<->B ingress rules name the peer's security group instead of its VPC CIDR. Documented to work over peering; over Transit Gateway it is an EXPERIMENT. Ignored by PrivateLink and Lattice (no SG reference exists across them)."
  type        = string
  default     = "cidr"

  validation {
    condition     = contains(["cidr", "reference"], var.sg_mode)
    error_message = "sg_mode must be cidr or reference."
  }
}

# --- Overlap workload (lattice resource only) ------------------------------------

variable "image_tag" {
  description = "Tag already pushed to account A's ECR repo; the overlap workload (account B) pulls it. Needed only with enable_lattice_resource."
  type        = string
  default     = ""
}

variable "health_path" {
  description = "Health check path for the NLB target groups that front the app (A's ALB and the overlap tasks). Use the same value as the service layer."
  type        = string
  default     = "/readyz"

  validation {
    condition     = startswith(var.health_path, "/")
    error_message = "health_path must start with /."
  }
}
