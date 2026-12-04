output "bucket_name" {
  description = "Name of the bucket."
  value       = module.app_bucket.bucket_name
}

output "bucket_arn" {
  description = "ARN of the bucket."
  value       = module.app_bucket.bucket_arn
}

output "encryption_algorithm" {
  description = "Encryption in use: AES256 (SSE-S3)."
  value       = module.app_bucket.encryption_algorithm
}
