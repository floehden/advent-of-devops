locals {
  bucket_name = join("-", compact([var.name, var.environment, var.name_suffix]))

  # Caller tags first, module tags last: Environment and ManagedBy can't be overridden.
  tags = merge(var.tags, {
    Environment = var.environment
    ManagedBy   = "Terraform"
  })

  sse_algorithm = var.kms_key_arn == null ? "AES256" : "aws:kms"

  deny_insecure_transport = {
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
  }

  # Server access logs are delivered by the logging service principal. With ACLs disabled
  # (BucketOwnerEnforced) this is the only way to grant it; the old log-delivery-write ACL won't work.
  allow_log_delivery = {
    Sid       = "AllowS3ServerAccessLogDelivery"
    Effect    = "Allow"
    Principal = { Service = "logging.s3.amazonaws.com" }
    Action    = "s3:PutObject"
    Resource  = "${aws_s3_bucket.this.arn}/*"
    Condition = {
      ArnLike = { "aws:SourceArn" = var.log_delivery_source_bucket_arns }
    }
  }

  # CloudFront with origin access control (OAC) reads objects on behalf of the given
  # distributions only. No s3:ListBucket: a missing object is a 403, not a 404 (map both to the
  # error page in the distribution).
  allow_cloudfront_read = {
    Sid       = "AllowCloudFrontRead"
    Effect    = "Allow"
    Principal = { Service = "cloudfront.amazonaws.com" }
    Action    = "s3:GetObject"
    Resource  = "${aws_s3_bucket.this.arn}/*"
    Condition = {
      StringEquals = { "AWS:SourceArn" = var.cloudfront_distribution_arns }
    }
  }
}

resource "aws_s3_bucket" "this" {
  # Not every bucket needs these, and both need resources outside this bucket:
  #checkov:skip=CKV_AWS_144:Cross-region replication needs a second bucket in another region; a per-use-case decision.
  #checkov:skip=CKV2_AWS_62:Event notifications need a target (SNS, SQS, Lambda); not a security default.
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
  # mocked tests can inspect the real policy. DenyInsecureTransport is always the first statement.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [local.deny_insecure_transport],
      length(var.log_delivery_source_bucket_arns) > 0 ? [local.allow_log_delivery] : [],
      length(var.cloudfront_distribution_arns) > 0 ? [local.allow_cloudfront_read] : [],
    )
  })

  # Changing the public access block and adding a policy at the same time can conflict.
  depends_on = [aws_s3_bucket_public_access_block.this]
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  #checkov:skip=CKV_AWS_300:False positive. The static rule below always aborts uploads for the whole bucket, but Checkov 3.4 drops static blocks next to a dynamic block of the same name. Covered by tofu test.
  bucket = aws_s3_bucket.this.id

  # Always present: parts of uploads that never finished are invisible in the console, but
  # they're stored and billed until they're aborted.
  rule {
    id     = "abort-incomplete-multipart-uploads"
    status = "Enabled"

    filter {} # whole bucket

    abort_incomplete_multipart_upload {
      days_after_initiation = var.abort_incomplete_multipart_upload_days
    }
  }

  dynamic "rule" {
    for_each = var.lifecycle_rules

    content {
      id     = rule.value.id
      status = rule.value.enabled ? "Enabled" : "Disabled"

      filter {
        prefix = rule.value.prefix
      }

      dynamic "transition" {
        for_each = rule.value.transitions
        content {
          days          = transition.value.days
          storage_class = transition.value.storage_class
        }
      }

      dynamic "expiration" {
        for_each = rule.value.expiration_days == null ? [] : [rule.value.expiration_days]
        content {
          days = expiration.value
        }
      }

      dynamic "noncurrent_version_transition" {
        for_each = rule.value.noncurrent_version_transitions
        content {
          noncurrent_days = noncurrent_version_transition.value.days
          storage_class   = noncurrent_version_transition.value.storage_class
        }
      }

      dynamic "noncurrent_version_expiration" {
        for_each = rule.value.noncurrent_version_expiration_days == null ? [] : [rule.value.noncurrent_version_expiration_days]
        content {
          noncurrent_days = noncurrent_version_expiration.value
        }
      }

    }
  }

  # Lifecycle rules for noncurrent versions need the versioning configuration first.
  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_logging" "this" {
  count = var.access_logging == null ? 0 : 1

  bucket        = aws_s3_bucket.this.id
  target_bucket = var.access_logging.target_bucket
  target_prefix = var.access_logging.target_prefix
}
