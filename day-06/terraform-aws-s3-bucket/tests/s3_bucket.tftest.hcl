# Unit tests with a mocked AWS provider: no AWS account, no LocalStack, runs offline.
# Run with: tofu test

mock_provider "aws" {
  # Mocked resources get random values for computed attributes.
  # A fixed ARN makes the bucket policy checkable.
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::my-app-data-dev"
    }
  }
}

variables {
  name        = "my-app-data"
  environment = "dev"
}

run "secure_defaults" {
  command = apply # with a mocked provider, apply creates nothing real

  assert {
    condition     = aws_s3_bucket.this.bucket == "my-app-data-dev"
    error_message = "Bucket name should be <name>-<environment>."
  }

  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning should be enabled by default."
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "Default encryption should be SSE-S3 (AES256)."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.this.block_public_acls,
      aws_s3_bucket_public_access_block.this.block_public_policy,
      aws_s3_bucket_public_access_block.this.ignore_public_acls,
      aws_s3_bucket_public_access_block.this.restrict_public_buckets,
    ])
    error_message = "All four public access blocks should be enabled."
  }

  assert {
    condition     = aws_s3_bucket_ownership_controls.this.rule[0].object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs should be disabled (BucketOwnerEnforced)."
  }

  assert {
    condition     = aws_s3_bucket.this.force_destroy == false
    error_message = "force_destroy should be off by default."
  }

  assert {
    condition     = output.bucket_name == "my-app-data-dev" && output.bucket_arn == "arn:aws:s3:::my-app-data-dev"
    error_message = "Outputs should expose the bucket name and ARN."
  }
}

run "policy_denies_insecure_transport" {
  command = apply

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this.policy).Statement[0].Effect == "Deny"
    error_message = "The bucket policy should deny."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this.policy).Statement[0].Condition.Bool["aws:SecureTransport"] == "false"
    error_message = "The bucket policy should deny requests without HTTPS."
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this.policy).Statement[0].Resource == [
      "arn:aws:s3:::my-app-data-dev",
      "arn:aws:s3:::my-app-data-dev/*",
    ]
    error_message = "The policy should cover the bucket and all its objects."
  }
}

run "tags_are_merged_and_protected" {
  command = plan

  variables {
    tags = {
      Team        = "platform"
      Environment = "prod" # must not win over the module's value
    }
  }

  assert {
    condition     = aws_s3_bucket.this.tags["Team"] == "platform"
    error_message = "Caller tags should be added."
  }

  assert {
    condition     = aws_s3_bucket.this.tags["Environment"] == "dev" && aws_s3_bucket.this.tags["ManagedBy"] == "Terraform"
    error_message = "Environment and ManagedBy should always come from the module."
  }
}

run "kms_encryption" {
  command = plan

  variables {
    kms_key_arn = "arn:aws:kms:eu-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"
    error_message = "A KMS key should switch encryption to SSE-KMS."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this.rule).bucket_key_enabled == true
    error_message = "S3 Bucket Keys should be enabled with SSE-KMS."
  }
}

run "name_suffix_for_global_uniqueness" {
  command = plan

  variables {
    environment = "prod"
    name_suffix = "123456789012"
  }

  assert {
    condition     = aws_s3_bucket.this.bucket == "my-app-data-prod-123456789012"
    error_message = "The suffix should be appended to the bucket name."
  }
}

run "versioning_can_be_suspended" {
  command = plan

  variables {
    versioning_enabled = false
  }

  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Suspended"
    error_message = "Turning versioning off should suspend it."
  }
}

# ---- Invalid input must be rejected ----

run "rejects_unknown_environment" {
  command = plan
  variables { environment = "test" }
  expect_failures = [var.environment]
}

run "rejects_uppercase_name" {
  command = plan
  variables { name = "My-App-Data" }
  expect_failures = [var.name]
}

run "rejects_dots_in_name" {
  command = plan
  variables { name = "my.app.data" }
  expect_failures = [var.name]
}

run "rejects_reserved_prefix" {
  command = plan
  variables { name = "xn--my-app" }
  expect_failures = [var.name]
}

run "rejects_too_long_name" {
  command = plan
  variables {
    name        = "a-very-long-bucket-name-that-goes-on-and-on-and-on-forever" # 58 + "-staging" > 63
    environment = "staging"
  }
  expect_failures = [aws_s3_bucket.this]
}

run "rejects_force_destroy_in_prod" {
  command = plan
  variables {
    environment   = "prod"
    force_destroy = true
  }
  expect_failures = [aws_s3_bucket.this]
}

run "allows_force_destroy_in_dev" {
  command = plan
  variables { force_destroy = true }

  assert {
    condition     = aws_s3_bucket.this.force_destroy == true
    error_message = "force_destroy should be possible outside prod."
  }
}

run "rejects_invalid_kms_key" {
  command = plan
  variables { kms_key_arn = "not-an-arn" }
  expect_failures = [var.kms_key_arn]
}
