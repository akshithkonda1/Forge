output "state_bucket_name" {
  description = "Encrypted S3 bucket for Terraform state. Substitute for ACCOUNT_ID in backend/*.s3.tfbackend."
  value       = aws_s3_bucket.tf_state.bucket
}

output "state_bucket_arn" {
  description = "ARN of the Terraform state bucket."
  value       = aws_s3_bucket.tf_state.arn
}

output "backend_snippet" {
  description = "Fill bucket in backend/infra/backend/<env>.s3.tfbackend after this apply. Dev and prod use different keys."
  value       = <<-EOT
    # terraform init -backend-config=backend/<env>.s3.tfbackend
    bucket = "${aws_s3_bucket.tf_state.bucket}"
    # key = "backend/dev/terraform.tfstate"  or  "backend/prod/terraform.tfstate"
  EOT
}

output "github_deploy_role_arn" {
  description = "Apply role (environment:terraform-prod only). Put this in the AWS_ROLE_ARN repository secret. Null when enable_github_oidc is false."
  value       = try(aws_iam_role.github_deploy[0].arn, null)
}

output "github_plan_role_arn" {
  description = "Read-only plan role (pull_request subject only). No workflow assumes it. State still holds IdP secrets. Null when enable_github_oidc is false."
  value       = try(aws_iam_role.github_plan[0].arn, null)
}

output "github_model_ids_role_arn" {
  description = "Bedrock list-only role (ref:refs/heads/main). Put this in the AWS_MODEL_IDS_ROLE_ARN repository secret. Null when enable_github_oidc is false."
  value       = try(aws_iam_role.github_model_ids[0].arn, null)
}
