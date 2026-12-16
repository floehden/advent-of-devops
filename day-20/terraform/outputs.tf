output "app_secret_name" {
  value = aws_secretsmanager_secret.app.name
}

output "rotator_secret_name" {
  value = aws_secretsmanager_secret.rotator.name
}

output "api_secret_name" {
  value = aws_secretsmanager_secret.api.name
}

output "app_secret_arn" {
  value = aws_secretsmanager_secret.app.arn
}

output "rotation_function" {
  value = aws_lambda_function.rotation.function_name
}

output "external_secrets_role_arn" {
  value = aws_iam_role.external_secrets.arn
}

output "kms_key_arn" {
  value = aws_kms_key.secrets.arn
}

output "rotator_secret_arn" {
  value = aws_secretsmanager_secret.rotator.arn
}

# Where the database is: not secret, and what setup.sh writes into the app's first secret value.
output "db" {
  value = local.db
}
