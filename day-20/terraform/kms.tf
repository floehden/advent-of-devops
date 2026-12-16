# A customer-managed key for the secrets instead of the AWS-managed default: its key policy and
# grants decide who can decrypt, independent of the Secrets Manager permissions, and its use is
# logged in CloudTrail on its own.
resource "aws_kms_key" "secrets" {
  description             = "Day 20 secrets"
  enable_key_rotation     = true
  deletion_window_in_days = 7
}

resource "aws_kms_alias" "secrets" {
  name          = "alias/${replace(var.prefix, "/", "-")}-secrets"
  target_key_id = aws_kms_key.secrets.key_id
}
