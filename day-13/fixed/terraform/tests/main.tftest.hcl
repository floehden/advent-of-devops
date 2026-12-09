# Plan-time assertions on evaluated values, offline (mocked AWS provider). They cover what the
# static scanners can't see: values that come out of the Day 7 module's conditionals. Trivy and
# Checkov both report PASS for a bucket whose encryption falls back to SSE-S3 inside the module.
#
#   tofu init -backend=false && tofu test

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/demo-app-prod-rds-monitoring" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:eu-central-1:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }
}

variables {
  name                = "demo-app"
  environment         = "prod"
  vpc_id              = "vpc-0123456789abcdef0"
  private_subnet_ids  = ["subnet-0aaaaaaaaaaaaaaaa", "subnet-0bbbbbbbbbbbbbbbb"]
  allowed_cidr_blocks = ["10.0.0.0/16"]
}

run "secure_defaults" {
  command = plan

  assert {
    condition     = module.data_bucket.encryption_algorithm == "aws:kms"
    error_message = "The data bucket must use SSE-KMS with the customer-managed key."
  }

  assert {
    condition     = aws_db_instance.main.publicly_accessible == false
    error_message = "The database must not be publicly accessible."
  }

  assert {
    condition     = aws_db_instance.main.storage_encrypted && aws_db_instance.main.kms_key_id == aws_kms_key.main.arn
    error_message = "The database storage must be encrypted with the customer-managed key."
  }

  assert {
    condition     = aws_db_instance.main.manage_master_user_password && aws_db_instance.main.password == null
    error_message = "No password in the configuration: RDS generates it into Secrets Manager."
  }

  assert {
    condition     = aws_db_instance.main.deletion_protection && aws_db_instance.main.backup_retention_period >= 7
    error_message = "Deletion protection and at least 7 days of backups."
  }

  assert {
    condition     = one([for p in aws_db_parameter_group.main.parameter : p.value if p.name == "rds.force_ssl"]) == "1"
    error_message = "The database must require TLS (rds.force_ssl = 1)."
  }

  assert {
    condition     = alltrue([for r in aws_vpc_security_group_ingress_rule.web_https : r.from_port == 443 && r.to_port == 443])
    error_message = "The web tier accepts HTTPS (443) only."
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.db_from_web.referenced_security_group_id == aws_security_group.web.id
    error_message = "The database accepts connections from the web tier's security group only."
  }
}

run "rejects_the_whole_internet" {
  command = plan

  variables {
    allowed_cidr_blocks = ["10.0.0.0/16", "0.0.0.0/0"]
  }

  expect_failures = [var.allowed_cidr_blocks]
}

run "rejects_ipv6_internet" {
  command = plan

  variables {
    allowed_cidr_blocks = ["::/0"]
  }

  expect_failures = [var.allowed_cidr_blocks]
}
