# A bucket for application logs: objects get cheaper with age and are deleted after a year.
# Old versions (from overwrites and deletes) are cleaned up after 30 days, so versioning
# doesn't keep growing the bill.

module "log_archive" {
  source = "../.."

  name        = "lifecycle-demo"
  environment = var.environment

  lifecycle_rules = [
    {
      id     = "archive-app-logs"
      prefix = "app-logs/"
      transitions = [
        { days = 30, storage_class = "STANDARD_IA" },
        { days = 90, storage_class = "GLACIER" },
      ]
      expiration_days = 365
    },
    {
      # No prefix: applies to the whole bucket.
      id                                 = "clean-up-old-versions"
      noncurrent_version_expiration_days = 30
    },
  ]

  tags = {
    Project = "advent-of-devops"
    Day     = "07"
  }
}
