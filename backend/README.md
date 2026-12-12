# FORGE Backend

One AWS backend for every Forge client — iPhone now, Android next. Same Cognito, same API, same ARIA, same Dynamo. The clients differ; the resources do not.

```
backend/
  infra/          Terraform + the deployable Lambda (ARIA, routes, Bedrock)
  ai/             Local ARIA: CLI, SimRunner, evaluation harness
  app/            Thin app package
  tests/          Unit tests (stdlib unittest)
  tools/          Operator scripts: rollout/rollback, package build, cold-start probe, deployed report
  dev_server.py   http://127.0.0.1:3001 wrapping the Lambda handler
  requirements.txt
  pyproject.toml
```

Production code is `backend/infra/lambda`. Terraform zips that folder. Do not grow a second handler tree.

## Implementation Plan

See `IMPLEMENTATION_PLAN.md`.

## Adding a route

Routes are declared once, in `backend/infra/lambda/route_table.py`. Add an entry there and
the handler function in `backend/infra/lambda/routes/`; `handler.py` is only the dispatcher.
An entry states what the route needs, and the dispatcher applies it the same way for every
route, in this order:

1. ARIA kill switch (`aria_gated`).
2. Identity from the verified token (`auth`), then the user's time zone.
3. Body parsing, then the health-leak guard.
4. Per-user rate limit (`rate_limit`), then required body fields (`body`), then the handler.

Then add the same method and path to `API_ROUTES` in `shared/api-contracts.ts`.
`tests/test_route_table.py` fails when the two lists disagree, when a write route has no
per-user limit, or when a new ARIA route is missing from `aria_route_keys` in
`infra/aria.tf`.

## Request conventions

- **Time zone.** Clients send `X-Forge-UTC-Offset-Minutes` (signed minutes east of UTC) and
  may send `X-Forge-Timezone` (an IANA name). "Today" for plans and readiness is the user's
  day. With neither header the server falls back to `profile.timezone`, then to its own date.
- **Request id.** Every response carries `x-request-id`. A 500 also has it in the body as
  `requestId`. It is the id the request was logged under.
- **Errors.** `{"message": "...", "code": "..."}`. Codes clients can act on:
  `validation_error` (400), `item_too_large` (413), `rate_limited` (429),
  `aria_daily_request_cap` / `aria_daily_token_cap` (429), `account_delete_incomplete` (502).
- **Paging.** `GET /chat/threads/current` and `GET /me/export` return `nextCursor` and
  `hasMore`. Pass the cursor back (`before` for chat, `cursor` for export) for the next page.

## Storing client objects

Three rules, each with a test behind it (`tests/test_write_ownership.py`,
`tests/test_storage_numbers.py`):

- **The key is the server's.** Build stored items with `keys.owned_item(key, payload)`.
  Never spread a client object after the key: a `pk`/`sk` inside it would replace the key
  and write into another user's partition. `ttl` is server-owned for the same reason.
- **Keep named fields only.** A write route lists the fields it stores in `validation.py`
  and drops the rest. Anything that becomes part of a sort key is parsed first.
- **Numbers are converted at the storage boundary.** `storage/dynamodb.py` turns floats into
  `Decimal` on the way in and back into `int`/`float` on the way out. The in-memory store
  used locally applies the same conversion, so it rejects what DynamoDB would reject.

## Implemented Routes

The complete list is `route_table.ROUTES` (mirrored as `API_ROUTES` in
`shared/api-contracts.ts`). Grouped by when they arrived:

Phase 1 — client-unblocking reads:

- `GET /me`
- `PUT /me/profile`
- `GET /dashboard/today`
- `POST /intelligence/today` — shared coaching facts for native iOS/Android UIs (not a UI)
- `POST /intelligence/workout-cue` — in-workout heart-rate zone cue
- `GET /sleep?days=14`
- `GET /workouts/today`
- `GET /workouts/history?days=30`
- `GET /progress/summary?days=30`
- `GET /chat/threads/current?limit=50&before=<cursor>` — newest page first; `nextCursor` pages back
- `POST /chat/threads/current/messages`

Phase 2 — ingestion:

- `POST /health/batch` — validates each sample and rejects all of them: health data stays on the device, nothing is stored
- `POST /sleep/sessions` — keeps the `SleepData` contract fields only
- `POST /workouts/logs` — keeps the `WorkoutHistory` contract fields (plus exercises) only
- `POST /integrations/{provider}/sync` — provider sync is not implemented; records an honest terminal `error` state

Account:

- `GET /me/export?limit=200&cursor=<cursor>` — the user's stored rows, a page at a time
- `DELETE /me` — removes the user's rows, their uploads, then the Cognito user. Safe to repeat;
  a `502 account_delete_incomplete` means the data is gone and a later step should be retried

Streaming:

- `POST /ai/chat/stream` — the `/ai/chat` reply as Server-Sent Events (`start`, `delta`,
  `done`). The text is the finished, checked reply sentence by sentence, never raw model
  tokens. Behind the HTTP API it arrives as one buffered body; the optional streaming front
  (`infra/chat_stream.tf`, off by default) flushes it frame by frame. Try it locally with
  `curl -N -X POST http://127.0.0.1:3001/ai/chat/stream -d '{"message":"..."}'`

Phase 4 — AI coach (wraps `POST /ai/router`):

- `POST /coach/messages`
- `POST /coach/workout-plan`
- `POST /coach/sleep-insight`
- `POST /coach/progress-review`

Each coach route gathers a bounded user-context package via `services/coach_context.py` and falls back to a deterministic answer if Bedrock is unreachable, so clients and tests can run without AWS credentials.

## Demo data

Outside production, routes fall back to the deterministic fixtures in `seed_data.py` when
nothing has been persisted, so clients can move from local mocks to API calls before the
ingestion pipelines are populated.

`security.demo_data_enabled()` gates that fallback and is **always false when `ENVIRONMENT`
is `prod`, `production`, `staging` or `stage`** — not overridable there, because ARIA reasons
over whatever these endpoints return and a fixture reaching a real account means coaching
someone on another person's invented HRV, sleep and lifts. A new production account gets
empty collections and null scalars with every response key still present; `FORGE_DEMO_DATA`
forces the fallback on or off in the non-production environments only.

`ENVIRONMENT` is therefore a security control. `var.environment` has no Terraform default for
that reason — it also decides whether the unsigned dev-override token is accepted.

## User Category Organizer

`organize_users.py` groups user JSON by the same profile dimensions shown in the iOS onboarding app:

- fitness goals
- experience level
- preferred workout types
- coaching style
- connected devices
- weekly schedule

Example:

```bash
python3 backend/organize_users.py users.json --category fitness-goal --pretty
```

Use `--category all` to emit every grouping at once.

## AI Router

The shared Lambda exposes `POST /ai/router`, a Python Bedrock router. **It is
off unless `ARIA_BEDROCK_ENABLED` is true** (Terraform `aria_bedrock_enabled`
default **false**). Dummy-offline and live-API-no-Bedrock never hit Bedrock;
the endpoint returns 503 `bedrock_disabled`. Coach routes wrap the router and
fall back to a deterministic answer.

When the flag is on, the roster is:

- a complexity classifier picks the tier: Tier 1 Claude Sonnet 5.5, Tier 2 Grok 4.7,
  Tier 3 Claude Opus 5.5, Tier 4 all three with a synthesis pass,
- a tier that fails or times out is retried once on the next tier up while budget remains,
- `packageSizeBytes` is checked against the 10 GB routing cap.

Slot 3 in code and Terraform is `global.xai.grok-4.7`. The note that follows was written
for the 4.6 card and is kept for the id formats it records.

**Grok 4.6 is on Amazon Bedrock** (official
[Grok 4.6 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-xai-grok-4-6.html):
mantle id `xai.grok-4.6`; runtime US Geo `us.xai.grok-4.6`; runtime Global
`global.xai.grok-4.6`). Grok 4.3 is mantle **In-Region only** and is not this
slot. Forge still does not invoke Grok while `aria_bedrock_enabled` is false.
IAM allows Anthropic plus Grok CRIS (`us.xai.*` / `global.xai.*`). Account
model-access enablement is not in Terraform. See
`infra/ROADMAP_IAC_READINESS.md`.

The primary default model is Claude Sonnet 5.5. There is no third vendor.

### Request shape

S3-backed package references are rejected until the router can verify each
object belongs to the authenticated caller. Supply a bounded inline `preview`
instead.

```json
{
  "question": "What should today's training plan be?",
  "context": "User is recovering from a hard long run and slept 6h 20m.",
  "packageSizeBytes": 3221225472,
  "packages": [
    {
      "id": "sleep-summary",
      "bytes": 15360,
      "preview": "Sleep efficiency 91%, REM 1h 40m, HRV 68..."
    }
  ],
  "settings": {
    "modelTimeoutSeconds": 5,
    "overallTimeoutSeconds": 14,
    "consensusWindowSeconds": 1,
    "maxTokens": 1000,
    "temperature": 0.2
  }
}
```

### Response shape

The router returns:

- `answer`: an alias of `finalAnswer` for backward compatibility,
- `finalAnswer`: the answer actually returned to the caller,
- `finalAnswerSource`: how the final answer was produced,
- `selectedModel`: the first successful model that answered inside the routing window,
- `routing`: package size, initial fanout, launched models, and timeout policy,
- `results`: per-model latency and outcome metadata,
- `supportingAnswers`: any additional successful answers received inside the consensus window.

Final answer rules:

- if 1 model answer is used, `finalAnswer` is that model's answer,
- if 2 model answers are used, `finalAnswer` is the consensus built from those 2 answers,
- if 3 model answers are used, `finalAnswer` is the consensus built from all 3 answers.

### 10 GB behavior

The 10 GB limit is the total amount of data the router can gather for a single request. It is a routing limit, not a raw prompt-size limit. Large datasets should be passed as:

- package metadata,
- short inline previews, or
- S3 object references that the router can sample for a lightweight preview.

The router uses declared package sizes, per-package byte counts, and S3 object metadata to estimate how much data is being gathered in one go and to decide how many models should share the load. This avoids trying to push multi-GB payloads directly through API Gateway, Lambda, or a single model context window.

### Model configuration

Defaults:

- Default start model / Slot 1: `global.anthropic.claude-sonnet-5-5`
- Slot 2: `global.anthropic.claude-opus-5-5`
- Slot 3: `global.xai.grok-4.7`

The three slots are configurable with `AI_ROUTER_MODEL_{1,2,3}_ID` / `_NAME`
and default to the ids above. Those env vars are inert while Bedrock is
disabled.

### Daily caps

Each user has a daily request cap and a daily output-token cap (`ARIA_DAILY_REQUEST_CAP`,
`ARIA_DAILY_TOKEN_CAP`), enforced in `token_budget.py` at the one place that calls Bedrock:

- One **request** is charged per user turn, however many models the turn runs.
- `max_tokens` is reserved before the call and settled against the `usage` Bedrock reports;
  what was reserved and not generated is returned.
- A response served from the in-process cache spends nothing.
- A call Bedrock refused outright is refunded. A call that timed out is not, because the
  model may still have generated and billed the tokens.

## Tests

```bash
python3 -m unittest discover -s backend/tests -p "test_*.py"
python3 -m pip install -r backend/requirements-dev.txt   # adds moto + pytest
python3 -m pytest backend/infra/tests
```

Without moto the DynamoDB-backed tests skip. With it, `tests/_dynamo.py` runs the route
tests a second time against a mocked table shaped like the one in `infra/main.tf`
(`tests/test_backend_handler_dynamodb.py` and the `*OnDynamoTests` classes). Any route that
reads or writes storage should have a test there: the in-memory store and DynamoDB disagree
about exactly the things that fail in production.

## Tools

| Script | What it does | Needs AWS |
| --- | --- | --- |
| `tools/cold_start_probe.py` | Times what each route's imports cost a cold start, from source and from bytecode | No |
| `tools/build_lambda_package.py` | Builds the package with deterministic bytecode for `-var lambda_package_dir=build/package` | No |
| `tools/deploy_lambda.py` | Starts a staged rollout of the published version, or rolls the `live` alias back | Yes |
| `tools/lambda_report.py` | Cold starts, memory and per-route latency of a deployed function, from its logs | Yes |

See `infra/SCALING.md` for when to use each.
