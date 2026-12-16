output "bucket_name" {
  description = "Name of the bucket."
  # .bucket instead of .id: same value in AWS, but .bucket comes from our input,
  # so it's also correct in mocked tests (where computed attributes are random).
  value = aws_s3_bucket.this.bucket
}

output "bucket_arn" {
  description = "ARN of the bucket, for IAM policies."
  value       = aws_s3_bucket.this.arn
}

output "bucket_regional_domain_name" {
  description = "Regional domain name of the bucket, e.g. for a CloudFront origin."
  value       = aws_s3_bucket.this.bucket_regional_domain_name
}

output "bucket_region" {
  description = "AWS region the bucket was created in."
  value       = aws_s3_bucket.this.region
}

output "encryption_algorithm" {
  description = "Server-side encryption in use: AES256 (SSE-S3) or aws:kms (SSE-KMS)."
  value       = local.sse_algorithm
}

output "tags" {
  description = "All tags on the bucket, including the ones the module sets."
  value       = aws_s3_bucket.this.tags
}

output "lifecycle_rule_ids" {
  description = "IDs of the lifecycle rules on the bucket, starting with the built-in abort-incomplete-multipart-uploads rule."
  value       = concat(["abort-incomplete-multipart-uploads"], [for r in var.lifecycle_rules : r.id])
}

output "access_logging_target" {
  description = "Bucket and prefix that receive this bucket's access logs, or null if access logging is off."
  value       = var.access_logging == null ? null : "${var.access_logging.target_bucket}/${var.access_logging.target_prefix}"
}

output "bucket_policy" {
  description = "The bucket policy as JSON, e.g. to check in a consumer's tests which principals may read."
  value       = aws_s3_bucket_policy.this.policy
}
