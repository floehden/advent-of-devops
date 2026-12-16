# The bucket comes from the Day 7 module: private, ACLs disabled, encrypted, versioned, TLS only.
# The distribution in cdn.tf is the only reader.

resource "random_id" "suffix" {
  byte_length = 4 # bucket names are global: <name>-<environment>-<8 hex characters>
}

module "site_bucket" {
  source = "../../day-07/terraform-aws-s3-bucket"

  name          = var.name
  environment   = var.environment
  name_suffix   = random_id.suffix.hex
  force_destroy = var.environment != "prod" # the content comes from git; prod keeps the guard

  # Every deploy replaces files: keep the old versions for a while to roll back, then expire them.
  versioning_enabled = true
  lifecycle_rules = [{
    id                                 = "expire-old-versions"
    noncurrent_version_expiration_days = var.noncurrent_version_days
  }]

  # Read access for the distribution only (origin access control). Empty on LocalStack.
  cloudfront_distribution_arns = var.cdn_enabled ? [aws_cloudfront_distribution.site[0].arn] : []

  tags = { Day = "18" }
}
