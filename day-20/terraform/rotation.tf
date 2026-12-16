# Rotation: Secrets Manager calls the function every var.rotation_days days, and on
# `aws secretsmanager rotate-secret`.

data "archive_file" "rotation" {
  type        = "zip"
  source_dir  = "${path.module}/../rotation/build" # setup.sh: lambda_function.py + pg8000
  output_path = "${path.module}/build/rotation.zip"
}

resource "aws_cloudwatch_log_group" "rotation" {
  name              = "/aws/lambda/${replace(var.prefix, "/", "-")}-rotate-db"
  retention_in_days = 14
}

resource "aws_lambda_function" "rotation" {
  function_name    = "${replace(var.prefix, "/", "-")}-rotate-db"
  description      = "Rotates ${aws_secretsmanager_secret.app.name} (alternating users)"
  role             = aws_iam_role.rotation.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "lambda_function.lambda_handler"
  filename         = data.archive_file.rotation.output_path
  source_code_hash = data.archive_file.rotation.output_base64sha256
  timeout          = 30
  # On AWS it also needs vpc_config to reach the database, and a VPC endpoint (or NAT) for
  # Secrets Manager.

  depends_on = [aws_cloudwatch_log_group.rotation]
}

resource "aws_lambda_permission" "secretsmanager" {
  statement_id  = "AllowSecretsManager"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.rotation.function_name
  principal     = "secretsmanager.amazonaws.com"
  source_arn    = aws_secretsmanager_secret.app.arn
}

# Enabling rotation rotates once right away (as on AWS), so the database roles must exist first:
# setup.sh applies with rotation_enabled=false, creates the roles, and applies again.
# (rotate_immediately = false would avoid the first rotation, but LocalStack 4.14 fails on it.)
resource "aws_secretsmanager_secret_rotation" "app" {
  count = var.rotation_enabled ? 1 : 0

  secret_id           = aws_secretsmanager_secret.app.id
  rotation_lambda_arn = aws_lambda_function.rotation.arn

  rotation_rules {
    automatically_after_days = var.rotation_days
  }

  depends_on = [aws_lambda_permission.secretsmanager]
}
