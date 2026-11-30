variable "name_prefix" {
  description = "Prefix for every resource name."
  type        = string
  default     = "opslab"
}

variable "region" {
  description = "Region for all resources in this root."
  type        = string
  default     = "ap-southeast-1"
}

variable "profile_a" {
  description = "AWS CLI profile for account A (only pins the default provider; nothing here is created in A)."
  type        = string
}

variable "profile_b" {
  description = "AWS CLI profile for account B."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_account_b || var.profile_b != ""
    error_message = "profile_b must be set when enable_account_b is true."
  }
}

variable "account_a_id" {
  description = "Account A ID."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_a_id))
    error_message = "account_a_id must be 12 digits."
  }
}

variable "account_b_id" {
  description = "Account B ID."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_account_b || (can(regex("^[0-9]{12}$", var.account_b_id)) && var.account_b_id != var.account_a_id)
    error_message = "When enable_account_b is true, account_b_id must be 12 digits and differ from account_a_id."
  }
}

variable "enable_account_b" {
  description = "Create the partner service in account B. The capstone needs it; with false this root creates nothing."
  type        = bool
  default     = false
}

variable "image_tag" {
  description = "Tag of the app image in account A's ECR repo. Empty = read the first line of labs/out/image_tag (written by build-push.sh). tf.sh does not pass an image tag to this root."
  type        = string
  default     = ""
}

variable "image_tag_file" {
  description = "File read when image_tag is empty."
  type        = string
  default     = "../../out/image_tag"
}

variable "probe_cidrs" {
  description = "CIDRs allowed to reach the partner task port 8080 directly (check.sh uses this for the B-reaches-A test). Empty = closed. Pass it per command: ./tf.sh partner apply -var 'probe_cidrs=[\"<your MY_IP_CIDR>\"]' ; a later apply without it closes the port again."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.probe_cidrs : can(cidrnetmask(c)) && tonumber(split("/", c)[1]) >= 24])
    error_message = "probe_cidrs needs valid IPv4 CIDRs of /24 or narrower (your own /32). 0.0.0.0/0 is refused."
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
  description = "Container stopTimeout, seconds."
  type        = number
  default     = 30
}

variable "partner_cross_zone" {
  description = "Cross-zone load balancing on the partner NLB (on: one task, two AZ nodes)."
  type        = bool
  default     = true
}
