variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "stage" {
  description = "Deployment stage. Part of every resource name, so stages can live in one account."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.stage)
    error_message = "stage must be dev, staging or prod."
  }
}

variable "emulator_endpoint" {
  description = "URL of a local AWS emulator (LocalStack: http://localhost:4566). Null means real AWS."
  type        = string
  default     = null
}

variable "memory_size" {
  description = "Lambda memory in MB. CPU is allocated in proportion to it."
  type        = number
  default     = 256

  validation {
    condition     = var.memory_size >= 128 && var.memory_size <= 10240
    error_message = "memory_size must be 128 to 10240 MB."
  }
}

variable "timeout" {
  description = "Lambda timeout in seconds. API Gateway gives up after 29 s, so more than that only costs money."
  type        = number
  default     = 10

  validation {
    condition     = var.timeout >= 1 && var.timeout <= 29
    error_message = "timeout must be 1 to 29 seconds (the API Gateway integration limit)."
  }
}

variable "log_retention_days" {
  description = "How long CloudWatch keeps the function logs."
  type        = number
  default     = 14
}

variable "allowed_origin" {
  description = "Value of Access-Control-Allow-Origin. \"*\" allows any website to call the API from a browser."
  type        = string
  default     = "*"
}

variable "throttle_rate_limit" {
  description = "Steady-state requests per second for the whole stage."
  type        = number
  default     = 50
}

variable "throttle_burst_limit" {
  description = "Burst of requests the stage accepts above the rate limit."
  type        = number
  default     = 100
}
