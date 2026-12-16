locals {
  use_emulator = var.emulator_endpoint != null
}

# Real AWS by default. With -var-file=localstack.tfvars everything goes to LocalStack with dummy
# credentials, so a real AWS account is never touched.
provider "aws" {
  region = var.region

  access_key                  = local.use_emulator ? "test" : null
  secret_key                  = local.use_emulator ? "test" : null
  skip_credentials_validation = local.use_emulator
  skip_requesting_account_id  = local.use_emulator
  skip_metadata_api_check     = local.use_emulator
  s3_use_path_style           = local.use_emulator

  # No cloudfront endpoint: LocalStack's free edition doesn't emulate CloudFront, see cdn.tf.
  endpoints {
    s3  = var.emulator_endpoint
    sts = var.emulator_endpoint
  }

  default_tags {
    tags = {
      Project   = "advent-of-devops"
      Day       = "18"
      ManagedBy = "opentofu"
    }
  }
}
