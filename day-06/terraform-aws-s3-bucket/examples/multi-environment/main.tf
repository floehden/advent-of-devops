# The same module once per environment: no copied code, only different inputs.

locals {
  environments = {
    dev = {
      force_destroy = true # test data, easy to clean up
    }
    staging = {
      force_destroy = true
    }
    prod = {
      force_destroy = false # the module refuses true for prod anyway
    }
  }
}

module "app_bucket" {
  source   = "../.."
  for_each = local.environments

  name          = "my-app-data"
  environment   = each.key
  force_destroy = each.value.force_destroy

  tags = {
    Project = "advent-of-devops"
    Day     = "06"
  }
}

output "bucket_names" {
  value = { for env, bucket in module.app_bucket : env => bucket.bucket_name }
}

output "bucket_arns" {
  value = { for env, bucket in module.app_bucket : env => bucket.bucket_arn }
}
