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

variable "emulator_endpoint" {
  description = "URL of a local AWS emulator (LocalStack: http://localhost:4566, Moto: http://localhost:5050). Null means real AWS."
  type        = string
  default     = null
}
