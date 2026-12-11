"""Per-request context: who is asking, and what day it is for them.

"Today" used to be ``date.today()`` on the server. Lambda runs in UTC, so a
user in US Central got tomorrow's plan and readiness row from 6 pm onward.
The day a plan belongs to is the user's day, so the request has to carry it.

Resolution order for the user's time zone:

1. ``X-Forge-Timezone`` — an IANA name (``America/Chicago``).
2. ``X-Forge-UTC-Offset-Minutes`` — signed minutes east of UTC. Clients send
   both; the offset is the fallback when the runtime has no zone database.
3. ``timezone`` on the stored profile, read at most once per request.
4. The server's own clock, which is what every caller got before.

Context variables, not module globals: the local dev server handles requests
on threads, and one request's zone must not leak into another's.
"""

from __future__ import annotations

import contextvars
import re
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone, tzinfo
from typing import Any

TIMEZONE_HEADER = "x-forge-timezone"
UTC_OFFSET_HEADER = "x-forge-utc-offset-minutes"

# UTC-12:00 .. UTC+14:00 covers every zone in use.
_MIN_OFFSET_MINUTES = -12 * 60
_MAX_OFFSET_MINUTES = 14 * 60

_ZONE_NAME = re.compile(r"[A-Za-z][A-Za-z0-9_+\-]{0,31}(?:/[A-Za-z0-9_+\-]{1,32}){0,2}")


@dataclass
class RequestContext:
    request_id: str = ""
    user_id: str = ""
    zone: tzinfo | None = None
    zone_source: str = "server"
    profile_zone_checked: bool = False
    extras: dict[str, Any] = field(default_factory=dict)


_current: contextvars.ContextVar[RequestContext | None] = contextvars.ContextVar(
    "forge_request_context", default=None
)


def validate_timezone_name(raw: Any) -> str | None:
    """The IANA name if it is well formed and known to this runtime, else ``None``."""
    name = str(raw or "").strip()
    if not name or not _ZONE_NAME.fullmatch(name):
        return None
    return name if _load_zone(name) is not None else None


def _load_zone(name: str) -> tzinfo | None:
    try:
        from zoneinfo import ZoneInfo

        return ZoneInfo(name)
    except Exception:  # noqa: BLE001 - unknown key, missing tz database, bad path
        return None


def _zone_from_offset(raw: Any) -> tzinfo | None:
    try:
        minutes = int(str(raw).strip())
    except (TypeError, ValueError):
        return None
    if not _MIN_OFFSET_MINUTES <= minutes <= _MAX_OFFSET_MINUTES:
        return None
    return timezone(timedelta(minutes=minutes))


def _zone_from_headers(headers: dict[str, Any]) -> tuple[tzinfo | None, str]:
    lowered = {str(key).lower(): value for key, value in (headers or {}).items()}
    name = str(lowered.get(TIMEZONE_HEADER) or "").strip()
    if name and _ZONE_NAME.fullmatch(name):
        zone = _load_zone(name)
        if zone is not None:
            return zone, "header"
    offset = lowered.get(UTC_OFFSET_HEADER)
    if offset not in (None, ""):
        zone = _zone_from_offset(offset)
        if zone is not None:
            return zone, "header_offset"
    return None, "server"


def begin(event: dict | None, *, request_id: str = "") -> RequestContext:
    """Start a request. Called once by the handler before routing."""
    headers = (event or {}).get("headers") if isinstance(event, dict) else None
    zone, source = _zone_from_headers(headers if isinstance(headers, dict) else {})
    context = RequestContext(request_id=request_id, zone=zone, zone_source=source)
    _current.set(context)
    return context


def end() -> None:
    _current.set(None)


def current() -> RequestContext | None:
    return _current.get()


def set_user(user_id: str) -> None:
    context = _current.get()
    if context is not None:
        context.user_id = user_id or ""


def _profile_zone(context: RequestContext) -> tzinfo | None:
    """The zone saved on the profile. One storage read per request, at most."""
    if context.profile_zone_checked or not context.user_id:
        return None
    context.profile_zone_checked = True
    try:
        from storage import dynamodb, keys

        profile = dynamodb.get_item(**keys.profile_key(context.user_id)) or {}
    except Exception:  # noqa: BLE001 - a date must never fail a request
        return None
    name = str(profile.get("timezone") or "").strip()
    if not name or not _ZONE_NAME.fullmatch(name):
        return None
    return _load_zone(name)


def user_zone() -> tzinfo | None:
    """The requesting user's time zone, or ``None`` when nothing supplied one."""
    context = _current.get()
    if context is None:
        return None
    if context.zone is None:
        zone = _profile_zone(context)
        if zone is not None:
            context.zone = zone
            context.zone_source = "profile"
    return context.zone


def user_now() -> datetime:
    zone = user_zone()
    if zone is None:
        return datetime.now().astimezone()
    return datetime.now(timezone.utc).astimezone(zone)


def user_today() -> date:
    """Today's date where the user is. Falls back to the server's local date."""
    zone = user_zone()
    if zone is None:
        return date.today()
    return datetime.now(timezone.utc).astimezone(zone).date()
