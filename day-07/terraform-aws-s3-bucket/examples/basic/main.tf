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
    Day     = "07"
  }
}

# data "aws_caller_identity" "current" {}
