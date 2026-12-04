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
  use_emulator = var.emulator_endpoint != null
}

# Real AWS by default. With -var-file=localstack.tfvars or moto.tfvars, everything goes to a local emulator
# with dummy credentials, so a real AWS account is never touched.
provider "aws" {
  region = var.region

  access_key                  = local.use_emulator ? "test" : null
  secret_key                  = local.use_emulator ? "test" : null
  skip_credentials_validation = local.use_emulator
  skip_requesting_account_id  = local.use_emulator
  skip_metadata_api_check     = local.use_emulator
  s3_use_path_style           = local.use_emulator

  endpoints {
    s3  = var.emulator_endpoint
    sts = var.emulator_endpoint
    iam = var.emulator_endpoint
    kms = var.emulator_endpoint
  }
}
