variable "name" {
  description = "Base name of the bucket. The full name is <name>-<environment>[-<name_suffix>]."
  type        = string

  validation {
    # Lowercase letters, digits and hyphens; starts and ends with a letter or digit.
    # Dots are allowed by S3 but break HTTPS with virtual-hosted URLs, so they're not allowed here.
    condition     = can(regex("^[a-z0-9][a-z0-9-]*[a-z0-9]$", var.name)) && length(var.name) >= 3
    error_message = "name must be at least 3 characters: lowercase letters, digits and hyphens, starting and ending with a letter or digit."
  }

  validation {
    condition     = !startswith(var.name, "xn--") && !startswith(var.name, "sthree-")
    error_message = "name must not start with the reserved prefixes \"xn--\" or \"sthree-\"."
  }
}

variable "environment" {
  description = "Deployment environment. Becomes part of the bucket name and the Environment tag."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}

variable "name_suffix" {
  description = "Optional suffix to make the globally unique bucket name unique, e.g. the AWS account ID."
  type        = string
  default     = ""

  validation {
    condition     = var.name_suffix == "" || can(regex("^[a-z0-9][a-z0-9-]*[a-z0-9]$", var.name_suffix))
    error_message = "name_suffix must be empty or lowercase letters, digits and hyphens, starting and ending with a letter or digit."
  }
}

variable "tags" {
  description = "Additional tags. Environment and ManagedBy are always set by the module and can't be overridden."
  type        = map(string)
  default     = {}
}

variable "versioning_enabled" {
  description = "Keep previous versions of every object. Turning it off after it was on suspends versioning."
  type        = bool
  default     = true
}

variable "kms_key_arn" {
  description = "ARN of a KMS key for SSE-KMS encryption. If null, objects are encrypted with S3-managed keys (SSE-S3, AES256)."
  type        = string
  default     = null

  validation {
    condition     = var.kms_key_arn == null || can(regex("^arn:aws[a-z-]*:kms:", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:...) or null."
  }
}

variable "force_destroy" {
  description = "Allow `destroy` to delete the bucket even if it still contains objects and versions. Not allowed in prod."
  type        = bool
  default     = false
}
