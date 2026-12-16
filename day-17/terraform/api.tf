# REST API (API Gateway v1) with Lambda proxy integrations. The page's Terraform uses an HTTP API
# (v2); LocalStack's free edition doesn't emulate v2, and the page's SAM template uses a REST API too.

locals {
  # "GET /users/{id}" -> method GET, path "/users/{id}"
  routes = {
    for k, f in local.functions : k => {
      method = split(" ", f.route)[0]
      path   = split(" ", f.route)[1]
    }
  }
  # Each path needs an OPTIONS method for CORS preflights, listing the methods it serves.
  cors_paths = {
    for p in distinct([for r in local.routes : r.path]) : p => sort([for r in local.routes : r.method if r.path == p])
  }
}

resource "aws_api_gateway_rest_api" "api" {
  name        = local.name
  description = "Users API (Advent of DevOps day 17)"

  endpoint_configuration {
    types = ["REGIONAL"]
  }
}

# /hello, /users, /users/{id}
resource "aws_api_gateway_resource" "hello" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_rest_api.api.root_resource_id
  path_part   = "hello"
}

resource "aws_api_gateway_resource" "users" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_rest_api.api.root_resource_id
  path_part   = "users"
}

resource "aws_api_gateway_resource" "user" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_resource.users.id
  path_part   = "{id}"
}

locals {
  resource_ids = {
    "/hello"      = aws_api_gateway_resource.hello.id
    "/users"      = aws_api_gateway_resource.users.id
    "/users/{id}" = aws_api_gateway_resource.user.id
  }
}

resource "aws_api_gateway_method" "fn" {
  for_each = local.routes

  rest_api_id   = aws_api_gateway_rest_api.api.id
  resource_id   = local.resource_ids[each.value.path]
  http_method   = each.value.method
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "fn" {
  for_each = local.routes

  rest_api_id             = aws_api_gateway_rest_api.api.id
  resource_id             = local.resource_ids[each.value.path]
  http_method             = aws_api_gateway_method.fn[each.key].http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST" # Lambda is always invoked with POST, whatever the client's method
  uri                     = aws_lambda_function.fn[each.key].invoke_arn
}

# API Gateway may invoke each function, but only for its own method and path.
resource "aws_lambda_permission" "api" {
  for_each = local.routes

  statement_id  = "AllowApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.fn[each.key].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.api.execution_arn}/*/${each.value.method}${replace(each.value.path, "{id}", "*")}"
}

# --- CORS preflight: OPTIONS answered by API Gateway itself, no Lambda ---------------------------

resource "aws_api_gateway_method" "options" {
  for_each = local.cors_paths

  rest_api_id   = aws_api_gateway_rest_api.api.id
  resource_id   = local.resource_ids[each.key]
  http_method   = "OPTIONS"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "options" {
  for_each = local.cors_paths

  rest_api_id       = aws_api_gateway_rest_api.api.id
  resource_id       = local.resource_ids[each.key]
  http_method       = aws_api_gateway_method.options[each.key].http_method
  type              = "MOCK"
  request_templates = { "application/json" = jsonencode({ statusCode = 204 }) }
}

resource "aws_api_gateway_method_response" "options" {
  for_each = local.cors_paths

  rest_api_id = aws_api_gateway_rest_api.api.id
  resource_id = local.resource_ids[each.key]
  http_method = aws_api_gateway_method.options[each.key].http_method
  status_code = "204"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin"  = true
    "method.response.header.Access-Control-Allow-Methods" = true
    "method.response.header.Access-Control-Allow-Headers" = true
    "method.response.header.Access-Control-Max-Age"       = true
  }
}

resource "aws_api_gateway_integration_response" "options" {
  for_each = local.cors_paths

  rest_api_id = aws_api_gateway_rest_api.api.id
  resource_id = local.resource_ids[each.key]
  http_method = aws_api_gateway_method.options[each.key].http_method
  status_code = aws_api_gateway_method_response.options[each.key].status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin"  = "'${var.allowed_origin}'"
    "method.response.header.Access-Control-Allow-Methods" = "'${join(",", concat(each.value, ["OPTIONS"]))}'"
    "method.response.header.Access-Control-Allow-Headers" = "'Content-Type'"
    "method.response.header.Access-Control-Max-Age"       = "'600'"
  }

  depends_on = [aws_api_gateway_integration.options]
}

# --- deployment and stage -------------------------------------------------------------------------

# A REST API only serves what was deployed. A new deployment whenever a method or integration changes.
resource "aws_api_gateway_deployment" "api" {
  rest_api_id = aws_api_gateway_rest_api.api.id

  triggers = {
    redeploy = sha1(jsonencode([
      local.functions,
      local.cors_paths,
      var.allowed_origin,
      [for k in keys(local.routes) : aws_api_gateway_integration.fn[k].id],
      [for k in keys(local.cors_paths) : aws_api_gateway_integration_response.options[k].id],
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [aws_api_gateway_integration.fn, aws_api_gateway_integration_response.options]
}

resource "aws_api_gateway_stage" "api" {
  rest_api_id   = aws_api_gateway_rest_api.api.id
  deployment_id = aws_api_gateway_deployment.api.id
  stage_name    = var.stage
}

# Rate limiting for the whole stage: protects the functions, the table and the bill.
resource "aws_api_gateway_method_settings" "all" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  stage_name  = aws_api_gateway_stage.api.stage_name
  method_path = "*/*"

  settings {
    throttling_rate_limit  = var.throttle_rate_limit
    throttling_burst_limit = var.throttle_burst_limit
    metrics_enabled        = true
  }
}
