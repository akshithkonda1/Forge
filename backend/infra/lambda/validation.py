"""Write-side validation shared by the routes that persist client objects.

A stored item is read by code that trusts it: sort keys are compared as
strings, scores go through ``float()``, and whatever a client sent comes back
out through every list endpoint. So a client object is never stored as-is.
Each write route names the fields it keeps (``FieldSpec``), everything else is
dropped, and the parts that become a sort key are parsed first.
"""

from __future__ import annotations

import json
import math
import re
from dataclasses import dataclass
from datetime import date, datetime, timezone
from typing import Any, Callable

from http_responses import RouteError

# Serialized size ceilings for one stored object. DynamoDB's own limit is
# 400 KB per item; these keep a single row cheap to read and a list endpoint
# bounded. Sized from the shared contract, not from what a client could send.
MAX_WORKOUT_BYTES = 32_000
MAX_SLEEP_BYTES = 4_000
MAX_PROFILE_BYTES = 16_000

MAX_PROFILE_FIELDS = 64
MAX_EXERCISES = 100

_FIELD_NAME = re.compile(r"[A-Za-z][A-Za-z0-9_]{0,63}")
_DATE = re.compile(r"\d{4}-\d{2}-\d{2}")

# Keep in sync with ``SourceProvider`` in shared/api-contracts.ts, plus the
# vendor sources routes/health.py already names.
VALID_SOURCES = frozenset(
    {
        "apple-health",
        "oura",
        "whoop",
        "garmin",
        "strava",
        "manual",
        "ultrahuman",
        "withings",
        "inbody",
        "fitbit",
        "eight-sleep",
        "polar",
    }
)


def _bad(message: str) -> RouteError:
    return RouteError(400, message, code="validation_error")


def is_number(value: Any) -> bool:
    """A finite JSON number. ``True`` is an int in Python and is not a number here."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return False
    return math.isfinite(value)


def parse_iso_date(raw: Any, *, field: str) -> str:
    """``YYYY-MM-DD`` for a real calendar day, or a 400."""
    text = str(raw or "").strip()
    if not _DATE.fullmatch(text):
        raise _bad(f"'{field}' must be a date in YYYY-MM-DD form.")
    try:
        return date.fromisoformat(text).isoformat()
    except ValueError as exc:
        raise _bad(f"'{field}' is not a real calendar date.") from exc


def parse_iso_instant(raw: Any, *, field: str) -> str:
    """Normalize an ISO-8601 timestamp (or bare date) to a sortable UTC string.

    The result is used as a sort key, so two spellings of the same instant
    (``18:00:00+00:00``, ``13:00:00-05:00``, ``18:00:00Z``) must collapse to
    one value and every value must order correctly as text. A bare date stays
    a bare date; it sorts before any instant on that day.
    """
    text = str(raw or "").strip()
    if not text or len(text) > 40:
        raise _bad(f"'{field}' must be an ISO-8601 timestamp.")
    if _DATE.fullmatch(text):
        return parse_iso_date(text, field=field)
    candidate = text[:-1] + "+00:00" if text[-1] in "zZ" else text
    try:
        parsed = datetime.fromisoformat(candidate)
    except ValueError as exc:
        raise _bad(f"'{field}' must be an ISO-8601 timestamp.") from exc
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_source(raw: Any, *, field: str, default: str = "manual") -> str:
    text = str(raw or "").strip().lower() or default
    if text not in VALID_SOURCES:
        raise _bad(f"'{field}' is not a supported source.")
    return text


def enforce_size(value: Any, *, max_bytes: int, what: str) -> None:
    try:
        size = len(json.dumps(value, allow_nan=False, separators=(",", ":")).encode("utf-8"))
    except (TypeError, ValueError) as exc:
        raise _bad(f"'{what}' contains a value that cannot be stored.") from exc
    if size > max_bytes:
        raise RouteError(413, f"'{what}' is too large.", code="item_too_large")


# --- Field specs ---------------------------------------------------------------


@dataclass(frozen=True)
class FieldSpec:
    """One field a route keeps, and the check its value must pass."""

    name: str
    check: Callable[[Any, str], Any]


def text(max_chars: int) -> Callable[[Any, str], Any]:
    def check(value: Any, path: str) -> str:
        if not isinstance(value, str):
            raise _bad(f"'{path}' must be a string.")
        if len(value) > max_chars:
            raise _bad(f"'{path}' must be at most {max_chars} characters.")
        return value

    return check


def number(minimum: float | None = None, maximum: float | None = None) -> Callable[[Any, str], Any]:
    def check(value: Any, path: str) -> Any:
        if not is_number(value):
            raise _bad(f"'{path}' must be a number.")
        if minimum is not None and value < minimum:
            raise _bad(f"'{path}' must be at least {minimum}.")
        if maximum is not None and value > maximum:
            raise _bad(f"'{path}' must be at most {maximum}.")
        return value

    return check


def number_or_text(max_chars: int) -> Callable[[Any, str], Any]:
    """``Exercise.reps`` is ``number | string`` in the contract ("8-10", "AMRAP")."""

    def check(value: Any, path: str) -> Any:
        if is_number(value):
            return value
        return text(max_chars)(value, path)

    return check


def text_list(max_items: int, max_chars: int) -> Callable[[Any, str], Any]:
    def check(value: Any, path: str) -> list[str]:
        if not isinstance(value, list) or len(value) > max_items:
            raise _bad(f"'{path}' must be a list of at most {max_items} strings.")
        return [text(max_chars)(item, f"{path}[{index}]") for index, item in enumerate(value)]

    return check


def object_list(specs: tuple[FieldSpec, ...], max_items: int) -> Callable[[Any, str], Any]:
    def check(value: Any, path: str) -> list[dict[str, Any]]:
        if not isinstance(value, list) or len(value) > max_items:
            raise _bad(f"'{path}' must be a list of at most {max_items} objects.")
        cleaned = []
        for index, item in enumerate(value):
            if not isinstance(item, dict):
                raise _bad(f"'{path}[{index}]' must be an object.")
            cleaned.append(keep_fields(item, specs, path=f"{path}[{index}]"))
        return cleaned

    return check


def keep_fields(
    payload: dict[str, Any],
    specs: tuple[FieldSpec, ...],
    *,
    path: str,
) -> dict[str, Any]:
    """The subset of ``payload`` named by ``specs``, each value checked.

    Unknown fields are dropped, not rejected: an older server must not refuse a
    newer client's request over a field it does not know yet. ``None`` is
    treated as absent.
    """
    cleaned: dict[str, Any] = {}
    for spec in specs:
        value = payload.get(spec.name)
        if value is None:
            continue
        cleaned[spec.name] = spec.check(value, f"{path}.{spec.name}")
    return cleaned


# --- Shapes ----------------------------------------------------------------------

_EXERCISE_FIELDS = (
    FieldSpec("id", text(80)),
    FieldSpec("name", text(120)),
    FieldSpec("sets", number(0, 1000)),
    FieldSpec("reps", number_or_text(40)),
    FieldSpec("weight", number(0, 100_000)),
    FieldSpec("restSeconds", number(0, 86_400)),
    FieldSpec("notes", text(500)),
)

# ``WorkoutHistory`` in shared/api-contracts.ts, plus the fields scoring.py and
# the coach context read off a stored log.
WORKOUT_LOG_FIELDS = (
    FieldSpec("id", text(80)),
    FieldSpec("startedAt", text(40)),
    FieldSpec("endedAt", text(40)),
    FieldSpec("date", text(40)),
    FieldSpec("name", text(120)),
    FieldSpec("type", text(40)),
    FieldSpec("duration", number(0, 100_000)),
    FieldSpec("volume", number(0, 100_000_000)),
    FieldSpec("intensity", text(40)),
    FieldSpec("source", text(40)),
    FieldSpec("notes", text(2_000)),
    FieldSpec("exercises", object_list(_EXERCISE_FIELDS, MAX_EXERCISES)),
)

# ``SleepData`` in shared/api-contracts.ts, and nothing beyond it. Heart
# metrics are deliberately absent: readiness.py will read ``hrv`` and
# ``restingHR`` off a night if they are there, but health samples stay on the
# phone, so this route does not keep them.
SLEEP_SESSION_FIELDS = (
    FieldSpec("date", text(10)),
    FieldSpec("source", text(40)),
    FieldSpec("sources", text_list(12, 40)),
    FieldSpec("totalHours", number(0, 48)),
    FieldSpec("deepMinutes", number(0, 2_880)),
    FieldSpec("remMinutes", number(0, 2_880)),
    FieldSpec("lightMinutes", number(0, 2_880)),
    FieldSpec("awakeMinutes", number(0, 2_880)),
    FieldSpec("score", number(0, 100)),
    FieldSpec("bedtime", text(40)),
    FieldSpec("wakeTime", text(40)),
)


def clean_profile_patch(patch: dict[str, Any]) -> dict[str, Any]:
    """A profile patch with safe field names, bounded in count and size.

    The profile is the user's own document and clients add fields to it ahead
    of the shared contract, so this is not an allowlist. It does refuse the
    attributes the server owns, names DynamoDB could not address, and a patch
    large enough to be something other than a profile.
    """
    from storage.keys import RESERVED_ATTRIBUTES

    if len(patch) > MAX_PROFILE_FIELDS:
        raise _bad(f"'profile' may set at most {MAX_PROFILE_FIELDS} fields at once.")
    cleaned: dict[str, Any] = {}
    for name, value in patch.items():
        if not isinstance(name, str) or not _FIELD_NAME.fullmatch(name):
            raise _bad("'profile' field names must be letters, digits and underscores.")
        if name in RESERVED_ATTRIBUTES:
            continue
        cleaned[name] = value
    if "timezone" in cleaned and cleaned["timezone"] is not None:
        from request_context import validate_timezone_name

        zone = validate_timezone_name(cleaned["timezone"])
        if zone is None:
            raise _bad("'profile.timezone' must be an IANA time zone name such as America/Chicago.")
        cleaned["timezone"] = zone
    enforce_size(cleaned, max_bytes=MAX_PROFILE_BYTES, what="profile")
    return cleaned
