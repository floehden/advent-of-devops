variable "name" {
  description = "Base name of the bucket. The full name is `<name>-<environment>[-<name_suffix>]`."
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

variable "lifecycle_rules" {
  description = <<-EOT
    Lifecycle rules: move objects to cheaper storage classes and expire them.
    Each rule applies to objects under `prefix` ("" = the whole bucket). Days are counted from
    object creation (current versions) or from becoming noncurrent (noncurrent versions).
    These rules come in addition to the built-in rule that aborts incomplete multipart uploads.
  EOT
  type = list(object({
    id                                 = string
    enabled                            = optional(bool, true)
    prefix                             = optional(string, "")
    transitions                        = optional(list(object({ days = number, storage_class = string })), [])
    expiration_days                    = optional(number)
    noncurrent_version_transitions     = optional(list(object({ days = number, storage_class = string })), [])
    noncurrent_version_expiration_days = optional(number)
  }))
  default  = []
  nullable = false

  validation {
    condition     = length(distinct([for r in var.lifecycle_rules : r.id])) == length(var.lifecycle_rules)
    error_message = "Every lifecycle rule needs a unique id."
  }

  validation {
    condition     = !contains([for r in var.lifecycle_rules : r.id], "abort-incomplete-multipart-uploads")
    error_message = "The lifecycle rule id \"abort-incomplete-multipart-uploads\" is reserved for the module's built-in rule."
  }

  validation {
    condition = alltrue(flatten([
      for r in var.lifecycle_rules : [
        for t in concat(r.transitions, r.noncurrent_version_transitions) :
        contains(["STANDARD_IA", "ONEZONE_IA", "INTELLIGENT_TIERING", "GLACIER_IR", "GLACIER", "DEEP_ARCHIVE"], t.storage_class)
      ]
    ]))
    error_message = "storage_class must be one of: STANDARD_IA, ONEZONE_IA, INTELLIGENT_TIERING, GLACIER_IR, GLACIER, DEEP_ARCHIVE."
  }

  validation {
    condition = alltrue(flatten([
      for r in var.lifecycle_rules : concat(
        [for t in concat(r.transitions, r.noncurrent_version_transitions) : t.days > 0],
        [for d in [r.expiration_days, r.noncurrent_version_expiration_days] : d == null ? true : d > 0],
      )
    ]))
    error_message = "All day values in lifecycle rules must be greater than 0."
  }
}

variable "abort_incomplete_multipart_upload_days" {
  description = "Days after which the built-in lifecycle rule aborts multipart uploads that never finished, for the whole bucket."
  type        = number
  default     = 7
  nullable    = false

  validation {
    condition     = var.abort_incomplete_multipart_upload_days >= 1
    error_message = "abort_incomplete_multipart_upload_days must be at least 1."
  }
}

variable "access_logging" {
  description = <<-EOT
    Server access logging: write a log of every request to `target_bucket` under `target_prefix`.
    The target bucket must be in the same account and region, must not use SSE-KMS, and must
    allow log delivery. Create it with this module and `log_delivery_source_bucket_arns`.
    Null disables access logging.
  EOT
  type = object({
    target_bucket = string
    target_prefix = optional(string, "")
  })
  default = null
}

variable "log_delivery_source_bucket_arns" {
  description = <<-EOT
    Turns this bucket into a target for server access logs: ARNs of the buckets whose logs may be
    delivered here. Adds a bucket policy statement for the `logging.s3.amazonaws.com` service
    principal; ACLs stay disabled.
  EOT
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for arn in var.log_delivery_source_bucket_arns : can(regex("^arn:aws[a-z-]*:s3:::[a-z0-9][a-z0-9.-]+$", arn))])
    error_message = "log_delivery_source_bucket_arns must contain S3 bucket ARNs (arn:aws:s3:::bucket-name)."
  }
}

variable "cloudfront_distribution_arns" {
  description = <<-EOT
    Lets these CloudFront distributions read objects through origin access control (OAC): adds a
    bucket policy statement for `cloudfront.amazonaws.com` with `s3:GetObject`, limited to the
    given distribution ARNs. The bucket stays private. Without `s3:ListBucket`, S3 answers 403 for
    a missing object, so the distribution should map 403 to its error page.
  EOT
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for arn in var.cloudfront_distribution_arns : can(regex("^arn:aws[a-z-]*:cloudfront::[0-9]{12}:distribution/[A-Z0-9]+$", arn))])
    error_message = "cloudfront_distribution_arns must contain CloudFront distribution ARNs (arn:aws:cloudfront::123456789012:distribution/EXAMPLE123)."
  }
}
