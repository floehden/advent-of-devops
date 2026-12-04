terraform {
  required_version = ">= 1.8.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

locals {
  use_localstack = var.localstack_endpoint != null
}

# Real AWS by default. With -var-file=localstack.tfvars, everything goes to LocalStack
# with dummy credentials, so a real AWS account is never touched.
provider "aws" {
  region = var.region

  access_key                  = local.use_localstack ? "test" : null
  secret_key                  = local.use_localstack ? "test" : null
  skip_credentials_validation = local.use_localstack
  skip_requesting_account_id  = local.use_localstack
  skip_metadata_api_check     = local.use_localstack
  s3_use_path_style           = local.use_localstack

  endpoints {
    s3  = var.localstack_endpoint
    sts = var.localstack_endpoint
    iam = var.localstack_endpoint
  }
}
