terraform {
  # Ephemeral resources and write-only arguments: the passwords never reach the state.
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # < 6.58.0: since 6.58.0 the provider waits for API fields that LocalStack 4.14 (the last
      # version without an account) doesn't return. Nothing here needs a newer version.
      version = ">= 6.0, < 6.58.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7" # ephemeral "random_password"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }
}
