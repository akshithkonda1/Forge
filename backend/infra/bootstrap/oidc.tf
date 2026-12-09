# GitHub Actions OIDC for akshithkonda1/Forge.
#
# Three roles, one subject each. No wildcard repo, org, or ref.
#
#   forge-github-deploy      environment:terraform-prod   apply
#                            job_workflow_ref terraform.yml@refs/heads/main
#   forge-github-plan        pull_request                 read-only plan
#   forge-github-model-ids   ref:refs/heads/main          Bedrock catalog list
#                            job_workflow_ref model-ids.yml@refs/heads/main
#
# The apply job in .github/workflows/terraform.yml sets environment
# terraform-prod, so its token sub is the environment claim, not
# ref:refs/heads/main. That ref is the model-ids schedule and a main
# workflow_dispatch. Plan jobs in terraform.yml do not assume a role
# (local backend, no AWS). The plan role exists so a later live plan
# cannot reuse the apply role. Do not point a pull_request job at it
# until the state-file secret read is accepted.
#
# Sibling resource names come from backend/infra locals.name_prefix
# ("forge-${environment}"). IAM, Lambda, DynamoDB, S3, Logs, SNS, SSM,
# Budgets, and CloudTrail are scoped to those names. API Gateway and
# Cognito IDs are not in the name, so those statements are region-scoped
# and tag-scoped where the provider sends Application=forge.
#
# There is no DynamoDB lock table. backend/infra/backend.tf uses S3
# use_lockfile, so the lock is an object under backend/*.
#
# If the account already has token.actions.githubusercontent.com, import
# aws_iam_openid_connect_provider.github before the first apply.

locals {
  # Project slug is the sibling default (variables.tf project_name = "forge").
  # The "*" is the environment segment only (dev, prod, …), not another app.
  github_forge_role_arns = [
    "arn:aws:iam::${local.account_id}:role/forge-*-backend-lambda",
    "arn:aws:iam::${local.account_id}:role/forge-*-identity-authenticated",
    "arn:aws:iam::${local.account_id}:role/forge-*-budgets-action",
    "arn:aws:iam::${local.account_id}:role/forge-*-open-wearables",
    "arn:aws:iam::${local.account_id}:role/forge-*-scout",
  ]
  github_ec2_role_arns = [
    "arn:aws:iam::${local.account_id}:role/forge-*-open-wearables",
    "arn:aws:iam::${local.account_id}:role/forge-*-scout",
  ]
  github_instance_profile_arns = [
    "arn:aws:iam::${local.account_id}:instance-profile/forge-*-open-wearables",
    "arn:aws:iam::${local.account_id}:instance-profile/forge-*-scout",
  ]
  github_deny_bedrock_policy_arn = "arn:aws:iam::${local.account_id}:policy/forge-*-deny-bedrock"
  github_uploads_bucket_arn      = "arn:aws:s3:::forge-*-${local.account_id}-${var.aws_region}-uploads"
  github_cloudtrail_bucket_arn   = "arn:aws:s3:::forge-*-${local.account_id}-${var.aws_region}-cloudtrail"
  github_lambda_function_arns = [
    "arn:aws:lambda:${var.aws_region}:${local.account_id}:function:forge-*-api",
    "arn:aws:lambda:${var.aws_region}:${local.account_id}:function:forge-*-api:*",
  ]
  github_log_group_arns = [
    "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:/aws/lambda/forge-*-api",
    "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:/aws/lambda/forge-*-api:*",
    "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:/aws/apigateway/forge-*-http-api",
    "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:/aws/apigateway/forge-*-http-api:*",
  ]
  github_ssm_parameter_arn = "arn:aws:ssm:${var.aws_region}:${local.account_id}:parameter/forge-*"
  github_ssm_ami_parameter_arns = [
    "arn:aws:ssm:${var.aws_region}::parameter/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64",
  ]
  github_apigateway_arns = [
    "arn:aws:apigateway:${var.aws_region}::/apis",
    "arn:aws:apigateway:${var.aws_region}::/apis/*",
    "arn:aws:apigateway:${var.aws_region}::/apis/*/*",
    "arn:aws:apigateway:${var.aws_region}::/apis/*/*/*",
    "arn:aws:apigateway:${var.aws_region}::/tags/*",
  ]
  github_kms_key_arn = "arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"
  github_aws_managed_key_aliases = [
    "alias/aws/s3",
    "alias/aws/sns",
    "alias/aws/ssm",
  ]
}

resource "aws_iam_openid_connect_provider" "github" {
  count = var.enable_github_oidc ? 1 : 0

  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]

  tags = local.common_tags
}

data "aws_iam_policy_document" "github_deploy_assume" {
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

    # Apply job only. Not ref:refs/heads/main and not pull_request.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [local.github_oidc_apply_sub]
    }

    # Environment subjects omit the branch. Pin the workflow file on main
    # so a dispatch from any other ref cannot assume this role.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:job_workflow_ref"
      values   = ["${var.github_repository}/.github/workflows/terraform.yml@refs/heads/main"]
    }
  }
}

data "aws_iam_policy_document" "github_plan_assume" {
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
      values   = [local.github_oidc_plan_sub]
    }
  }
}

data "aws_iam_policy_document" "github_model_ids_assume" {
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
      values   = [local.github_oidc_model_ids_sub]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:job_workflow_ref"
      values   = ["${var.github_repository}/.github/workflows/model-ids.yml@refs/heads/main"]
    }
  }
}

data "aws_iam_policy_document" "github_deploy" {
  count = var.enable_github_oidc ? 1 : 0

  statement {
    sid = "TerraformState"

    actions = [
      "s3:DeleteObject",
      "s3:GetBucketLocation",
      "s3:GetBucketVersioning",
      "s3:GetEncryptionConfiguration",
      "s3:GetObject",
      "s3:ListBucket",
      "s3:PutObject",
    ]

    resources = [
      aws_s3_bucket.tf_state.arn,
      "${aws_s3_bucket.tf_state.arn}/backend/*",
    ]
  }

  # Decrypt/Encrypt go through S3. DescribeKey is a direct KMS call and
  # does not send kms:ViaService, so it is a separate statement.
  statement {
    sid = "StateKeyViaS3"

    actions = [
      "kms:Decrypt",
      "kms:Encrypt",
      "kms:GenerateDataKey",
    ]

    resources = [local.github_kms_key_arn]

    condition {
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = ["alias/aws/s3"]
    }

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${var.aws_region}.amazonaws.com"]
    }
  }

  statement {
    sid = "DescribeAwsManagedKeys"

    actions   = ["kms:DescribeKey"]
    resources = [local.github_kms_key_arn]

    condition {
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = local.github_aws_managed_key_aliases
    }
  }

  # iam:PassRole is one statement per service. A role can only be passed to
  # the service that actually assumes it (see the sibling assume-role policies).
  statement {
    sid     = "PassRoleToLambda"
    actions = ["iam:PassRole"]
    resources = [
      "arn:aws:iam::${local.account_id}:role/forge-*-backend-lambda",
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }

  statement {
    sid       = "PassRoleToEc2"
    actions   = ["iam:PassRole"]
    resources = local.github_ec2_role_arns

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }

  statement {
    sid     = "PassRoleToBudgets"
    actions = ["iam:PassRole"]
    resources = [
      "arn:aws:iam::${local.account_id}:role/forge-*-budgets-action",
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["budgets.amazonaws.com"]
    }
  }

  statement {
    sid     = "PassRoleToCognitoIdentity"
    actions = ["iam:PassRole"]
    resources = [
      "arn:aws:iam::${local.account_id}:role/forge-*-identity-authenticated",
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["cognito-identity.amazonaws.com"]
    }
  }

  statement {
    sid = "ManageForgeRoles"

    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:DeleteRolePolicy",
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListInstanceProfilesForRole",
      "iam:ListRolePolicies",
      "iam:ListRoleTags",
      "iam:PutRolePolicy",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy",
    ]

    # Does not match forge-github-deploy, forge-github-plan, or
    # forge-github-model-ids. This role cannot rewrite its own trust or policy.
    resources = local.github_forge_role_arns
  }

  statement {
    sid = "AttachSsmCoreToInstanceRoles"

    actions = [
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
    ]

    resources = local.github_ec2_role_arns

    condition {
      test     = "ArnEquals"
      variable = "iam:PolicyARN"
      values   = ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"]
    }
  }

  statement {
    sid = "ListAttachedInstanceRolePolicies"

    actions = [
      "iam:ListAttachedRolePolicies",
    ]

    resources = local.github_ec2_role_arns
  }

  statement {
    sid = "ManageInstanceProfiles"

    actions = [
      "iam:AddRoleToInstanceProfile",
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:GetInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:TagInstanceProfile",
      "iam:UntagInstanceProfile",
    ]

    resources = local.github_instance_profile_arns
  }

  statement {
    sid = "ManageDenyBedrockPolicy"

    actions = [
      "iam:CreatePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicy",
      "iam:DeletePolicyVersion",
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:ListPolicyTags",
      "iam:ListPolicyVersions",
      "iam:TagPolicy",
      "iam:UntagPolicy",
    ]

    resources = [local.github_deny_bedrock_policy_arn]
  }
}

data "aws_iam_policy_document" "github_deploy_stack" {
  count = var.enable_github_oidc ? 1 : 0

  statement {
    sid = "ForgeStackBuckets"

    actions = [
      "s3:CreateBucket",
      "s3:DeleteBucket",
      "s3:DeleteBucketPolicy",
      "s3:GetAccelerateConfiguration",
      "s3:GetBucketAcl",
      "s3:GetBucketCors",
      "s3:GetBucketLocation",
      "s3:GetBucketLogging",
      "s3:GetBucketObjectLockConfiguration",
      "s3:GetBucketOwnershipControls",
      "s3:GetBucketPolicy",
      "s3:GetBucketPolicyStatus",
      "s3:GetBucketPublicAccessBlock",
      "s3:GetBucketRequestPayment",
      "s3:GetBucketTagging",
      "s3:GetBucketVersioning",
      "s3:GetEncryptionConfiguration",
      "s3:GetLifecycleConfiguration",
      "s3:GetReplicationConfiguration",
      "s3:ListBucket",
      "s3:PutBucketCors",
      "s3:PutBucketOwnershipControls",
      "s3:PutBucketPolicy",
      "s3:PutBucketPublicAccessBlock",
      "s3:PutBucketTagging",
      "s3:PutBucketVersioning",
      "s3:PutEncryptionConfiguration",
      "s3:PutLifecycleConfiguration",
    ]

    resources = [
      local.github_uploads_bucket_arn,
      local.github_cloudtrail_bucket_arn,
    ]
  }

  statement {
    sid = "ScoutBundleObject"

    actions = [
      "s3:AbortMultipartUpload",
      "s3:DeleteObject",
      "s3:GetObject",
      "s3:GetObjectTagging",
      "s3:ListMultipartUploadParts",
      "s3:PutObject",
      "s3:PutObjectTagging",
    ]

    resources = ["${local.github_uploads_bucket_arn}/scout/*"]
  }

  statement {
    sid = "LambdaFunction"

    actions = [
      "lambda:AddPermission",
      "lambda:CreateFunction",
      "lambda:DeleteFunction",
      "lambda:GetFunction",
      "lambda:GetFunctionCodeSigningConfig",
      "lambda:GetFunctionConfiguration",
      "lambda:GetPolicy",
      "lambda:ListTags",
      "lambda:ListVersionsByFunction",
      "lambda:RemovePermission",
      "lambda:TagResource",
      "lambda:UntagResource",
      "lambda:UpdateFunctionCode",
      "lambda:UpdateFunctionConfiguration",
    ]

    resources = local.github_lambda_function_arns
  }

  statement {
    sid = "HttpApi"

    actions = [
      "apigateway:DELETE",
      "apigateway:GET",
      "apigateway:PATCH",
      "apigateway:POST",
      "apigateway:PUT",
      "apigateway:TagResource",
      "apigateway:UntagResource",
    ]

    resources = local.github_apigateway_arns
  }

  statement {
    sid = "AppDataTable"

    actions = [
      "dynamodb:CreateTable",
      "dynamodb:DeleteTable",
      "dynamodb:DescribeContinuousBackups",
      "dynamodb:DescribeTable",
      "dynamodb:DescribeTimeToLive",
      "dynamodb:ListTagsOfResource",
      "dynamodb:TagResource",
      "dynamodb:UntagResource",
      "dynamodb:UpdateContinuousBackups",
      "dynamodb:UpdateTable",
      "dynamodb:UpdateTimeToLive",
    ]

    resources = [
      "arn:aws:dynamodb:${var.aws_region}:${local.account_id}:table/forge-*-app-data",
    ]
  }

  statement {
    sid = "CognitoUserPools"

    actions = [
      "cognito-idp:CreateIdentityProvider",
      "cognito-idp:CreateUserPoolClient",
      "cognito-idp:CreateUserPoolDomain",
      "cognito-idp:DeleteIdentityProvider",
      "cognito-idp:DeleteUserPool",
      "cognito-idp:DeleteUserPoolClient",
      "cognito-idp:DeleteUserPoolDomain",
      "cognito-idp:TagResource",
      "cognito-idp:UntagResource",
      "cognito-idp:UpdateIdentityProvider",
      "cognito-idp:UpdateUserPool",
      "cognito-idp:UpdateUserPoolClient",
    ]

    resources = [
      "arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  # Reads stay on the pool ARN in this region. Describe* does not reliably
  # populate aws:ResourceTag, and pool ids are not the Forge name.
  statement {
    sid = "ReadCognitoUserPools"

    actions = [
      "cognito-idp:DescribeIdentityProvider",
      "cognito-idp:DescribeUserPool",
      "cognito-idp:DescribeUserPoolClient",
      "cognito-idp:DescribeUserPoolDomain",
      "cognito-idp:GetIdentityProviderByIdentifier",
      "cognito-idp:ListIdentityProviders",
      "cognito-idp:ListTagsForResource",
      "cognito-idp:ListUserPoolClients",
    ]

    resources = [
      "arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*",
    ]
  }

  # Create does not have a resource tag yet. RequestTag is the matching pin.
  statement {
    sid = "CognitoUserPoolCreate"

    actions = [
      "cognito-idp:CreateUserPool",
      "cognito-idp:TagResource",
    ]

    resources = [
      "arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Application"
      values   = ["forge"]
    }
  }

  statement {
    sid = "CognitoIdentityPools"

    actions = [
      "cognito-identity:DeleteIdentityPool",
      "cognito-identity:SetIdentityPoolRoles",
      "cognito-identity:TagResource",
      "cognito-identity:UntagResource",
      "cognito-identity:UpdateIdentityPool",
    ]

    resources = [
      "arn:aws:cognito-identity:${var.aws_region}:${local.account_id}:identitypool/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  statement {
    sid = "ReadCognitoIdentityPools"

    actions = [
      "cognito-identity:DescribeIdentityPool",
      "cognito-identity:GetIdentityPoolRoles",
      "cognito-identity:ListTagsForResource",
    ]

    resources = [
      "arn:aws:cognito-identity:${var.aws_region}:${local.account_id}:identitypool/*",
    ]
  }

  statement {
    sid = "CognitoIdentityPoolCreate"

    actions = [
      "cognito-identity:CreateIdentityPool",
      "cognito-identity:TagResource",
    ]

    resources = [
      "arn:aws:cognito-identity:${var.aws_region}:${local.account_id}:identitypool/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Application"
      values   = ["forge"]
    }
  }

  statement {
    sid = "LogGroups"

    actions = [
      "logs:CreateLogGroup",
      "logs:DeleteLogGroup",
      "logs:DeleteMetricFilter",
      "logs:DeleteRetentionPolicy",
      "logs:DescribeLogGroups",
      "logs:DescribeMetricFilters",
      "logs:ListTagsForResource",
      "logs:ListTagsLogGroup",
      "logs:PutMetricFilter",
      "logs:PutRetentionPolicy",
      "logs:TagLogGroup",
      "logs:TagResource",
      "logs:UntagLogGroup",
      "logs:UntagResource",
    ]

    resources = local.github_log_group_arns
  }

  # PutResourcePolicy has no resource type. Region-locked, and only the
  # account-level log resource policy the HTTP API access logs need.
  statement {
    sid = "ApiAccessLogResourcePolicy"

    actions = [
      "logs:DeleteResourcePolicy",
      "logs:DescribeResourcePolicies",
      "logs:PutResourcePolicy",
    ]

    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
    }
  }

  statement {
    sid = "OpsAlarms"

    actions = [
      "cloudwatch:DeleteAlarms",
      "cloudwatch:DescribeAlarms",
      "cloudwatch:ListTagsForResource",
      "cloudwatch:PutMetricAlarm",
      "cloudwatch:TagResource",
      "cloudwatch:UntagResource",
    ]

    resources = [
      "arn:aws:cloudwatch:${var.aws_region}:${local.account_id}:alarm:forge-*",
    ]
  }

  statement {
    sid = "CostDashboard"

    actions = [
      "cloudwatch:DeleteDashboards",
      "cloudwatch:GetDashboard",
      "cloudwatch:PutDashboard",
    ]

    resources = [
      "arn:aws:cloudwatch::${local.account_id}:dashboard/forge-*-cost-usage",
    ]
  }

  statement {
    sid = "OpsAlarmsTopic"

    actions = [
      "sns:CreateTopic",
      "sns:DeleteTopic",
      "sns:GetSubscriptionAttributes",
      "sns:GetTopicAttributes",
      "sns:ListSubscriptionsByTopic",
      "sns:ListTagsForResource",
      "sns:SetTopicAttributes",
      "sns:Subscribe",
      "sns:TagResource",
      "sns:Unsubscribe",
      "sns:UntagResource",
    ]

    resources = [
      "arn:aws:sns:${var.aws_region}:${local.account_id}:forge-*-ops-alarms",
      "arn:aws:sns:${var.aws_region}:${local.account_id}:forge-*-ops-alarms:*",
    ]
  }

  statement {
    sid = "StackParameters"

    actions = [
      "ssm:AddTagsToResource",
      "ssm:DeleteParameter",
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:ListTagsForResource",
      "ssm:PutParameter",
      "ssm:RemoveTagsFromResource",
    ]

    resources = [local.github_ssm_parameter_arn]
  }

  statement {
    sid = "ReadAmazonLinuxAmi"

    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
    ]

    resources = local.github_ssm_ami_parameter_arns
  }

  statement {
    sid = "SsmAndSnsManagedKeys"

    actions = [
      "kms:Decrypt",
      "kms:Encrypt",
      "kms:GenerateDataKey",
    ]

    resources = [local.github_kms_key_arn]

    condition {
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = ["alias/aws/ssm", "alias/aws/sns"]
    }

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values = [
        "ssm.${var.aws_region}.amazonaws.com",
        "sns.${var.aws_region}.amazonaws.com",
      ]
    }
  }

  statement {
    sid = "UploadsKeyAdmin"

    actions = [
      "kms:DescribeKey",
      "kms:DisableKey",
      "kms:EnableKey",
      "kms:EnableKeyRotation",
      "kms:GetKeyPolicy",
      "kms:GetKeyRotationStatus",
      "kms:ListResourceTags",
      "kms:PutKeyPolicy",
      "kms:ScheduleKeyDeletion",
      "kms:TagResource",
      "kms:UntagResource",
      "kms:UpdateKeyDescription",
    ]

    resources = [local.github_kms_key_arn]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  # CreateKey has no key id yet. Tag pin matches common_tags.Application.
  statement {
    sid = "UploadsKeyCreate"

    actions   = ["kms:CreateKey", "kms:TagResource"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Application"
      values   = ["forge"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
    }
  }

  statement {
    sid = "SpendGuardBudget"

    actions = [
      "budgets:CreateBudgetAction",
      "budgets:DeleteBudgetAction",
      "budgets:DescribeBudgetAction",
      "budgets:DescribeBudgetActionsForBudget",
      "budgets:ListTagsForResource",
      "budgets:ModifyBudget",
      "budgets:TagResource",
      "budgets:UntagResource",
      "budgets:UpdateBudgetAction",
      "budgets:ViewBudget",
    ]

    resources = [
      "arn:aws:budgets::${local.account_id}:budget/forge-*-monthly-spend-guard",
      "arn:aws:budgets::${local.account_id}:budget/forge-*-monthly-spend-guard/action/*",
    ]
  }

  statement {
    sid = "ManagementTrail"

    actions = [
      "cloudtrail:AddTags",
      "cloudtrail:CreateTrail",
      "cloudtrail:DeleteTrail",
      "cloudtrail:GetEventSelectors",
      "cloudtrail:GetTrail",
      "cloudtrail:GetTrailStatus",
      "cloudtrail:ListTags",
      "cloudtrail:PutEventSelectors",
      "cloudtrail:RemoveTags",
      "cloudtrail:StartLogging",
      "cloudtrail:StopLogging",
      "cloudtrail:UpdateTrail",
    ]

    resources = [
      "arn:aws:cloudtrail:${var.aws_region}:${local.account_id}:trail/forge-*-management",
    ]
  }

  statement {
    sid = "DescribeTrailsInRegion"

    actions   = ["cloudtrail:DescribeTrails"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
    }
  }
}

data "aws_iam_policy_document" "github_deploy_ec2" {
  count = var.enable_github_oidc ? 1 : 0

  statement {
    sid = "Ec2DescribeInRegion"

    actions   = ["ec2:Describe*"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
    }
  }

  statement {
    sid = "Ec2SecurityGroups"

    actions = [
      "ec2:AuthorizeSecurityGroupEgress",
      "ec2:AuthorizeSecurityGroupIngress",
      "ec2:CreateTags",
      "ec2:DeleteSecurityGroup",
      "ec2:DeleteTags",
      "ec2:RevokeSecurityGroupEgress",
      "ec2:RevokeSecurityGroupIngress",
    ]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:security-group/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  # The new group is tag-pinned. The VPC is only a parent reference
  # (default VPC, not tagged Application=forge), so it cannot share that
  # condition — a missing RequestTag on the VPC would deny the whole call.
  statement {
    sid = "Ec2SecurityGroupCreate"

    actions = [
      "ec2:CreateSecurityGroup",
      "ec2:CreateTags",
    ]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:security-group/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Application"
      values   = ["forge"]
    }
  }

  statement {
    sid = "Ec2SecurityGroupCreateInVpc"

    actions = ["ec2:CreateSecurityGroup"]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:vpc/*",
    ]
  }

  statement {
    sid = "Ec2RunTaggedInstances"

    actions = [
      "ec2:CreateTags",
      "ec2:RunInstances",
    ]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:instance/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Application"
      values   = ["forge"]
    }
  }

  # Volumes and ENIs are created in the same RunInstances call. Requiring
  # RequestTag on them fails when the provider only tags the instance.
  statement {
    sid     = "Ec2RunInstanceStorage"
    actions = ["ec2:RunInstances"]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:network-interface/*",
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:volume/*",
    ]
  }

  # ec2:Owner is set on AMIs, not on subnets or security groups.
  statement {
    sid     = "Ec2RunAmazonImages"
    actions = ["ec2:RunInstances"]

    resources = [
      "arn:aws:ec2:${var.aws_region}::image/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "ec2:Owner"
      values   = ["amazon"]
    }
  }

  statement {
    sid     = "Ec2RunForgeSecurityGroups"
    actions = ["ec2:RunInstances"]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:security-group/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  # Default-VPC subnets are not tagged Application=forge.
  statement {
    sid     = "Ec2RunSubnets"
    actions = ["ec2:RunInstances"]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:subnet/*",
    ]
  }

  statement {
    sid = "Ec2InstanceLifecycle"

    actions = [
      "ec2:DeleteTags",
      "ec2:ModifyInstanceAttribute",
      "ec2:ModifyInstanceMetadataOptions",
      "ec2:TerminateInstances",
    ]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:instance/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  statement {
    sid = "Ec2Addresses"

    actions = [
      "ec2:AssociateAddress",
      "ec2:DisassociateAddress",
      "ec2:ReleaseAddress",
    ]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:elastic-ip/*",
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:instance/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  statement {
    sid = "Ec2AddressAllocate"

    actions = [
      "ec2:AllocateAddress",
      "ec2:CreateTags",
    ]

    resources = [
      "arn:aws:ec2:${var.aws_region}:${local.account_id}:elastic-ip/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Application"
      values   = ["forge"]
    }
  }
}

data "aws_iam_policy_document" "github_plan" {
  count = var.enable_github_oidc ? 1 : 0

  statement {
    sid = "ReadTerraformState"

    actions = [
      "s3:GetBucketLocation",
      "s3:GetBucketVersioning",
      "s3:GetEncryptionConfiguration",
      "s3:GetObject",
      "s3:ListBucket",
    ]

    resources = [
      aws_s3_bucket.tf_state.arn,
      "${aws_s3_bucket.tf_state.arn}/backend/*",
    ]
  }

  statement {
    sid = "DecryptStateViaS3"

    actions = ["kms:Decrypt"]

    resources = [local.github_kms_key_arn]

    condition {
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = ["alias/aws/s3"]
    }

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${var.aws_region}.amazonaws.com"]
    }
  }

  statement {
    sid = "DescribeAwsManagedKeys"

    actions   = ["kms:DescribeKey"]
    resources = [local.github_kms_key_arn]

    condition {
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = local.github_aws_managed_key_aliases
    }
  }

  statement {
    sid = "ReadStackBuckets"

    actions = [
      "s3:GetAccelerateConfiguration",
      "s3:GetBucketAcl",
      "s3:GetBucketCors",
      "s3:GetBucketLocation",
      "s3:GetBucketLogging",
      "s3:GetBucketObjectLockConfiguration",
      "s3:GetBucketOwnershipControls",
      "s3:GetBucketPolicy",
      "s3:GetBucketPolicyStatus",
      "s3:GetBucketPublicAccessBlock",
      "s3:GetBucketRequestPayment",
      "s3:GetBucketTagging",
      "s3:GetBucketVersioning",
      "s3:GetEncryptionConfiguration",
      "s3:GetLifecycleConfiguration",
      "s3:GetReplicationConfiguration",
      "s3:ListBucket",
    ]

    resources = [
      local.github_uploads_bucket_arn,
      local.github_cloudtrail_bucket_arn,
    ]
  }

  statement {
    sid       = "ReadScoutBundle"
    actions   = ["s3:GetObject", "s3:GetObjectTagging"]
    resources = ["${local.github_uploads_bucket_arn}/scout/*"]
  }

  statement {
    sid = "ReadForgeRoles"

    actions = [
      "iam:GetInstanceProfile",
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
      "iam:ListPolicyTags",
      "iam:ListPolicyVersions",
      "iam:ListRolePolicies",
      "iam:ListRoleTags",
    ]

    resources = concat(
      local.github_forge_role_arns,
      local.github_instance_profile_arns,
      [local.github_deny_bedrock_policy_arn],
    )
  }

  statement {
    sid = "ReadLambda"

    actions = [
      "lambda:GetFunction",
      "lambda:GetFunctionCodeSigningConfig",
      "lambda:GetFunctionConfiguration",
      "lambda:GetPolicy",
      "lambda:ListTags",
      "lambda:ListVersionsByFunction",
    ]

    resources = local.github_lambda_function_arns
  }

  statement {
    sid       = "ReadHttpApi"
    actions   = ["apigateway:GET"]
    resources = local.github_apigateway_arns
  }

  statement {
    sid = "ReadAppDataTable"

    actions = [
      "dynamodb:DescribeContinuousBackups",
      "dynamodb:DescribeTable",
      "dynamodb:DescribeTimeToLive",
      "dynamodb:ListTagsOfResource",
    ]

    resources = [
      "arn:aws:dynamodb:${var.aws_region}:${local.account_id}:table/forge-*-app-data",
    ]
  }

  statement {
    sid = "ReadCognito"

    actions = [
      "cognito-idp:DescribeIdentityProvider",
      "cognito-idp:DescribeUserPool",
      "cognito-idp:DescribeUserPoolClient",
      "cognito-idp:DescribeUserPoolDomain",
      "cognito-idp:GetIdentityProviderByIdentifier",
      "cognito-idp:ListIdentityProviders",
      "cognito-idp:ListTagsForResource",
      "cognito-idp:ListUserPoolClients",
      "cognito-identity:DescribeIdentityPool",
      "cognito-identity:GetIdentityPoolRoles",
      "cognito-identity:ListTagsForResource",
    ]

    resources = [
      "arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*",
      "arn:aws:cognito-identity:${var.aws_region}:${local.account_id}:identitypool/*",
    ]
  }

  statement {
    sid = "ReadLogGroups"

    actions = [
      "logs:DescribeLogGroups",
      "logs:DescribeMetricFilters",
      "logs:ListTagsForResource",
      "logs:ListTagsLogGroup",
    ]

    resources = local.github_log_group_arns
  }

  statement {
    sid = "ReadOpsAlarms"

    actions = [
      "cloudwatch:DescribeAlarms",
      "cloudwatch:ListTagsForResource",
    ]

    resources = [
      "arn:aws:cloudwatch:${var.aws_region}:${local.account_id}:alarm:forge-*",
    ]
  }

  statement {
    sid       = "ReadCostDashboard"
    actions   = ["cloudwatch:GetDashboard"]
    resources = ["arn:aws:cloudwatch::${local.account_id}:dashboard/forge-*-cost-usage"]
  }

  statement {
    sid = "ReadOpsTopic"

    actions = [
      "sns:GetSubscriptionAttributes",
      "sns:GetTopicAttributes",
      "sns:ListSubscriptionsByTopic",
      "sns:ListTagsForResource",
    ]

    resources = [
      "arn:aws:sns:${var.aws_region}:${local.account_id}:forge-*-ops-alarms",
      "arn:aws:sns:${var.aws_region}:${local.account_id}:forge-*-ops-alarms:*",
    ]
  }

  # Reads Apple/Google IdP SecureStrings and other stack parameters.
  # That is required for a refresh plan and is why this role stays unwired.
  statement {
    sid = "ReadStackParameters"

    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:ListTagsForResource",
    ]

    resources = [local.github_ssm_parameter_arn]
  }

  statement {
    sid       = "ReadAmazonLinuxAmi"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = local.github_ssm_ami_parameter_arns
  }

  statement {
    sid = "DecryptParametersViaSsm"

    actions = ["kms:Decrypt"]

    resources = [local.github_kms_key_arn]

    condition {
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = ["alias/aws/ssm"]
    }

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${var.aws_region}.amazonaws.com"]
    }
  }

  statement {
    sid = "ReadUploadsKey"

    actions = [
      "kms:DescribeKey",
      "kms:GetKeyPolicy",
      "kms:GetKeyRotationStatus",
      "kms:ListResourceTags",
    ]

    resources = [local.github_kms_key_arn]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Application"
      values   = ["forge"]
    }
  }

  statement {
    sid = "ReadSpendGuard"

    actions = [
      "budgets:DescribeBudgetAction",
      "budgets:DescribeBudgetActionsForBudget",
      "budgets:ListTagsForResource",
      "budgets:ViewBudget",
    ]

    resources = [
      "arn:aws:budgets::${local.account_id}:budget/forge-*-monthly-spend-guard",
      "arn:aws:budgets::${local.account_id}:budget/forge-*-monthly-spend-guard/action/*",
    ]
  }

  statement {
    sid = "ReadManagementTrail"

    actions = [
      "cloudtrail:DescribeTrails",
      "cloudtrail:GetEventSelectors",
      "cloudtrail:GetTrail",
      "cloudtrail:GetTrailStatus",
      "cloudtrail:ListTags",
    ]

    resources = [
      "arn:aws:cloudtrail:${var.aws_region}:${local.account_id}:trail/forge-*-management",
    ]
  }

  statement {
    sid       = "Ec2DescribeInRegion"
    actions   = ["ec2:Describe*"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
    }
  }
}

data "aws_iam_policy_document" "github_model_ids" {
  count = var.enable_github_oidc ? 1 : 0

  # ListFoundationModels and ListInferenceProfiles have no resource type.
  # Invoke is not granted. scripts/update_model_ids.py calls only these two.
  statement {
    sid = "ListBedrockCatalog"

    actions = [
      "bedrock:ListFoundationModels",
      "bedrock:ListInferenceProfiles",
    ]

    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  count = var.enable_github_oidc ? 1 : 0

  name               = "forge-github-deploy"
  assume_role_policy = data.aws_iam_policy_document.github_deploy_assume[0].json

  tags = local.common_tags

  lifecycle {
    precondition {
      condition = (
        length(var.github_oidc_allowed_subs) == 0 ||
        toset(var.github_oidc_allowed_subs) == toset(local.github_oidc_pinned_subs)
      )
      error_message = "github_oidc_allowed_subs must be empty or exactly the three pinned subjects (environment:terraform-prod, pull_request, ref:refs/heads/main). It cannot add a repo, a wildcard, or another environment."
    }
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  count = var.enable_github_oidc ? 1 : 0

  name   = "forge-github-deploy"
  role   = aws_iam_role.github_deploy[0].id
  policy = data.aws_iam_policy_document.github_deploy[0].json
}

# Split so each inline policy stays under the 10,240-character IAM limit.
resource "aws_iam_role_policy" "github_deploy_stack" {
  count = var.enable_github_oidc ? 1 : 0

  name   = "forge-github-deploy-stack"
  role   = aws_iam_role.github_deploy[0].id
  policy = data.aws_iam_policy_document.github_deploy_stack[0].json
}

resource "aws_iam_role_policy" "github_deploy_ec2" {
  count = var.enable_github_oidc ? 1 : 0

  name   = "forge-github-deploy-ec2"
  role   = aws_iam_role.github_deploy[0].id
  policy = data.aws_iam_policy_document.github_deploy_ec2[0].json
}

resource "aws_iam_role" "github_plan" {
  count = var.enable_github_oidc ? 1 : 0

  name               = "forge-github-plan"
  assume_role_policy = data.aws_iam_policy_document.github_plan_assume[0].json

  tags = local.common_tags
}

resource "aws_iam_role_policy" "github_plan" {
  count = var.enable_github_oidc ? 1 : 0

  name   = "forge-github-plan"
  role   = aws_iam_role.github_plan[0].id
  policy = data.aws_iam_policy_document.github_plan[0].json
}

resource "aws_iam_role" "github_model_ids" {
  count = var.enable_github_oidc ? 1 : 0

  name               = "forge-github-model-ids"
  assume_role_policy = data.aws_iam_policy_document.github_model_ids_assume[0].json

  tags = local.common_tags
}

resource "aws_iam_role_policy" "github_model_ids" {
  count = var.enable_github_oidc ? 1 : 0

  name   = "forge-github-model-ids"
  role   = aws_iam_role.github_model_ids[0].id
  policy = data.aws_iam_policy_document.github_model_ids[0].json
}
