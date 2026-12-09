# Forge Terraform state bootstrap

Creates the SSE-KMS (`alias/aws/s3`) bucket that holds remote state for
`backend/infra`, plus three GitHub Actions OIDC roles:

- `forge-github-deploy` — apply, subject `environment:terraform-prod` (`github_deploy_role_arn` → `AWS_ROLE_ARN`)
- `forge-github-plan` — read-only, subject `pull_request` (`github_plan_role_arn`). No workflow assumes it.
- `forge-github-model-ids` — `bedrock:ListFoundationModels` and `bedrock:ListInferenceProfiles` only, subject `ref:refs/heads/main` (`github_model_ids_role_arn` → `AWS_MODEL_IDS_ROLE_ARN`)

This root module stays on **local state**. It is the stack that creates
the bucket (`forge-tf-state-<account-id>` by default), so it cannot store
its own state in that bucket. Do not add a `backend "s3"` block here.

After a deliberate apply, copy `state_bucket_name` into
`../backend/<env>.s3.tfbackend` (replace `ACCOUNT_ID`) and initialize
the sibling stack with:

```bash
cd ..
terraform init -backend-config=backend/<env>.s3.tfbackend
```

CI plans this module with `terraform init -backend=false`.
