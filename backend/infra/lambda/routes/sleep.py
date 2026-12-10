from __future__ import annotations

from typing import Any

from responses import RouteError, ok
from security import assert_body_user_matches_auth, demo_data_enabled
from seed_data import default_sleep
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
        return [{k: v for k, v in i.items() if k not in ("pk", "sk")} for i in items]
    return default_sleep()[:days] if demo_data_enabled() else []


def handle_get_sleep(user_id: str, days: int) -> dict:
    return ok({"sleep": _load_sleep(user_id, days)})


def handle_post_sleep_sessions(user_id: str, body: dict) -> dict:
    session = body.get("session")
    if not isinstance(session, dict):
        from responses import RouteError
        raise RouteError(400, "Request body must include a 'session' object.")

    date = session.get("date", "")
    source = session.get("source", "manual")
    if not date:
        from responses import RouteError
        raise RouteError(400, "'session.date' is required.")

    # A malformed score doesn't fail here — it fails later, in an unrelated
    # read (readiness.py, coach/*, progress/summary all do
    # float(latest.get("score", 75))) once this record is the "latest" one.
    # Reject it here instead of persisting something every future reader has
    # to defend against.
    score = session.get("score")
    if score is not None and (isinstance(score, bool) or not isinstance(score, (int, float))):
        from responses import RouteError
        raise RouteError(400, "'session.score' must be a number.")

    item = {**keys.sleep_key(user_id, date, source), **session}
    dynamodb.put_item(item)
    return ok({"session": session})
