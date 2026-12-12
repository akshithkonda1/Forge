from __future__ import annotations

from typing import Any

from http_responses import RouteError, ok
from security import assert_body_user_matches_auth, demo_data_enabled
from seed_data import default_sleep
import validation
from aria_core import aria_engine
from storage import dynamodb, keys


def handle_post_sleep_environment_check(body: dict[str, Any], *, user_id: str) -> dict:
    """`POST /sleep/environment-check` — bedroom photos stay on the phone.

    Same law as form-check vision: the server does not decode the frame and
    does not call Bedrock. The iPhone reads the room locally.
    """
    try:
        assert_body_user_matches_auth(body, user_id)
    except PermissionError as exc:
        raise RouteError(403, str(exc)) from exc

    raise RouteError(
        451,
        "Sleep environment photos stay on device, never go to a server.",
        code="sleep_environment_on_device",
    )


def _load_sleep(user_id: str, days: int) -> list[dict[str, Any]]:
    items = dynamodb.query_prefix_desc(keys.user_pk(user_id), "SLEEP#", limit=days)
    if items:
        return [keys.strip_reserved(i) for i in items]
    return default_sleep()[:days] if demo_data_enabled() else []


def handle_get_sleep(user_id: str, days: int) -> dict:
    return ok({"sleep": _load_sleep(user_id, days)})


def handle_post_sleep_sessions(user_id: str, body: dict) -> dict:
    session = body.get("session")
    if not isinstance(session, dict):
        raise RouteError(400, "Request body must include a 'session' object.")

    if not session.get("date"):
        raise RouteError(400, "'session.date' is required.")
    # Both parts of the sort key are parsed, not trusted: the night's date
    # must be a real calendar day and the source one of the known providers.
    night = validation.parse_iso_date(session.get("date"), field="session.date")
    source = validation.parse_source(session.get("source"), field="session.source")

    # Only the contract's fields are kept, each type-checked. A malformed
    # score used to be stored and then fail later, in an unrelated read
    # (readiness.py, coach/*, progress/summary all do
    # float(latest.get("score", 75))) once this record was the latest one.
    stored = validation.keep_fields(session, validation.SLEEP_SESSION_FIELDS, path="session")
    stored["date"] = night
    stored["source"] = source
    validation.enforce_size(stored, max_bytes=validation.MAX_SLEEP_BYTES, what="session")

    # Server-owned key: see keys.owned_item.
    dynamodb.put_item(keys.owned_item(keys.sleep_key(user_id, night, source), stored))
    return ok({"session": stored})
