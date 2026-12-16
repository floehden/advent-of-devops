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

# ---- Lifecycle rules (Day 7) ----

run "defaults_without_optional_features" {
  command = plan

  assert {
    condition = (
      length(aws_s3_bucket_lifecycle_configuration.this.rule) == 1 &&
      aws_s3_bucket_lifecycle_configuration.this.rule[0].id == "abort-incomplete-multipart-uploads" &&
      aws_s3_bucket_lifecycle_configuration.this.rule[0].status == "Enabled" &&
      one(aws_s3_bucket_lifecycle_configuration.this.rule[0].abort_incomplete_multipart_upload).days_after_initiation == 7
    )
    error_message = "Every bucket should get exactly one built-in rule that aborts incomplete multipart uploads after 7 days."
  }

  assert {
    condition     = length(aws_s3_bucket_logging.this) == 0
    error_message = "Access logging should be off unless configured."
  }

  assert {
    condition     = length(jsondecode(aws_s3_bucket_policy.this.policy).Statement) == 1
    error_message = "The default policy should only contain DenyInsecureTransport."
  }
}

run "lifecycle_rules" {
  command = plan

  variables {
    lifecycle_rules = [
      {
        id                                 = "archive-logs"
        prefix                             = "logs/"
        transitions                        = [{ days = 30, storage_class = "STANDARD_IA" }, { days = 90, storage_class = "GLACIER" }]
        expiration_days                    = 365
        noncurrent_version_expiration_days = 30
      },
      {
        id                             = "disabled-rule"
        enabled                        = false
        noncurrent_version_transitions = [{ days = 7, storage_class = "GLACIER_IR" }]
      },
    ]
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this.rule) == 3
    error_message = "There should be the built-in rule plus one rule per input rule."
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this.rule[0].id == "abort-incomplete-multipart-uploads" &&
      one(aws_s3_bucket_lifecycle_configuration.this.rule[0].abort_incomplete_multipart_upload).days_after_initiation == 7
    )
    error_message = "The built-in abort rule must stay first, also next to caller rules."
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this.rule[1].id == "archive-logs" &&
      aws_s3_bucket_lifecycle_configuration.this.rule[1].status == "Enabled" &&
      one(aws_s3_bucket_lifecycle_configuration.this.rule[1].filter).prefix == "logs/"
    )
    error_message = "The first rule should be enabled and apply to logs/."
  }

  assert {
    condition = [
      for t in aws_s3_bucket_lifecycle_configuration.this.rule[1].transition : "${t.days}:${t.storage_class}"
    ] == ["30:STANDARD_IA", "90:GLACIER"]
    error_message = "Transitions should be passed through in order."
  }

  assert {
    condition = (
      one(aws_s3_bucket_lifecycle_configuration.this.rule[1].expiration).days == 365 &&
      one(aws_s3_bucket_lifecycle_configuration.this.rule[1].noncurrent_version_expiration).noncurrent_days == 30
    )
    error_message = "Expiration for current and noncurrent versions should be set."
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this.rule[2].status == "Disabled" &&
      one(aws_s3_bucket_lifecycle_configuration.this.rule[2].filter).prefix == "" &&
      length(aws_s3_bucket_lifecycle_configuration.this.rule[2].expiration) == 0
    )
    error_message = "The second rule should be disabled, cover the whole bucket and have no expiration."
  }

  assert {
    condition     = output.lifecycle_rule_ids == ["abort-incomplete-multipart-uploads", "archive-logs", "disabled-rule"]
    error_message = "The output should list the rule IDs."
  }
}

run "rejects_duplicate_lifecycle_rule_ids" {
  command = plan
  variables {
    lifecycle_rules = [{ id = "same" }, { id = "same" }]
  }
  expect_failures = [var.lifecycle_rules]
}

run "rejects_unknown_storage_class" {
  command = plan
  variables {
    lifecycle_rules = [{ id = "bad", transitions = [{ days = 30, storage_class = "COLD" }] }]
  }
  expect_failures = [var.lifecycle_rules]
}

run "abort_days_are_configurable" {
  command = plan
  variables { abort_incomplete_multipart_upload_days = 2 }

  assert {
    condition     = one(aws_s3_bucket_lifecycle_configuration.this.rule[0].abort_incomplete_multipart_upload).days_after_initiation == 2
    error_message = "The built-in rule should use abort_incomplete_multipart_upload_days."
  }
}

run "rejects_reserved_lifecycle_rule_id" {
  command = plan
  variables {
    lifecycle_rules = [{ id = "abort-incomplete-multipart-uploads", expiration_days = 1 }]
  }
  expect_failures = [var.lifecycle_rules]
}

run "rejects_non_positive_days" {
  command = plan
  variables {
    lifecycle_rules = [{ id = "bad", expiration_days = 0 }]
  }
  expect_failures = [var.lifecycle_rules]
}

# ---- Access logging (Day 7) ----

run "access_logging" {
  command = plan

  variables {
    access_logging = {
      target_bucket = "my-logs-dev"
      target_prefix = "s3/my-app-data-dev/"
    }
  }

  assert {
    condition = (
      aws_s3_bucket_logging.this[0].target_bucket == "my-logs-dev" &&
      aws_s3_bucket_logging.this[0].target_prefix == "s3/my-app-data-dev/"
    )
    error_message = "Access logs should go to the configured bucket and prefix."
  }

  assert {
    condition     = output.access_logging_target == "my-logs-dev/s3/my-app-data-dev/"
    error_message = "The output should show where the logs go."
  }
}

run "accepts_log_delivery" {
  command = apply

  variables {
    log_delivery_source_bucket_arns = ["arn:aws:s3:::my-app-data-dev"]
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this.policy).Statement[0].Sid == "DenyInsecureTransport"
    error_message = "DenyInsecureTransport must stay in the policy."
  }

  assert {
    condition = (
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Effect == "Allow" &&
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Principal.Service == "logging.s3.amazonaws.com" &&
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Action == "s3:PutObject" &&
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Condition.ArnLike["aws:SourceArn"] == ["arn:aws:s3:::my-app-data-dev"]
    )
    error_message = "Log delivery should be allowed for the logging service, only from the given source buckets."
  }
}

run "rejects_invalid_log_source_arn" {
  command = plan
  variables {
    log_delivery_source_bucket_arns = ["my-app-data-dev"]
  }
  expect_failures = [var.log_delivery_source_bucket_arns]
}

run "accepts_cloudfront_read" {
  command = apply

  variables {
    cloudfront_distribution_arns = ["arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"]
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this.policy).Statement[0].Sid == "DenyInsecureTransport"
    error_message = "DenyInsecureTransport must stay in the policy."
  }

  assert {
    condition = (
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Effect == "Allow" &&
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Principal.Service == "cloudfront.amazonaws.com" &&
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Action == "s3:GetObject" &&
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Resource == "arn:aws:s3:::my-app-data-dev/*" &&
      jsondecode(aws_s3_bucket_policy.this.policy).Statement[1].Condition.StringEquals["AWS:SourceArn"] == ["arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"]
    )
    error_message = "CloudFront should only get s3:GetObject on the objects, only for the given distributions."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this.block_public_policy && aws_s3_bucket_public_access_block.this.restrict_public_buckets
    error_message = "The bucket must stay private: CloudFront reads it through OAC, not a public policy."
  }
}

run "no_cloudfront_statement_by_default" {
  command = apply

  assert {
    condition     = length(jsondecode(aws_s3_bucket_policy.this.policy).Statement) == 1
    error_message = "Without distributions, the policy has only DenyInsecureTransport."
  }

  assert {
    condition     = output.bucket_policy == aws_s3_bucket_policy.this.policy
    error_message = "The bucket_policy output should be the policy that is applied."
  }
}

run "rejects_invalid_cloudfront_arn" {
  command = plan
  variables {
    cloudfront_distribution_arns = ["E2EXAMPLE"]
  }
  expect_failures = [var.cloudfront_distribution_arns]
}
