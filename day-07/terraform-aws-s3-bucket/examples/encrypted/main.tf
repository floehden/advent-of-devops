# A bucket encrypted with a customer managed KMS key (SSE-KMS) instead of S3-managed keys.
# With your own key you control who may decrypt (key policy) and every use shows up in CloudTrail.

data "aws_caller_identity" "current" {}

resource "aws_kms_key" "bucket" {
  description             = "Encrypts the encrypted-demo S3 bucket"
  enable_key_rotation     = true
  deletion_window_in_days = 7

  # Same as the default key policy, but explicit: the account (and through IAM, its users and
  # roles) manages and uses the key.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "EnableIAMPolicies"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
      Action    = "kms:*"
      Resource  = "*"
    }]
  })
}

resource "aws_kms_alias" "bucket" {
  name          = "alias/encrypted-demo-${var.environment}"
  target_key_id = aws_kms_key.bucket.key_id
}

module "encrypted_bucket" {
  source = "../.."

  name        = "encrypted-demo"
  environment = var.environment
  kms_key_arn = aws_kms_key.bucket.arn

  tags = {
    Project = "advent-of-devops"
    Day     = "07"
  }
}
