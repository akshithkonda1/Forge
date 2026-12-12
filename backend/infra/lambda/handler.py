import binascii
import json
import logging
import time
import uuid
from base64 import b64decode

import request_context
import route_table
import telemetry
import token_budget
from aria_pause import is_aria_paused
from auth import extract_user_id
from http_responses import RouteError, error_response, not_found
from route_table import Request, Route
from security import MAX_JSON_BODY_CHARS, enforce_route_rate_limit

# The routes themselves live in route_table.ROUTES. This module is the
# dispatcher: it applies, in one place and in one order, what every route
# declares there.


def _is_aria_gated_route(method: str, path: str) -> bool:
    """ARIA chat / router / coach only. Voice, /health, and the rest of the API
    stay up when the SSM kill switch is on."""
    return route_table.is_aria_gated(method, path)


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


def _reject_json_constant(name: str):
    raise ValueError(f"{name} is not valid JSON")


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
        # parse_constant: Python's json accepts NaN and Infinity, which are not
        # JSON. Left in, they reach storage (DynamoDB has no such number) and
        # come back out as output no client can parse.
        parsed = json.loads(body, parse_constant=_reject_json_constant)
    except (json.JSONDecodeError, TypeError, ValueError) as exc:
        raise RouteError(400, "Request body must be valid JSON.") from exc

    # json.loads happily returns a list, a string, a number, or None. Every
    # route downstream calls body.get(...), so anything but an object used to
    # escape the handler as an AttributeError and surface as a bare 502 — a
    # client only had to send `[]` to reach it.
    if not isinstance(parsed, dict):
        raise RouteError(400, "Request body must be a JSON object.")

    return parsed


_BODY_KIND = {"object": (dict, "object"), "array": (list, "array")}


def _check_body(route: Route, body: dict) -> None:
    """The route's declared top-level fields are present and of the right kind."""
    for name, kind in route.body:
        expected, word = _BODY_KIND[kind]
        if not isinstance(body.get(name), expected):
            raise RouteError(400, f"Request body must include a '{name}' {word}.")


def _method_and_path(event: dict) -> tuple[str, str]:
    http_context = (event.get("requestContext") or {}).get("http") or {}
    method = http_context.get("method", "GET")
    path = http_context.get("path", "/")
    if path != "/":
        path = path.rstrip("/")
    return method, path


def _route(event, _context):
    """Resolve and run one request. Steps, in order, for every route:

    1. ARIA kill switch — 503 before any model call or ARIA write.
    2. Public routes run here, with no identity.
    3. Identity from the verified token, then the user's time zone.
    4. The route's own precheck, then the body, then the health-leak guard.
    5. Per-user rate limit, then declared body fields, then the handler.
    """
    token_budget.set_user(None)
    method, path = _method_and_path(event)
    route, params = route_table.match(method, path)
    context = request_context.current()
    if context is not None and route is not None:
        context.extras["route"] = route.key
        context.extras["group"] = route.group

    # ARIA kill switch: 503 before any model/router call or ARIA Dynamo write.
    # Voice (/ai/voice/*), /health, and non-ARIA routes are not gated.
    if _is_aria_gated_route(method, path) and is_aria_paused():
        return _aria_paused_response()

    query = event.get("queryStringParameters") or {}

    if route is not None and route.auth == route_table.AUTH_PUBLIC:
        request = Request(method, path, "", {}, query, params, event)
        return route.call(route.load(), request)

    # --- Authenticated surface (identity from JWT / authorizer only) ---
    user_id = extract_user_id(event)
    token_budget.set_user(user_id)
    request_context.set_user(user_id)

    if route is not None and route.precheck is not None:
        route.precheck()

    body = _parse_json_body(event) if method in ("POST", "PUT", "PATCH") else {}
    from services import health_leak_guard

    health_leak_guard.inspect_request(method, path, body)

    if route is None:
        return not_found(method, path)

    if route.rate_limit is not None:
        enforce_route_rate_limit(
            user_id,
            action=route.rate_limit.action,
            limit=route.rate_limit.limit,
            window_hours=route.rate_limit.window_hours,
        )
    _check_body(route, body)

    request = Request(method, path, user_id, body, query, params, event)
    return route.call(route.load(), request)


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


def _with_request_id(response, request_id: str) -> dict:
    """Every response carries the id the logs were written under."""
    if not isinstance(response, dict):
        return response
    headers = dict(response.get("headers") or {})
    headers["x-request-id"] = request_id
    response["headers"] = headers
    return response


def _run(event, request_id: str) -> dict:
    try:
        return _route(event, None)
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
        response = error_response(
            RouteError(
                500,
                "Something went wrong on our side.",
                code="internal_error",
            )
        )
        # The one thing a client can usefully report back to support.
        payload = json.loads(response["body"])
        payload["requestId"] = request_id
        response["body"] = json.dumps(payload)
        return response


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

    Every request, success or failure, leaves with an ``x-request-id`` header
    and one structured log line (see ``telemetry``).
    """
    request_id = getattr(context, "aws_request_id", None) or uuid.uuid4().hex
    started = time.monotonic()
    cold_start = telemetry.consume_cold_start()
    if not isinstance(event, dict):
        event = {}
    request = request_context.begin(event, request_id=request_id)
    try:
        response = _with_request_id(_run(event, request_id), request_id)
    finally:
        usage = _finish_turn()
    try:
        method, path = _describe(event)
        telemetry.record_request(
            request_id=request_id,
            method=method,
            route=request.extras.get("route", "unmatched"),
            group=request.extras.get("group", "system"),
            status=int((response or {}).get("statusCode", 500)),
            latency_ms=(time.monotonic() - started) * 1000,
            user_id=request.user_id,
            cold_start=cold_start,
            zone_source=request.zone_source,
            model_usage=usage,
        )
    except Exception:  # noqa: BLE001 - telemetry must not change a response
        pass
    finally:
        request_context.end()
    return response


def _finish_turn() -> dict:
    try:
        return token_budget.finish_turn()
    except Exception:  # noqa: BLE001 - accounting must not change a response
        return {}
