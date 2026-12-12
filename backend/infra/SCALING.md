# Forge backend scaling

Plan-only knobs and alarms. Nothing here requires provisioned capacity.
`enable_alarms` (default true) creates **8** standard CloudWatch alarms — under
the 10-alarm free tier — all on one SNS topic
(`${name_prefix}-ops-alarms`). `treat_missing_data = notBreaching`.

## Serverless posture

What the stack on `main` actually is:

- **Zero provisioned concurrency.** The API Lambda stays unreserved
  (`lambda_reserved_concurrency = null`). A small reserved cap is optional
  and free; it is a ceiling, not a fleet.
- **HTTP API, pay per call.** API Gateway HTTP API with stage defaults of
  50 rps / burst 100 (`api_throttling_rate_limit` /
  `api_throttling_burst_limit`).
- **DynamoDB `PAY_PER_REQUEST`.** No read/write capacity. Do not switch this
  table to provisioned.
- **No always-on compute.** The only EC2 is ARIA Scout, behind
  `enable_scout` (default **false**). Nothing is created or billed while
  that flag is off.
- **No RDS, ECS, EKS, NAT, or ElastiCache.**
- **Bedrock off.** `aria_bedrock_enabled` defaults false. Dummy-offline and
  live-API-no-Bedrock keep it false.
- **Logs 14 / 7 days.** Prod-like 14, everything else 7. No unbounded groups.
- **No cost dashboard unless asked.** `enable_cost_dashboard` default false
  ($3/month). See [`COST.md`](COST.md).

A pytest cheap-guard (`backend/infra/tests/test_serverless_guard.py`) fails CI
if a future change sneaks in provisioned concurrency, provisioned Dynamo, or
always-on compute outside Scout’s `count = local.scout_count` allowlist.

## Alarms → knobs

| Alarm | Knob to turn | Cost note |
| --- | --- | --- |
| Account `AWS/Lambda` `ConcurrentExecutions` Maximum ≥ 80% of `account_concurrency_limit` | Confirm the real ceiling with `aws lambda get-account-settings` (new accounts can be as low as 10; default var is 1000). Optionally set `lambda_reserved_concurrency` to a small cap (≥ 1) and raise it later. Request an account-limit increase from AWS if the account is actually at the ceiling. | Reserved concurrency is a **free cap**. Provisioned concurrency is forbidden (it bills). |
| HTTP API 429s (access-log metric filter on `$.status` 429, sum > 0 / 5 min) | Raise `api_throttling_rate_limit` (default 50) and/or `api_throttling_burst_limit` (default 100). HTTP APIs publish no throttle metric, which is why this uses the existing access log group. | Still pay-per-call. Higher throttle only lifts the ceiling. |
| DynamoDB `ThrottledRequests` > 0 / 5 min | Keep `PAY_PER_REQUEST`. On-demand throttles are almost always a hot partition, not a missing capacity number. Spread keys; do not add `read_capacity` / `write_capacity`. | On-demand is the cheap default. Provisioned mode is a CI failure. |
| DynamoDB `SystemErrors` > 0 / 5 min | AWS-side fault. Retries already sit on the shared botocore config (2s connect / 5s read / 3 attempts). Check AWS Health; do not scale the table. | No extra spend. |
| Lambda `Errors` ≥ 1 / 5 min | Read `/aws/lambda/<prefix>-api`. Code/IAM bug, not a size knob. Memory stays 256 MB arm64 unless profiling says otherwise. | Errors are free to observe; fixing them is the cost control. |
| Lambda `Throttles` ≥ 1 / 5 min | Same as concurrency: `lambda_reserved_concurrency` (null = unreserved) or the account concurrency limit. Never provisioned concurrency. | Free cap vs billed provisioned — use the cap. |
| HTTP API `5xx` ≥ 1 / 5 min | Integration failures (Lambda errors, timeouts). See Lambda Errors. Stage timeout is already 15s, matching the function. | No scale-out lever; fix the error. |

**Cognito:** no alarm. There is no simple free quota metric for the user-pool
MAU / RPS envelope at this size. Essentials is still inside the 10k MAU free
allowance at the ~1k MAU ceiling.

## ARIA kill switch

Standard-tier String parameter `/${name_prefix}/ai/ARIA_PAUSED` (default
`"false"`, `lifecycle.ignore_changes = [value]` so a live pause is not
reverted on apply). Lambda env: `ARIA_PAUSED_PARAMETER_NAME`,
`ARIA_PAUSE_FAIL_MODE` (`open` \| `paused`, default `paused`). Cached 60s
in-process.

Pause (ARIA chat/router/coach only; voice, `/health`, and non-ARIA routes stay up):

```bash
aws ssm put-parameter --name /<prefix>/ai/ARIA_PAUSED --value true --overwrite
```

Resume:

```bash
aws ssm put-parameter --name /<prefix>/ai/ARIA_PAUSED --value false --overwrite
```

Up to ~60 s lag on warm invokes. SSM errors fail **paused** (ARIA routes
503) unless `aria_pause_fail_mode = "open"`. Unset
`ARIA_PAUSED_PARAMETER_NAME` always fails open. `/health` and voice HTTP
stay up when ARIA is paused; **no Bedrock Converse runs anywhere**
(gateway choke point + tests in `test_aria_pause_zero_spend.py`). Daily
caps: `aria_daily_request_cap` (40) and `aria_daily_token_cap` (20000),
inert while Bedrock is off. Do not set `lambda_reserved_concurrency = 0`
to pause the app — validation rejects 0; the SSM flag is the kill switch.

Spend visibility: the $25 monthly budget alerts at 80% actual, 100% actual,
and 100% forecasted. Leave `spend_guard_notification_email` empty until
Akshith fills it in.

## Teardown (deletion protection)

DynamoDB `deletion_protection_enabled` and Cognito
`deletion_protection = "ACTIVE"` default **on**
(`dynamodb_deletion_protection`, `cognito_deletion_protection`). Destroy is
two applies:

1. Set both variables to `false` and `terraform apply`.
2. Then `terraform destroy` (or a targeted destroy).

A single destroy with protection still on will fail on those two resources.

## Request log and metrics

The Lambda writes one JSON line per request (`lambda/telemetry.py`): request id, route
template, status, latency, cold start, time-zone source and, when a model was called, its
token counts. No body, no header value, no raw user id (a 12-character hash groups one
person's requests).

The same line is an Embedded Metric Format record, so CloudWatch extracts metrics from it
without a `PutMetricData` call:

| Metric | Dimension | Values |
| --- | --- | --- |
| `LatencyMs`, `ServerErrors` | `RouteClass` | `data`, `aria`, `system` |
| `BedrockInputTokens`, `BedrockOutputTokens` | `Service` | `forge-backend` |

Custom metrics bill per unique dimension value, which is why the dimension is the route
*class* and not the route. Those eight, plus the existing `CoachFailure` and the HTTP API
429 counter, come to **10 custom metrics: exactly the free allowance.** Adding a dimension
value or a metric goes past it (about $0.30 each per month); `tests/test_telemetry.py` pins
the count.

Per-route numbers come from the log line itself. `observability.tf` saves five Logs
Insights queries (`enable_log_queries`, default true; free to define, billed per query run
for the bytes scanned):

- `<prefix>/routes/latency` — requests, p50, p95, p99 per route
- `<prefix>/routes/errors` — 4xx/5xx per route and status
- `<prefix>/requests/by-id` — everything logged for one `x-request-id`
- `<prefix>/lambda/cold-starts` — cold starts, init duration, peak memory per hour
- `<prefix>/aria/model-tokens` — model calls and tokens per route per day

`FORGE_REQUEST_LOG=0` on the function turns the line off; `=1` turns it on outside Lambda.

## Deploys and rollback

The function publishes a numbered version on every change and API Gateway invokes the
`live` alias, never `$LATEST` (`deploy.tf`).

**Default (`enable_staged_deploys = false`).** `terraform apply` moves the alias to the new
version at once. To roll back without rebuilding:

```bash
python3 backend/tools/deploy_lambda.py --function <backend_lambda_name> --rollback-to <previous version>
```

The next apply moves the alias forward again, so fix or revert the code before applying.

**Staged (`enable_staged_deploys = true`).** Terraform publishes the version and leaves the
alias alone. `.github/workflows/lambda-rollout.yml` starts the rollout after every successful
apply on main (behind the same `terraform-prod` approval as apply). By hand:

```bash
python3 backend/tools/deploy_lambda.py --from-terraform backend/infra
```

The workflow can also be run manually, to roll out the newest version or, with
`rollback_to`, to move the alias straight back. While staged deploys are off it runs and
does nothing.

CodeDeploy sends 10% of traffic to the new version for five minutes, then the rest
(`staged_deploy_config_name`). If the Lambda-errors or API-5xx alarm fires meanwhile it
moves all traffic back and the script exits non-zero. This needs `enable_alarms = true` to
have anything to watch. If the rollout workflow is not approved, new code is published but
not live until it is. CodeDeploy has no charge for Lambda deployments.

Covers the API function only. The ARIA and streaming functions, when enabled, follow the
latest version on apply.

## ARIA on its own function

`split_aria_lambda = true` creates a second Lambda from the same package and routes the
ARIA routes to it (`aria.tf`). Use it when:

- ARIA's latency or errors are affecting reads and writes (shared concurrency), or
- you want Bedrock permission off the function that handles profile and log writes, or
- you want ARIA's duration and cold starts reported separately.

It costs nothing idle: no provisioned concurrency, one more log group.
`aria_lambda_reserved_concurrency` caps how much of the account pool ARIA can take. Both
functions run the same code, so a misrouted request still gets a correct answer; the API
function simply cannot call Bedrock and falls back to the deterministic reply.

## Streaming chat

`POST /ai/chat/stream` works behind the HTTP API today as one buffered
`text/event-stream` body. To flush it as it is written, set
`enable_chat_streaming = true` and `lambda_web_adapter_layer_arn` (`chat_stream.tf`). That
creates a REST API with response streaming and a Lambda running `lambda/stream_server.py`
behind the AWS Lambda Web Adapter layer, which is how a Python function streams. Output:
`chat_stream_url`.

What it changes: the connection is held open with keep-alive frames while ARIA reasons, so
a reply is no longer bounded by the 15 s API timeout (`chat_stream_timeout`, default 60 s).
What it does not change: the text is still the finished, checked reply, sent sentence by
sentence. Raw model tokens are never forwarded, because the safety rails run on the whole
reply.

**Not yet applied to an AWS account.** `terraform validate`, plan, TFLint and Checkov pass
and the server is tested locally, but the Web Adapter and REST streaming path has not run
on AWS. Before relying on it: confirm the layer ARN and version for your region, confirm
whether clients send ID or access tokens (`chat_stream_authorization_scopes`), and check one
request end to end. REST API calls cost more than HTTP API calls; only this route uses it.

## Chat retention

`chat_retention_days` (default `0`, keep indefinitely) sets a DynamoDB TTL on chat messages
written from then on. Reads are bounded either way: `GET /chat/threads/current` returns one
page (50 by default, 200 at most).

## Measuring

Nothing here has been measured on AWS yet; the committed load-test numbers are from the
local dev server. In order:

1. **Before deploying**, on any machine:

   ```bash
   python3 backend/tools/cold_start_probe.py
   ```

   It times what each route's imports cost from source (what Lambda does today, because the
   zip carries no bytecode) and from bytecode. On a laptop, compiling was 70–85% of import
   time for almost every route. Read the ratio; a 256 MB function is several times slower
   in absolute terms.

2. **After the dev stack is applied** and has taken some traffic:

   ```bash
   python3 backend/tools/lambda_report.py --function <backend_lambda_name> --hours 24
   ```

   It reports cold-start share, init p50/p95, duration, peak memory, and latency per route.

3. **Act on it.**

   | Reading | Do |
   | --- | --- |
   | Init p95 above about 1 s | Ship bytecode: `python3.12 backend/tools/build_lambda_package.py`, then apply with `-var lambda_package_dir=build/package`. The build must run on the Lambda runtime's Python version |
   | Peak memory above 85% of the limit | Raise `lambda_memory_size` (cap is 512 MB) |
   | ARIA routes slow, data routes fine | `split_aria_lambda = true`, then compare the two functions |
   | Chat replies hitting the 15 s timeout | Streaming front, above |
   | One route's p95 far above the rest | `<prefix>/routes/latency`, then that route's storage calls |

The k6 harness in `backend/loadtest` refuses any target that is not loopback, on purpose.
It measures the code, not AWS. `lambda_report.py` reads what real traffic did and sends
none of its own.

