# Unit tests without AWS or LocalStack: the AWS provider is mocked, so these check what the
# configuration asks for, not what AWS does with it. Run: tofu test (in terraform/).

mock_provider "aws" {
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id               = "abc123"
      root_resource_id = "root"
      execution_arn    = "arn:aws:execute-api:us-east-1:123456789012:abc123"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/fn"
    }
  }
  mock_resource "aws_dynamodb_table" {
    defaults = {
      arn = "arn:aws:dynamodb:us-east-1:123456789012:table/users"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/fn"
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{}"
    }
  }
}

run "dev_defaults" {
  command = apply

  assert {
    condition     = length(aws_lambda_function.fn) == 4
    error_message = "Expected four functions: hello, get-user, create-user, list-users."
  }

  assert {
    condition     = alltrue([for f in aws_lambda_function.fn : f.runtime == "nodejs24.x" && f.architectures == tolist(["arm64"])])
    error_message = "Every function should run nodejs24.x on arm64."
  }

  assert {
    condition     = alltrue([for k, f in aws_lambda_function.fn : f.function_name == "${k}-dev" && f.environment[0].variables.STAGE == "dev"])
    error_message = "Function names and the STAGE variable should carry the stage."
  }

  assert {
    condition     = alltrue([for g in aws_cloudwatch_log_group.fn : g.retention_in_days == 14])
    error_message = "Log groups should keep logs for 14 days, not forever."
  }

  assert {
    condition     = alltrue([for k, f in aws_lambda_function.fn : f.logging_config[0].log_group == aws_cloudwatch_log_group.fn[k].name])
    error_message = "Each function should log to the log group created here."
  }

  assert {
    condition     = aws_dynamodb_table.users.billing_mode == "PAY_PER_REQUEST" && aws_dynamodb_table.users.point_in_time_recovery[0].enabled == false
    error_message = "dev: on-demand table without point-in-time recovery."
  }

  assert {
    condition     = length(aws_dynamodb_table.users.server_side_encryption) == 0
    error_message = "No server_side_encryption block: the AWS-owned key is free, the KMS key is billed."
  }

  # hello has no statement for the table, the others exactly their one action.
  assert {
    condition     = length([for s in data.aws_iam_policy_document.fn["hello"].statement : s if s.sid == "UsersTable"]) == 0
    error_message = "hello must not get any DynamoDB permission."
  }

  assert {
    condition = alltrue([
      for k, a in { get-user = "dynamodb:GetItem", create-user = "dynamodb:PutItem", list-users = "dynamodb:Scan" } :
      [for s in data.aws_iam_policy_document.fn[k].statement : s.actions if s.sid == "UsersTable"][0] == toset([a])
    ])
    error_message = "Each data function should get exactly its one table action."
  }

  assert {
    condition = alltrue([
      for d in data.aws_iam_policy_document.fn : [for s in d.statement : s.resources if s.sid == "OwnLogGroup"][0] == toset(["arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/fn:*"])
    ])
    error_message = "Log permissions should be limited to the function's own log group."
  }

  # API Gateway may call each function only for its own route, not "/*/*".
  assert {
    condition = (
      aws_lambda_permission.api["get-user"].source_arn == "arn:aws:execute-api:us-east-1:123456789012:abc123/*/GET/users/*" &&
      aws_lambda_permission.api["create-user"].source_arn == "arn:aws:execute-api:us-east-1:123456789012:abc123/*/POST/users"
    )
    error_message = "Lambda permissions should be scoped to method and path."
  }

  assert {
    condition     = jsonencode(local.cors_paths) == jsonencode({ "/hello" = ["GET"], "/users" = ["GET", "POST"], "/users/{id}" = ["GET"] })
    error_message = "Each path needs a preflight listing exactly the methods it serves."
  }

  assert {
    condition     = aws_api_gateway_integration_response.options["/users"].response_parameters["method.response.header.Access-Control-Allow-Methods"] == "'GET,POST,OPTIONS'"
    error_message = "The /users preflight should allow GET, POST and OPTIONS."
  }

  assert {
    condition     = aws_api_gateway_method_settings.all.settings[0].throttling_rate_limit == 50 && aws_api_gateway_method_settings.all.settings[0].throttling_burst_limit == 100
    error_message = "The stage should be throttled."
  }

  assert {
    condition     = output.local_api_url == null
    error_message = "Without an emulator endpoint there is no LocalStack URL."
  }
}

run "prod_gets_point_in_time_recovery" {
  command = plan

  variables {
    stage = "prod"
  }

  assert {
    condition     = aws_dynamodb_table.users.point_in_time_recovery[0].enabled == true
    error_message = "prod should have point-in-time recovery."
  }

  assert {
    condition     = aws_dynamodb_table.users.name == "users-prod"
    error_message = "The table name should carry the stage."
  }
}

run "emulator_url" {
  command = plan

  variables {
    emulator_endpoint = "http://localhost:4566"
  }

  assert {
    condition     = output.local_api_url == "http://localhost:4566/_aws/execute-api/abc123/dev"
    error_message = "With an emulator endpoint, local_api_url should point at LocalStack's execute-api path."
  }
}

run "rejects_unknown_stage" {
  command = plan

  variables {
    stage = "test"
  }

  expect_failures = [var.stage]
}

run "rejects_timeout_above_api_gateway_limit" {
  command = plan

  variables {
    timeout = 30
  }

  expect_failures = [var.timeout]
}
