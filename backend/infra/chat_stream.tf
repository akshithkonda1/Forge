# Optional streaming front for ARIA chat: POST /ai/chat/stream.
#
# Off by default (enable_chat_streaming = false). Nothing here is created or
# billed until it is turned on, and this configuration has not been applied
# to an AWS account yet — treat the first apply as the test.
#
# Why it is separate from the main API:
#
#   * API Gateway HTTP APIs buffer the whole response. Streaming needs a REST
#     API integration with response_transfer_mode = STREAM.
#   * A Python Lambda cannot stream by itself. The AWS Lambda Web Adapter layer
#     runs backend/infra/lambda/stream_server.py inside the function and relays
#     what it writes. The layer ARN is a variable on purpose: pin the version
#     you have checked rather than trusting one written here.
#
# The streaming function runs the same package and the same dispatcher as the
# API function, so auth, the kill switch, rate limits and the health-leak
# guard are identical. Identity still comes only from a Cognito-verified
# token, checked by the REST API's authorizer before the function is invoked.
#
# The text that is streamed is the finished, safety-checked reply — never the
# model's raw tokens (see routes/aria_stream.py).

locals {
  chat_stream_count = var.enable_chat_streaming ? 1 : 0
}

# Same sources as the API package, with every file mode forced to 0755: the
# Web Adapter executes run_stream_server.sh as the handler, and an archive
# built on a machine that lost the execute bit would fail at cold start.
data "archive_file" "chat_stream_lambda" {
  count = local.chat_stream_count

  type             = "zip"
  source_dir       = local.lambda_package_dir
  output_path      = "${path.module}/build/forge-chat-stream.zip"
  output_file_mode = "0755"
  excludes         = local.lambda_package_excludes
}

resource "aws_cloudwatch_log_group" "chat_stream_lambda" {
  count = local.chat_stream_count

  name              = "/aws/lambda/${local.name_prefix}-chat-stream"
  retention_in_days = local.log_retention_days

  tags = local.common_tags
}

data "aws_iam_policy_document" "chat_stream_lambda_logs" {
  count = local.chat_stream_count

  statement {
    sid = "CloudWatchLogs"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]

    resources = [
      "${aws_cloudwatch_log_group.chat_stream_lambda[0].arn}:*",
    ]
  }
}

# Runs as the one role that may invoke Bedrock (the API role, or the ARIA role
# when split_aria_lambda is on), so there is still a single Bedrock principal
# for the spend-guard budget action to deny.
resource "aws_iam_role_policy" "chat_stream_lambda_logs" {
  count = local.chat_stream_count

  name   = "${local.name_prefix}-chat-stream-logs"
  role   = local.bedrock_role_id
  policy = data.aws_iam_policy_document.chat_stream_lambda_logs[0].json
}

resource "aws_lambda_function" "chat_stream" {
  count = local.chat_stream_count

  function_name = "${local.name_prefix}-chat-stream"
  role          = local.bedrock_role_arn
  runtime       = aws_lambda_function.backend.runtime
  handler       = "run_stream_server.sh"
  architectures = var.lambda_architectures
  layers        = [var.lambda_web_adapter_layer_arn]

  filename         = data.archive_file.chat_stream_lambda[0].output_path
  source_code_hash = data.archive_file.chat_stream_lambda[0].output_base64sha256

  memory_size                    = var.lambda_memory_size
  timeout                        = var.chat_stream_timeout
  reserved_concurrent_executions = var.chat_stream_reserved_concurrency
  publish                        = true

  environment {
    variables = merge(
      aws_lambda_function.backend.environment[0].variables,
      {
        # The Web Adapter: start the handler script as a web app, forward to
        # this port, and stream what it writes.
        AWS_LAMBDA_EXEC_WRAPPER = "/opt/bootstrap"
        AWS_LWA_INVOKE_MODE     = "response_stream"
        AWS_LWA_PORT            = "8080"
        # stream_server.py answers /health without auth; the adapter polls it
        # to learn the server is up.
        AWS_LWA_READINESS_CHECK_PATH = "/health"
      },
    )
  }

  depends_on = [
    aws_cloudwatch_log_group.chat_stream_lambda,
    aws_iam_role_policy.chat_stream_lambda_logs,
  ]

  tags = local.common_tags

  lifecycle {
    precondition {
      condition     = var.lambda_web_adapter_layer_arn != ""
      error_message = "enable_chat_streaming needs lambda_web_adapter_layer_arn: the AWS Lambda Web Adapter layer ARN for this region and architecture, with an explicit version."
    }
  }
}

resource "aws_lambda_alias" "chat_stream_live" {
  count = local.chat_stream_count

  name             = "live"
  description      = "The streaming chat version the REST API invokes."
  function_name    = aws_lambda_function.chat_stream[0].function_name
  function_version = aws_lambda_function.chat_stream[0].version
}

resource "aws_api_gateway_rest_api" "chat_stream" {
  count = local.chat_stream_count

  name        = "${local.name_prefix}-chat-stream"
  description = "Streaming front for ARIA chat. Everything else is on the HTTP API."

  endpoint_configuration {
    types = ["REGIONAL"]
  }

  tags = local.common_tags
}

resource "aws_api_gateway_authorizer" "chat_stream" {
  count = local.chat_stream_count

  name          = "${local.name_prefix}-chat-stream-cognito"
  rest_api_id   = aws_api_gateway_rest_api.chat_stream[0].id
  type          = "COGNITO_USER_POOLS"
  provider_arns = [aws_cognito_user_pool.forge.arn]
}

resource "aws_api_gateway_resource" "chat_stream_ai" {
  count = local.chat_stream_count

  rest_api_id = aws_api_gateway_rest_api.chat_stream[0].id
  parent_id   = aws_api_gateway_rest_api.chat_stream[0].root_resource_id
  path_part   = "ai"
}

resource "aws_api_gateway_resource" "chat_stream_chat" {
  count = local.chat_stream_count

  rest_api_id = aws_api_gateway_rest_api.chat_stream[0].id
  parent_id   = aws_api_gateway_resource.chat_stream_ai[0].id
  path_part   = "chat"
}

resource "aws_api_gateway_resource" "chat_stream_stream" {
  count = local.chat_stream_count

  rest_api_id = aws_api_gateway_rest_api.chat_stream[0].id
  parent_id   = aws_api_gateway_resource.chat_stream_chat[0].id
  path_part   = "stream"
}

# The Authorization header must be present before the authorizer or the
# function is invoked. The body is validated in the Lambda, by the same code
# that validates POST /ai/chat.
resource "aws_api_gateway_request_validator" "chat_stream" {
  count = local.chat_stream_count

  name                        = "${local.name_prefix}-chat-stream-parameters"
  rest_api_id                 = aws_api_gateway_rest_api.chat_stream[0].id
  validate_request_body       = false
  validate_request_parameters = true
}

resource "aws_api_gateway_method" "chat_stream_post" {
  count = local.chat_stream_count

  rest_api_id          = aws_api_gateway_rest_api.chat_stream[0].id
  resource_id          = aws_api_gateway_resource.chat_stream_stream[0].id
  http_method          = "POST"
  authorization        = "COGNITO_USER_POOLS"
  authorizer_id        = aws_api_gateway_authorizer.chat_stream[0].id
  request_validator_id = aws_api_gateway_request_validator.chat_stream[0].id

  request_parameters = {
    "method.request.header.Authorization" = true
  }

  # Empty: the authorizer expects a Cognito *ID* token. Non-empty: it expects
  # an *access* token carrying one of these scopes. Match what the clients send.
  authorization_scopes = var.chat_stream_authorization_scopes
}

resource "aws_api_gateway_integration" "chat_stream_post" {
  count = local.chat_stream_count

  rest_api_id             = aws_api_gateway_rest_api.chat_stream[0].id
  resource_id             = aws_api_gateway_resource.chat_stream_stream[0].id
  http_method             = aws_api_gateway_method.chat_stream_post[0].http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"

  # InvokeWithResponseStream, not Invoke: the path ends in
  # /response-streaming-invocations and the transfer mode is STREAM.
  uri                    = "arn:aws:apigateway:${var.aws_region}:lambda:path/2021-11-15/functions/${aws_lambda_alias.chat_stream_live[0].arn}/response-streaming-invocations"
  response_transfer_mode = "STREAM"
  timeout_milliseconds   = var.chat_stream_timeout * 1000
}

resource "aws_api_gateway_deployment" "chat_stream" {
  count = local.chat_stream_count

  rest_api_id = aws_api_gateway_rest_api.chat_stream[0].id

  triggers = {
    redeploy = sha1(jsonencode([
      aws_api_gateway_resource.chat_stream_stream[0].id,
      aws_api_gateway_method.chat_stream_post[0].id,
      aws_api_gateway_method.chat_stream_post[0].authorization_scopes,
      aws_api_gateway_integration.chat_stream_post[0].id,
      aws_api_gateway_integration.chat_stream_post[0].uri,
      aws_api_gateway_integration.chat_stream_post[0].response_transfer_mode,
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_stage" "chat_stream" {
  # checkov:skip=CKV2_AWS_4: The function writes one structured line per request (telemetry.py). API Gateway execution logging needs an account-wide CloudWatch role this stack does not own.
  # checkov:skip=CKV2_AWS_29: WAF is a fixed monthly charge. The route is Cognito-authorized, stage-throttled and per-user rate-limited.
  # checkov:skip=CKV2_AWS_51: Client certificates authenticate API Gateway to an HTTP backend. This integration is a Lambda proxy, invoked with IAM.
  count = local.chat_stream_count

  rest_api_id   = aws_api_gateway_rest_api.chat_stream[0].id
  deployment_id = aws_api_gateway_deployment.chat_stream[0].id
  stage_name    = "v1"

  tags = local.common_tags
}

resource "aws_api_gateway_method_settings" "chat_stream" {
  count = local.chat_stream_count

  rest_api_id = aws_api_gateway_rest_api.chat_stream[0].id
  stage_name  = aws_api_gateway_stage.chat_stream[0].stage_name
  method_path = "*/*"

  settings {
    throttling_burst_limit = var.chat_stream_throttling_burst_limit
    throttling_rate_limit  = var.chat_stream_throttling_rate_limit
  }
}

resource "aws_lambda_permission" "api_gateway_chat_stream" {
  count = local.chat_stream_count

  statement_id  = "AllowChatStreamInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.chat_stream[0].function_name
  qualifier     = aws_lambda_alias.chat_stream_live[0].name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.chat_stream[0].execution_arn}/*/POST/ai/chat/stream"
}
