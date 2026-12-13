# How new Lambda code goes live.
#
# The function publishes a numbered version on every change (main.tf) and API
# Gateway invokes the "live" alias, never $LATEST. Two modes:
#
#   enable_staged_deploys = false (default)
#     `terraform apply` points the alias at the new version at once, as it
#     always has. Rolling back is one command, with no rebuild:
#       aws lambda update-alias --function-name <fn> --name live \
#         --function-version <previous>
#
#   enable_staged_deploys = true
#     Terraform publishes the version but leaves the alias alone. CodeDeploy
#     moves traffic to it in steps (10% for five minutes, then the rest, by
#     default) and moves it back by itself if the Lambda-errors or API-5xx
#     alarm fires meanwhile. Start a rollout after apply with:
#       python3 backend/tools/deploy_lambda.py --from-terraform backend/infra
#
# CodeDeploy has no charge for Lambda deployments, and nothing here is
# provisioned or always-on.

resource "aws_lambda_alias" "live" {
  count = var.enable_staged_deploys ? 0 : 1

  name             = "live"
  description      = "The version API Gateway invokes. Follows the latest published version on apply."
  function_name    = aws_lambda_function.backend.function_name
  function_version = aws_lambda_function.backend.version
}

resource "aws_lambda_alias" "live_staged" {
  count = var.enable_staged_deploys ? 1 : 0

  name             = "live"
  description      = "The version API Gateway invokes. Moved by CodeDeploy, not by terraform apply."
  function_name    = aws_lambda_function.backend.function_name
  function_version = aws_lambda_function.backend.version

  lifecycle {
    # Set once at creation. After that CodeDeploy owns which version (and what
    # share of traffic) the alias points at; an apply must not snap it back.
    ignore_changes = [function_version, routing_config]
  }
}

locals {
  backend_live_alias = one(concat(aws_lambda_alias.live[*], aws_lambda_alias.live_staged[*]))

  # Alarms that stop a rollout and send traffic back to the previous version.
  staged_deploy_alarm_names = var.enable_staged_deploys && var.enable_alarms ? [
    aws_cloudwatch_metric_alarm.standard["lambda_errors"].alarm_name,
    aws_cloudwatch_metric_alarm.standard["apigw_5xx"].alarm_name,
  ] : []

  # Non-secret names for .github/workflows/lambda-rollout.yml. Not under
  # /${name_prefix}/, where Cognito and webhook secrets live, so the rollout
  # role can read this prefix and no other parameter. SSM rejects an empty
  # string; "none" means the value is unset.
  rollout_parameter_prefix = "/forge/rollout/${var.environment}"
  rollout_parameters = {
    backend_lambda_name              = aws_lambda_function.backend.function_name
    backend_lambda_live_alias        = local.backend_live_alias.name
    backend_lambda_published_version = aws_lambda_function.backend.version
    codedeploy_app_name              = var.enable_staged_deploys ? aws_codedeploy_app.backend[0].name : "none"
    codedeploy_deployment_group_name = var.enable_staged_deploys ? aws_codedeploy_deployment_group.backend[0].deployment_group_name : "none"
  }
}

# Standard String, not SecureString: these are function and deployment names.
# The rollout workflow reads them instead of Terraform state, which holds
# identity-provider secrets.
resource "aws_ssm_parameter" "rollout" {
  for_each = local.rollout_parameters

  name        = "${local.rollout_parameter_prefix}/${each.key}"
  description = "Non-secret Lambda rollout target (${each.key}). The GitHub rollout role may read /forge/rollout/* and no other parameter."
  type        = "String"
  tier        = "Standard"
  value       = each.value

  tags = local.common_tags
}

data "aws_iam_policy_document" "codedeploy_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["codedeploy.amazonaws.com"]
    }
  }
}

# What CodeDeploy needs to shift one alias and read the two alarms. Scoped to
# this function rather than the account-wide AWSCodeDeployRoleForLambda.
data "aws_iam_policy_document" "codedeploy_lambda" {
  count = var.enable_staged_deploys ? 1 : 0

  statement {
    sid = "ShiftLiveAlias"

    actions = [
      "lambda:GetAlias",
      "lambda:GetFunction",
      "lambda:GetFunctionConfiguration",
      "lambda:UpdateAlias",
    ]

    resources = [
      aws_lambda_function.backend.arn,
      "${aws_lambda_function.backend.arn}:*",
    ]
  }

  statement {
    sid = "ReadRollbackAlarms"

    # DescribeAlarms has no resource-level ARN. AWS requires "*". The action
    # is read-only; scoping it would make CodeDeploy's alarm rollback fail.
    actions   = ["cloudwatch:DescribeAlarms"]
    resources = ["*"]
  }
}

resource "aws_iam_role" "codedeploy" {
  count = var.enable_staged_deploys ? 1 : 0

  name               = "${local.name_prefix}-codedeploy"
  assume_role_policy = data.aws_iam_policy_document.codedeploy_assume_role.json

  tags = local.common_tags
}

resource "aws_iam_role_policy" "codedeploy" {
  count = var.enable_staged_deploys ? 1 : 0

  name   = "${local.name_prefix}-codedeploy"
  role   = aws_iam_role.codedeploy[0].id
  policy = data.aws_iam_policy_document.codedeploy_lambda[0].json
}

resource "aws_codedeploy_app" "backend" {
  count = var.enable_staged_deploys ? 1 : 0

  name             = "${local.name_prefix}-api"
  compute_platform = "Lambda"

  tags = local.common_tags
}

resource "aws_codedeploy_deployment_group" "backend" {
  count = var.enable_staged_deploys ? 1 : 0

  app_name               = aws_codedeploy_app.backend[0].name
  deployment_group_name  = "${local.name_prefix}-api-live"
  service_role_arn       = aws_iam_role.codedeploy[0].arn
  deployment_config_name = var.staged_deploy_config_name

  deployment_style {
    deployment_option = "WITH_TRAFFIC_CONTROL"
    deployment_type   = "BLUE_GREEN"
  }

  auto_rollback_configuration {
    enabled = true
    events  = ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"]
  }

  alarm_configuration {
    enabled = length(local.staged_deploy_alarm_names) > 0
    alarms  = local.staged_deploy_alarm_names
  }

  tags = local.common_tags

  depends_on = [aws_iam_role_policy.codedeploy]
}
