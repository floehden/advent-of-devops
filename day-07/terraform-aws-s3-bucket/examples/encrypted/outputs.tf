output "bucket_name" {
  description = "Name of the bucket."
  value       = module.encrypted_bucket.bucket_name
}

output "encryption_algorithm" {
  description = "Encryption in use: aws:kms."
  value       = module.encrypted_bucket.encryption_algorithm
}

output "kms_key_arn" {
  description = "ARN of the KMS key that encrypts the bucket."
  value       = aws_kms_key.bucket.arn
}
