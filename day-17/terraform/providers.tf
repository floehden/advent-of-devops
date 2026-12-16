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

  endpoints {
    apigateway = var.emulator_endpoint
    cloudwatch = var.emulator_endpoint
    dynamodb   = var.emulator_endpoint
    iam        = var.emulator_endpoint
    lambda     = var.emulator_endpoint
    logs       = var.emulator_endpoint
    sts        = var.emulator_endpoint
  }

  default_tags {
    tags = {
      Project   = "advent-of-devops"
      Day       = "17"
      Stage     = var.stage
      ManagedBy = "opentofu"
    }
  }
}
