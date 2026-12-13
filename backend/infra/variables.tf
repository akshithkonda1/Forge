variable "aws_region" {
  description = "AWS region for the shared Forge backend."
  type        = string
  default     = "us-east-1"

  validation {
    condition     = can(regex("^[a-z]{2}(?:-[a-z]+)+-\\d+$", var.aws_region))
    error_message = "aws_region must be a valid AWS region id (e.g. us-east-1)."
  }
}

variable "project_name" {
  description = "Project slug used in resource names."
  type        = string
  default     = "forge"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.project_name))
    error_message = "project_name must be 2–31 chars, start with a letter, and use only lowercase letters, digits, and hyphens."
  }
}

variable "environment" {
  description = <<-EOT
    Deployment environment name. This is a security control, not a label.

    Localhost Cognito clients, unsigned dev-override tokens, and seeded demo
    data are allowlisted to environment in {dev, local, sandbox} only. Any
    other name (beta, testflight, prd, test, ci, development, staging, prod)
    is fail-closed: no localhost clients, no localhost IDs on the JWT
    audience, and Terraform sets FORGE_ALLOW_DEV_OVERRIDE=false so the Lambda
    rejects unsigned tokens.

    Deliberately has no default. A value of "dev" inherited by accident is a
    production API that accepts a forged identity, so the choice is made at the
    call site or not at all.
  EOT
  type        = string

  validation {
    # Closed set so a typo like "produciton" cannot be applied. Adding a new
    # name here does not grant localhost clients or override tokens — those
    # require a second add to local.is_dev_pool.
    condition = contains(
      ["local", "dev", "development", "test", "ci", "sandbox", "stage", "staging", "prod", "production"],
      var.environment
    )
    error_message = "environment must be one of: local, dev, development, test, ci, sandbox, stage, staging, prod, production."
  }
}

variable "allowed_origins" {
  description = "CORS origins allowed to call the shared backend from web clients."
  type        = list(string)
  default     = ["http://localhost:3000"]

  validation {
    condition = length(var.allowed_origins) > 0 && alltrue([
      for origin in var.allowed_origins : can(regex("^https?://", origin))
    ])
    error_message = "allowed_origins must be a non-empty list of http(s) origins."
  }
}

variable "skip_aws_provider_checks" {
  description = "Whether to bypass AWS credential/account validation for read-only CI planning."
  type        = bool
  default     = false
}

variable "uploads_bucket_name" {
  description = "Optional override for the Forge uploads bucket name."
  type        = string
  default     = null
  nullable    = true
}

variable "force_destroy_uploads_bucket" {
  description = "Whether Terraform may delete a non-empty uploads bucket."
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = <<-EOT
    Override CloudWatch log retention in days. Null (the default) uses 14 in
    prod-like environments and 7 everywhere else, including the CI plan.
    Keep this in the 7–14 day band unless an operator is debugging a live incident.
  EOT
  type        = number
  default     = null
  nullable    = true

  validation {
    condition = var.log_retention_days == null || contains(
      [1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.log_retention_days
    )
    error_message = "log_retention_days must be null or a CloudWatch-supported retention value."
  }
}

variable "lambda_memory_size" {
  description = "Memory size for the shared Forge backend Lambda. 256 MB arm64 is the cheap default (enough for JSON + one sleep image, not a warmer)."
  type        = number
  default     = 256

  validation {
    condition     = var.lambda_memory_size >= 128 && var.lambda_memory_size <= 512
    error_message = "lambda_memory_size must be 128–512 MB. Raise only after profiling; provisioned concurrency is forbidden."
  }
}

variable "lambda_architectures" {
  description = "Lambda instruction set. arm64 (Graviton) is cheaper than x86_64 at the same memory."
  type        = list(string)
  default     = ["arm64"]

  validation {
    condition = length(var.lambda_architectures) > 0 && alltrue([
      for arch in var.lambda_architectures : contains(["arm64", "x86_64"], arch)
    ])
    error_message = "lambda_architectures must be a non-empty list of arm64 and/or x86_64."
  }
}

variable "cognito_user_pool_tier" {
  description = <<-EOT
    Cognito feature plan. ESSENTIALS is required for the free prefix domain
    (managed login / hosted UI) that public PKCE clients and social IdPs use.
    LITE is cheaper after 10k MAU but does not include managed login. At the
    ~1k MAU cost ceiling Essentials is still inside the 10k MAU free allowance.
  EOT
  type        = string
  default     = "ESSENTIALS"

  validation {
    condition     = contains(["LITE", "ESSENTIALS", "PLUS"], var.cognito_user_pool_tier)
    error_message = "cognito_user_pool_tier must be LITE, ESSENTIALS, or PLUS."
  }
}

variable "cognito_domain_prefix" {
  description = "Optional override for the free Cognito prefix domain. Null uses {project}-{env}-{account}."
  type        = string
  default     = null
  nullable    = true
}

variable "cognito_ios_callback_urls" {
  description = "Exact iOS OAuth callback URLs. Default is the Forge custom scheme. Index [0] is iosRedirectUri."
  type        = list(string)
  default     = ["forge://auth/callback"]

  validation {
    condition     = length(var.cognito_ios_callback_urls) > 0
    error_message = "cognito_ios_callback_urls must contain at least one URL."
  }
}

variable "cognito_ios_logout_urls" {
  description = "Exact iOS OAuth logout URLs. Default is the Forge custom-scheme logout. Index [0] is iosLogoutUri."
  type        = list(string)
  default     = ["forge://auth/logout"]

  validation {
    condition     = length(var.cognito_ios_logout_urls) > 0
    error_message = "cognito_ios_logout_urls must contain at least one URL."
  }
}

variable "cognito_web_callback_urls" {
  description = "Web app OAuth callback URLs. Not secrets — set these per environment. Defaults are placeholders so CI can plan; a real apply rejects example.com."
  type        = list(string)
  default     = ["https://app.example.com/auth/callback"]

  validation {
    condition     = length(var.cognito_web_callback_urls) > 0
    error_message = "cognito_web_callback_urls must contain at least one URL."
  }
}

variable "cognito_web_logout_urls" {
  description = "Web app OAuth logout URLs. A real apply rejects example.com."
  type        = list(string)
  default     = ["https://app.example.com/auth/logout"]

  validation {
    condition     = length(var.cognito_web_logout_urls) > 0
    error_message = "cognito_web_logout_urls must contain at least one URL."
  }
}

variable "cognito_kotlin_callback_urls" {
  description = <<-EOT
    Kotlin / Android OAuth callback URLs. Index [0] is the custom scheme
    (kotlinRedirectUri). An https App Link may follow as a second entry only;
    it works only once assetlinks.json is live on that domain.
  EOT
  type        = list(string)
  default     = ["com.forge.app://auth/callback"]

  validation {
    condition     = length(var.cognito_kotlin_callback_urls) > 0
    error_message = "cognito_kotlin_callback_urls must contain at least one URL."
  }
}

variable "cognito_kotlin_logout_urls" {
  description = <<-EOT
    Kotlin / Android OAuth logout URLs. Index [0] is the custom scheme
    (kotlinLogoutUri). An https App Link may follow as a second entry only;
    it works only once assetlinks.json is live on that domain.
  EOT
  type        = list(string)
  default     = ["com.forge.app://auth/logout"]

  validation {
    condition     = length(var.cognito_kotlin_logout_urls) > 0
    error_message = "cognito_kotlin_logout_urls must contain at least one URL."
  }
}

variable "cognito_localhost_callback_urls" {
  description = "Dev-pool-only localhost callback URLs for web and Kotlin clients."
  type        = list(string)
  default = [
    "http://localhost:3000/auth/callback",
    "http://127.0.0.1:3000/auth/callback",
    "http://localhost:8080/auth/callback",
    "http://127.0.0.1:8080/auth/callback",
  ]
}

variable "cognito_localhost_logout_urls" {
  description = "Dev-pool-only localhost logout URLs for web and Kotlin clients."
  type        = list(string)
  default = [
    "http://localhost:3000/auth/logout",
    "http://127.0.0.1:3000/auth/logout",
    "http://localhost:8080/auth/logout",
    "http://127.0.0.1:8080/auth/logout",
  ]
}

variable "devices_catalog_throttling_rate_limit" {
  description = "Steady-state requests per second for the public GET /devices/catalog route. Clients should cache; 2 rps is a scrape ceiling, not a page-load budget."
  type        = number
  default     = 2
}

variable "devices_catalog_throttling_burst_limit" {
  description = "Burst request limit for the public GET /devices/catalog route."
  type        = number
  default     = 10
}

variable "health_throttling_rate_limit" {
  description = "Steady-state requests per second for the public GET /health route."
  type        = number
  default     = 1
}

variable "health_throttling_burst_limit" {
  description = "Burst request limit for the public GET /health route."
  type        = number
  default     = 5
}

variable "lambda_timeout" {
  description = "Timeout, in seconds, for the shared Forge backend Lambda. 15s matches the HTTP API integration and the router overall budget; do not raise it to paper over hung model calls."
  type        = number
  default     = 15

  validation {
    condition     = var.lambda_timeout >= 5 && var.lambda_timeout <= 20
    error_message = "lambda_timeout must be 5–20s. The cheap default is 15s; longer timeouts raise duration cost."
  }
}

variable "enable_point_in_time_recovery" {
  description = "Whether to enable PITR on the shared Forge DynamoDB table."
  type        = bool
  default     = true
}

variable "dynamodb_deletion_protection" {
  description = <<-EOT
    DynamoDB deletion_protection_enabled on aws_dynamodb_table.app_data.
    Default true. Teardown is two applies: set this false, apply, then destroy.
  EOT
  type        = bool
  default     = true
}

variable "cognito_deletion_protection" {
  description = <<-EOT
    Cognito deletion_protection on aws_cognito_user_pool.forge (ACTIVE when
    true, INACTIVE when false). Default true. Teardown is two applies: set
    this false, apply, then destroy.
  EOT
  type        = bool
  default     = true
}

variable "enable_alarms" {
  description = <<-EOT
    Create the ops SNS topic, 8 standard CloudWatch alarms, and the HTTP API
    429 metric filter. Default true (free tier: first 10 standard alarms).
    All alarms use treat_missing_data = notBreaching and notify the one SNS
    topic. Email is attached only when spend_guard_notification_email is set.
  EOT
  type        = bool
  default     = true
}

variable "enable_cost_dashboard" {
  description = <<-EOT
    Create one CloudWatch dashboard (Lambda + HTTP API usage). Default false:
    dashboards are $3/month each and are not needed for the cheap default.
    Email still comes from the existing spend-guard SNS/budget address.
  EOT
  type        = bool
  default     = false
}

variable "lambda_reserved_concurrency" {
  description = <<-EOT
    Reserved concurrent executions for the API Lambda. Null (the default) is
    unreserved — the function shares the account pool. Set a small integer
    cap (≥ 1) and raise it later if you need a ceiling. 0 is rejected: it
    would block every invoke. Pause ARIA with the ARIA_PAUSED SSM parameter
    instead. This is a free cap, not provisioned concurrency (which bills
    and is forbidden by the cheap-guard test).
  EOT
  type        = number
  default     = null
  nullable    = true

  validation {
    condition     = var.lambda_reserved_concurrency == null || var.lambda_reserved_concurrency >= 1
    error_message = "lambda_reserved_concurrency must be null (unreserved) or >= 1. A value of 0 disables all invokes; pause ARIA with the ARIA_PAUSED SSM parameter instead."
  }
}

variable "account_concurrency_limit" {
  description = <<-EOT
    Account-level Lambda concurrent-execution quota used by the 80%
    ConcurrentExecutions alarm. Default 1000 (the usual new-account default).
    Confirm with: aws lambda get-account-settings
    New accounts can be as low as 10 — set this to the real number so the
    alarm is meaningful.
  EOT
  type        = number
  default     = 1000

  validation {
    condition     = var.account_concurrency_limit >= 1
    error_message = "account_concurrency_limit must be >= 1 (aws lambda get-account-settings)."
  }
}

variable "api_throttling_rate_limit" {
  description = "Steady-state requests per second for the HTTP API stage default route. 50 matches the previous hardcoded plan."
  type        = number
  default     = 50

  validation {
    condition     = var.api_throttling_rate_limit > 0
    error_message = "api_throttling_rate_limit must be > 0."
  }
}

variable "api_throttling_burst_limit" {
  description = "Burst request limit for the HTTP API stage default route. 100 matches the previous hardcoded plan."
  type        = number
  default     = 100

  validation {
    condition     = var.api_throttling_burst_limit > 0
    error_message = "api_throttling_burst_limit must be > 0."
  }
}

variable "aria_pause_fail_mode" {
  description = <<-EOT
    What is_aria_paused() returns when SSM GetParameter fails.
    "paused" (default): treat SSM errors as paused. "open": ARIA stays up
    (fail open). Unset ARIA_PAUSED_PARAMETER_NAME always fails open. /health
    and voice stay up either way.
  EOT
  type        = string
  default     = "paused"

  validation {
    condition     = contains(["open", "paused"], var.aria_pause_fail_mode)
    error_message = "aria_pause_fail_mode must be \"open\" or \"paused\"."
  }
}

variable "aria_bedrock_enabled" {
  description = <<-EOT
    Kill-switch for live Amazon Bedrock. Default false: POST /ai/chat stays on the
    deterministic engine, POST /ai/router returns 503, and BedrockGateway never
    calls Converse. Dummy-offline and live-API-no-Bedrock must keep this false
    (no token spend). Grok 4.6 is on Bedrock; this flag is an access gate, not a
    statement that the model is missing. Turning it on still needs account
    model-access enablement (Anthropic Marketplace / FTU, xAI) and a geo/global
    runtime profile from us-east-1 — see ROADMAP_IAC_READINESS.md. IAM in this
    module allows the specific us.* and global.* inference-profile ARNs for
    the configured router (and Scout) model ids so Bedrock can route
    cross-region. No anthropic.* / xai.* wildcards.
  EOT
  type        = bool
  default     = false
}

variable "ai_router_model_1_id" {
  description = <<-EOT
    Bedrock model id for router slot 1 (Tier 1 Sonnet — default). Empty keeps
    global.anthropic.claude-sonnet-5-5 (ai_router.default_models()). Inert
    while aria_bedrock_enabled is false. Must be a us.* or global.* inference
    profile — Bedrock may route internationally. In-Region runtime is not
    supported for Claude 5.x on bedrock-runtime. The ladder selects by family,
    not slot order: Sonnet → Grok → Opus → rare ensemble.
  EOT
  type        = string
  default     = ""

  validation {
    condition     = var.ai_router_model_1_id == "" || can(regex("^(us|global)\\.", var.ai_router_model_1_id))
    error_message = "ai_router_model_1_id must be empty (Global CRIS default) or a us.* / global.* inference profile."
  }
}

variable "ai_router_model_1_name" {
  description = "Display name for router slot 1. Set it alongside ai_router_model_1_id — a name that disagrees with the id is worse than no name."
  type        = string
  default     = ""
}

variable "ai_router_model_2_id" {
  description = <<-EOT
    Bedrock model id for router slot 2 (Tier 3 Opus). Empty keeps
    global.anthropic.claude-opus-5-5 (ai_router.default_models()). Inert
    while aria_bedrock_enabled is false. Must be a us.* or global.* inference
    profile. Used for complex planning, not default traffic.
  EOT
  type        = string
  default     = ""

  validation {
    condition     = var.ai_router_model_2_id == "" || can(regex("^(us|global)\\.", var.ai_router_model_2_id))
    error_message = "ai_router_model_2_id must be empty (Global CRIS default) or a us.* / global.* inference profile."
  }
}

variable "ai_router_model_2_name" {
  description = "Display name for router slot 2. Set it alongside ai_router_model_2_id — a name that disagrees with the id is worse than no name."
  type        = string
  default     = ""
}

variable "ai_router_model_3_id" {
  description = <<-EOT
    Bedrock model id for router slot 3 (Tier 2 Grok 4.7). Empty keeps
    global.xai.grok-4.7 — the Grok 4.7 Global CRIS id (US Geo is
    us.xai.grok-4.7; the same model Scout uses). Inert while
    aria_bedrock_enabled is false. Used when a request is more complex than
    Sonnet should handle alone. Do not set Grok 4.3 here (mantle In-Region
    only). Must be a us.* or global.* inference profile.
  EOT
  type        = string
  default     = ""

  validation {
    condition     = var.ai_router_model_3_id == "" || can(regex("^(us|global)\\.", var.ai_router_model_3_id))
    error_message = "ai_router_model_3_id must be empty (Global CRIS default) or a us.* / global.* inference profile."
  }
}

variable "ai_router_model_3_name" {
  description = "Display name for the third router slot, surfaced in responses and in the client's routing label. Set it alongside ai_router_model_3_id — a name that disagrees with the id is worse than no name, because it makes the transcript claim a model that never answered."
  type        = string
  default     = ""
}

variable "enable_spend_guard" {
  description = <<-EOT
    Create the monthly AWS Budgets COST budget. Default true for the all-AWS
    step-1 stack so an apply cannot forget the $25/mo ceiling. First two AWS
    Budgets are free. Email alerts fire at 80% / 100% actual and 100%
    forecasted. At 100% actual a budget action attaches a Deny-Bedrock IAM
    policy to the API Lambda (and Scout / Open Wearables instance roles if
    those flags are on). Dummy-offline still must not apply this module.
  EOT
  type        = bool
  default     = true
}

variable "spend_guard_limit_usd" {
  description = "Monthly USD limit for the spend-guard budget. $25 is the 1k-MAU ceiling for this stack while Bedrock and the always-on OSS boxes stay off."
  type        = number
  default     = 25

  validation {
    condition     = var.spend_guard_limit_usd > 0 && var.spend_guard_limit_usd <= 1000
    error_message = "spend_guard_limit_usd must be between 0 (exclusive) and 1000."
  }
}

variable "spend_guard_notification_email" {
  description = <<-EOT
    Required on a real apply when enable_spend_guard is true (lifecycle
    precondition). Subscribes this address at 80% actual, 100% actual, and
    100% forecasted, and is the budget-action subscriber. Leave empty for
    Akshith to fill in. CI plan with skip_aws_provider_checks may leave this
    empty.
  EOT
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition     = var.spend_guard_notification_email == "" || can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.spend_guard_notification_email))
    error_message = "spend_guard_notification_email must be empty or look like an email address."
  }
}

variable "aria_daily_request_cap" {
  description = "Per-user daily Bedrock Converse reservation count. 0 disables the request cap. Inert while aria_bedrock_enabled is false."
  type        = number
  default     = 40

  validation {
    condition     = var.aria_daily_request_cap >= 0
    error_message = "aria_daily_request_cap must be >= 0 (0 disables the cap)."
  }
}

variable "aria_daily_token_cap" {
  description = "Per-user daily reserved max_tokens across Bedrock Converse calls. 0 disables the token cap. Inert while aria_bedrock_enabled is false."
  type        = number
  default     = 20000

  validation {
    condition     = var.aria_daily_token_cap >= 0
    error_message = "aria_daily_token_cap must be >= 0 (0 disables the cap)."
  }
}

variable "create_cloudtrail" {
  description = <<-EOT
    Create the management-event CloudTrail, its locked bucket, and the bucket
    policy. Default false: there must be exactly one trail per AWS account, so
    enable this on one stack only (typically the first / account-level apply).
    Additional trails in the same account start billing.
  EOT
  type        = bool
  default     = false
}

variable "force_destroy_cloudtrail_bucket" {
  description = "Whether Terraform may delete a non-empty CloudTrail bucket. Default false — audit logs should not vanish with the stack."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Additional tags applied to all resources."
  type        = map(string)
  default     = {}
}

# --- ARIA Scout (agentic research computer; scout.tf) ------------------------

variable "enable_scout" {
  description = "Create ARIA Scout: one small ARM EC2 (SearXNG + Scout + Caddy) behind POST /scout/research. Off by default — nothing is created or billed while false."
  type        = bool
  default     = false
}

variable "scout_instance_type" {
  description = "Scout EC2 size. t4g.small (2 GB) fits SearXNG + Scout comfortably; t4g.micro halves the bill but runs tight."
  type        = string
  default     = "t4g.small"

  validation {
    condition     = can(regex("^t4g\\.(nano|micro|small|medium)$", var.scout_instance_type))
    error_message = "scout_instance_type must be a small Graviton burstable size (t4g.nano|micro|small|medium)."
  }
}

variable "scout_shared_key" {
  description = "Secret API Gateway injects as x-scout-key; Scout refuses every call without it. >= 32 chars when enable_scout is true. Supply via TF_VAR_scout_shared_key."
  type        = string
  default     = ""
  sensitive   = true
}

variable "scout_shared_key_previous" {
  description = "Previous Scout shared key, accepted alongside scout_shared_key during rotation. Set the new key as scout_shared_key and the old one here, apply, confirm calls succeed, then clear this and apply again. Empty disables the overlap. Supply via TF_VAR_scout_shared_key_previous."
  type        = string
  default     = ""
  sensitive   = true
}

variable "scout_domain" {
  description = "Hostname Caddy serves Scout's TLS certificate for. Empty uses <elastic-ip-with-dashes>.sslip.io (free, no DNS to manage)."
  type        = string
  default     = ""
}

variable "scout_model_id" {
  description = "Bedrock model Scout reasons with. Grok 4.7 Global cross-Region inference profile by default. us.* is also allowed."
  type        = string
  default     = "global.xai.grok-4.7"

  validation {
    condition     = can(regex("^(us|global)\\.", var.scout_model_id))
    error_message = "scout_model_id must be a us.* or global.* inference profile."
  }
}

variable "scout_searxng_image" {
  description = "SearXNG container image. Pin a dated tag or digest for reproducible boots."
  type        = string
  default     = "searxng/searxng:latest"
}

variable "scout_compose_version" {
  description = "Docker Compose v2 release installed on the Scout host."
  type        = string
  default     = "v2.29.7"
}

variable "scout_throttling_burst_limit" {
  description = "API Gateway burst limit for POST /scout/research (Scout also rate-limits per user)."
  type        = number
  default     = 5
}

variable "scout_throttling_rate_limit" {
  description = "API Gateway steady-state requests/second for POST /scout/research."
  type        = number
  default     = 1
}

# --- Open Wearables (self-hosted on AWS; open_wearables.tf) -------------------

variable "enable_open_wearables" {
  description = <<-EOT
    Create Open Wearables on AWS: one small ARM EC2 running the official
    compose stack (FastAPI, Celery, Postgres 18, Redis 8) plus SSM secrets
    and POST /integrations/open-wearables/webhook (Svix-signed; stores sleep
    summaries, workouts and connection status, drops raw samples). Off by default — nothing
    is created or billed while false. This is AWS-hosted open source, not a
    third-party SaaS and not on-prem. HealthKit / on-device health data
    still never leaves the phone.
  EOT
  type        = bool
  default     = false
}

variable "open_wearables_instance_type" {
  description = "Open Wearables EC2 size. t4g.small matches the 100-MAU estimate in docs/open-wearables-integration.md."
  type        = string
  default     = "t4g.small"

  validation {
    condition     = can(regex("^t4g\\.(nano|micro|small|medium)$", var.open_wearables_instance_type))
    error_message = "open_wearables_instance_type must be a small Graviton burstable size (t4g.nano|micro|small|medium)."
  }
}

variable "open_wearables_domain" {
  description = "Hostname Caddy serves Open Wearables TLS for. Empty uses <elastic-ip-with-dashes>.sslip.io."
  type        = string
  default     = ""
}

variable "open_wearables_backend_image" {
  description = "Pinned official Open Wearables backend image. Do not use latest/nightly in production."
  type        = string
  default     = "themomentum/open-wearables-backend:0.7.0"
}

variable "open_wearables_frontend_image" {
  description = "Pinned official Open Wearables frontend image. The portal is operator-only, not a Forge client."
  type        = string
  default     = "themomentum/open-wearables-frontend:0.7.0"
}

variable "open_wearables_compose_version" {
  description = "Docker Compose v2 release installed on the Open Wearables host."
  type        = string
  default     = "v2.29.7"
}

variable "open_wearables_volume_gb" {
  description = "Encrypted gp3 root volume for the Open Wearables box (compose + Postgres data)."
  type        = number
  default     = 30

  validation {
    condition     = var.open_wearables_volume_gb >= 16 && var.open_wearables_volume_gb <= 80
    error_message = "open_wearables_volume_gb must be 16–80. Raise only when retention requires it."
  }
}

variable "open_wearables_throttling_burst_limit" {
  description = "API Gateway burst limit for POST /integrations/open-wearables/webhook."
  type        = number
  default     = 20
}

variable "open_wearables_throttling_rate_limit" {
  description = "API Gateway steady-state requests/second for the Open Wearables webhook."
  type        = number
  default     = 5
}

# --- Deploys, ARIA split, streaming, retention -------------------------------

variable "enable_staged_deploys" {
  description = <<-EOT
    Shift traffic to a new Lambda version in steps through CodeDeploy, and
    roll back automatically if the Lambda-errors or API-5xx alarm fires.
    Default false: `terraform apply` moves the "live" alias to the new
    version at once (a published version to roll back to exists either way).
    When true, Terraform publishes the version and leaves the alias alone;
    start the rollout with backend/tools/deploy_lambda.py. CodeDeploy has no
    charge for Lambda deployments.
  EOT
  type        = bool
  default     = false
}

variable "staged_deploy_config_name" {
  description = "CodeDeploy traffic-shifting configuration used when enable_staged_deploys is true."
  type        = string
  default     = "CodeDeployDefault.LambdaCanary10Percent5Minutes"

  validation {
    condition     = startswith(var.staged_deploy_config_name, "CodeDeployDefault.Lambda")
    error_message = "staged_deploy_config_name must be one of the CodeDeployDefault.Lambda* configurations."
  }
}

variable "split_aria_lambda" {
  description = <<-EOT
    Serve the ARIA routes (/ai/*, /coach/*, /intelligence/*, /watch/*, URL
    ingest, form check, sleep environment check, chat messages) from a
    second Lambda built from the same package. Default false: one function
    serves everything. When true, Bedrock permission moves to the ARIA
    function's role alone. Free: no provisioned concurrency either way.
  EOT
  type        = bool
  default     = false
}

variable "aria_lambda_reserved_concurrency" {
  description = "Reserved concurrent executions for the ARIA Lambda when split_aria_lambda is true. Null is unreserved; a small integer caps how much of the account pool ARIA can take. A free cap, not provisioned concurrency."
  type        = number
  default     = null

  validation {
    condition     = var.aria_lambda_reserved_concurrency == null || var.aria_lambda_reserved_concurrency >= 1
    error_message = "aria_lambda_reserved_concurrency must be null or >= 1. Pause ARIA with the ARIA_PAUSED parameter, not with 0."
  }
}

variable "enable_chat_streaming" {
  description = <<-EOT
    Create the streaming front for POST /ai/chat/stream: a REST API with
    response streaming, and a Lambda running stream_server.py behind the AWS
    Lambda Web Adapter layer. Default false — nothing is created or billed.
    Requires lambda_web_adapter_layer_arn. REST API requests cost more per
    call than the HTTP API; only chat streaming uses it.
  EOT
  type        = bool
  default     = false
}

variable "lambda_web_adapter_layer_arn" {
  description = "ARN, with version, of the AWS Lambda Web Adapter layer for this region and architecture. Required when enable_chat_streaming is true. Deliberately no default: pin a version you have checked."
  type        = string
  default     = ""

  validation {
    condition     = var.lambda_web_adapter_layer_arn == "" || can(regex("^arn:aws[a-z-]*:lambda:[a-z0-9-]+:[0-9]{12}:layer:[A-Za-z0-9_-]+:[0-9]+$", var.lambda_web_adapter_layer_arn))
    error_message = "lambda_web_adapter_layer_arn must be a full layer version ARN (arn:aws:lambda:<region>:<account>:layer:<name>:<version>)."
  }
}

variable "chat_stream_timeout" {
  description = "Timeout, in seconds, for the streaming chat Lambda and its integration. Longer than the 15 s API Lambda because a stream is held open while ARIA reasons."
  type        = number
  default     = 60

  validation {
    condition     = var.chat_stream_timeout >= 15 && var.chat_stream_timeout <= 300
    error_message = "chat_stream_timeout must be 15–300 seconds."
  }
}

variable "chat_stream_reserved_concurrency" {
  description = "Reserved concurrent executions for the streaming chat Lambda. Null is unreserved. A stream holds an execution environment for its whole length, so a small cap here bounds how many replies can be in flight."
  type        = number
  default     = null

  validation {
    condition     = var.chat_stream_reserved_concurrency == null || var.chat_stream_reserved_concurrency >= 1
    error_message = "chat_stream_reserved_concurrency must be null or >= 1."
  }
}

variable "chat_stream_authorization_scopes" {
  description = "OAuth scopes the streaming route requires. Empty (default) makes the Cognito authorizer expect an ID token; a non-empty list makes it expect an access token carrying one of the scopes. Set it to match the token the clients send."
  type        = list(string)
  default     = []
}

variable "chat_stream_throttling_rate_limit" {
  description = "Steady-state requests per second for the streaming chat stage."
  type        = number
  default     = 5

  validation {
    condition     = var.chat_stream_throttling_rate_limit > 0
    error_message = "chat_stream_throttling_rate_limit must be > 0."
  }
}

variable "chat_stream_throttling_burst_limit" {
  description = "Burst request limit for the streaming chat stage."
  type        = number
  default     = 10

  validation {
    condition     = var.chat_stream_throttling_burst_limit > 0
    error_message = "chat_stream_throttling_burst_limit must be > 0."
  }
}

variable "chat_retention_days" {
  description = "Days a chat message is kept before DynamoDB's TTL removes it. 0 (default) keeps messages indefinitely. Applies to messages written after the change."
  type        = number
  default     = 0

  validation {
    condition     = var.chat_retention_days >= 0 && floor(var.chat_retention_days) == var.chat_retention_days
    error_message = "chat_retention_days must be a whole number >= 0 (0 keeps messages indefinitely)."
  }
}

variable "enable_log_queries" {
  description = "Create the saved CloudWatch Logs Insights queries over the request log (per-route latency, errors, lookup by request id, cold starts, model tokens). Free to define; a query bills only for the bytes it scans when run."
  type        = bool
  default     = true
}

variable "lambda_package_dir" {
  description = <<-EOT
    Directory, relative to backend/infra, to zip as the Lambda package. Null
    (default) zips backend/infra/lambda as source only. Point it at a
    directory built by backend/tools/build_lambda_package.py (for example
    "build/package") to ship precompiled bytecode, which removes most of the
    import time from a cold start. The build must use the Lambda runtime's
    Python version.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.lambda_package_dir == null || can(regex("^[A-Za-z0-9._/-]+$", var.lambda_package_dir))
    error_message = "lambda_package_dir must be a plain relative path under backend/infra."
  }
}

