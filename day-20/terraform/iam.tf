# Least privilege, per reader:
#   rotation function: the app's secret (read, write, relabel), the rotator's secret (read)
#   External Secrets Operator: the app's secret and the API key (read); not the rotator's
# LocalStack's free edition doesn't enforce IAM: tests/iam.tftest.hcl checks the documents.

locals {
  kms_via_secretsmanager = {
    Effect    = "Allow"
    Action    = ["kms:Decrypt"]
    Resource  = aws_kms_key.secrets.arn
    Condition = { StringEquals = { "kms:ViaService" = "secretsmanager.${var.region}.amazonaws.com" } }
  }
}

# --- rotation function ----------------------------------------------------------------------------

resource "aws_iam_role" "rotation" {
  name = "${replace(var.prefix, "/", "-")}-rotate-db"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "rotation" {
  name = "rotate-db"
  role = aws_iam_role.rotation.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "RotateAppSecret"
        Effect = "Allow"
        Action = [
          "secretsmanager:DescribeSecret",
          "secretsmanager:GetSecretValue",
          "secretsmanager:PutSecretValue",
          "secretsmanager:UpdateSecretVersionStage",
        ]
        Resource = aws_secretsmanager_secret.app.arn
      },
      {
        Sid      = "ReadRotatorSecret"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = aws_secretsmanager_secret.rotator.arn
      },
      {
        Sid      = "GeneratePasswords" # this action has no resource
        Effect   = "Allow"
        Action   = ["secretsmanager:GetRandomPassword"]
        Resource = "*"
      },
      merge(local.kms_via_secretsmanager, {
        Sid    = "UseSecretsKey"
        Action = ["kms:Decrypt", "kms:GenerateDataKey"]
      }),
      {
        Sid      = "WriteLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.rotation.arn}:*"
      },
    ]
  })
}

# --- External Secrets Operator --------------------------------------------------------------------
# On EKS the operator's service account gets this role through EKS Pod Identity (no keys). In the
# local cluster it uses LocalStack's dummy keys instead (k8s/secret-store.yaml).

resource "aws_iam_role" "external_secrets" {
  name = "${replace(var.prefix, "/", "-")}-external-secrets"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "pods.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
    }]
  })
}

resource "aws_iam_role_policy" "external_secrets" {
  name = "read-app-secrets"
  role = aws_iam_role.external_secrets.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadAppSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = [aws_secretsmanager_secret.app.arn, aws_secretsmanager_secret.api.arn]
      },
      merge(local.kms_via_secretsmanager, { Sid = "DecryptSecrets" }),
    ]
  })
}
