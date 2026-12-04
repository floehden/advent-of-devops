# Everything at once: an application bucket with SSE-KMS, lifecycle rules and server access
# logging into a second bucket. The log bucket is built with the same module, so it's private,
# versioned, encrypted and HTTPS-only too.

data "aws_caller_identity" "current" {}

resource "aws_kms_key" "data" {
  description             = "Encrypts the complete-demo S3 bucket"
  enable_key_rotation     = true
  deletion_window_in_days = 7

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

locals {
  # Known before apply, so the log bucket's policy doesn't have to wait for the data bucket.
  data_bucket_name = "complete-demo-${var.environment}"
}

# Target for the access logs. Log delivery doesn't support SSE-KMS targets, so this bucket
# keeps the default SSE-S3. Permission comes from a bucket policy for logging.s3.amazonaws.com,
# not from the log-delivery-write ACL (ACLs are disabled).
module "log_bucket" {
  source = "../.."

  name        = "complete-demo-logs"
  environment = var.environment

  log_delivery_source_bucket_arns = ["arn:aws:s3:::${local.data_bucket_name}"]

  lifecycle_rules = [{
    id                                 = "expire-access-logs"
    expiration_days                    = 90
    noncurrent_version_expiration_days = 7
  }]

  tags = {
    Project = "advent-of-devops"
    Day     = "07"
    Purpose = "access-logs"
  }
}

module "data_bucket" {
  source = "../.."

  name        = "complete-demo"
  environment = var.environment
  kms_key_arn = aws_kms_key.data.arn

  access_logging = {
    target_bucket = module.log_bucket.bucket_name
    target_prefix = "s3/${local.data_bucket_name}/"
  }

  lifecycle_rules = [
    {
      id = "tiering"
      transitions = [
        { days = 30, storage_class = "STANDARD_IA" },
        { days = 180, storage_class = "GLACIER_IR" },
      ]
    },
    {
      id     = "expire-tmp"
      prefix = "tmp/"
      # Short-lived uploads: delete after a week, including old versions.
      expiration_days                    = 7
      noncurrent_version_expiration_days = 1
    },
    {
      id                                 = "clean-up-old-versions"
      noncurrent_version_transitions     = [{ days = 30, storage_class = "GLACIER" }]
      noncurrent_version_expiration_days = 365
    },
  ]

  tags = {
    Project = "advent-of-devops"
    Day     = "07"
  }
}
