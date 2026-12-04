variable "region" {
  description = "AWS region for the buckets."
  type        = string
  default     = "eu-central-1"
}

variable "emulator_endpoint" {
  description = "URL of a local AWS emulator (LocalStack: http://localhost:4566, Moto: http://localhost:5050). Null means real AWS."
  type        = string
  default     = null
}
