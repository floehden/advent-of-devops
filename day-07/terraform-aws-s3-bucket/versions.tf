terraform {
  # 1.8 or newer: mocked providers in `tofu test` / `terraform test`
  required_version = ">= 1.8.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}
