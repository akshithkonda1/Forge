# Saved CloudWatch Logs Insights queries over the request log.
#
# The Lambda writes one JSON line per request (backend/infra/lambda/telemetry.py):
# request id, route template, status, latency, cold start, model tokens. Custom
# metrics bill per unique dimension value, so the metrics carry only the route
# *class*. The per-route view is these queries, run when someone is looking.
# Query definitions are free; a query bills for the bytes it scans, and the log
# group keeps 7 or 14 days.

locals {
  request_log_groups = concat(
    [aws_cloudwatch_log_group.backend_lambda.name],
    aws_cloudwatch_log_group.aria_lambda[*].name,
  )
}

resource "aws_cloudwatch_query_definition" "route_latency" {
  count = var.enable_log_queries ? 1 : 0

  name            = "${local.name_prefix}/routes/latency"
  log_group_names = local.request_log_groups

  query_string = <<-EOT
    fields route, LatencyMs
    | filter event = "request"
    | stats count(*) as requests,
            pct(LatencyMs, 50) as p50_ms,
            pct(LatencyMs, 95) as p95_ms,
            pct(LatencyMs, 99) as p99_ms,
            max(LatencyMs) as max_ms
      by route
    | sort p95_ms desc
  EOT
}

resource "aws_cloudwatch_query_definition" "route_errors" {
  count = var.enable_log_queries ? 1 : 0

  name            = "${local.name_prefix}/routes/errors"
  log_group_names = local.request_log_groups

  query_string = <<-EOT
    fields @timestamp, requestId, route, status, LatencyMs, user
    | filter event = "request" and status >= 400
    | stats count(*) as responses by route, status
    | sort responses desc
  EOT
}

resource "aws_cloudwatch_query_definition" "request_by_id" {
  count = var.enable_log_queries ? 1 : 0

  name            = "${local.name_prefix}/requests/by-id"
  log_group_names = local.request_log_groups

  # Replace REQUEST_ID with the x-request-id a client reported.
  query_string = <<-EOT
    fields @timestamp, @message
    | filter @message like "REQUEST_ID"
    | sort @timestamp asc
  EOT
}

resource "aws_cloudwatch_query_definition" "cold_starts" {
  count = var.enable_log_queries ? 1 : 0

  name            = "${local.name_prefix}/lambda/cold-starts"
  log_group_names = local.request_log_groups

  # Init Duration appears on the REPORT line of a cold start only.
  query_string = <<-EOT
    filter @type = "REPORT"
    | stats count(*) as invokes,
            sum(ispresent(@initDuration)) as cold_starts,
            pct(@initDuration, 50) as init_p50_ms,
            pct(@initDuration, 95) as init_p95_ms,
            pct(@duration, 95) as duration_p95_ms,
            max(@maxMemoryUsed / 1000 / 1000) as max_memory_mb
      by bin(1h)
  EOT
}

resource "aws_cloudwatch_query_definition" "model_tokens" {
  count = var.enable_log_queries ? 1 : 0

  name            = "${local.name_prefix}/aria/model-tokens"
  log_group_names = local.request_log_groups

  query_string = <<-EOT
    fields route, bedrockCalls, BedrockInputTokens, BedrockOutputTokens
    | filter event = "request" and ispresent(bedrockCalls)
    | stats sum(bedrockCalls) as model_calls,
            sum(BedrockInputTokens) as input_tokens,
            sum(BedrockOutputTokens) as output_tokens,
            count_distinct(user) as users
      by route, bin(1d)
  EOT
}
