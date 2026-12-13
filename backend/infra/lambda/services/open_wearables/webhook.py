"""Receive Open Wearables webhooks: verify, find the Forge user, store what Forge stores.

Open Wearables (our own box, ``backend/infra/open_wearables.tf``) POSTs a
Svix-signed event for every sync. This module decides what happens to it:

* **Signature.** Svix / Standard Webhooks HMAC-SHA256 over
  ``{id}.{timestamp}.{raw body}``, compared in constant time, with the
  timestamp no more than five minutes from now. The secret is the
  ``WEBHOOK_SECRET`` SSM parameter the box signs with. No secret, no
  processing: the route fails closed with a 503 so Open Wearables retries
  once it is set.
* **Identity.** The Open Wearables ``user_id`` in the body is never a Forge
  identity. It is looked up in a link row written by the server when the user
  connected (``link_user``), and the user's own partition must agree. A
  deleted account, or a user who never linked, gets nothing stored.
* **What is kept.** The same things the app already keeps for the same
  events, through the same validation: sleep summaries (``/sleep/sessions``),
  workout logs (``/workouts/logs``) and provider connection status. Raw
  samples (heart rate, HRV, weight, steps and the rest) are dropped, as
  ``POST /health/batch`` drops them: health data stays on the device.
  Heart-rate fields on a workout are dropped by the workout field list.
* **Replays.** Each event id is recorded for three days, longer than Svix
  keeps retrying, so a resent event is acknowledged and not applied twice.

Logs carry the event type, provider and counts. Never a value.
"""

from __future__ import annotations

import base64
import binascii
import hashlib
import hmac
import json
import logging
import os
import time
from dataclasses import dataclass, field
from typing import Any, Callable

from http_responses import RouteError
from storage import dynamodb, keys

from .mapping import adapt_webhook, normalize_provider

LOGGER = logging.getLogger("forge.open_wearables")

# Svix rejects a signature older or newer than this; so do we.
TIMESTAMP_TOLERANCE_SECONDS = 5 * 60
# Svix retries for a little over a day. A seen-event row outlives that.
EVENT_ID_TTL_SECONDS = 3 * 24 * 60 * 60
# The Lambda's own invocation payload limit. A body past it never arrives.
MAX_BODY_BYTES = 6 * 1024 * 1024
# How long a fetched secret is reused before SSM is asked again (rotation).
SECRET_CACHE_SECONDS = 300

PROVIDER = "open-wearables"

_DISPLAY_NAMES = {
    "oura": "Oura",
    "whoop": "WHOOP",
    "garmin": "Garmin",
    "strava": "Strava",
    "polar": "Polar",
    "ultrahuman": "Ultrahuman",
    "withings": "Withings",
    "fitbit": "Fitbit",
    "eight-sleep": "Eight Sleep",
}

_secret_cache: dict[str, Any] = {"value": None, "at": 0.0}


class WebhookRejected(Exception):
    """The request is not a genuine, current Open Wearables event."""


@dataclass
class WebhookResult:
    event_type: str
    provider: str = ""
    linked: bool = False
    duplicate: bool = False
    stored: list[str] = field(default_factory=list)
    dropped_samples: int = 0
    rejected: int = 0

    def summary(self) -> dict[str, Any]:
        """What the response and the log line say. Counts and names, no values."""
        return {
            "eventType": self.event_type,
            "provider": self.provider,
            "linked": self.linked,
            "duplicate": self.duplicate,
            "stored": self.stored,
            "droppedSamples": self.dropped_samples,
            "rejected": self.rejected,
        }


# --- Secret ----------------------------------------------------------------------


def _fetch_parameter(name: str) -> str:
    import boto3  # lazy: tests and local runs never need it

    response = boto3.client("ssm").get_parameter(Name=name, WithDecryption=True)
    return str((response.get("Parameter") or {}).get("Value") or "")


def signing_secret(*, fetch: Callable[[str], str] = _fetch_parameter, now: float | None = None) -> bytes | None:
    """The webhook signing key, or None while it is unset.

    ``OPEN_WEARABLES_WEBHOOK_SECRET`` (local runs, tests) wins over the SSM
    parameter named by ``OPEN_WEARABLES_WEBHOOK_PARAMETER_NAME``. A Svix
    ``whsec_`` secret is base64 after the prefix; any other value is used as
    UTF-8 bytes. ``UNSET`` is Terraform's placeholder and counts as unset.
    """
    raw = (os.getenv("OPEN_WEARABLES_WEBHOOK_SECRET") or "").strip()
    if not raw:
        name = (os.getenv("OPEN_WEARABLES_WEBHOOK_PARAMETER_NAME") or "").strip()
        if not name:
            return None
        clock = time.monotonic() if now is None else now
        cached = _secret_cache["value"]
        if cached is None or clock - _secret_cache["at"] > SECRET_CACHE_SECONDS:
            try:
                cached = fetch(name).strip()
            except Exception:  # noqa: BLE001 - reported as "not configured", retried later
                LOGGER.error("open_wearables_secret_unreadable")
                return None
            _secret_cache.update(value=cached, at=clock)
        raw = cached
    if not raw or raw == "UNSET":
        return None
    if raw.startswith("whsec_"):
        try:
            return base64.b64decode(raw[len("whsec_"):], validate=True)
        except (binascii.Error, ValueError):
            LOGGER.error("open_wearables_secret_malformed")
            return None
    return raw.encode("utf-8")


def clear_secret_cache() -> None:
    _secret_cache.update(value=None, at=0.0)


# --- Signature -------------------------------------------------------------------


def _header(headers: dict[str, Any], *names: str) -> str:
    lowered = {str(k).lower(): v for k, v in (headers or {}).items()}
    for name in names:
        value = lowered.get(name)
        if value:
            return str(value).strip()
    return ""


def raw_body(event: dict[str, Any]) -> bytes:
    """The bytes Open Wearables signed. Never a re-serialized copy."""
    body = event.get("body")
    if body is None:
        return b""
    if not isinstance(body, str):
        raise WebhookRejected("body is not text")
    if event.get("isBase64Encoded"):
        if len(body) > (MAX_BODY_BYTES * 4) // 3 + 4:
            raise RouteError(413, "Request body too large.")
        try:
            data = base64.b64decode(body, validate=True)
        except (binascii.Error, ValueError) as exc:
            raise WebhookRejected("body is not valid base64") from exc
    else:
        data = body.encode("utf-8")
    if len(data) > MAX_BODY_BYTES:
        raise RouteError(413, "Request body too large.")
    return data


def sign(secret: bytes, event_id: str, timestamp: str, body: bytes) -> str:
    """``v1,<base64 HMAC-SHA256>`` as Svix sends it. Tests sign with this too."""
    signed = event_id.encode("utf-8") + b"." + timestamp.encode("utf-8") + b"." + body
    digest = hmac.new(secret, signed, hashlib.sha256).digest()
    return "v1," + base64.b64encode(digest).decode("ascii")


def verify(headers: dict[str, Any], body: bytes, secret: bytes, *, now: float | None = None) -> str:
    """The event id when the signature is genuine and current; raises otherwise.

    Accepts Svix (``svix-*``) and Standard Webhooks (``webhook-*``) header
    names. The signature header may list several space-separated ``v1,``
    signatures while a secret rotates; any one of them matching is enough.
    """
    event_id = _header(headers, "svix-id", "webhook-id")
    timestamp = _header(headers, "svix-timestamp", "webhook-timestamp")
    signatures = _header(headers, "svix-signature", "webhook-signature")
    if not event_id or not timestamp or not signatures:
        raise WebhookRejected("missing signature headers")
    if len(event_id) > 200:
        raise WebhookRejected("event id too long")
    try:
        sent_at = int(timestamp)
    except ValueError as exc:
        raise WebhookRejected("timestamp is not an integer") from exc
    current = time.time() if now is None else now
    if abs(current - sent_at) > TIMESTAMP_TOLERANCE_SECONDS:
        raise WebhookRejected("timestamp outside tolerance")

    expected = sign(secret, event_id, timestamp, body).split(",", 1)[1]
    for candidate in signatures.split():
        version, _, value = candidate.partition(",")
        if version == "v1" and hmac.compare_digest(value.encode("ascii", "ignore"), expected.encode("ascii")):
            return event_id
    raise WebhookRejected("signature mismatch")


# --- Identity --------------------------------------------------------------------


def link_user(cognito_sub: str, open_wearables_user_id: str) -> None:
    """Record that this Open Wearables user is this Forge user.

    Only server code that created (or looked up) the Open Wearables user for
    a signed-in caller may call this: never with an id a client supplied.
    Two rows: the lookup by Open Wearables id, and the user's own link row,
    which goes when the account is deleted. Both must agree.
    """
    sub = (cognito_sub or "").strip()
    external = (open_wearables_user_id or "").strip()
    if not sub or not external:
        raise ValueError("both ids are required")
    dynamodb.put_item(keys.owned_item(keys.open_wearables_link_key(external), {"userId": sub}))
    dynamodb.put_item(
        keys.owned_item(keys.open_wearables_user_link_key(sub), {"externalUserId": external, "linkedAt": _now_iso()})
    )


def unlink_user(cognito_sub: str) -> None:
    """Remove the lookup row for this user. Account deletion calls it."""
    forward = dynamodb.get_item(**_split(keys.open_wearables_user_link_key(cognito_sub)))
    external = str((forward or {}).get("externalUserId") or "")
    if external:
        link = keys.open_wearables_link_key(external)
        dynamodb.delete_item(link["pk"], link["sk"])


def resolve_user(open_wearables_user_id: str) -> str | None:
    """The Forge user linked to this Open Wearables user, or None."""
    external = (open_wearables_user_id or "").strip()
    if not external:
        return None
    link = dynamodb.get_item(**_split(keys.open_wearables_link_key(external)))
    sub = str((link or {}).get("userId") or "")
    if not sub:
        return None
    forward = dynamodb.get_item(**_split(keys.open_wearables_user_link_key(sub)))
    if str((forward or {}).get("externalUserId") or "") != external:
        # The account was deleted or relinked; the old lookup row is stale.
        return None
    return sub


def _split(key: dict[str, str]) -> dict[str, str]:
    return {"pk": key["pk"], "sk": key["sk"]}


# --- Replays ---------------------------------------------------------------------


def _claim_event(event_id: str) -> bool:
    """True the first time this event id is seen. False for a resend."""
    item = keys.owned_item(
        keys.open_wearables_event_key(event_id),
        {"seenAt": int(time.time())},
        ttl=int(time.time()) + EVENT_ID_TTL_SECONDS,
    )
    try:
        dynamodb.put_item(item, condition_expression="attribute_not_exists(pk)")
    except dynamodb.ConditionalCheckFailed:
        return False
    return True


def _release_event(event_id: str) -> None:
    key = keys.open_wearables_event_key(event_id)
    dynamodb.delete_item(key["pk"], key["sk"])


# --- Processing ------------------------------------------------------------------


def handle(event: dict[str, Any]) -> WebhookResult:
    """Verify one API Gateway event and apply it. Raises ``WebhookRejected``
    for a forged, stale or malformed request; ``RouteError`` for the rest."""
    secret = signing_secret()
    if secret is None:
        raise RouteError(
            503,
            "Open Wearables webhooks are not configured.",
            code="open_wearables_not_configured",
        )
    body = raw_body(event)
    event_id = verify(event.get("headers") or {}, body, secret)

    try:
        payload = json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise WebhookRejected("body is not JSON") from exc
    if not isinstance(payload, dict):
        raise WebhookRejected("body is not a JSON object")

    event_type = str(payload.get("type") or "")[:80]
    result = WebhookResult(event_type=event_type)

    from services import health_leak_guard

    if health_leak_guard.writes_blocked():
        raise RouteError(
            423,
            "Health leak quarantine is set. Writes are refused until it is clear.",
            code="health_quarantine_block",
        )

    data = payload.get("data") if isinstance(payload.get("data"), dict) else {}
    external = str(data.get("user_id") or payload.get("user_id") or "")
    sub = resolve_user(external)
    if sub is None:
        # Acknowledged, not retried: Open Wearables has nothing better to do
        # with it, and a retry would find the same missing link.
        _log(result)
        return result
    result.linked = True

    if not _claim_event(event_id):
        result.duplicate = True
        _log(result)
        return result

    try:
        _apply(payload, sub, result)
    except Exception:
        # Let the retry through: the writes are keyed, so applying again is safe.
        _release_event(event_id)
        raise
    _log(result)
    return result


def _apply(payload: dict[str, Any], sub: str, result: WebhookResult) -> None:
    adapted = adapt_webhook(payload, cognito_sub=sub)
    result.provider = (adapted.connection or {}).get("provider") or _provider_of(payload)
    result.rejected = len(adapted.rejected)
    # Every sample is dropped. Sessions below are stored as their own rows.
    result.dropped_samples = len(adapted.observe.get("samples") or [])

    from routes import sleep as sleep_routes
    from routes import workouts as workout_routes

    if adapted.connection is not None:
        _store_connection(sub, adapted.connection, result)
    if adapted.sleep_session is not None:
        _store(result, "sleep", lambda: sleep_routes.handle_post_sleep_sessions(sub, {"session": adapted.sleep_session}))
    if adapted.workout is not None:
        workout = dict(adapted.workout)
        workout["id"] = workout.pop("externalId", None)
        _store(result, "workout", lambda: workout_routes.handle_post_workout_log(sub, {"workout": workout}))


def _store(result: WebhookResult, what: str, write: Callable[[], Any]) -> None:
    try:
        write()
    except RouteError as exc:
        if exc.status_code >= 500:
            raise
        # A payload the app's own validation refuses is not worth a retry.
        result.rejected += 1
        return
    result.stored.append(what)


def _store_connection(sub: str, connection: dict[str, Any], result: WebhookResult) -> None:
    from validation import VALID_SOURCES

    provider = str(connection.get("provider") or "")
    if provider not in VALID_SOURCES:
        result.rejected += 1
        return
    status = connection.get("status")
    if status not in {"connected", "needs-auth"}:
        result.rejected += 1
        return
    # Shaped like IntegrationConnection in shared/api-contracts.ts: the
    # dashboard and GET /me return these rows to the apps as they are.
    attributes = {
        "provider": provider,
        "displayName": _DISPLAY_NAMES.get(provider, provider.replace("-", " ").title()),
        "status": status,
        "lastSyncedAt": connection.get("at") or _now_iso(),
        "via": PROVIDER,
    }
    dynamodb.put_item(keys.owned_item(keys.connection_key(sub, provider), attributes))
    result.stored.append("connection")


def _provider_of(payload: dict[str, Any]) -> str:
    data = payload.get("data") if isinstance(payload.get("data"), dict) else {}
    source = data.get("source")
    raw = source.get("provider") if isinstance(source, dict) else data.get("provider")
    return normalize_provider(str(raw or "")) if raw else ""


def _now_iso() -> str:
    from datetime import datetime, timezone

    return datetime.now(timezone.utc).isoformat()


def _log(result: WebhookResult) -> None:
    summary = result.summary()
    LOGGER.info(
        "open_wearables_webhook type=%s provider=%s linked=%s duplicate=%s stored=%s dropped_samples=%d rejected=%d",
        summary["eventType"],
        summary["provider"],
        summary["linked"],
        summary["duplicate"],
        ",".join(summary["stored"]) or "-",
        summary["droppedSamples"],
        summary["rejected"],
    )
