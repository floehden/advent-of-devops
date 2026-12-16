# Three secrets, encrypted with a customer-managed KMS key (kms.tf):
#   <prefix>/database/app      the app's credentials; rotated by the Lambda (rotation.tf)
#   <prefix>/database/rotator  the role that changes passwords; only the Lambda reads it
#   <prefix>/api/key           a third-party API key, passed in at apply time
#
# Values OpenTofu writes are write-only (`secret_string_wo`): sent to Secrets Manager, stored
# neither in the state nor as a hash. The rotator's password is ephemeral: generated during apply,
# gone afterwards.
#
# The app's secret has no value here. Its first value comes from setup.sh, together with the
# database role, and after that only from rotation. A version written by OpenTofu would lose its
# labels with the second rotation; once Secrets Manager drops such a version (LocalStack at once,
# AWS when a secret has more than 100), the provider plans to create it again, and the next apply
# would make an unknown password AWSCURRENT.

locals {
  db = {
    engine = "postgres"
    host   = var.db_host
    port   = var.db_port
    dbname = var.db_name
  }
}

# Characters that are awkward in connection strings and shells stay out; 32 characters from the
# rest are plenty.
ephemeral "random_password" "rotator" {
  length           = 32
  override_special = "!*-_."
}

resource "aws_secretsmanager_secret" "rotator" {
  name                    = "${var.prefix}/database/rotator"
  description             = "Database role that sets the app users' passwords. Read only by the rotation function."
  kms_key_id              = aws_kms_key.secrets.arn
  recovery_window_in_days = var.recovery_window_days
}

resource "aws_secretsmanager_secret_version" "rotator" {
  secret_id = aws_secretsmanager_secret.rotator.id
  secret_string_wo = jsonencode(merge(local.db, {
    username = "rotator"
    password = ephemeral.random_password.rotator.result
  }))
  secret_string_wo_version = var.password_version
}

resource "aws_secretsmanager_secret" "app" {
  name                    = "${var.prefix}/database/app"
  description             = "The app's database credentials. Rotated every ${var.rotation_days} days, alternating between two users."
  kms_key_id              = aws_kms_key.secrets.arn
  recovery_window_in_days = var.recovery_window_days
}

resource "aws_secretsmanager_secret" "api" {
  name                    = "${var.prefix}/api/key"
  description             = "Third-party API key. Set at apply time; the API's owner rotates it."
  kms_key_id              = aws_kms_key.secrets.arn
  recovery_window_in_days = var.recovery_window_days
}

resource "aws_secretsmanager_secret_version" "api" {
  secret_id = aws_secretsmanager_secret.api.id
  secret_string_wo = jsonencode({
    api_key    = var.api_key
    api_secret = var.api_secret
  })
  secret_string_wo_version = var.api_secret_version
}
