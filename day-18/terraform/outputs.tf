output "bucket_name" {
  value = module.site_bucket.bucket_name
}

output "distribution_id" {
  description = "For deploy.sh's cache invalidation. Null without CloudFront."
  value       = var.cdn_enabled ? aws_cloudfront_distribution.site[0].id : null
}

output "site_url" {
  description = "The site. On LocalStack: the index object in the bucket, path-style."
  value = (var.cdn_enabled
    ? "https://${aws_cloudfront_distribution.site[0].domain_name}/"
    : "${var.emulator_endpoint}/${module.site_bucket.bucket_name}/index.html"
  )
}

output "environment" {
  value = var.environment
}
