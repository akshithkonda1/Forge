# Least-privilege role for .github/workflows/lambda-rollout.yml.
#
# That workflow shifts the live Lambda alias (or rolls it back). It must not
# assume forge-github-deploy: that role can apply the whole stack. Trust is
# the terraform-prod environment subject (the job's approval gate) AND the
# workflow file on main. A dispatch from any other ref does not match.
# The role cannot read Terraform state. Identity-provider secrets live there;
# the workflow reads non-secret names from /forge/rollout/* instead.
#
# This does not add a fourth OIDC subject. The three pinned subjects in
# github_oidc_allowed_subs stay as they are. The apply role's
# job_workflow_ref pin stays on terraform.yml only.

data "aws_iam_policy_document" "github_rollout_assume" {
  count = var.enable_github_oidc ? 1 : 0

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github[0].arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:environment:terraform-prod"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:job_workflow_ref"
      values   = ["${var.github_repository}/.github/workflows/lambda-rollout.yml@refs/heads/main"]
    }
  }
}

data "aws_iam_policy_document" "github_rollout" {
  count = var.enable_github_oidc ? 1 : 0

  statement {
    sid = "ReadRolloutNames"

    actions = ["ssm:GetParameter"]

    # The environment name is the only wildcard. These five names are not
    # secrets. Cognito and webhook secrets live under /forge-<env>/, not here.
    resources = [
      for name in [
        "backend_lambda_name",
        "backend_lambda_live_alias",
        "backend_lambda_published_version",
        "codedeploy_app_name",
        "codedeploy_deployment_group_name",
      ] :
      "arn:aws:ssm:${var.aws_region}:${local.account_id}:parameter/forge/rollout/*/${name}"
    ]
  }

  statement {
    sid = "ReadAndShiftLiveAlias"

    actions = [
      "lambda:GetAlias",
      "lambda:GetFunction",
      "lambda:GetFunctionConfiguration",
      "lambda:ListVersionsByFunction",
      "lambda:UpdateAlias",
    ]

    resources = [
      "arn:aws:lambda:${var.aws_region}:${local.account_id}:function:forge-*-api",
      "arn:aws:lambda:${var.aws_region}:${local.account_id}:function:forge-*-api:*",
    ]
  }

  statement {
    sid = "StartLambdaDeployment"

    actions = [
      "codedeploy:CreateDeployment",
      "codedeploy:GetApplication",
      "codedeploy:GetApplicationRevision",
      "codedeploy:GetDeploymentGroup",
      "codedeploy:RegisterApplicationRevision",
    ]

    resources = [
      "arn:aws:codedeploy:${var.aws_region}:${local.account_id}:application:forge-*",
      "arn:aws:codedeploy:${var.aws_region}:${local.account_id}:deploymentgroup:forge-*/*",
    ]
  }

  statement {
    sid = "ReadLambdaDeploymentConfig"

    actions = ["codedeploy:GetDeploymentConfig"]

    resources = [
      "arn:aws:codedeploy:${var.aws_region}:${local.account_id}:deploymentconfig:CodeDeployDefault.Lambda*",
    ]
  }

  statement {
    sid = "ReadDeploymentStatus"

    # GetDeployment is addressed by deployment id, which is not known until
    # CreateDeployment returns. The wildcard is the deployment id only.
    actions = ["codedeploy:GetDeployment"]

    resources = [
      "arn:aws:codedeploy:${var.aws_region}:${local.account_id}:deployment:*",
    ]
  }

  statement {
    sid     = "PassCodeDeployRole"
    actions = ["iam:PassRole"]

    resources = [
      "arn:aws:iam::${local.account_id}:role/forge-*-codedeploy",
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["codedeploy.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "github_rollout" {
  count = var.enable_github_oidc ? 1 : 0

  name               = "forge-github-rollout"
  assume_role_policy = data.aws_iam_policy_document.github_rollout_assume[0].json

  tags = local.common_tags
}

resource "aws_iam_role_policy" "github_rollout" {
  count = var.enable_github_oidc ? 1 : 0

  name   = "forge-github-rollout"
  role   = aws_iam_role.github_rollout[0].id
  policy = data.aws_iam_policy_document.github_rollout[0].json
}

output "github_rollout_role_arn" {
  description = "Lambda rollout role. Put this in the AWS_ROLLOUT_ROLE_ARN repository secret. Trusted only for lambda-rollout.yml on main in the terraform-prod environment. Null when enable_github_oidc is false."
  value       = try(aws_iam_role.github_rollout[0].arn, null)
}
