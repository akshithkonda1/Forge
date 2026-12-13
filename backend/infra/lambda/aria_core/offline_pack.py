"""Offline pack: the plan ARIA hands the phone before it loses signal.

The person tells ARIA ahead of time ("I'm camping at Yosemite January 7th to
the 10th, run locally"). While the phone still has signal it asks for this
pack, and Python decides every day of the window up front: the planned
session for that weekday, plus a short, ordered list of if-then rules the
phone checks against its own morning data.

Python makes every decision. The phone only evaluates the rules, first match
wins, against numbers it already holds (last night's sleep, its readiness
score). Those numbers are never sent here: the cloud learns the dates and the
reason, not the person's health data. Android follows the same pack, so it
behaves the same way without its own copy of the coaching logic.

Stdlib only, so SimRunner and tests can import it without the Lambda.

Rule vocabulary (the phone must understand exactly this, nothing more):

- ``metric``: ``sleepHours`` (last night, hours) or ``readinessScore`` (0-100)
- ``op``: ``lt`` (strictly less than)
- a rule with ``when: null`` always matches and is always last

Thresholds match the rest of ARIA: under six hours of sleep is a short night,
and a readiness score under 50 is the Low band in ``shared/readiness.json``.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date, timedelta
from typing import Any

from . import body_library

PACK_VERSION = 1
MAX_WINDOW_DAYS = 14
MAX_LEAD_DAYS = 60
MAX_REASON_CHARS = 120

SHORT_SLEEP_HOURS = 6.0
LOW_READINESS_SCORE = 50

METRIC_SLEEP_HOURS = "sleepHours"
METRIC_READINESS = "readinessScore"
OP_LESS_THAN = "lt"

SHORT_SLEEP_STEP = (
    "Short night. Keep today to an easy 20 minutes or mobility, and get to bed early."
)
LOW_READINESS_STEP = (
    "Your body's running low today. Swap the session for an easy 20 minutes or a walk."
)
REST_DAY_STEP = "Rest day. A walk or some light mobility is plenty."


class OfflineWindowError(ValueError):
    """The requested window can't be planned. The message is safe to show."""


@dataclass(frozen=True)
class OfflineWindow:
    start: date
    end: date
    reason: str | None = None

    @property
    def days(self) -> int:
        return (self.end - self.start).days + 1

    def to_dict(self) -> dict[str, Any]:
        return {
            "start": self.start.isoformat(),
            "end": self.end.isoformat(),
            "reason": self.reason,
            "days": self.days,
        }


def parse_day(value: Any, field: str) -> date:
    if not isinstance(value, str) or not value.strip():
        raise OfflineWindowError(f"'{field}' must be a date like 2027-01-07.")
    try:
        return date.fromisoformat(value.strip()[:10])
    except ValueError as exc:
        raise OfflineWindowError(f"'{field}' must be a date like 2027-01-07.") from exc


def clean_reason(raw: Any) -> str | None:
    """One short line, no line breaks. Empty means no reason given."""
    if not isinstance(raw, str):
        return None
    text = " ".join(raw.split())
    if not text:
        return None
    return text[:MAX_REASON_CHARS].rstrip()


def parse_window(body: dict[str, Any], *, today: date) -> OfflineWindow:
    """Validate a window against the person's own today."""
    start = parse_day(body.get("start"), "start")
    end = parse_day(body.get("end"), "end")
    if end < start:
        raise OfflineWindowError("The offline window ends before it starts.")
    if end < today:
        raise OfflineWindowError("That offline window is already over.")
    if (end - start).days + 1 > MAX_WINDOW_DAYS:
        raise OfflineWindowError(f"An offline window can be at most {MAX_WINDOW_DAYS} days.")
    if (start - today).days > MAX_LEAD_DAYS:
        raise OfflineWindowError(
            f"An offline window can start at most {MAX_LEAD_DAYS} days from today."
        )
    return OfflineWindow(start=start, end=end, reason=clean_reason(body.get("reason")))


def _sun0(day: date) -> int:
    """0 = Sunday, matching ``body_library.WeekSlot.weekday``."""
    return (day.weekday() + 1) % 7


def _rule(rule_id: str, metric: str | None, value: float | None, step: str, stance: str) -> dict[str, Any]:
    when = None if metric is None else {"metric": metric, "op": OP_LESS_THAN, "value": value}
    return {"id": rule_id, "when": when, "step": step, "stance": stance}


def _planned_step(session: body_library.SessionSuggestion) -> str:
    return f"Go with {session.title.lower()} as planned."


def plan_day(
    day: date,
    *,
    split: list[body_library.WeekSlot] | None,
    experience: str,
) -> dict[str, Any]:
    """One day of the pack: the session, then the rules in the order to check them."""
    slot = body_library.slot_for(_sun0(day), split)
    session = body_library.session_from_slot(
        slot,
        experience=experience,
        reason="Planned before you went offline.",
    )
    if slot.is_rest:
        # Already the easy option, so a short night changes nothing.
        rules = [_rule("planned", None, None, REST_DAY_STEP, "rest")]
    else:
        rules = [
            _rule("short_sleep", METRIC_SLEEP_HOURS, SHORT_SLEEP_HOURS, SHORT_SLEEP_STEP, "protect"),
            _rule("low_readiness", METRIC_READINESS, LOW_READINESS_SCORE, LOW_READINESS_STEP, "protect"),
            _rule("planned", None, None, _planned_step(session), "proceed"),
        ]
    return {
        "date": day.isoformat(),
        "weekday": slot.weekday,
        "isRest": slot.is_rest,
        "session": session.to_dict(),
        "rules": rules,
    }


def build_pack(
    window: OfflineWindow,
    *,
    weekly_split: Any = None,
    experience: str | None = None,
    generated_at: str,
) -> dict[str, Any]:
    split = body_library.parse_split(weekly_split) if weekly_split else None
    exp = (experience or "intermediate").strip().lower() or "intermediate"
    days = [
        plan_day(window.start + timedelta(days=offset), split=split, experience=exp)
        for offset in range(window.days)
    ]
    return {
        "version": PACK_VERSION,
        "generatedAt": generated_at,
        "window": window.to_dict(),
        "days": days,
        # A reminder for every client: the safety check never waits on this pack.
        "safety": "on-device",
    }


def pick_rule(day: dict[str, Any], readings: dict[str, float | None]) -> dict[str, Any]:
    """Reference evaluator: the phone must give the same answer as this.

    ``readings`` holds what the phone measured; a missing reading never
    matches a rule, so with no data the planned step stands.
    """
    for rule in day.get("rules") or []:
        when = rule.get("when")
        if when is None:
            return rule
        value = readings.get(when.get("metric"))
        if value is None:
            continue
        if when.get("op") == OP_LESS_THAN and float(value) < float(when.get("value")):
            return rule
    raise ValueError("An offline-pack day must end with a rule that always matches.")


RULE_IDS = frozenset({"planned", "short_sleep", "low_readiness"})


def memory_line(window: OfflineWindow) -> str:
    """The short-term memory note: dates and reason, nothing else."""
    span = f"{window.start.isoformat()} to {window.end.isoformat()}"
    if window.reason:
        return f"Offline {span}: {window.reason}."
    return f"Offline {span}."


def recap_line(window: OfflineWindow, followed: list[str], local_turns: int) -> str:
    """What happened offline, as a memory note for the cloud brain to pick up.

    ``followed`` is the rule id the phone picked each day. Rule ids only: no
    sleep hours or scores leave the phone.
    """
    label = window.reason or "time offline"
    counts: dict[str, int] = {}
    for rule_id in followed:
        counts[rule_id] = counts.get(rule_id, 0) + 1
    parts = []
    if counts.get("planned"):
        parts.append(f"{counts['planned']} day(s) as planned")
    if counts.get("short_sleep"):
        parts.append(f"{counts['short_sleep']} short-sleep easy day(s)")
    if counts.get("low_readiness"):
        parts.append(f"{counts['low_readiness']} low-readiness easy day(s)")
    detail = ", ".join(parts) if parts else "no plan days recorded"
    chats = f" {local_turns} chat(s) on the phone." if local_turns else ""
    return (
        f"Back from {label} ({window.start.isoformat()} to {window.end.isoformat()}): "
        f"{detail}.{chats}"
    )
