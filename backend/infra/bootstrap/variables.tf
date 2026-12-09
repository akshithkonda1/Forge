variable "aws_region" {
  description = "AWS region for the Terraform state bucket."
  type        = string
  default     = "us-east-1"

  validation {
    condition     = can(regex("^[a-z]{2}(?:-[a-z]+)+-\\d+$", var.aws_region))
    error_message = "aws_region must be a valid AWS region id (e.g. us-east-1)."
  }
}

variable "skip_aws_provider_checks" {
  description = "Bypass AWS credential/account validation for read-only CI planning."
  type        = bool
  default     = false
}

variable "state_bucket_name" {
  description = "Optional override for the state bucket. Null uses forge-tf-state-{account}."
  type        = string
  default     = null
  nullable    = true
}

variable "state_bucket_deploy_role_arn" {
  description = <<-EOT
    IAM role ARN allowed to s3:GetObject on the state bucket, in addition to
    the account root (root is never denied — a locked-out account cannot
    recover IdP secrets that land in state). When skip_aws_provider_checks is
    true this is unused; the policy uses placeholder ARNs so CI can plan.
  EOT
  type        = string
  default     = ""
}

variable "github_repository" {
  description = "GitHub org/repo allowed to assume the OIDC roles. Pinned to akshithkonda1/Forge so trust cannot be pointed at another repo."
  type        = string
  default     = "akshithkonda1/Forge"

  validation {
    condition     = var.github_repository == "akshithkonda1/Forge"
    error_message = "github_repository is pinned to akshithkonda1/Forge."
  }
}

variable "github_oidc_allowed_subs" {
  description = <<-EOT
    Lock for the three pinned token.actions.githubusercontent.com:sub values.
    Empty (default) uses all three, each on its own role:
    environment:terraform-prod (apply), pull_request (plan), and
    ref:refs/heads/main (model-ids). A non-empty list must be exactly that
    set. It cannot add a repo, a wildcard, another branch, or another
    GitHub Environment.
  EOT
  type        = list(string)
  default     = []

  validation {
    condition = (
      length(var.github_oidc_allowed_subs) == 0 ||
      toset(var.github_oidc_allowed_subs) == toset([
        "repo:${var.github_repository}:environment:terraform-prod",
        "repo:${var.github_repository}:pull_request",
        "repo:${var.github_repository}:ref:refs/heads/main",
      ])
    )
    error_message = "github_oidc_allowed_subs must be empty or exactly the three pinned akshithkonda1/Forge subjects. No wildcards and no other repos or environments."
  }
}

variable "enable_github_oidc" {
  description = "Create the GitHub OIDC provider and deploy role in this account. Default true — IAM is free."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Additional tags applied to the state bucket."
  type        = map(string)
  default     = {}
}
