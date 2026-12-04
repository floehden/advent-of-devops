# One bucket with the module's secure defaults: the challenge's example.

module "app_bucket" {
  source = "../.."

  name        = "my-app-data"
  environment = var.environment

  # In a real AWS account, "my-app-data-dev" is probably taken already (bucket names are
  # global). Uncomment to make it unique with your account ID:
  # name_suffix = data.aws_caller_identity.current.account_id

  tags = {
    Project = "advent-of-devops"
    Day     = "06"
  }
}

# data "aws_caller_identity" "current" {}

output "bucket_name" {
  value = module.app_bucket.bucket_name
}

output "bucket_arn" {
  value = module.app_bucket.bucket_arn
}

output "encryption_algorithm" {
  value = module.app_bucket.encryption_algorithm
}
