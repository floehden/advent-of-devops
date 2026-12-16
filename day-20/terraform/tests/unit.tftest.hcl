# The configuration with a mocked AWS provider: IAM documents (LocalStack's free edition doesn't
# enforce IAM), encryption, rotation and validation. Run: tofu test

mock_provider "aws" {}

override_data {
  target = data.archive_file.rotation
  values = {
    output_base64sha256 = "bW9jaw=="
  }
}

override_resource {
  target = aws_secretsmanager_secret.app
  values = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:day20/database/app-AbCdEf", id = "app" }
}

override_resource {
  target = aws_secretsmanager_secret.rotator
  values = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:day20/database/rotator-AbCdEf", id = "rotator" }
}

override_resource {
  target = aws_secretsmanager_secret.api
  values = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:day20/api/key-AbCdEf", id = "api" }
}

override_resource {
  target = aws_kms_key.secrets
  values = { arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555", key_id = "11111111-2222-3333-4444-555555555555" }
}

override_resource {
  target = aws_lambda_function.rotation
  values = { arn = "arn:aws:lambda:us-east-1:123456789012:function:day20-rotate-db" }
}

variables {
  db_host    = "db.internal"
  api_key    = "test-key"
  api_secret = "test-secret"
}

run "secrets_and_rotation" {
  command = apply

  assert {
    condition = alltrue([for s in [aws_secretsmanager_secret.app, aws_secretsmanager_secret.rotator, aws_secretsmanager_secret.api] :
    s.kms_key_id == aws_kms_key.secrets.arn])
    error_message = "Every secret is encrypted with the customer-managed key."
  }

  assert {
    condition     = aws_kms_key.secrets.enable_key_rotation
    error_message = "The KMS key rotates."
  }

  assert {
    condition = (
      aws_secretsmanager_secret_rotation.app[0].rotation_lambda_arn == aws_lambda_function.rotation.arn &&
      aws_secretsmanager_secret_rotation.app[0].rotation_rules[0].automatically_after_days == 30
    )
    error_message = "The app's secret rotates every 30 days with the function."
  }

  assert {
    condition = (
      aws_lambda_permission.secretsmanager.principal == "secretsmanager.amazonaws.com" &&
      aws_lambda_permission.secretsmanager.source_arn == aws_secretsmanager_secret.app.arn
    )
    error_message = "Only Secrets Manager, and only for the app's secret, may invoke the function."
  }

  assert {
    condition     = aws_lambda_function.rotation.runtime == "python3.13" && aws_lambda_function.rotation.handler == "lambda_function.lambda_handler"
    error_message = "Runtime and handler match rotation/lambda_function.py."
  }

  # The operator: read-only, not the rotator's secret.
  assert {
    condition = alltrue([for st in jsondecode(aws_iam_role_policy.external_secrets.policy).Statement :
      !contains(flatten([st.Resource]), aws_secretsmanager_secret.rotator.arn) &&
      alltrue([for a in flatten([st.Action]) : contains(["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret", "kms:Decrypt"], a)])
    ])
    error_message = "External Secrets Operator may only read, and never the rotator's secret."
  }

  assert {
    condition = toset(flatten([for st in jsondecode(aws_iam_role_policy.external_secrets.policy).Statement :
    st.Resource if contains(flatten([st.Action]), "secretsmanager:GetSecretValue")])) == toset([aws_secretsmanager_secret.app.arn, aws_secretsmanager_secret.api.arn])
    error_message = "External Secrets Operator reads exactly the app's secret and the API key."
  }

  # The rotation function: writes only the app's secret.
  assert {
    condition = flatten([for st in jsondecode(aws_iam_role_policy.rotation.policy).Statement :
      st.Resource if anytrue([for a in flatten([st.Action]) : contains(["secretsmanager:PutSecretValue", "secretsmanager:UpdateSecretVersionStage"], a)])
    ]) == [aws_secretsmanager_secret.app.arn]
    error_message = "The rotation function writes the app's secret and nothing else."
  }

  assert {
    condition = alltrue([for st in jsondecode(aws_iam_role_policy.rotation.policy).Statement :
    st.Resource != "*" if !contains(flatten([st.Action]), "secretsmanager:GetRandomPassword")])
    error_message = "Only GetRandomPassword (which has no resource) may use Resource \"*\"."
  }

  assert {
    condition = alltrue([for st in concat(jsondecode(aws_iam_role_policy.rotation.policy).Statement, jsondecode(aws_iam_role_policy.external_secrets.policy).Statement) :
      st.Condition["StringEquals"]["kms:ViaService"] == "secretsmanager.us-east-1.amazonaws.com"
    if contains(flatten([st.Action]), "kms:Decrypt")])
    error_message = "The KMS key may only be used through Secrets Manager."
  }

  assert {
    condition     = jsondecode(aws_iam_role.external_secrets.assume_role_policy).Statement[0].Principal.Service == "pods.eks.amazonaws.com"
    error_message = "On EKS the operator gets its role through Pod Identity, without keys."
  }
}

run "rotation_off_until_roles_exist" {
  command = plan

  variables {
    rotation_enabled = false
  }

  assert {
    condition     = length(aws_secretsmanager_secret_rotation.app) == 0
    error_message = "rotation_enabled = false creates no rotation."
  }
}

run "invalid_prefix" {
  command = plan

  variables {
    prefix = "/prod/"
  }

  expect_failures = [var.prefix]
}

run "invalid_rotation_days" {
  command = plan

  variables {
    rotation_days = 0
  }

  expect_failures = [var.rotation_days]
}

override_resource {
  target = aws_iam_role.rotation
  values = { arn = "arn:aws:iam::123456789012:role/day20-rotate-db", id = "day20-rotate-db" }
}

override_resource {
  target = aws_iam_role.external_secrets
  values = { arn = "arn:aws:iam::123456789012:role/day20-external-secrets", id = "day20-external-secrets" }
}

override_resource {
  target = aws_cloudwatch_log_group.rotation
  values = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/day20-rotate-db" }
}
