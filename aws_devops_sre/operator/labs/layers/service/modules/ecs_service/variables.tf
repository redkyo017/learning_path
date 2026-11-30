variable "cluster_name" { type = string }
variable "service_name" { type = string }
variable "family" { type = string }
variable "log_group_name" { type = string }
variable "task_sg_name" { type = string }
variable "region" { type = string }
variable "image" { type = string }
variable "env" { type = map(string) }
variable "vpc_id" { type = string }
variable "subnet_ids" { type = list(string) }
variable "execution_role_arn" { type = string }
variable "task_role_arn" { type = string }

variable "container_port" {
  type    = number
  default = 8080
}

variable "cpu" {
  type    = number
  default = 256
}

variable "memory" {
  type    = number
  default = 512
}

variable "assign_public_ip" {
  description = "Tasks sit in public subnets and need a public IP to pull images (no NAT)."
  type        = bool
  default     = true
}

variable "ingress_sg_ids" {
  description = "Security groups allowed to reach the container port (the ALB SG)."
  type        = list(string)
  default     = []
}

variable "probe_cidrs" {
  description = "Extra CIDRs for the enable_probe drill; empty normally."
  type        = list(string)
  default     = []
}

variable "desired_count" {
  type    = number
  default = 2
}

variable "stop_timeout" {
  type    = number
  default = 30
}

variable "grace" {
  type    = number
  default = 30
}

variable "strategy" {
  type    = string
  default = "ROLLING"
}

variable "bake_minutes" {
  type    = number
  default = 2
}

variable "circuit_breaker" {
  description = "Deployment circuit breaker with rollback. Rolling deployments only."
  type        = bool
  default     = true
}

variable "alarm_names" {
  description = "CloudWatch alarms that fail (and roll back) a deployment. Empty = none."
  type        = list(string)
  default     = []
}

# Load balancer wiring. enable_lb is a plain bool so counts stay known at plan time.
variable "enable_lb" {
  type    = bool
  default = false
}

variable "advanced_config" {
  description = "Send load_balancer.advanced_configuration (ALB rules). false for an NLB-fronted service."
  type        = bool
  default     = true
}

variable "target_group_arn" {
  type    = string
  default = null
}

variable "alternate_target_group_arn" {
  type    = string
  default = null
}

variable "production_rule_arn" {
  type    = string
  default = null
}

variable "test_rule_arn" {
  type    = string
  default = null
}

variable "infrastructure_role_arn" {
  type    = string
  default = null
}
