"""Offline mode: plan a stretch without signal, then catch up afterwards.

``POST /ai/offline-pack`` — before the person leaves, the phone sends the
window (dates and an optional reason). Python plans every day and returns the
pack the phone follows offline. The reason is kept as a short-term memory that
expires when the window ends, so ARIA can ask how the trip went.

``POST /ai/offline-recap`` — after the window, the phone reports which rule it
picked each day and how many chats ran on the phone. That becomes a short-term
memory note, so the cloud brain picks up where the phone left off.

Neither route receives health data. The phone evaluates the rules against its
own readings; only dates, the reason and rule ids reach the server.
"""

from __future__ import annotations

from datetime import datetime, time, timedelta, timezone
from typing import Any

import request_context
from aria_core import offline_pack
from http_responses import RouteError, ok
from routes.aria import sanitize_user_memory_text
from services import editable_memory
from services.aria_context import CoachContextEngine

_context = CoachContextEngine()

MAX_RECAP_TURNS = 10_000


def _window(body: dict[str, Any]):
    try:
        return offline_pack.parse_window(body, today=request_context.user_today())
    except offline_pack.OfflineWindowError as exc:
        raise RouteError(400, str(exc), code="validation_error") from exc


def _safe_reason(window):
    """Drop a reason the memory filter refuses rather than storing it."""
    if not window.reason:
        return window
    cleaned = sanitize_user_memory_text(window.reason)
    return offline_pack.OfflineWindow(window.start, window.end, cleaned or None)


def _day_start(day) -> datetime:
    return datetime.combine(day, time.min, tzinfo=timezone.utc)


def _remember(user_id: str, text: str, *, event_day, expires_day, mem_id: str) -> bool:
    if not editable_memory.auto_ingest_allowed(editable_memory.get_settings(user_id)):
        return False
    item = _context.remember_short_term(
        user_id,
        text,
        source="offline",
        category="event",
        event_at=_day_start(event_day),
        expires_at=_day_start(expires_day),
        mem_id=mem_id,
    )
    return item is not None


def handle_post_offline_pack(body: dict[str, Any], *, user_id: str) -> dict:
    window = _safe_reason(_window(body))
    pack = offline_pack.build_pack(
        window,
        weekly_split=body.get("weeklySplit"),
        experience=body.get("experience") if isinstance(body.get("experience"), str) else None,
        generated_at=datetime.now(timezone.utc).isoformat(),
    )
    pack["remembered"] = _remember(
        user_id,
        offline_pack.memory_line(window),
        event_day=window.start,
        # A day of grace after the window so "how was the trip?" still lands.
        expires_day=window.end + timedelta(days=2),
        mem_id=f"offline:{window.start.isoformat()}",
    )
    return ok(pack)


def handle_post_offline_recap(body: dict[str, Any], *, user_id: str) -> dict:
    # Not parse_window: a recap describes a window that is already over, which
    # is exactly what parse_window refuses for a pack.
    try:
        start = offline_pack.parse_day(body.get("start"), "start")
        end = offline_pack.parse_day(body.get("end"), "end")
    except offline_pack.OfflineWindowError as exc:
        raise RouteError(400, str(exc), code="validation_error") from exc
    if end < start or (end - start).days + 1 > offline_pack.MAX_WINDOW_DAYS:
        raise RouteError(400, "That offline window isn't valid.", code="validation_error")
    window = _safe_reason(
        offline_pack.OfflineWindow(start, end, offline_pack.clean_reason(body.get("reason")))
    )

    followed_raw = body.get("followed")
    if not isinstance(followed_raw, list):
        raise RouteError(400, "Request body must include a 'followed' array.", code="validation_error")
    followed = [str(x) for x in followed_raw if isinstance(x, str) and x in offline_pack.RULE_IDS]
    followed = followed[: window.days]
    turns = body.get("localTurns", 0)
    local_turns = turns if isinstance(turns, int) and not isinstance(turns, bool) else 0
    local_turns = max(0, min(MAX_RECAP_TURNS, local_turns))

    line = offline_pack.recap_line(window, followed, local_turns)
    remembered = _remember(
        user_id,
        line,
        event_day=window.end,
        expires_day=request_context.user_today() + timedelta(days=7),
        mem_id=f"offline-recap:{window.start.isoformat()}",
    )
    return ok({"recap": line, "remembered": remembered})
