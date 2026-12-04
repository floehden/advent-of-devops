variable "region" {
  description = "AWS region for the bucket."
  type        = string
  default     = "eu-central-1"
}

variable "environment" {
  description = "Deployment environment: dev, staging or prod."
  type        = string
  default     = "dev"
}

variable "localstack_endpoint" {
  description = "LocalStack URL, e.g. http://localhost:4566. Null means real AWS."
  type        = string
  default     = null
}
