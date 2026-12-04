output "bucket_name" {
  description = "Name of the bucket."
  value       = module.log_archive.bucket_name
}

output "lifecycle_rule_ids" {
  description = "Lifecycle rules on the bucket."
  value       = module.log_archive.lifecycle_rule_ids
}
