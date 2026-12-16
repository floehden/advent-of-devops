output "api_url" {
  description = "Base URL of the stage. On LocalStack, use local_api_url."
  value       = aws_api_gateway_stage.api.invoke_url
}

output "local_api_url" {
  description = "Base URL of the stage on LocalStack (null on real AWS)."
  value       = local.use_emulator ? "${var.emulator_endpoint}/_aws/execute-api/${aws_api_gateway_rest_api.api.id}/${var.stage}" : null
}

output "rest_api_id" {
  value = aws_api_gateway_rest_api.api.id
}

output "function_names" {
  value = { for k, f in aws_lambda_function.fn : k => f.function_name }
}

output "log_groups" {
  value = { for k, g in aws_cloudwatch_log_group.fn : k => g.name }
}

output "table_name" {
  value = aws_dynamodb_table.users.name
}
