variable "region" {
  type    = string
  default = "us-east-1"
}

variable "emulator_endpoint" {
  description = "LocalStack URL; null for real AWS."
  type        = string
  default     = null
}

variable "prefix" {
  description = "Path prefix of the secret names, e.g. prod/myapp."
  type        = string
  default     = "day20"
  validation {
    condition     = can(regex("^[a-z0-9-]+(/[a-z0-9-]+)*$", var.prefix))
    error_message = "Lowercase words separated by slashes, no leading or trailing slash."
  }
}

variable "db_host" {
  type = string
}

variable "db_port" {
  type    = number
  default = 5432
}

variable "db_name" {
  type    = string
  default = "app"
}

variable "rotation_enabled" {
  description = "Off only until the database roles exist: enabling rotation rotates at once."
  type        = bool
  default     = true
}

variable "rotation_days" {
  description = "Rotate the app's database password every N days."
  type        = number
  default     = 30
  validation {
    condition     = var.rotation_days >= 1 && var.rotation_days <= 1000
    error_message = "Secrets Manager accepts 1 to 1000 days."
  }
}

variable "password_version" {
  description = <<-EOT
    Increase to write a new password for the rotator role. It's write-only: OpenTofu sends it once
    and keeps neither it nor a hash in the state, so it can't notice a change by itself. The
    database role must get the same password (setup.sh sets it only for a new database).
  EOT
  type        = number
  default     = 1
}

# A third-party API key can't be generated here; it comes from whoever owns it, at apply time:
#   TF_VAR_api_key=... TF_VAR_api_secret=... tofu apply
# Ephemeral: usable only in write-only arguments, never stored in the state or the plan.
variable "api_key" {
  type      = string
  sensitive = true
  ephemeral = true
}

variable "api_secret" {
  type      = string
  sensitive = true
  ephemeral = true
}

variable "api_secret_version" {
  description = "Increase when api_key or api_secret change, so the new values are written."
  type        = number
  default     = 1
}

variable "recovery_window_days" {
  description = "Days a deleted secret can be restored. 0 deletes at once (for the emulator)."
  type        = number
  default     = 30
}
