variable "name" {
  description = "Base name for all resources, e.g. \"demo-app\"."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}[a-z0-9]$", var.name))
    error_message = "name must be 3-32 characters: lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "environment" {
  description = "Deployment environment: dev, staging or prod."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}

variable "vpc_id" {
  description = "VPC for the security groups and the database."
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets (at least two, in different availability zones) for the database."
  type        = list(string)

  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "RDS needs subnets in at least two availability zones."
  }
}

variable "allowed_cidr_blocks" {
  description = "Networks that may reach the web tier on HTTPS (443), e.g. the load balancer's subnets or a VPN. Public traffic belongs behind a load balancer or CDN, not directly on the instances."
  type        = list(string)

  validation {
    condition     = length(var.allowed_cidr_blocks) > 0 && alltrue([for c in var.allowed_cidr_blocks : can(cidrhost(c, 0))])
    error_message = "allowed_cidr_blocks must contain at least one valid CIDR block."
  }

  validation {
    condition     = !anytrue([for c in var.allowed_cidr_blocks : endswith(c, "/0")])
    error_message = "allowed_cidr_blocks must not contain 0.0.0.0/0 or ::/0: the web tier isn't open to the whole internet."
  }
}

variable "db_engine_version" {
  description = "PostgreSQL major version. Minor upgrades are applied automatically."
  type        = string
  default     = "18"
}

variable "db_instance_class" {
  description = "Instance class of the database."
  type        = string
  default     = "db.t4g.micro"
}

variable "db_allocated_storage" {
  description = "Storage in GiB."
  type        = number
  default     = 20
}

variable "db_multi_az" {
  description = "Standby in a second availability zone. Doubles the cost; turn it off only for dev."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Additional tags for every resource."
  type        = map(string)
  default     = {}
}
