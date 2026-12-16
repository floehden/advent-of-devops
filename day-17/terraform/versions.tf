terraform {
  required_version = ">= 1.8.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # < 6.58.0: since 6.58.0 the provider waits for a REST API's `status` to become AVAILABLE.
      # LocalStack 4.14 (the last version without an account) predates that field and never
      # returns it, so `apply` fails. Real AWS works with either.
      version = ">= 6.0, < 6.58.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }
}
