import binascii
import json
import logging
import os
import uuid
from base64 import b64decode
from datetime import datetime, timezone

from aria_pause import is_aria_paused
from auth import extract_user_id
from token_budget import set_user as set_token_budget_user
from responses import RouteError, error_response, not_found, ok
from security import (
    MAX_JSON_BODY_CHARS,
    is_production_like,
    redacted_health_payload,
)

# ARIA chat / router / coach only. Voice, /health, and the rest of the API stay
# up when the SSM kill switch is on. Prefixes catch /ai/feedback/* and /coach/*.
_ARIA_PAUSED_EXACT = frozenset(
    {
        ("POST", "/ai/chat"),
        ("POST", "/ai/router"),
        ("POST", "/ai/archetype"),
        ("POST", "/ai/weekly-review"),
        ("POST", "/ai/observe"),
        ("POST", "/chat/threads/current/messages"),
    }
)


def _is_aria_gated_route(method: str, path: str) -> bool:
    if (method, path) in _ARIA_PAUSED_EXACT:
        return True
    if path.startswith("/ai/feedback/"):
        return True
    if path.startswith("/coach/"):
        return True
    return False


def _aria_paused_response() -> dict:
    return {
        "statusCode": 503,
        "headers": {"content-type": "application/json"},
        "body": json.dumps({"error": "aria_paused", "message": "ARIA is paused"}),
    }


LOGGER = logging.getLogger("forge.handler")

# Base64 inflates by 4/3, so this is the encoded ceiling for a body that could
# still be under MAX_JSON_BODY_CHARS once decoded. Checked *before* decoding, so
# a 50 MB payload is rejected on its length rather than after being expanded
# into the function's memory.
MAX_ENCODED_BODY_CHARS = (MAX_JSON_BODY_CHARS * 4) // 3 + 4


def _parse_json_body(event: dict) -> dict:
    body = event.get("body")
    if not body:
        return {}

    # A dict body only happens when something upstream already parsed it (test
    # harnesses, direct invokes). Checked before the base64 branch because
    # b64decode raises TypeError on a dict.
    if isinstance(body, dict):
        return body

    if isinstance(body, str) and len(body) > MAX_ENCODED_BODY_CHARS:
        raise RouteError(413, "Request body too large.")

    if event.get("isBase64Encoded"):
        try:
            decoded = b64decode(body, validate=True)
        except (binascii.Error, ValueError, TypeError) as exc:
            raise RouteError(400, "Request body is not valid base64.") from exc
        try:
            # Split from the decode above deliberately: UnicodeDecodeError is a
            # subclass of ValueError, so a single combined `except` would
            # swallow it into the base64 message and mislead the client.
            body = decoded.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise RouteError(400, "Request body must be UTF-8 text.") from exc

    if isinstance(body, str) and len(body) > MAX_JSON_BODY_CHARS:
        raise RouteError(413, "Request body too large.")

    try:
        parsed = json.loads(body)
    except (json.JSONDecodeError, TypeError, ValueError) as exc:
        raise RouteError(400, "Request body must be valid JSON.") from exc

    # json.loads happily returns a list, a string, a number, or None. Every
    # route downstream calls body.get(...), so anything but an object used to
    # escape the handler as an AttributeError and surface as a bare 502 — a
    # client only had to send `[]` to reach it.
    if not isinstance(parsed, dict):
        raise RouteError(400, "Request body must be a JSON object.")

    return parsed


def _query_int(event: dict, name: str, default: int, *, minimum: int = 1, maximum: int = 365) -> int:
    params = event.get("queryStringParameters") or {}
    try:
        value = int(params.get(name, default))
    except (TypeError, ValueError):
        return default
    return max(minimum, min(maximum, value))


def _route(event, _context):
    # Lazy per-route imports: a /health or /dashboard cold start must not pay
    # for aria_engine + biometrics + Bedrock router at module load.
    set_token_budget_user(None)
    request_context = event.get("requestContext", {})
    http_context = request_context.get("http", {})
    method = http_context.get("method", "GET")
    path = http_context.get("path", "/")
    if path != "/":
        path = path.rstrip("/")

    # ARIA kill switch: 503 before any model/router call or ARIA Dynamo write.
    # Voice (/ai/voice/*), /health, and non-ARIA routes are not gated.
    if _is_aria_gated_route(method, path) and is_aria_paused():
        return _aria_paused_response()

    # --- Health check (no auth) — never inventory infra in production ---
    if method == "GET" and path == "/health":
        if is_production_like() and os.getenv("FORGE_HEALTH_VERBOSE", "").lower() not in {
            "1",
            "true",
            "yes",
        }:
            return ok(redacted_health_payload())
        from ai_router import default_models, humanize_bytes, bedrock_enabled

        models = default_models()
        return ok({
            "status": "ok",
            "service": "forge-backend",
            "environment": os.getenv("ENVIRONMENT", "unknown"),
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "resources": {
                "appDataTable": os.getenv("APP_DATA_TABLE_NAME"),
                "uploadsBucket": os.getenv("UPLOADS_BUCKET_NAME"),
                "userPoolId": os.getenv("USER_POOL_ID"),
            },
            "router": {
                "bedrockEnabled": bedrock_enabled(),
                "maxPackageBytes": 10 * 1024 * 1024 * 1024,
                "maxPackageHuman": humanize_bytes(10 * 1024 * 1024 * 1024),
                "defaultStartModel": {
                    "slot": models[0].slot,
                    "name": models[0].name,
                    "modelId": models[0].model_id,
                },
                "models": [
                    {"slot": m.slot, "name": m.name, "modelId": m.model_id}
                    for m in models
                ],
            },
        })

    # Public product shelf — not user data. The phone merges this onto the
    # bundled catalog so a new SKU can appear without an App Store release.
    if method == "GET" and path == "/devices/catalog":
        from routes import devices

        return devices.handle_get_devices_catalog()

    # 30-day context links open without sign-in: the person deleted their
    # data and may be on a new phone. The decryption key is in the link's
    # fragment and never reaches this server; these routes only check the
    # link's age and hand out ciphertext.
    if method == "GET" and path.startswith("/context/link/"):
        from routes import context_link

        file_id = context_link.link_id_from_path(path, file=True)
        if file_id is not None:
            return context_link.handle_get_context_link_file(file_id)
        page_id = context_link.link_id_from_path(path, file=False)
        if page_id is not None:
            return context_link.handle_get_context_link_page(page_id)
        return not_found(method, path)

    # --- AI router (authenticated; no cross-user data in request) ---
    if method == "POST" and path == "/ai/router":
        try:
            from ai_router import AIRouter, RouteRequest, RoutingError, bedrock_enabled

            # Require auth so the multi-model path cannot be used anonymously for cost abuse.
            set_token_budget_user(extract_user_id(event, required=True))
            # Gate Bedrock the same way /ai/chat is gated: with the flag off, this
            # route never constructs the router or reaches Amazon Bedrock. The
            # gateway enforces the same rule as defense-in-depth.
            if not bedrock_enabled():
                raise RouteError(
                    503,
                    "Live AI routing is disabled. Set ARIA_BEDROCK_ENABLED to enable Amazon Bedrock.",
                    code="bedrock_disabled",
                )
            payload = _parse_json_body(event)
            # Same health-data inspection as the authenticated AI surface.
            # This route used to return before inspect_request, so a health
            # payload reached Bedrock without the leak guard (BH-02).
            from services import health_leak_guard

            health_leak_guard.inspect_request(method, path, payload)
            request = RouteRequest.from_payload(payload)
            router = AIRouter()
            return ok(router.route(request))
        except RouteError as exc:
            return error_response(exc)
        except RoutingError as exc:
            return error_response(RouteError(exc.status_code, exc.args[0]))

    # --- Authenticated surface (identity from JWT / authorizer only) ---
    try:
        user_id = extract_user_id(event)
        set_token_budget_user(user_id)
        body = _parse_json_body(event) if method in ("POST", "PUT", "PATCH") else {}
        from services import health_leak_guard

        health_leak_guard.inspect_request(method, path, body)

        # AI routes: always bind to authenticated principal (ignore spoofed body user_id)
        if method == "POST" and path == "/ai/archetype":
            from routes import aria

            return aria.handle_post_ai_archetype(body, user_id=user_id)

        if method == "POST" and path == "/ai/chat":
            from routes import aria

            return aria.handle_post_ai_chat(body, user_id=user_id)

        if method == "GET" and path == "/ai/voice":
            from routes import aria

            return aria.handle_get_ai_voice(
                body,
                user_id=user_id,
                query=event.get("queryStringParameters") or {},
            )

        if method == "PUT" and path == "/ai/voice":
            from routes import aria

            return aria.handle_put_ai_voice(body, user_id=user_id)

        if method == "POST" and path == "/ai/weekly-review":
            from routes import aria

            return aria.handle_post_ai_weekly_review(body, user_id=user_id)

        if method == "POST" and path == "/ai/observe":
            from routes import biometrics

            return biometrics.handle_post_observe(body, user_id=user_id)

        if method == "POST" and path == "/ai/feedback/reaction":
            from routes import aria

            return aria.handle_post_feedback_reaction(body, user_id=user_id)

        if method == "POST" and path == "/ai/feedback/plan-outcome":
            from routes import aria

            return aria.handle_post_feedback_plan_outcome(body, user_id=user_id)

        if method == "GET" and path == "/me":
            from routes import profile

            return profile.handle_get_me(user_id)

        if method == "PUT" and path == "/me/profile":
            from routes import profile

            return profile.handle_put_profile(user_id, body)

        if method == "GET" and path == "/dashboard/today":
            from routes import dashboard

            return dashboard.handle_get_dashboard_today(user_id)

        if method == "POST" and path == "/intelligence/today":
            from routes import intelligence

            return intelligence.handle_post_intelligence_today(body, user_id)

        if method == "POST" and path == "/intelligence/workout-cue":
            from routes import intelligence

            return intelligence.handle_post_intelligence_workout_cue(body, user_id)

        if method == "GET" and path == "/sleep":
            from routes import sleep

            days = _query_int(event, "days", 14, maximum=90)
            return sleep.handle_get_sleep(user_id, days)

        if method == "POST" and path == "/sleep/sessions":
            from routes import sleep

            return sleep.handle_post_sleep_sessions(user_id, body)

        if method == "POST" and path == "/sleep/environment-check":
            from routes import sleep

            return sleep.handle_post_sleep_environment_check(body, user_id=user_id)

        if method == "GET" and path == "/workouts/today":
            from routes import workouts

            return workouts.handle_get_workouts_today(user_id)

        if method == "GET" and path == "/workouts/history":
            from routes import workouts

            days = _query_int(event, "days", 30, maximum=365)
            return workouts.handle_get_workouts_history(user_id, days)

        if method == "POST" and path == "/workouts/logs":
            from routes import workouts

            return workouts.handle_post_workout_log(user_id, body)

        if method == "POST" and path == "/workouts/form-check":
            from routes import form_check

            return form_check.handle_post_form_check(body, user_id=user_id)

        if method == "GET" and path == "/progress/summary":
            from routes import progress

            days = _query_int(event, "days", 30, maximum=365)
            return progress.handle_get_progress_summary(user_id, days)

        if method == "GET" and path == "/chat/threads/current":
            from routes import chat

            return chat.handle_get_chat_thread(user_id)

        if method == "POST" and path == "/chat/threads/current/messages":
            from routes import chat

            return chat.handle_post_chat_message(user_id, body)

        if method == "POST" and path == "/health/batch":
            from routes import health

            return health.handle_post_health_batch(user_id, body)

        # Future public base path is /v1/ingest/url. Both names hit this handler
        # so clients can switch without a Terraform change (ANY /{proxy+}).
        if method == "POST" and path in ("/ingest/url", "/v1/ingest/url"):
            from routes import ingest

            return ingest.handle_post_ingest_url(user_id, body)

        if method == "POST" and path == "/coach/messages":
            from routes import coach

            return coach.handle_post_coach_message(user_id, body)

        if method == "POST" and path == "/coach/workout-plan":
            from routes import coach

            return coach.handle_post_coach_workout_plan(user_id, body)

        if method == "POST" and path == "/coach/sleep-insight":
            from routes import coach

            return coach.handle_post_coach_sleep_insight(user_id, body)

        if method == "POST" and path == "/coach/progress-review":
            from routes import coach

            return coach.handle_post_coach_progress_review(user_id, body)

        if method == "POST" and path == "/watch/aria/suggest":
            from routes import watch

            return watch.handle_post_watch_aria_suggest(body, user_id)

        if method == "POST" and path == "/devices/catalog/seen":
            from routes import devices

            return devices.handle_post_devices_seen(body)

        if method == "POST" and path.startswith("/integrations/") and path.endswith("/sync"):
            from routes import integrations

            provider = path[len("/integrations/"):-len("/sync")]
            if provider and "/" not in provider:
                return integrations.handle_post_integration_sync(user_id, provider, body)

        # Apple Cycle PDF: presigned PUT/GET only. No Dynamo. No PDF body in Lambda.
        if method == "POST" and path == "/cycle/report-upload":
            from routes import cycle

            return cycle.handle_post_cycle_report_upload(user_id, body)

        # 30-day context-file link: presigned PUT for ciphertext only. The key
        # stays in the link's fragment on the phone. No Dynamo.
        if method == "POST" and path == "/context/link-upload":
            from routes import context_link

            return context_link.handle_post_context_link_upload(
                user_id, body, base_url=context_link.public_base_url(event)
            )

    except RouteError as exc:
        return error_response(exc)
    except PermissionError as exc:
        return error_response(RouteError(403, str(exc) or "Forbidden."))

    return not_found(method, path)


def _describe(event: dict) -> tuple[str, str]:
    """Method and path for a log line, from an event that may be anything.

    Deliberately total. This runs on the error path, and an exception raised
    while describing an error would replace a useful 500 with an opaque one.
    """
    try:
        http = (event or {}).get("requestContext", {}).get("http", {})
        return str(http.get("method", "?"))[:16], str(http.get("path", "?"))[:256]
    except Exception:  # noqa: BLE001 - the log line is not worth a second failure
        return "?", "?"


def handler(event, context=None):
    """Public entry point. Nothing escapes this function.

    An unhandled exception here is not merely a stack trace in a log: API
    Gateway turns it into a bare 502 with no body a client can act on, and the
    traceback — which quotes request content — lands in CloudWatch. Before this
    boundary existed, a request body of ``[]`` was enough to reach that path,
    because every route calls ``body.get(...)`` and ``json.loads`` will happily
    return a list.

    Unexpected failures get a stable JSON shape and a correlation id. The
    exception text itself is logged, never returned; it can carry user data or
    infrastructure detail and neither belongs in a client response.
    """
    request_id = getattr(context, "aws_request_id", None) or uuid.uuid4().hex
    try:
        return _route(event, context)
    except RouteError as exc:
        return error_response(exc)
    except PermissionError as exc:
        return error_response(RouteError(403, str(exc) or "Forbidden."))
    except Exception as exc:  # noqa: BLE001 - this is the boundary; it catches everything
        method, path = _describe(event)
        from aria_core.privacy import redact_for_log

        # LOGGER.exception dumps a traceback whose frames can quote request
        # content into CloudWatch. Log a sanitized summary only (BH-01).
        LOGGER.error(
            "Unhandled error serving %s %s (request %s) type=%s: %s",
            method,
            path,
            request_id,
            type(exc).__name__,
            redact_for_log(exc),
        )
        return error_response(
            RouteError(
                500,
                "Something went wrong on our side.",
                code="internal_error",
            )
        )
