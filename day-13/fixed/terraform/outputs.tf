output "data_bucket_name" {
  description = "Name of the data bucket."
  value       = module.data_bucket.bucket_name
}

output "web_security_group_id" {
  description = "Security group for the compute that runs the app."
  value       = aws_security_group.web.id
}

output "db_endpoint" {
  description = "Database endpoint (host:port), reachable from the web security group only."
  value       = aws_db_instance.main.endpoint
}

output "db_master_user_secret_arn" {
  description = "Secrets Manager secret with the generated master password."
  value       = one(aws_db_instance.main.master_user_secret[*].secret_arn)
}
