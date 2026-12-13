from __future__ import annotations

from typing import Any

from http_responses import RouteError, ok
from security import demo_data_enabled
from seed_data import (
    default_personal_records,
    default_workout,
    default_workout_history,
    today_iso,
)
import validation
from services import scoring
from storage import dynamodb, keys


def _load_today_plan(user_id: str) -> dict[str, Any] | None:
    item = dynamodb.get_item(**keys.workout_plan_key(user_id, today_iso()))
    if item:
        return keys.strip_reserved(item)
    return default_workout() if demo_data_enabled() else None


def _load_history(user_id: str, days: int) -> list[dict[str, Any]]:
    items = dynamodb.query_prefix_desc(keys.user_pk(user_id), "WORKOUT#", limit=days)
    if items:
        return [keys.strip_reserved(i) for i in items]
    return default_workout_history() if demo_data_enabled() else []


def handle_get_workouts_today(user_id: str) -> dict:
    return ok({"workout": _load_today_plan(user_id)})


def handle_get_workouts_history(user_id: str, days: int) -> dict:
    workouts = _load_history(user_id, days)
    # Records come from the logs themselves; the fixture is a demo stand-in only.
    personal_records = scoring.detect_personal_records(workouts)
    if not personal_records and demo_data_enabled():
        personal_records = default_personal_records()

    return ok({
        "workouts": workouts,
        "personalRecords": personal_records,
    })


def handle_post_workout_log(user_id: str, body: dict) -> dict:
    log = body.get("workout")
    if not isinstance(log, dict):
        raise RouteError(400, "Request body must include a 'workout' object.")

    raw_started = log.get("startedAt") or log.get("date")
    if not raw_started:
        raise RouteError(400, "'workout.startedAt' is required.")
    # Parsed before it becomes a sort key: history is read newest-first by
    # comparing these strings, so two spellings of one instant must collapse
    # to one key and a free-text value must not land in the index at all.
    started_key = validation.parse_iso_instant(raw_started, field="workout.startedAt")

    # Only the fields the contract names are kept, each type-checked. A
    # malformed duration used to be stored and then fail later, in an
    # unrelated read (scoring.py's training_load_trend does
    # float(w.get("duration", 0))) once the log fell inside the trailing
    # window.
    stored = validation.keep_fields(log, validation.WORKOUT_LOG_FIELDS, path="workout")
    validation.enforce_size(stored, max_bytes=validation.MAX_WORKOUT_BYTES, what="workout")

    # The key is the server's. ``{**key, **log}`` let a ``pk``/``sk`` inside
    # the client's object replace it and write into another user's partition.
    dynamodb.put_item(keys.owned_item(keys.workout_log_key(user_id, started_key), stored))
    return ok({"workout": stored})
