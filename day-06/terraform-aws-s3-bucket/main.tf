locals {
  bucket_name = join("-", compact([var.name, var.environment, var.name_suffix]))

  # Caller tags first, module tags last: Environment and ManagedBy can't be overridden.
  tags = merge(var.tags, {
    Environment = var.environment
    ManagedBy   = "Terraform"
  })

  sse_algorithm = var.kms_key_arn == null ? "AES256" : "aws:kms"
}

resource "aws_s3_bucket" "this" {
  bucket        = local.bucket_name
  force_destroy = var.force_destroy
  tags          = local.tags

  lifecycle {
    # Checks that involve more than one input (validation blocks only see their own variable
    # in older versions) or computed values.
    precondition {
      condition     = length(local.bucket_name) <= 63
      error_message = "The full bucket name \"${local.bucket_name}\" is longer than 63 characters."
    }

    precondition {
      condition     = !(var.environment == "prod" && var.force_destroy)
      error_message = "force_destroy must not be enabled for prod buckets."
    }
  }
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = var.versioning_enabled ? "Enabled" : "Suspended"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = local.sse_algorithm
      kms_master_key_id = var.kms_key_arn
    }

    # S3 Bucket Keys cut the number of KMS requests (and their cost) for SSE-KMS.
    bucket_key_enabled = var.kms_key_arn != null
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    # Disables ACLs: the bucket owner owns every object, access is controlled by policies only.
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_policy" "this" {
  bucket = aws_s3_bucket.this.id

  # Built with jsonencode instead of the aws_iam_policy_document data source, so the
  # mocked tests can inspect the real policy.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        aws_s3_bucket.this.arn,
        "${aws_s3_bucket.this.arn}/*",
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })

  # Changing the public access block and adding a policy at the same time can conflict.
  depends_on = [aws_s3_bucket_public_access_block.this]
}
