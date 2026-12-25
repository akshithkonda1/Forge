"""Vitals safety monitor — deterministic life-threatening-state detection.

Forge does not own the sensors. Incoming vitals and Apple Watch cardiac events
are evaluated here. Raw HR / SpO2 escalate only after several consecutive
abnormal readings. Watch cardiac events (`highHeartRateEvent`,
`lowHeartRateEvent`, `irregularHeartRhythmEvent`, AFib / ECG) escalate on the
event itself because watchOS already confirmed those across multiple readings.

Two hard design constraints, because a false 911 call is its own harm:

  * Artifact rejection. Wearable SpO2/HR routinely glitch to 0 or absurd values
    from motion or lost skin contact. A physiologically implausible single
    reading (e.g. SpO2 0%/20%) is treated as *no reading*, never as a real
    measurement to act on. Escalation of raw sensors requires the danger to be
    *sustained* across several readings, each carrying its own timestamp.
  * The backend never dials 911 itself. It decides and records an intent. The
    client shows tap-to-call 911; iOS asks the person to confirm. There is no
    server-side dialer and no silent auto-dial.
"""

from __future__ import annotations

import logging
import re
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Callable

_log = logging.getLogger("forge.emergency")

# What the client should do with an escalation: surface the urgent emergency
# sheet with tap-to-call 911. iOS asks the person to confirm. The backend
# signals; Forge is never the 911 dialer and never auto-dials.
CLIENT_ACTION = "trigger_emergency_sos"

# --- Thresholds (SpO2 as a fraction 0-1). Documented and tunable. -----------
WARNING_SPO2 = 0.90        # hypoxemia watch
CRITICAL_SPO2 = 0.80       # severe hypoxemia — escalate if valid AND sustained
# Readings at/below this floor are physiologically implausible as a *valid*
# measurement to act on; treat as sensor dropout, not a real 0%/20%.
MIN_PLAUSIBLE_SPO2 = 0.50

MIN_PLAUSIBLE_HR = 20      # bpm
MAX_PLAUSIBLE_HR = 240     # bpm
CRITICAL_HIGH_HR = 180     # bpm — resting / non-workout sustained high HR
WORKOUT_CRITICAL_HIGH_HR = 200  # bpm — hard exercise can hold 180; escalate higher
CRITICAL_LOW_HR = 35       # bpm — sustained bradycardia, not a dropout
LIVE_MAX_AGE_SECONDS = 15 * 60
WATCH_EVENT_MAX_AGE_SECONDS = 24 * 3600

WATCH_CARDIAC_EVENTS = frozenset({
    "highheartrateevent",
    "lowheartrateevent",
    "irregularheartrhythmevent",
    "afib",
    "atrialfibrillation",
    "ecgclassification",
    "ecg",
})

# How many consecutive dangerous readings make a pattern "sustained".
SUSTAINED_SAMPLES = 3

# Severity levels.
NONE = "none"
WARNING = "warning"
CRITICAL = "critical"

# Per-signal states.
_OK = "ok"
_WARN = "warning"
_CRIT = "critical"
_ABSENT = "absent"          # 0 with good contact (no pulse / no O2)
_NO_READING = "no_reading"  # None / lost contact / motion / implausible


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _norm_spo2(value: float | None) -> float | None:
    if value is None:
        return None
    v = float(value)
    return v / 100.0 if v > 1.5 else v  # accept 0-100% or 0-1 fraction


@dataclass
class VitalsSample:
    spo2: float | None = None          # fraction 0-1 (percent auto-normalized)
    heart_rate: float | None = None    # bpm
    at: datetime = field(default_factory=_utcnow)
    sensor_contact: bool | None = None  # True = on-body/good contact
    motion_artifact: bool | None = None

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> VitalsSample:
        at = data.get("at") or data.get("timestamp")
        parsed = _utcnow()
        if isinstance(at, datetime):
            parsed = at if at.tzinfo else at.replace(tzinfo=timezone.utc)
        elif isinstance(at, str) and at.strip():
            try:
                p = datetime.fromisoformat(at.strip().replace("Z", "+00:00"))
                parsed = p if p.tzinfo else p.replace(tzinfo=timezone.utc)
            except ValueError:
                parsed = _utcnow()

        def _num(key: str, *alts: str) -> float | None:
            for k in (key, *alts):
                if k in data and data[k] is not None:
                    try:
                        return float(data[k])
                    except (TypeError, ValueError):
                        return None
            return None

        def _bool(key: str) -> bool | None:
            return bool(data[key]) if key in data and data[key] is not None else None

        return cls(
            spo2=_num("spo2", "oxygen_saturation", "blood_oxygen"),
            heart_rate=_num("heart_rate", "hr", "bpm", "heartRate"),
            at=parsed,
            sensor_contact=_bool("sensor_contact"),
            motion_artifact=_bool("motion_artifact"),
        )

    def _trustworthy(self) -> bool:
        return not (self.sensor_contact is False or self.motion_artifact is True)

    def spo2_state(self) -> str:
        if self.spo2 is None or not self._trustworthy():
            return _NO_READING
        v = _norm_spo2(self.spo2)
        if v is None or v <= 0.0:
            return _ABSENT if self._trustworthy() and self.spo2 == 0 else _NO_READING
        if v < MIN_PLAUSIBLE_SPO2:
            return _NO_READING  # implausible as a valid reading — artifact
        if v < CRITICAL_SPO2:
            return _CRIT
        if v < WARNING_SPO2:
            return _WARN
        return _OK

    def hr_state(self) -> str:
        if self.heart_rate is None or not self._trustworthy():
            return _NO_READING
        hr = float(self.heart_rate)
        if hr == 0:
            return _ABSENT  # no pulse detected while worn
        if hr < MIN_PLAUSIBLE_HR or hr > MAX_PLAUSIBLE_HR:
            return _NO_READING
        if hr >= CRITICAL_HIGH_HR:
            return _CRIT
        if hr <= CRITICAL_LOW_HR:
            return _CRIT
        return _OK

    def _plausible(self) -> bool:
        return self.hr_state() in (_OK, _CRIT) and self.spo2_state() in (_OK, _WARN, _CRIT)


@dataclass
class EmergencyAssessment:
    severity: str
    escalate: bool
    reasons: list[str] = field(default_factory=list)
    spo2_state: str = _NO_READING
    hr_state: str = _NO_READING
    sustained: int = 0
    provenance: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "severity": self.severity,
            "escalate": self.escalate,
            "reasons": self.reasons,
            "spo2_state": self.spo2_state,
            "hr_state": self.hr_state,
            "sustained_samples": self.sustained,
            "provenance": self.provenance,
        }


def _tail(window: list[VitalsSample]) -> list[VitalsSample]:
    return window[-SUSTAINED_SAMPLES:]


def assess_vitals(
    window: list[VitalsSample],
    *,
    session_active: bool = True,
    now: datetime | None = None,
) -> EmergencyAssessment:
    """Assess the most-recent vitals window (oldest→newest) for a life threat.

    Escalation requires a *sustained* dangerous pattern (``SUSTAINED_SAMPLES``
    consecutive readings), never a single glitchy sample. The "vitals lost" and
    "no pulse" patterns additionally require a prior plausible baseline in the
    window, so a device that simply isn't reading doesn't trip a 911 call.
    """
    if not window:
        return EmergencyAssessment(NONE, False, ["no vitals provided"])

    reference = now or window[-1].at
    fresh = [s for s in window if _is_fresh(s.at, reference, LIVE_MAX_AGE_SECONDS)]
    if not fresh:
        return EmergencyAssessment(
            NONE,
            False,
            ["stale vitals rejected — no live emergency from old samples"],
            provenance=_window_provenance(window, source="observe-vitals", confirmed=False),
        )
    window = fresh
    latest = window[-1]
    s_state, h_state = latest.spo2_state(), latest.hr_state()
    tail = _tail(window)
    have_tail = len(tail) >= SUSTAINED_SAMPLES
    baseline = any(s._plausible() for s in window[:-1]) or any(s._plausible() for s in window)

    reasons: list[str] = []
    escalate = False
    severity = NONE

    if session_active and have_tail:
        # 1) Sustained, *valid* severe hypoxemia (0.50–0.80). No baseline needed —
        #    these are real measurements.
        if all(s.spo2_state() == _CRIT for s in tail):
            escalate = True
            severity = CRITICAL
            reasons.append(
                f"SpO2 critically low across {SUSTAINED_SAMPLES} readings"
            )
        # 2) No detectable heartbeat while the device is worn, after a baseline.
        if baseline and all(s.hr_state() == _ABSENT for s in tail):
            escalate = True
            severity = CRITICAL
            reasons.append(f"no heartbeat detected across {SUSTAINED_SAMPLES} readings")
        # 3) Vitals lost while still worn after a normal baseline (collapse
        #    pattern): sustained no-reading/absent on BOTH signals with contact.
        if baseline and all(
            s.spo2_state() in (_NO_READING, _ABSENT)
            and s.hr_state() in (_NO_READING, _ABSENT)
            and s.sensor_contact is not False
            for s in tail
        ):
            escalate = True
            severity = CRITICAL
            reasons.append("vitals lost while device still worn (possible collapse)")

    # Sustained critical high or low heart rate. A single spike never
    # escalates. Hard exercise can hold 180 bpm, so an active session uses
    # the higher workout ceiling. Resting critical HR still escalates.
    if have_tail:
        high_floor = WORKOUT_CRITICAL_HIGH_HR if session_active else CRITICAL_HIGH_HR
        if all(
            s.heart_rate is not None
            and s._trustworthy()
            and MIN_PLAUSIBLE_HR <= float(s.heart_rate) <= MAX_PLAUSIBLE_HR
            and float(s.heart_rate) >= high_floor
            for s in tail
        ):
            escalate = True
            severity = CRITICAL
            reasons.append(
                f"heart rate critically high across {SUSTAINED_SAMPLES} readings"
            )
        if all(
            s.hr_state() == _CRIT
            and s.heart_rate is not None
            and MIN_PLAUSIBLE_HR <= float(s.heart_rate) <= CRITICAL_LOW_HR
            for s in tail
        ):
            escalate = True
            severity = CRITICAL
            reasons.append(
                f"heart rate critically low across {SUSTAINED_SAMPLES} readings"
            )

    if not escalate:
        # Non-escalating warnings (surface, don't call).
        if s_state == _CRIT:
            severity = WARNING
            reasons.append("SpO2 low — watching, not yet sustained")
        elif s_state == _WARN:
            severity = WARNING
            reasons.append("SpO2 below normal")
        elif h_state == _ABSENT:
            severity = WARNING
            reasons.append("single reading with no heartbeat — watching, not yet sustained")
        elif h_state == _CRIT:
            severity = WARNING
            reasons.append("single critical heart-rate reading — watching, not yet sustained")
        else:
            reasons.append("vitals within safe range" if s_state == _OK else "no actionable vitals")

    provenance = _window_provenance(window, source="observe-vitals")
    return EmergencyAssessment(
        severity=severity,
        escalate=escalate,
        reasons=reasons,
        spo2_state=s_state,
        hr_state=h_state,
        sustained=len(tail) if have_tail else len(window),
        provenance=provenance,
    )


@dataclass
class EscalationIntent:
    """An auditable decision to summon emergency help. Not a phone call.

    The client shows tap-to-call 911. iOS asks the person to confirm. The
    backend decides and records; Forge never dials and never auto-dials."""

    user_id: str
    reasons: list[str]
    severity: str
    at: datetime = field(default_factory=_utcnow)
    action: str = (
        "Show tap-to-call 911. iOS asks the person to confirm before the call starts. "
        "Forge never auto-dials."
    )
    client_action: str = CLIENT_ACTION
    channels: list[str] = field(default_factory=lambda: ["ios_tap_to_call_911"])
    source: str = "forge-vitals-monitor"
    provenance: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "user_id": self.user_id,
            "reasons": self.reasons,
            "severity": self.severity,
            "at": self.at.isoformat(),
            "action": self.action,
            "client_action": self.client_action,
            "channels": self.channels,
            "source": self.source,
            "provenance": self.provenance,
        }


Dispatcher = Callable[[EscalationIntent], None]


def default_dispatcher(intent: EscalationIntent) -> None:
    """Record the intent for audit. The client shows tap-to-call 911; the
    backend never dials."""
    payload = intent.to_dict()
    payload.pop("user_id", None)
    provenance = dict(payload.get("provenance") or {})
    provenance.pop("values", None)
    payload["provenance"] = provenance
    payload["reasons"] = [_public_reason(reason) for reason in payload.get("reasons") or []]
    _log.critical("EMERGENCY ESCALATION INTENT: %s", payload)


def maybe_escalate(
    assessment: EmergencyAssessment,
    *,
    user_id: str,
    dispatcher: Dispatcher | None = None,
    now: datetime | None = None,
) -> EscalationIntent | None:
    """Fire an escalation intent through the dispatcher when the assessment says so.

    The dispatcher records the decision; the client turns the returned directive
    into tap-to-call 911. ``dispatcher`` stays injectable for tests."""
    if not assessment.escalate:
        return None
    intent = EscalationIntent(
        user_id=user_id,
        reasons=list(assessment.reasons),
        severity=assessment.severity,
        at=now or _utcnow(),
        provenance=dict(assessment.provenance),
    )
    (dispatcher or default_dispatcher)(intent)
    return intent


def _parse_event_time(value: Any) -> datetime | None:
    if isinstance(value, datetime):
        return value if value.tzinfo else value.replace(tzinfo=timezone.utc)
    if isinstance(value, str) and value.strip():
        try:
            parsed = datetime.fromisoformat(value.strip().replace("Z", "+00:00"))
            return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


def _is_fresh(sampled_at: datetime, now: datetime, max_age_seconds: float) -> bool:
    age = (now - sampled_at).total_seconds()
    # Allow a few seconds of clock skew so a sample stamped just after `now`
    # is not dropped as "from the future".
    return -5 <= age <= max_age_seconds


def _window_provenance(
    window: list[VitalsSample],
    *,
    source: str,
    confirmed: bool | None = None,
) -> dict[str, Any]:
    latest = window[-1] if window else None
    values = []
    for sample in window[-SUSTAINED_SAMPLES:]:
        if sample.heart_rate is not None:
            values.append(float(sample.heart_rate))
        elif sample.spo2 is not None:
            values.append(float(_norm_spo2(sample.spo2) or 0))
    count = len(window[-SUSTAINED_SAMPLES:]) if window else 0
    return {
        "source": source,
        "sample_count": count,
        "sampled_at": latest.at.isoformat() if latest else None,
        "values": values,
        "confirmed": bool(confirmed) if confirmed is not None else count >= SUSTAINED_SAMPLES,
        "confirmation_rule": (
            f"Raw HR/SpO2 escalate only after {SUSTAINED_SAMPLES} consecutive abnormal readings. "
            "Apple Watch cardiac events escalate on the event because watchOS already confirmed them."
        ),
    }


def _norm_event_name(value: Any) -> str:
    return str(value or "").strip().lower().replace("_", "").replace("-", "")


def assess_cardiac_events(
    events: list[Any],
    *,
    now: datetime | None = None,
) -> EmergencyAssessment:
    """Watch cardiac events escalate immediately when fresh and named."""
    instant = now or _utcnow()
    reasons: list[str] = []
    provenance: dict[str, Any] = {}
    for raw in events:
        if not isinstance(raw, dict):
            continue
        name = _norm_event_name(raw.get("type") or raw.get("kind") or raw.get("event"))
        classification = str(raw.get("ecgClassification") or raw.get("classification") or "").lower()
        is_ecg = "ecg" in name
        is_afib = "afib" in name or "fibrillation" in name or "fibrillation" in classification or "afib" in classification
        if is_ecg and not is_afib:
            continue
        if name not in WATCH_CARDIAC_EVENTS and not is_afib:
            continue
        at_raw = raw.get("at") or raw.get("timestamp") or raw.get("endDate") or raw.get("end_date")
        parsed_at = _parse_event_time(at_raw)
        if parsed_at is None:
            continue
        if not _is_fresh(parsed_at, instant, WATCH_EVENT_MAX_AGE_SECONDS):
            continue
        reasons.append(f"Apple Watch cardiac event: {raw.get('type') or raw.get('kind') or name}")
        values = []
        if raw.get("heart_rate") is not None:
            try:
                values.append(float(raw["heart_rate"]))
            except (TypeError, ValueError):
                # Non-numeric Watch heart-rate metadata is ignored; the event
                # itself is still reported from the confirmed Watch alert.
                values = []
        provenance = {
            "source": str(raw.get("source") or "apple-watch"),
            "sample_count": 1,
            "sampled_at": parsed_at.isoformat(),
            "values": values,
            "confirmed": True,
            "confirmation_rule": (
                "Apple Watch already confirmed this cardiac event across its own "
                "multi-reading check. Forge reports the event; it does not re-diagnose it."
            ),
            "event": raw.get("type") or raw.get("kind"),
            "uuid": raw.get("uuid") or raw.get("id"),
        }
        break
    if not reasons:
        return EmergencyAssessment(NONE, False, ["no fresh watch cardiac events"])
    return EmergencyAssessment(
        CRITICAL,
        True,
        reasons,
        sustained=1,
        provenance=provenance,
    )


def assess_observe_payload(body: dict[str, Any], *, now: datetime | None = None) -> EmergencyAssessment:
    """Evaluate observe vitals + cardiac events. Does not persist raw samples."""
    instant = now or _utcnow()
    events = body.get("cardiac_events") or body.get("cardiacEvents") or []
    if isinstance(events, dict):
        events = [events]
    event_assessment = assess_cardiac_events(list(events) if isinstance(events, list) else [], now=instant)
    if event_assessment.escalate:
        return event_assessment

    raw_vitals = body.get("vitals")
    window: list[VitalsSample] = []
    if isinstance(raw_vitals, list):
        window = [VitalsSample.from_dict(item) for item in raw_vitals if isinstance(item, dict)]
    elif isinstance(raw_vitals, dict):
        window = [VitalsSample.from_dict(raw_vitals)]
    session_active = bool(body.get("session_active", True))
    if window:
        return assess_vitals(window, session_active=session_active, now=instant)
    return EmergencyAssessment(NONE, False, ["no vitals or cardiac events provided"])


def _public_reason(reason: Any) -> str:
    """Keep decision text. Drop interpolated live bpm / SpO2 figures."""
    text = str(reason or "")
    text = re.sub(r"\([^)]*\d[^)]*\)", "", text)
    text = re.sub(r"\b\d+(?:\.\d+)?\s*(?:bpm|%)\b", "", text, flags=re.IGNORECASE)
    return re.sub(r"\s{2,}", " ", text).strip()


def persist_audit(intent: EscalationIntent) -> None:
    """Write a decision audit. Never stores the raw vital window or METRIC# rows."""
    from storage import dynamodb, keys

    at_iso = intent.at.isoformat()
    item = {
        **keys.emergency_event_key(intent.user_id, at_iso),
        "severity": intent.severity,
        "reasons": [_public_reason(reason) for reason in intent.reasons],
        "client_action": intent.client_action,
        "source": intent.source,
        "provenance": {
            "source": intent.provenance.get("source"),
            "sample_count": intent.provenance.get("sample_count"),
            "sampled_at": intent.provenance.get("sampled_at"),
            "confirmed": intent.provenance.get("confirmed"),
            "confirmation_rule": intent.provenance.get("confirmation_rule"),
            "event": intent.provenance.get("event"),
            "uuid": intent.provenance.get("uuid"),
        },
        "at": at_iso,
    }
    dynamodb.put_item(item)


def emergency_response_block(
    assessment: EmergencyAssessment,
    intent: EscalationIntent | None,
) -> dict[str, Any]:
    block = assessment.to_dict()
    provenance = dict(block.get("provenance") or {})
    provenance.pop("values", None)
    block["provenance"] = provenance
    block["reasons"] = [_public_reason(reason) for reason in block.get("reasons") or []]
    block["client_action"] = CLIENT_ACTION if assessment.escalate else None
    block["wants_escalation"] = assessment.escalate
    block["honest_limitation"] = (
        "Forge cannot place a 911 call. Tap Call 911; iPhone asks you to confirm."
    )
    if intent is not None:
        escalation = intent.to_dict()
        escalation.pop("user_id", None)
        provenance = dict(escalation.get("provenance") or {})
        provenance.pop("values", None)
        escalation["provenance"] = provenance
        escalation["reasons"] = [_public_reason(reason) for reason in escalation.get("reasons") or []]
        block["escalation"] = escalation
    return block
