output "bucket_names" {
  description = "Bucket name per environment."
  value       = { for env, bucket in module.app_bucket : env => bucket.bucket_name }
}

output "bucket_arns" {
  description = "Bucket ARN per environment."
  value       = { for env, bucket in module.app_bucket : env => bucket.bucket_arn }
}
