# Optional second Lambda for ARIA.
#
# With split_aria_lambda = false (the default) one function serves every
# route, exactly as before. Turning it on creates a second function from the
# same package and points the reasoning routes at it. What that buys:
#
#   * Blast radius. A slow or failing model path cannot use up the concurrency
#     that dashboard, sleep and workout reads need, and each side can be given
#     its own cap.
#   * Least privilege. Bedrock permission moves to the ARIA function's role
#     alone; the function that handles profile and log writes loses it.
#   * Separate numbers. Errors, duration and cold starts are reported per
#     function, so ARIA's latency stops hiding in the average.
#
# Both functions run the same code, so a request that reaches the "wrong" one
# still gets the right answer; a model call from the core function is simply
# refused by IAM and falls back to the deterministic reply.
#
# Still zero provisioned concurrency and nothing always-on.

locals {
  aria_split_count = var.split_aria_lambda ? 1 : 0

  # Route keys served by the ARIA function. Keep in step with the routes whose
  # group is "aria" in backend/infra/lambda/route_table.py —
  # backend/tests/test_route_table.py fails if one is missing from this list.
  aria_route_keys = [
    "ANY /ai/{proxy+}",
    "ANY /coach/{proxy+}",
    "ANY /intelligence/{proxy+}",
    "ANY /watch/{proxy+}",
    "POST /chat/threads/current/messages",
    "POST /ingest/url",
    "POST /v1/ingest/url",
    "POST /sleep/environment-check",
    "POST /workouts/form-check",
  ]

  # The one role that may invoke Bedrock.
  bedrock_role_id  = var.split_aria_lambda ? aws_iam_role.aria_lambda[0].id : aws_iam_role.backend_lambda.id
  bedrock_role_arn = var.split_aria_lambda ? aws_iam_role.aria_lambda[0].arn : aws_iam_role.backend_lambda.arn
}

resource "aws_cloudwatch_log_group" "aria_lambda" {
  count = local.aria_split_count

  name              = "/aws/lambda/${local.name_prefix}-aria"
  retention_in_days = local.log_retention_days

  tags = local.common_tags
}

data "aws_iam_policy_document" "aria_lambda_logs" {
  count = local.aria_split_count

  statement {
    sid = "CloudWatchLogs"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]

    resources = [
      "${aws_cloudwatch_log_group.aria_lambda[0].arn}:*",
    ]
  }
}

resource "aws_iam_role" "aria_lambda" {
  count = local.aria_split_count

  name               = "${local.name_prefix}-aria-lambda"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json

  tags = local.common_tags
}

# Same data access as the API function (ARIA reads and writes the user's rows),
# plus its own log group. Bedrock arrives through aws_iam_role_policy.bedrock_invoke.
resource "aws_iam_role_policy" "aria_lambda_data" {
  count = local.aria_split_count

  name   = "${local.name_prefix}-aria-lambda-data"
  role   = aws_iam_role.aria_lambda[0].id
  policy = data.aws_iam_policy_document.backend_lambda.json
}

resource "aws_iam_role_policy" "aria_lambda_logs" {
  count = local.aria_split_count

  name   = "${local.name_prefix}-aria-lambda-logs"
  role   = aws_iam_role.aria_lambda[0].id
  policy = data.aws_iam_policy_document.aria_lambda_logs[0].json
}

resource "aws_lambda_function" "aria" {
  count = local.aria_split_count

  function_name = "${local.name_prefix}-aria"
  role          = aws_iam_role.aria_lambda[0].arn
  runtime       = aws_lambda_function.backend.runtime
  handler       = aws_lambda_function.backend.handler
  architectures = var.lambda_architectures

  filename         = data.archive_file.backend_lambda.output_path
  source_code_hash = data.archive_file.backend_lambda.output_base64sha256

  memory_size                    = var.lambda_memory_size
  timeout                        = var.lambda_timeout
  reserved_concurrent_executions = var.aria_lambda_reserved_concurrency
  publish                        = true

  # Identical configuration to the API function: one package, one set of
  # switches, so the two can never disagree about a flag.
  environment {
    variables = aws_lambda_function.backend.environment[0].variables
  }

  depends_on = [
    aws_cloudwatch_log_group.aria_lambda,
  ]

  tags = local.common_tags
}

resource "aws_lambda_alias" "aria_live" {
  count = local.aria_split_count

  name             = "live"
  description      = "The ARIA version API Gateway invokes. Follows the latest published version on apply."
  function_name    = aws_lambda_function.aria[0].function_name
  function_version = aws_lambda_function.aria[0].version
}

resource "aws_apigatewayv2_integration" "aria" {
  count = local.aria_split_count

  api_id                 = aws_apigatewayv2_api.http.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_alias.aria_live[0].invoke_arn
  integration_method     = "POST"
  payload_format_version = "2.0"
  timeout_milliseconds   = 15000
}

# More-specific routes win over ANY /{proxy+}, so these take the reasoning
# routes away from the API function without touching its catch-all.
resource "aws_apigatewayv2_route" "aria" {
  for_each = var.split_aria_lambda ? toset(local.aria_route_keys) : toset([])

  api_id             = aws_apigatewayv2_api.http.id
  route_key          = each.value
  target             = "integrations/${aws_apigatewayv2_integration.aria[0].id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_lambda_permission" "api_gateway_aria" {
  count = local.aria_split_count

  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.aria[0].function_name
  qualifier     = aws_lambda_alias.aria_live[0].name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http.execution_arn}/*/*"
}
