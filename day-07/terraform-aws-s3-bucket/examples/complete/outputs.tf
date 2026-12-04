output "data_bucket_name" {
  description = "Name of the application bucket."
  value       = module.data_bucket.bucket_name
}

output "log_bucket_name" {
  description = "Name of the bucket that receives the access logs."
  value       = module.log_bucket.bucket_name
}

output "access_logging_target" {
  description = "Where the application bucket's access logs go."
  value       = module.data_bucket.access_logging_target
}

output "encryption_algorithm" {
  description = "Encryption of the application bucket: aws:kms."
  value       = module.data_bucket.encryption_algorithm
}
