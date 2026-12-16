# secrets.tf
resource "aws_secretsmanager_secret" "database" {
  name        = "prod/database/credentials"
  description = "Database credentials for production"

  rotation_rules {
    automatically_after_days = 30
  }

  tags = {
    Environment = "production"
    ManagedBy   = "Terraform"
  }
}

resource "aws_secretsmanager_secret_version" "database" {
  secret_id = aws_secretsmanager_secret.database.id
  secret_string = jsonencode({
    username = "dbadmin"
    password = random_password.database.result
    host     = aws_db_instance.main.endpoint
    database = "myapp"
  })
}

resource "random_password" "database" {
  length  = 32
  special = true
}

# API Key secret
resource "aws_secretsmanager_secret" "api_key" {
  name        = "prod/api/key"
  description = "External API key"
}

resource "aws_secretsmanager_secret_version" "api_key" {
  secret_id = aws_secretsmanager_secret.api_key.id
  secret_string = jsonencode({
    api_key    = var.api_key
    api_secret = var.api_secret
  })
}

# IAM policy for Lambda/ECS to read secrets
resource "aws_iam_policy" "read_secrets" {
  name        = "read-secrets-policy"
  description = "Allow reading secrets from Secrets Manager"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret"
        ]
        Resource = [
          aws_secretsmanager_secret.database.arn,
          aws_secretsmanager_secret.api_key.arn
        ]
      }
    ]
  })
}
