variable "region" {
  description = "Region of the bucket. CloudFront itself is global."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Base name of the bucket; the full name is <name>-<environment>-<random suffix>."
  type        = string
  default     = "advent-day18-site"
}

variable "environment" {
  description = "dev, staging or prod. prod buckets can't be destroyed while they hold objects."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}

variable "cdn_enabled" {
  description = "Create the CloudFront distribution. Off only on LocalStack, which has no CloudFront."
  type        = bool
  default     = true
}

variable "price_class" {
  description = "CloudFront edge locations: PriceClass_100 (North America, Europe), _200, or _All."
  type        = string
  default     = "PriceClass_100"

  validation {
    condition     = contains(["PriceClass_100", "PriceClass_200", "PriceClass_All"], var.price_class)
    error_message = "price_class must be PriceClass_100, PriceClass_200 or PriceClass_All."
  }
}

variable "noncurrent_version_days" {
  description = "Days to keep replaced and deleted versions of the site's files, for rollbacks."
  type        = number
  default     = 30
}

variable "emulator_endpoint" {
  description = "LocalStack endpoint, e.g. http://localhost:4566. Null means real AWS."
  type        = string
  default     = null
}
