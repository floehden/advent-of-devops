# Four Lambda functions from one zip, each with its own role that allows only what it needs, and a
# DynamoDB table for the users.

locals {
  name = "users-api-${var.stage}"

  # route: "METHOD /path" as API Gateway calls it. table_actions: what the function may do on the
  # table; hello gets none.
  functions = {
    hello = {
      handler       = "handler.hello"
      route         = "GET /hello"
      table_actions = []
    }
    get-user = {
      handler       = "handler.getUser"
      route         = "GET /users/{id}"
      table_actions = ["dynamodb:GetItem"]
    }
    create-user = {
      handler       = "handler.createUser"
      route         = "POST /users"
      table_actions = ["dynamodb:PutItem"]
    }
    list-users = {
      handler       = "handler.listUsers"
      route         = "GET /users"
      table_actions = ["dynamodb:Scan"]
    }
  }
}

# --- code -----------------------------------------------------------------------------------------

# Only the two source files: the AWS SDK comes with the runtime, tests and package.json don't
# belong in the function.
data "archive_file" "code" {
  type        = "zip"
  output_path = "${path.module}/build/function.zip"

  source {
    content  = file("${path.module}/../src/handler.js")
    filename = "handler.js"
  }
  source {
    content  = file("${path.module}/../src/app.js")
    filename = "app.js"
  }
}

# --- data -----------------------------------------------------------------------------------------

resource "aws_dynamodb_table" "users" {
  name         = "users-${var.stage}"
  billing_mode = "PAY_PER_REQUEST" # no idle cost, like the functions
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = var.stage == "prod"
  }

  # No server_side_encryption block: DynamoDB always encrypts at rest with an AWS-owned key, free.
  # `enabled = true` would switch to the AWS-managed KMS key (aws/dynamodb), billed per request.
}

# --- logs -----------------------------------------------------------------------------------------

# Created here rather than by Lambda on first use: Lambda's own log group keeps logs forever and
# stays behind after `tofu destroy`.
resource "aws_cloudwatch_log_group" "fn" {
  for_each = local.functions

  name              = "/aws/lambda/${each.key}-${var.stage}"
  retention_in_days = var.log_retention_days
}

# --- permissions ----------------------------------------------------------------------------------

data "aws_iam_policy_document" "assume_lambda" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "fn" {
  for_each = local.functions

  name               = "${local.name}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.assume_lambda.json
}

# Instead of AWSLambdaBasicExecutionRole (which allows writing to every log group in the account):
# only this function's log group, and only the table actions it needs.
data "aws_iam_policy_document" "fn" {
  for_each = local.functions

  statement {
    sid       = "OwnLogGroup"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.fn[each.key].arn}:*"]
  }

  dynamic "statement" {
    for_each = length(each.value.table_actions) > 0 ? [1] : []
    content {
      sid       = "UsersTable"
      actions   = each.value.table_actions
      resources = [aws_dynamodb_table.users.arn]
    }
  }
}

resource "aws_iam_role_policy" "fn" {
  for_each = local.functions

  name   = "least-privilege"
  role   = aws_iam_role.fn[each.key].id
  policy = data.aws_iam_policy_document.fn[each.key].json
}

# --- functions ------------------------------------------------------------------------------------

resource "aws_lambda_function" "fn" {
  for_each = local.functions

  function_name    = "${each.key}-${var.stage}"
  description      = "${each.value.route} (Advent of DevOps day 17)"
  role             = aws_iam_role.fn[each.key].arn
  runtime          = "nodejs24.x"
  architectures    = ["arm64"] # cheaper per GB-second than x86_64
  handler          = each.value.handler
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  memory_size      = var.memory_size
  timeout          = var.timeout

  environment {
    variables = {
      STAGE          = var.stage
      TABLE_NAME     = aws_dynamodb_table.users.name
      ALLOWED_ORIGIN = var.allowed_origin
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.fn[each.key].name
  }

  # The role's policy must exist before the first invocation can write logs.
  depends_on = [aws_iam_role_policy.fn]
}
