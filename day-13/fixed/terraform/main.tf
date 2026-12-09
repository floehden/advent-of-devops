# The page's vulnerable.tf, fixed: the same three things (a data bucket, a security group for
# the web tier, a PostgreSQL database), each private, encrypted and without secrets in the code.

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  prefix = "${var.name}-${var.environment}"
  tags = merge(var.tags, {
    Environment = var.environment
    ManagedBy   = "terraform"
  })
  # Known before apply, so the log bucket's policy doesn't have to wait for the data bucket.
  data_bucket_name = "${var.name}-data-${var.environment}"
}

# One customer-managed key for the data bucket, the database, its Performance Insights and the
# generated master password. Rotated yearly by AWS.
resource "aws_kms_key" "main" {
  description             = "Encrypts the data bucket and the database of ${local.prefix}"
  enable_key_rotation     = true
  deletion_window_in_days = 30

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      # The account's default key policy: access is then controlled by IAM policies.
      Sid       = "EnableIAMPolicies"
      Effect    = "Allow"
      Principal = { AWS = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root" }
      Action    = "kms:*"
      Resource  = "*"
    }]
  })

  tags = local.tags
}

resource "aws_kms_alias" "main" {
  name          = "alias/${local.prefix}"
  target_key_id = aws_kms_key.main.key_id
}

# --- S3: the Day 7 module. Versioning, all public access blocks, ACLs disabled, HTTPS-only
# policy and a multipart cleanup rule are its defaults; SSE-KMS and access logging are set here.

module "data_bucket" {
  source = "../../../day-07/terraform-aws-s3-bucket"

  name        = "${var.name}-data"
  environment = var.environment
  kms_key_arn = aws_kms_key.main.arn

  access_logging = {
    target_bucket = module.log_bucket.bucket_name
    target_prefix = "s3/${local.data_bucket_name}/"
  }

  lifecycle_rules = [{
    id                                 = "expire-old-versions"
    noncurrent_version_expiration_days = 90
  }]

  tags = local.tags
}

# Target for the access logs. S3 log delivery doesn't support SSE-KMS targets, so this bucket
# keeps SSE-S3; logging a log bucket would log its own log writes.
module "log_bucket" {
  source = "../../../day-07/terraform-aws-s3-bucket"

  name        = "${var.name}-logs"
  environment = var.environment

  log_delivery_source_bucket_arns = ["arn:${data.aws_partition.current.partition}:s3:::${local.data_bucket_name}"]

  lifecycle_rules = [{
    id                                 = "expire-logs"
    expiration_days                    = 365
    noncurrent_version_expiration_days = 30
  }]

  tags = local.tags
}

# --- Network: the web tier accepts HTTPS from the allowed networks only, the database accepts
# PostgreSQL from the web tier only. No rule mentions 0.0.0.0/0.

resource "aws_security_group" "web" {
  #checkov:skip=CKV2_AWS_5:Attached by the compute (EC2, ECS) that runs the app, which isn't part of this example.
  name        = "${local.prefix}-web"
  description = "Web tier of ${local.prefix}: HTTPS in from the allowed networks, PostgreSQL out to the database"
  vpc_id      = var.vpc_id
  tags        = local.tags
}

resource "aws_vpc_security_group_ingress_rule" "web_https" {
  for_each = toset(var.allowed_cidr_blocks)

  security_group_id = aws_security_group.web.id
  description       = "HTTPS from ${each.value}"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_egress_rule" "web_to_db" {
  security_group_id            = aws_security_group.web.id
  description                  = "PostgreSQL to the database"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.db.id
}

resource "aws_security_group" "db" {
  name        = "${local.prefix}-db"
  description = "Database of ${local.prefix}: PostgreSQL in from the web tier only, nothing out"
  vpc_id      = var.vpc_id
  tags        = local.tags
}

resource "aws_vpc_security_group_ingress_rule" "db_from_web" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL from the web tier"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.web.id
}

# --- Database

resource "aws_db_subnet_group" "main" {
  name        = local.prefix
  description = "Private subnets of ${local.prefix}"
  subnet_ids  = var.private_subnet_ids
  tags        = local.tags
}

resource "aws_db_parameter_group" "main" {
  name        = "${local.prefix}-postgres${var.db_engine_version}"
  description = "PostgreSQL settings of ${local.prefix}: TLS only, slow statements logged"
  family      = "postgres${var.db_engine_version}"

  # Clients must use TLS (encryption in transit).
  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }

  # Log statements that take longer than 1 s, and every DDL statement.
  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  parameter {
    name  = "log_statement"
    value = "ddl"
  }

  tags = local.tags
}

# Enhanced monitoring: OS metrics every 60 s, delivered by RDS through this role.
resource "aws_iam_role" "rds_monitoring" {
  name = "${local.prefix}-rds-monitoring"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "monitoring.rds.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  role       = aws_iam_role.rds_monitoring.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_instance" "main" {
  identifier     = local.prefix
  engine         = "postgres"
  engine_version = var.db_engine_version
  instance_class = var.db_instance_class

  allocated_storage = var.db_allocated_storage
  storage_type      = "gp3"
  storage_encrypted = true
  kms_key_id        = aws_kms_key.main.arn

  # No password in the code or the state: RDS generates it and keeps it in Secrets Manager,
  # encrypted with our key, and rotates it. The app reads it from there.
  username                      = "app_admin"
  manage_master_user_password   = true
  master_user_secret_kms_key_id = aws_kms_key.main.arn

  # Private subnets, reachable from the web tier only.
  publicly_accessible    = false
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.db.id]
  parameter_group_name   = aws_db_parameter_group.main.name

  iam_database_authentication_enabled = true
  multi_az                            = var.db_multi_az
  auto_minor_version_upgrade          = true

  backup_retention_period   = 14
  copy_tags_to_snapshot     = true
  deletion_protection       = true
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.prefix}-final"

  enabled_cloudwatch_logs_exports       = ["postgresql", "upgrade"]
  performance_insights_enabled          = true
  performance_insights_kms_key_id       = aws_kms_key.main.arn
  performance_insights_retention_period = 7
  monitoring_interval                   = 60
  monitoring_role_arn                   = aws_iam_role.rds_monitoring.arn

  tags = local.tags
}
