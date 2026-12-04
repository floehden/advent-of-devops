variable "region" {
  description = "AWS region for the buckets."
  type        = string
  default     = "eu-central-1"
}

variable "localstack_endpoint" {
  description = "LocalStack URL, e.g. http://localhost:4566. Null means real AWS."
  type        = string
  default     = null
}
