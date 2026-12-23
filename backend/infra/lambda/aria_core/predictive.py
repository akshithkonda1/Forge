"""Aria's general predictive framework.

The generalized learner (conversation and priors, no calendar and no body)
still has to say what is likely next — or abstain. Contextual specialists
stay specialists: ``readiness_forecast`` is tomorrow's one-step posture,
``user_working_model`` is how this person tends to work. This module is
the shared contract both paths speak.

Three model kinds, one bundle:

* **series** — damped Holt local trend, recency-weighted, with a residual
  interval. A change point refits on the new window. Extreme slopes are
  damped so a few steep steps do not run off the scale.
* **specialist** — tomorrow's readiness when today was measured, nudged
  by this person's learned follow-through when that read is firm.
* **categorical** — follow-through shrunk toward the global posterior
  inside the current context cell, plus the next likely slot and domain.
  Counts decay so a change in habit overtakes old mass. The cold-start
  prior is not a personal forecast.

Rules:

* Fewer than three in-range observations, or an interval wider than 70%
  of the target's span, is not a firm forecast. The point is withheld.
* Numbers live on the card payload. ``line`` is qualitative so it can sit
  in coach instructions without dumping a score.
* No network, no randomness, stdlib only. Lifestyle coach language:
  never a diagnosis, never an injury call.
* Health series are request-scoped. They are not written onto the persona
  that ``health_privacy.strip_health_from_persona`` persists.

History lists are oldest-first unless ``newest_first`` is set. Coach
packages keep the newest night at index 0; pass ``newest_first=True``.
"""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass, field
from typing import Any

from .biometrics import statistics as st
from . import readiness_forecast as rf

SCHEMA_VERSION = 1
SOURCE = "aria_core.predictive"
MIN_FIRM = 3
MIN_FOLLOW = 3
MAX_SERIES = 28
HORIZON = 3
# Each new action keeps 82% of older mass. Three fresh actions outweigh
# a long earlier run, so a habit change shows up instead of sticking.
ACTION_FORGET = 0.70
TALK_FORGET = 0.94
# Pseudo-counts of the parent posterior mixed into a sparse context cell.
SHRINK_KAPPA = 4.0
HOLT_ALPHA = 0.82
HOLT_BETA = 0.35
HOLT_PHI = 0.80
PRIOR_COMPLETE = 2.0
PRIOR_SKIP = 1.0
SLOT_PRIOR = {"morning": 1.0, "midday": 1.0, "evening": 1.4}
ALLOWED_SLOTS = frozenset(SLOT_PRIOR)
ALLOWED_DOMAINS = frozenset({
    "sleep", "readiness", "training", "nutrition", "lifestyle", "progress", "body", "cycle",
})
ALLOWED_STANCES = frozenset({"protect", "proceed", "fuel", "clarify", "unknown"})
_POSTURE_DOWN = {rf.PUSH: rf.STEADY, rf.STEADY: rf.PROTECT}
# An interval this wide relative to the target span is not a point forecast.
WIDE_RELATIVE = 0.70
SERIES_TARGETS = ("readiness", "sleep_score", "sleep_hours")
BOUNDS: dict[str, tuple[float, float]] = {
    "readiness": (0.0, 100.0),
    "sleep_score": (0.0, 100.0),
    "sleep_hours": (0.0, 14.0),
}
_LABEL = {
    "readiness": "Readiness",
    "sleep_score": "Sleep score",
    "sleep_hours": "Sleep length",
    "readiness_tomorrow": "Tomorrow",
    "follow_through": "Follow-through",
    "next_slot": "Next session",
    "next_domain": "The pattern",
}
_DIRECTION_WORD = {"rising": "rising", "falling": "falling", "flat": "holding"}
_POSTURE_WORD = {
    rf.PUSH: "open",
    rf.STEADY: "steady",
    rf.PROTECT: "protected",
    rf.REST: "a rest day",
}


@dataclass
class Forecast:
    target: str
    kind: str
    firm: bool
    point: float | None
    lower: float | None
    upper: float | None
    horizon: list[dict[str, Any]]
    direction: str
    confidence: str
    method: str
    reason: str
    n: int
    posture: str | None = None
    probabilities: dict[str, float] | None = None
    mode: str | None = None

    def tag(self) -> str:
        if not self.firm:
            return f"predictive:{self.target}:abstain:{self.reason}"
        label = self.posture or self.mode or self.direction
        return f"predictive:{self.target}:{label}:{self.confidence}"

    def to_dict(self) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "target": self.target,
            "kind": self.kind,
            "firm": self.firm,
            "point": self.point,
            "lower": self.lower,
            "upper": self.upper,
            "horizon": list(self.horizon),
            "direction": self.direction,
            "confidence": self.confidence,
            "method": self.method,
            "reason": self.reason,
            "n": self.n,
        }
        if self.posture:
            payload["posture"] = self.posture
        if self.mode:
            payload["mode"] = self.mode
        if self.probabilities:
            payload["probabilities"] = dict(self.probabilities)
        return payload


@dataclass
class Bundle:
    forecasts: list[Forecast] = field(default_factory=list)

    @property
    def firm_targets(self) -> list[str]:
        return [item.target for item in self.forecasts if item.firm]

    def line(self) -> str:
        parts: list[str] = []
        for item in self.forecasts:
            if not item.firm:
                continue
            label = _LABEL.get(item.target, item.target)
            if item.target == "next_slot" and item.mode:
                parts.append(
                    f"{label} leans toward the {item.mode} ({item.confidence} confidence)."
                )
            elif item.target == "next_domain" and item.mode:
                parts.append(
                    f"{label} leans toward {item.mode} ({item.confidence} confidence)."
                )
            elif item.kind == "categorical" and item.mode:
                lean = "finishing" if item.mode == "complete" else "skipping"
                parts.append(
                    f"{label} leans toward {lean} ({item.confidence} confidence)."
                )
            elif item.kind == "specialist" and item.posture:
                if item.posture == rf.REST:
                    parts.append(
                        f"{label} looks like a rest day ({item.confidence} confidence)."
                    )
                else:
                    word = _POSTURE_WORD.get(item.posture, item.posture)
                    parts.append(f"{label} looks {word} ({item.confidence} confidence).")
            else:
                word = _DIRECTION_WORD.get(item.direction, "unclear")
                parts.append(f"{label} is {word} ({item.confidence} confidence).")
        if not parts:
            return (
                "No firm forecast yet. History is too thin to project; "
                "do not invent a score or a trend."
            )
        return " ".join(parts)

    def to_dict(self) -> dict[str, Any]:
        return {
            "schemaVersion": SCHEMA_VERSION,
            "source": SOURCE,
            "firm": self.firm_targets,
            "line": self.line(),
            "tags": [item.tag() for item in self.forecasts],
            "forecasts": [item.to_dict() for item in self.forecasts],
        }


def _abstain(target: str, kind: str, reason: str, n: int, method: str) -> Forecast:
    return Forecast(
        target=target,
        kind=kind,
        firm=False,
        point=None,
        lower=None,
        upper=None,
        horizon=[],
        direction="unknown",
        confidence="low",
        method=method,
        reason=reason,
        n=n,
    )


def _round_for(target: str, value: float) -> float:
    if target == "sleep_hours":
        return round(value, 2)
    return round(value, 1)


def _clean(values: list[Any] | None, target: str, newest_first: bool) -> tuple[list[float], str | None]:
    lo, hi = BOUNDS[target]
    raw = list(values or [])
    if newest_first:
        raw = list(reversed(raw))
    raw = raw[-MAX_SERIES:]
    kept: list[float] = []
    saw_value = False
    for item in raw:
        if isinstance(item, bool) or item is None:
            continue
        try:
            number = float(item)
        except (TypeError, ValueError):
            continue
        if not math.isfinite(number):
            continue
        saw_value = True
        if number < lo or number > hi:
            continue
        kept.append(number)
    if not raw:
        return [], "no_observations"
    if not kept:
        return [], "out_of_range" if saw_value else "no_observations"
    if len(kept) < MIN_FIRM:
        return kept, "thin_history"
    return kept, None


def _confidence(
    n: int, relative_width: float, r2: float, regime: bool, direction: str
) -> str:
    """Narrow interval can be a firm hold. A rising or falling call still needs r².

    A stable series has little linear trend, so r² stays low while the
    interval is tight. That is a hold, not a withheld forecast. A slope
    only counts as rising or falling when the fit actually explains the
    series (``Trend.direction`` already requires r² ≥ 0.1).
    """
    hold = direction == "flat"
    if n >= 8 and relative_width <= 0.22 and (r2 >= 0.35 or hold) and not regime:
        return "high"
    if n >= 3 and relative_width <= 0.45 and (r2 >= 0.15 or hold):
        return "medium"
    return "low"


def _holt(values: list[float]) -> tuple[float, float, list[float]]:
    """Damped Holt level, trend, and one-step residuals. Deterministic."""
    level = values[0]
    trend = values[1] - values[0] if len(values) > 1 else 0.0
    residuals: list[float] = []
    for observed in values[1:]:
        pred = level + HOLT_PHI * trend
        residuals.append(observed - pred)
        previous = level
        level = HOLT_ALPHA * observed + (1.0 - HOLT_ALPHA) * (level + HOLT_PHI * trend)
        trend = HOLT_BETA * (level - previous) + (1.0 - HOLT_BETA) * HOLT_PHI * trend
    return level, trend, residuals


def _holt_step(level: float, trend: float, step: int) -> float:
    """Damped h-step forecast. Slope contribution shrinks as phi^i."""
    acc = 0.0
    phi_power = 1.0
    for _ in range(max(1, step)):
        phi_power *= HOLT_PHI
        acc += phi_power
    return level + trend * acc


def forecast_series(
    target: str,
    values: list[Any] | None,
    *,
    newest_first: bool = False,
    memory: dict[str, Any] | None = None,
) -> Forecast:
    """Project one numeric target. Abstains until the history can support it."""
    if target not in BOUNDS:
        return _abstain(target, "series", "unknown_target", 0, "damped_holt")
    cleaned, early = _clean(values, target, newest_first)
    if early is not None and early != "thin_history":
        return _abstain(target, "series", early, len(cleaned), "damped_holt")
    if early == "thin_history":
        return _abstain(target, "series", "thin_history", len(cleaned), "damped_holt")

    window = cleaned
    reason = "ok"
    regime = False
    change = st.detect_change_point(cleaned)
    if change.detected and change.index is not None:
        tail = cleaned[change.index:]
        if len(tail) >= MIN_FIRM:
            window = tail
            reason = "regime_shift"
            regime = True

    level_now, trend, residuals = _holt(window)
    fit = st.linear_trend(window)
    lo, hi = BOUNDS[target]
    span = hi - lo or 1.0
    bias_frac, scale = _series_calibration(memory, target)
    # Bias is a fraction of the span, never a stored biometric.
    level_now += bias_frac * span
    if abs(trend) < 0.003 * span:
        direction = "flat"
    elif trend > 0:
        direction = "rising"
    else:
        direction = "falling"
    se = math.sqrt(sum(err * err for err in residuals) / len(residuals)) if residuals else 0.0
    z = 1.2816
    raw_points: list[float] = []
    raw_widths: list[float] = []
    for step in range(1, HORIZON + 1):
        point = _holt_step(level_now, trend, step)
        spread = se * math.sqrt(1.0 + 0.25 * step) * scale * z
        raw_points.append(point)
        raw_widths.append(2.0 * spread)
    raw_point = raw_points[0]
    relative = raw_widths[0] / span
    # Firmness uses the raw interval. Clamping to the scale afterwards
    # would shrink a wide or out-of-range forecast and make it look certain.
    if raw_point < lo or raw_point > hi:
        withheld = _abstain(target, "series", "beyond_scale", len(window), "damped_holt")
        withheld.direction = direction
        _remember_series(memory, target, len(window), residuals, span, window)
        return withheld
    if relative > WIDE_RELATIVE:
        withheld = _abstain(target, "series", "interval_too_wide", len(window), "damped_holt")
        withheld.direction = direction
        _remember_series(memory, target, len(window), residuals, span, window)
        return withheld

    horizon: list[dict[str, Any]] = []
    for step, point, width in zip(range(1, HORIZON + 1), raw_points, raw_widths):
        half = width / 2.0
        bounded_point = _round_for(target, max(lo, min(hi, point)))
        bounded_lower = _round_for(target, max(lo, min(hi, point - half)))
        bounded_upper = _round_for(target, max(lo, min(hi, point + half)))
        if bounded_lower > bounded_upper:
            bounded_lower, bounded_upper = bounded_upper, bounded_lower
        horizon.append({
            "step": step,
            "point": bounded_point,
            "lower": bounded_lower,
            "upper": bounded_upper,
        })
    head = horizon[0]
    level = _confidence(len(window), relative, float(fit.r2), regime, direction)
    firm = level != "low"
    _remember_series(memory, target, len(window), residuals, span, window)
    return Forecast(
        target=target,
        kind="series",
        firm=firm,
        point=head["point"] if firm else None,
        lower=head["lower"] if firm else None,
        upper=head["upper"] if firm else None,
        horizon=horizon if firm else [],
        direction=direction if firm else "unknown",
        confidence=level,
        method="damped_holt",
        reason=reason if firm else "low_confidence",
        n=len(window),
    )


def _corroborating_signals(inp: rf.ForecastInput) -> int:
    """Signals a chat or watch payload can actually carry.

    The specialist's own coverage also counts stress and a personal
    readiness baseline. Those are often absent on the live context, so
    firmness here uses sleep, HRV versus baseline, resting HR versus
    baseline, and the load ratio.
    """
    count = 0
    if inp.sleep_minutes > 0:
        count += 1
    if inp.hrv_ms > 0 and inp.hrv_baseline_ms and inp.hrv_baseline_ms > 0:
        count += 1
    if inp.resting_hr > 0 and inp.resting_hr_baseline and inp.resting_hr_baseline > 0:
        count += 1
    if inp.acwr is not None:
        count += 1
    return count


def forecast_tomorrow(inp: rf.ForecastInput | None) -> Forecast:
    """Tomorrow's readiness from the carry-over specialist.

    Unknown today is withheld. A measured today is firm when two
    corroborating signals are present, or when the specialist's own
    coverage is already medium or high. One number plus an empty log
    is not a posture.
    """
    if inp is None or inp.current_readiness <= 0:
        return _abstain("readiness_tomorrow", "specialist", "no_today_score", 0, "readiness_carry_over")
    result = rf.forecast(inp)
    firm = result.confidence in ("medium", "high") or _corroborating_signals(inp) >= 2
    # The specialist's seven-signal grade stays "low" when stress and a
    # personal baseline are absent. A firm point is usable, so the label
    # the line and the tag share is at least medium.
    confidence = result.confidence
    if firm and confidence == "low":
        confidence = "medium"
    return Forecast(
        target="readiness_tomorrow",
        kind="specialist",
        firm=firm,
        point=float(result.predicted_score) if firm else None,
        lower=None,
        upper=None,
        horizon=[],
        direction="unknown",
        confidence=confidence,
        method="readiness_carry_over",
        reason="ok" if firm else "low_confidence",
        n=1,
        posture=result.posture if firm else None,
    )


def forecast_follow_through(complete: float, skip: float, n_observations: int) -> Forecast:
    """Personal follow-through. The prior alone is not firm."""
    try:
        complete_mass = max(0.0, float(complete))
        skip_mass = max(0.0, float(skip))
        observed = max(0, int(n_observations))
    except (TypeError, ValueError):
        return _abstain("follow_through", "categorical", "no_observations", 0, "dirichlet_posterior")
    total = complete_mass + skip_mass
    if observed < MIN_FOLLOW or total <= 0:
        return _abstain(
            "follow_through",
            "categorical",
            "prior_only",
            observed,
            "dirichlet_prior",
        )
    p_complete = complete_mass / total
    p_skip = skip_mass / total
    margin = abs(p_complete - p_skip)
    if observed >= 8 and margin >= 0.25:
        level = "high"
    elif margin >= 0.10:
        level = "medium"
    else:
        level = "low"
    mode = "complete" if p_complete >= p_skip else "skip"
    firm = level != "low"
    return Forecast(
        target="follow_through",
        kind="categorical",
        firm=firm,
        point=None,
        lower=None,
        upper=None,
        horizon=[],
        direction="unknown",
        confidence=level,
        method="dirichlet_posterior",
        reason="ok" if firm else "low_margin",
        n=observed,
        probabilities={
            "complete": round(p_complete, 4),
            "skip": round(p_skip, 4),
        },
        mode=mode if firm else None,
    )


def _clip(value: float, lo: float, hi: float) -> float:
    return lo if value < lo else hi if value > hi else value


def empty_action_model() -> dict[str, Any]:
    return {
        "n_actions": 0,
        "n_talk": 0,
        "global": {"complete": 0.0, "skip": 0.0},
        "cells": {},
        "slots": {slot: 0.0 for slot in ALLOWED_SLOTS},
        "domains": {domain: 0.0 for domain in sorted(ALLOWED_DOMAINS)},
        "bias_frac": {target: 0.0 for target in SERIES_TARGETS},
        "scale": {target: 1.0 for target in SERIES_TARGETS},
        "series_seen": {target: 0 for target in SERIES_TARGETS},
        "series_sig": {target: "" for target in SERIES_TARGETS},
        "follow_bias": 0.0,
        "follow_abs": 0.0,
        "follow_scale": 1.0,
        "last_follow_p": None,
    }


def sanitize_action_model(raw: Any) -> dict[str, Any]:
    """Keep behavioral aggregates. Drop lists, series, and unknown keys."""
    clean = empty_action_model()
    if not isinstance(raw, dict):
        return clean
    clean["n_actions"] = _count(raw.get("n_actions"))
    clean["n_talk"] = _count(raw.get("n_talk"))
    global_mass = raw.get("global") if isinstance(raw.get("global"), dict) else {}
    for key in ("complete", "skip"):
        number = _finite(global_mass.get(key))
        if number is not None and number >= 0:
            clean["global"][key] = round(min(number, 64.0), 4)
    cells = raw.get("cells") if isinstance(raw.get("cells"), dict) else {}
    kept: dict[str, dict[str, float]] = {}
    for key, row in list(cells.items())[:32]:
        if not isinstance(row, dict) or not _context_key_ok(str(key)):
            continue
        cell = {}
        for arm in ("complete", "skip"):
            number = _finite(row.get(arm))
            if number is not None and number >= 0:
                cell[arm] = round(min(number, 64.0), 4)
        if cell:
            kept[str(key)] = {"complete": cell.get("complete", 0.0), "skip": cell.get("skip", 0.0)}
    clean["cells"] = kept
    slots = raw.get("slots") if isinstance(raw.get("slots"), dict) else {}
    for slot in ALLOWED_SLOTS:
        number = _finite(slots.get(slot))
        if number is not None and number >= 0:
            clean["slots"][slot] = round(min(number, 64.0), 4)
    domains = raw.get("domains") if isinstance(raw.get("domains"), dict) else {}
    for domain in ALLOWED_DOMAINS:
        number = _finite(domains.get(domain))
        if number is not None and number >= 0:
            clean["domains"][domain] = round(min(number, 64.0), 4)
    for store, lo, hi in (("bias_frac", -0.25, 0.25), ("scale", 0.55, 2.8)):
        blob = raw.get(store) if isinstance(raw.get(store), dict) else {}
        for target in SERIES_TARGETS:
            number = _finite(blob.get(target))
            if number is not None:
                clean[store][target] = round(_clip(number, lo, hi), 4)
    seen = raw.get("series_seen") if isinstance(raw.get("series_seen"), dict) else {}
    for target in SERIES_TARGETS:
        clean["series_seen"][target] = min(MAX_SERIES, _count(seen.get(target)))
    signatures = raw.get("series_sig") if isinstance(raw.get("series_sig"), dict) else {}
    for target in SERIES_TARGETS:
        token = signatures.get(target)
        if isinstance(token, str) and len(token) == 16 and all(ch in "0123456789abcdef" for ch in token):
            clean["series_sig"][target] = token
    for name, lo, hi in (("follow_bias", -1.0, 1.0), ("follow_abs", 0.0, 1.0), ("follow_scale", 0.7, 2.4)):
        number = _finite(raw.get(name))
        if number is not None:
            clean[name] = round(_clip(number, lo, hi), 4)
    last_p = _finite(raw.get("last_follow_p"))
    if last_p is not None:
        clean["last_follow_p"] = round(_clip(last_p, 0.0, 1.0), 4)
    return clean


def _context_key_ok(key: str) -> bool:
    parts = key.split("|")
    if len(parts) != 4:
        return False
    cal, body, slot, stance = parts
    return (
        cal in {"clear", "evening_busy", "headline"}
        and body in {"depleted", "mixed", "recovered"}
        and slot in {"morning", "midday", "evening", "unknown"}
        and stance in ALLOWED_STANCES
    )


def _ensure_model(state: Any) -> dict[str, Any]:
    current = getattr(state, "action_model", None) if state is not None else None
    clean = sanitize_action_model(current)
    if state is None:
        return clean
    try:
        state.action_model = clean
    except AttributeError:
        # A frozen stand-in cannot store the model. The caller still uses `clean`.
        return clean
    return clean


def _count(value: Any) -> int:
    number = _finite(value)
    if number is None or number < 0:
        return 0
    return int(number)


def _decay_pair(row: dict[str, float], factor: float) -> None:
    row["complete"] = round(float(row.get("complete", 0.0)) * factor, 4)
    row["skip"] = round(float(row.get("skip", 0.0)) * factor, 4)


def _decay_map(weights: dict[str, float], factor: float) -> None:
    for key in list(weights):
        weights[key] = round(float(weights.get(key, 0.0)) * factor, 4)


def observe_action(
    state: Any,
    *,
    completed: bool,
    slot: str | None = None,
    domain: str | None = None,
    context: str | None = None,
) -> dict[str, Any]:
    """One real user action. Decays older mass, then adds this outcome."""
    model = _ensure_model(state)
    _decay_pair(model["global"], ACTION_FORGET)
    _decay_map(model["domains"], ACTION_FORGET)
    # An action with no time of day must not shrink the learned session slot.
    if slot in ALLOWED_SLOTS:
        _decay_map(model["slots"], ACTION_FORGET)
    # The context that just happened forgets quickly. Other contexts fade
    # slowly, so a morning pattern survives an evening streak.
    for key, row in model["cells"].items():
        _decay_pair(row, ACTION_FORGET if key == context else 0.95)
    arm = "complete" if completed else "skip"
    model["global"][arm] = round(model["global"][arm] + 1.0, 4)
    model["n_actions"] = int(model["n_actions"]) + 1
    if context and _context_key_ok(context):
        cell = model["cells"].setdefault(context, {"complete": 0.0, "skip": 0.0})
        cell[arm] = round(float(cell.get(arm, 0.0)) + 1.0, 4)
        if len(model["cells"]) > 24:
            ranked = sorted(
                (key for key in model["cells"] if key != context),
                key=lambda key: float(model["cells"][key]["complete"]) + float(model["cells"][key]["skip"]),
            )
            for key in ranked[: len(model["cells"]) - 24]:
                del model["cells"][key]
    if slot in ALLOWED_SLOTS:
        model["slots"][slot] = round(float(model["slots"].get(slot, 0.0)) + 1.0, 4)
    if domain in ALLOWED_DOMAINS:
        model["domains"][domain] = round(float(model["domains"].get(domain, 0.0)) + 1.0, 4)
    return model


def note_talk(state: Any, domains: list[str] | None = None, *, slot: str | None = None) -> dict[str, Any]:
    """Conversation cues. Lighter than a logged workout, same decay family."""
    model = _ensure_model(state)
    named = [item for item in (domains or []) if item in ALLOWED_DOMAINS]
    named_slot = slot if slot in ALLOWED_SLOTS else None
    if not named and named_slot is None:
        return model
    model["n_talk"] = int(model["n_talk"]) + 1
    if named:
        _decay_map(model["domains"], TALK_FORGET)
        for domain in named:
            model["domains"][domain] = round(float(model["domains"].get(domain, 0.0)) + 0.45, 4)
    # A domain cue with no time of day must not erode the learned session slot.
    if named_slot is not None:
        _decay_map(model["slots"], TALK_FORGET)
        model["slots"][named_slot] = round(float(model["slots"].get(named_slot, 0.0)) + 0.35, 4)
    return model


def score_follow(state: Any, actual: float) -> None:
    """Compare the last follow-through probability to what the person did."""
    model = _ensure_model(state)
    predicted = model.get("last_follow_p")
    if predicted is None:
        return
    try:
        actual_value = 1.0 if float(actual) >= 0.5 else 0.0
        pred = float(predicted)
    except (TypeError, ValueError):
        return
    error = actual_value - pred
    model["follow_bias"] = round(0.65 * float(model["follow_bias"]) + 0.35 * error, 4)
    model["follow_abs"] = round(0.65 * float(model["follow_abs"]) + 0.35 * abs(error), 4)
    # Erratic outcomes widen the margin we require. Steady ones sharpen it.
    model["follow_scale"] = round(_clip(0.75 + 1.7 * float(model["follow_abs"]), 0.7, 2.4), 4)
    model["last_follow_p"] = None


def remember_follow(state: Any, probability: float | None) -> None:
    model = _ensure_model(state)
    if probability is None:
        model["last_follow_p"] = None
        return
    model["last_follow_p"] = round(_clip(float(probability), 0.0, 1.0), 4)


def _series_calibration(memory: dict[str, Any] | None, target: str) -> tuple[float, float]:
    if not isinstance(memory, dict):
        return 0.0, 1.0
    clean = sanitize_action_model(memory)
    return float(clean["bias_frac"].get(target, 0.0)), float(clean["scale"].get(target, 1.0))


def _window_signature(values: list[float]) -> str:
    payload = ",".join(f"{value:.2f}" for value in values)
    return hashlib.sha256(payload.encode()).hexdigest()[:16]


def _remember_series(
    memory: dict[str, Any] | None,
    target: str,
    n_points: int,
    residuals: list[float],
    span: float,
    window: list[float] | None = None,
) -> None:
    """Update unitless bias and interval scale. The series itself is not stored.

    The same window (including a rolling history that stays 28 points long)
    is applied once. A different window of the same length still updates.
    """
    if not isinstance(memory, dict) or target not in SERIES_TARGETS or not residuals or span <= 0:
        return
    clean = sanitize_action_model(memory)
    signature = _window_signature(window or [])
    if signature and signature == clean["series_sig"].get(target):
        memory.clear()
        memory.update(clean)
        return
    mean_err = sum(residuals) / len(residuals)
    mean_abs = sum(abs(err) for err in residuals) / len(residuals)
    bias = 0.7 * float(clean["bias_frac"][target]) + 0.3 * (mean_err / span)
    scale_obs = (mean_abs / span) / 0.04
    scale = 0.7 * float(clean["scale"][target]) + 0.3 * scale_obs
    clean["bias_frac"][target] = round(_clip(bias, -0.25, 0.25), 4)
    clean["scale"][target] = round(_clip(scale, 0.55, 2.8), 4)
    clean["series_seen"][target] = n_points
    if signature:
        clean["series_sig"][target] = signature
    memory.clear()
    memory.update(clean)


def _parent_probability(model: dict[str, Any]) -> float:
    observed = max(0, int(model.get("n_actions") or 0))
    fade = 3.0 / (3.0 + observed)
    complete = float(model["global"]["complete"]) + PRIOR_COMPLETE * fade
    skip = float(model["global"]["skip"]) + PRIOR_SKIP * fade
    # Online bias shifts the parent a little toward what recently happened.
    nudged = complete / (complete + skip) + 0.12 * float(model.get("follow_bias") or 0.0)
    return _clip(nudged, 0.05, 0.95)


def _lookup_cell(model: dict[str, Any], context: str | None) -> dict[str, float] | None:
    """Exact key, then the same calendar/body situation if the slot label differs."""
    cells = model.get("cells") if isinstance(model.get("cells"), dict) else {}
    if context and isinstance(cells.get(context), dict):
        return cells[context]
    parts = (context or "").split("|")
    if len(parts) != 4:
        return None
    cal, body, _slot, stance = parts
    best: dict[str, float] | None = None
    best_score = -1.0
    for key, row in cells.items():
        bits = str(key).split("|")
        if len(bits) != 4 or not isinstance(row, dict):
            continue
        if bits[0] != cal or bits[1] != body:
            continue
        mass = float(row.get("complete", 0.0)) + float(row.get("skip", 0.0))
        score = mass + (10.0 if bits[3] == stance else 0.0)
        if score > best_score:
            best = row
            best_score = score
    return best


def _cell_probability(model: dict[str, Any], context: str | None) -> tuple[float, float]:
    """Shrunk complete-probability and the cell's own decayed count."""
    parent = _parent_probability(model)
    row = _lookup_cell(model, context)
    if not isinstance(row, dict):
        return parent, 0.0
    complete = float(row.get("complete", 0.0))
    skip = float(row.get("skip", 0.0))
    count = complete + skip
    # One fresh outcome cannot overturn the parent. A cell with real mass can.
    kappa = SHRINK_KAPPA if count < 1.5 else 1.2
    probability = (complete + kappa * parent) / (count + kappa)
    return _clip(probability, 0.02, 0.98), count


def forecast_follow_model(model: dict[str, Any] | None, context: str | None = None) -> Forecast:
    """Context-conditioned follow-through. A prior with no actions stays withheld."""
    clean = sanitize_action_model(model)
    observed = int(clean["n_actions"])
    if observed < MIN_FOLLOW:
        return _abstain("follow_through", "categorical", "prior_only", observed, "context_shrinkage")
    probability, _cell_n = _cell_probability(clean, context)
    margin = abs(probability - 0.5) / max(float(clean["follow_scale"]), 0.7)
    if observed >= 8 and margin >= 0.16:
        level = "high"
    elif margin >= 0.06:
        level = "medium"
    else:
        level = "low"
    firm = level != "low"
    mode = "complete" if probability >= 0.5 else "skip"
    return Forecast(
        target="follow_through",
        kind="categorical",
        firm=firm,
        point=None,
        lower=None,
        upper=None,
        horizon=[],
        direction="unknown",
        confidence=level,
        method="context_shrinkage",
        reason="ok" if firm else "low_margin",
        n=observed,
        probabilities={
            "complete": round(probability, 4),
            "skip": round(1.0 - probability, 4),
        } if firm else None,
        mode=mode if firm else None,
    )


def _weighted_mode(
    weights: dict[str, float],
    prior: dict[str, float] | None,
    n_obs: int,
    target: str,
    *,
    method: str,
) -> Forecast:
    if n_obs < MIN_FOLLOW:
        return _abstain(target, "categorical", "prior_only", n_obs, method)
    scored = dict(weights)
    if prior:
        for key, mass in prior.items():
            scored[key] = float(scored.get(key, 0.0)) + float(mass) * 0.15
    total = sum(float(value) for value in scored.values())
    observed_total = sum(float(value) for value in weights.values())
    if total <= 0 or observed_total <= 0:
        return _abstain(target, "categorical", "no_observations", n_obs, method)
    mode = max(scored, key=lambda key: float(scored[key]))
    share = float(weights.get(mode, 0.0)) / observed_total
    if share >= 0.55 and n_obs >= 6:
        level = "high"
    elif share >= 0.4:
        level = "medium"
    else:
        level = "low"
    firm = level != "low"
    return Forecast(
        target=target,
        kind="categorical",
        firm=firm,
        point=None,
        lower=None,
        upper=None,
        horizon=[],
        direction="unknown",
        confidence=level,
        method=method,
        reason="ok" if firm else "low_margin",
        n=n_obs,
        mode=mode if firm else None,
        probabilities={key: round(float(scored[key]) / total, 4) for key in scored} if firm else None,
    )


def forecast_next_slot(model: dict[str, Any] | None) -> Forecast:
    clean = sanitize_action_model(model)
    return _weighted_mode(
        clean["slots"], SLOT_PRIOR, int(clean["n_actions"]), "next_slot", method="recency_slot",
    )


def forecast_next_domain(model: dict[str, Any] | None) -> Forecast:
    clean = sanitize_action_model(model)
    observed = int(clean["n_actions"]) + int(clean["n_talk"])
    return _weighted_mode(
        clean["domains"], None, observed, "next_domain", method="recency_domain",
    )


def _nudge_posture(posture: str | None, follow: Forecast) -> tuple[str | None, str]:
    if not follow.firm or not posture or not follow.mode:
        return posture, "ok" if follow.firm else "low_confidence"
    if follow.mode == "skip" and posture in _POSTURE_DOWN:
        return _POSTURE_DOWN[posture], "action_calibrated"
    if follow.mode == "complete" and posture == rf.REST:
        return rf.PROTECT, "action_calibrated"
    return posture, "ok"


def forecast_bundle(
    series: dict[str, list[Any]] | None = None,
    *,
    newest_first: bool = False,
    readiness: rf.ForecastInput | None = None,
    follow: tuple[float, float, int] | None = None,
    memory: dict[str, Any] | None = None,
    context_key: str | None = None,
) -> Bundle:
    """One bundle covering every registered target, firm or withheld."""
    provided = series or {}
    model = sanitize_action_model(memory) if memory is not None else None
    # Mutate the caller's dict so unitless calibration can persist on the persona.
    if isinstance(memory, dict):
        memory.clear()
        memory.update(model or empty_action_model())
        model = memory
    forecasts = [
        forecast_series(target, provided.get(target), newest_first=newest_first, memory=model)
        for target in SERIES_TARGETS
    ]
    tomorrow = forecast_tomorrow(readiness)
    learned = forecast_follow_model(model, context_key) if model is not None else None
    established = (
        forecast_follow_through(*follow)
        if follow is not None
        else None
    )
    # A thin action model must not hide a follow-through the workout posterior
    # already supports. Context shrinkage wins only once it is firm.
    if learned is not None and learned.firm:
        pass
    elif established is not None and established.firm:
        learned = established
    elif learned is None:
        learned = established or _abstain(
            "follow_through", "categorical", "no_observations", 0, "dirichlet_prior"
        )
    posture, why = _nudge_posture(tomorrow.posture, learned)
    if tomorrow.firm and posture != tomorrow.posture:
        tomorrow.posture = posture
        tomorrow.reason = why
    forecasts.append(tomorrow)
    forecasts.append(learned)
    if model is not None:
        forecasts.append(forecast_next_slot(model))
        forecasts.append(forecast_next_domain(model))
        probability = None
        if learned.firm and learned.probabilities:
            probability = learned.probabilities.get("complete")
        remember_follow_memory(model, probability)
    return Bundle(forecasts=forecasts)


def remember_follow_memory(model: dict[str, Any], probability: float | None) -> None:
    if probability is None:
        model["last_follow_p"] = None
    else:
        model["last_follow_p"] = round(_clip(float(probability), 0.0, 1.0), 4)


def _positive(value: Any) -> float | None:
    if isinstance(value, bool) or value is None:
        return None
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    if not math.isfinite(number) or number <= 0:
        return None
    return number


def _whole(value: Any) -> int:
    number = _positive(value)
    if number is None:
        return 0
    return int(round(number))


def _finite(value: Any) -> float | None:
    if isinstance(value, bool) or value is None:
        return None
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    if not math.isfinite(number):
        return None
    return number


def measured_today(
    *,
    current_readiness: int,
    sleep_minutes: int = 0,
    hrv_ms: int = 0,
    hrv_baseline_ms: float | None = None,
    resting_hr: int = 0,
    resting_hr_baseline: float | None = None,
    acwr: float | None = None,
    readiness_baseline: int | None = None,
) -> rf.ForecastInput:
    """Specialist input from numbers the caller already holds. Stress stays unknown."""
    load = _finite(acwr)
    baseline = _whole(readiness_baseline)
    return rf.ForecastInput(
        current_readiness=max(0, int(current_readiness or 0)),
        sleep_minutes=max(0, int(sleep_minutes or 0)),
        hrv_ms=max(0, int(hrv_ms or 0)),
        hrv_baseline_ms=hrv_baseline_ms if hrv_baseline_ms and hrv_baseline_ms > 0 else None,
        resting_hr=max(0, int(resting_hr or 0)),
        resting_hr_baseline=(
            resting_hr_baseline if resting_hr_baseline and resting_hr_baseline > 0 else None
        ),
        acwr=load,
        readiness_baseline=baseline if baseline > 0 else None,
        stress_level=None,
    )


def readiness_input_from_ctx(ctx: Any) -> rf.ForecastInput | None:
    """Today's measured readiness, or None when it was not measured."""
    if ctx is None:
        return None
    readiness = ctx.get("readiness") if isinstance(ctx, dict) else getattr(ctx, "readiness", None)
    sleep = ctx.get("sleep") if isinstance(ctx, dict) else getattr(ctx, "sleep", None)
    training = ctx.get("training") if isinstance(ctx, dict) else getattr(ctx, "training", None)

    def _field(obj: Any, name: str, alt: str | None = None) -> Any:
        if obj is None:
            return None
        if isinstance(obj, dict):
            if name in obj:
                return obj.get(name)
            return obj.get(alt) if alt else None
        value = getattr(obj, name, None)
        if value is None and alt:
            return getattr(obj, alt, None)
        return value

    current = _whole(_field(readiness, "recovery_score", "overall"))
    if current <= 0:
        return None
    resting_baseline = _positive(_field(readiness, "resting_hr_baseline"))
    if resting_baseline is None:
        resting_baseline = _positive(_field(sleep, "resting_hr_baseline"))
    readiness_baseline = _whole(
        _field(readiness, "readiness_baseline", "readinessBaseline")
    )
    return rf.ForecastInput(
        current_readiness=current,
        sleep_minutes=_whole(_field(sleep, "duration_minutes", "sleep_minutes")),
        hrv_ms=_whole(_field(sleep, "hrv") or _field(readiness, "hrv")),
        hrv_baseline_ms=_positive(_field(readiness, "hrv_30day_baseline", "hrv_baseline_ms")),
        resting_hr=_whole(_field(sleep, "resting_hr")),
        resting_hr_baseline=resting_baseline,
        acwr=_finite(_field(training, "acwr")),
        readiness_baseline=readiness_baseline if readiness_baseline > 0 else None,
        stress_level=None,
    )


def _series_from_ctx(ctx: Any) -> dict[str, list[Any]]:
    if ctx is None:
        return {}
    names = {
        "readiness": ("readiness_history", "readinessHistory"),
        "sleep_score": ("sleep_score_history", "sleepScoreHistory"),
        "sleep_hours": ("sleep_hour_history", "sleepHourHistory"),
    }
    found: dict[str, list[Any]] = {}
    for target, keys in names.items():
        raw = None
        for key in keys:
            if isinstance(ctx, dict):
                if key in ctx:
                    raw = ctx.get(key)
                    break
            else:
                raw = getattr(ctx, key, None)
                if raw is not None:
                    break
        if isinstance(raw, list):
            found[target] = raw
    return found


def follow_from_persona(persona: Any) -> tuple[float, float, int] | None:
    """Dirichlet follow posterior plus how many workouts were actually seen."""
    if persona is None:
        return None
    posterior = getattr(persona, "posterior", None)
    if not callable(posterior):
        return None
    try:
        table = posterior("follow")
        complete = float(table.get("complete", 0.0))
        skip = float(table.get("skip", 0.0))
        observed = int(getattr(persona, "n_workout", 0) or 0)
    except (TypeError, ValueError, AttributeError):
        return None
    return complete, skip, max(0, observed)


def from_turn(ctx: Any, persona: Any = None, context_key: str | None = None) -> Bundle:
    """What ``adapt`` attaches. Generalized turns still get this bundle."""
    model = None
    if persona is not None and isinstance(getattr(persona, "action_model", None), dict):
        candidate = sanitize_action_model(persona.action_model)
        if int(candidate["n_actions"]) or int(candidate["n_talk"]):
            # Detached copy. adapt() stays a read; outcome paths write the model.
            model = candidate
    follow = follow_from_persona(persona)
    return forecast_bundle(
        _series_from_ctx(ctx),
        readiness=readiness_input_from_ctx(ctx),
        follow=follow,
        memory=model,
        context_key=context_key,
    )


# ---------------------------------------------------------------------------
# Cycle Health predictive modeling (request-scoped, pure stdlib, deterministic)
# ---------------------------------------------------------------------------

CYCLE_MIN_DAYS = 15.0
CYCLE_MAX_DAYS = 60.0
CYCLE_DEFAULT_DAYS = 28.0
BLEED_MIN_DAYS = 1.0
BLEED_MAX_DAYS = 14.0
BLEED_DEFAULT_DAYS = 5.0
MIN_CYCLE_HISTORY = 2
MAX_CYCLE_HISTORY = 24

CYCLE_DISCLAIMER = (
    "Lifestyle and physiological estimate for personal planning only — not medical "
    "advice and not a contraceptive method."
)

_PARTNER_GUIDANCE_BY_BAND: dict[tuple[str, str], str] = {
    ("bleeding", "low"): (
        "Lower-energy days right now — warm meals, fewer logistics on their plate, "
        "and a quiet evening usually land well."
    ),
    ("bleeding", "steady"): (
        "Keep plans flexible and check in warmly — small acts of practical support "
        "go a long way right now."
    ),
    ("bleeding", "high"): (
        "Keep plans flexible and follow their lead — ask what sounds good rather "
        "than guessing."
    ),
    ("rebuilding", "high"): (
        "Momentum is usually stronger in this stretch — a great time for shared "
        "activities, walks, or plans you have been meaning to make."
    ),
    ("rebuilding", "steady"): (
        "Steady, rebuilding days — good window for normal routines, active plans, "
        "and easy quality time together."
    ),
    ("rebuilding", "low"): (
        "Energy may still be ramping up — keep plans light and supportive, and "
        "leave room to rest."
    ),
    ("winding", "low"): (
        "Winding-down stretch with lower reserves — extra patience, earlier nights, "
        "and taking a chore off their list can really help."
    ),
    ("winding", "steady"): (
        "A calmer wind-down stretch — steady encouragement, comfort food, and "
        "unhurried evenings tend to land best."
    ),
    ("winding", "high"): (
        "Transitioning toward a quieter stretch — enjoy the energy while keeping "
        "the rest of the week uncluttered."
    ),
    ("unknown", "low"): (
        "Still learning their rhythm — check in gently and offer practical help "
        "without making it a quiz."
    ),
    ("unknown", "steady"): (
        "Still learning their rhythm — a simple check-in and steady support are "
        "always welcome."
    ),
    ("unknown", "high"): (
        "Still learning their rhythm — match their pace and stay open to whatever "
        "sounds good today."
    ),
}


@dataclass(frozen=True)
class CycleRhythmInput:
    """Request-scoped inputs for Cycle Health predictive modeling.

    Never persisted by this module. Lists are oldest-first unless ``newest_first``
    is True.
    """

    cycle_lengths: list[Any] | None = None
    bleed_durations: list[Any] | None = None
    day_in_cycle: int | None = None
    last_period_start: str | None = None
    as_of_date: str | None = None
    symptoms: list[str] | None = None
    moods: list[str] | None = None
    resting_hr_delta_bpm: float | None = None
    hrv_delta_pct: float | None = None
    temp_delta_c: float | None = None
    ovulation_test: str | None = None
    mucus_quality: str | None = None
    is_bleeding: bool | None = None
    hormonal_contraception: bool = False
    newest_first: bool = False


@dataclass(frozen=True)
class NextPeriodWindow:
    earliest_day: int
    likely_day: int
    latest_day: int
    earliest_days_remaining: int | None
    likely_days_remaining: int | None
    latest_days_remaining: int | None
    earliest_date: str | None
    likely_date: str | None
    latest_date: str | None
    is_overdue: bool

    def to_dict(self) -> dict[str, Any]:
        return {
            "earliestDay": self.earliest_day,
            "likelyDay": self.likely_day,
            "latestDay": self.latest_day,
            "earliestDaysRemaining": self.earliest_days_remaining,
            "likelyDaysRemaining": self.likely_days_remaining,
            "latestDaysRemaining": self.latest_days_remaining,
            "earliestDate": self.earliest_date,
            "likelyDate": self.likely_date,
            "latestDate": self.latest_date,
            "isOverdue": self.is_overdue,
        }


@dataclass(frozen=True)
class FertileWindow:
    start_day: int
    peak_day: int
    end_day: int
    start_date: str | None
    peak_date: str | None
    end_date: str | None
    uncertainty_days: float
    confidence: float
    method: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "startDay": self.start_day,
            "peakDay": self.peak_day,
            "endDay": self.end_day,
            "startDate": self.start_date,
            "peakDate": self.peak_date,
            "endDate": self.end_date,
            "uncertaintyDays": self.uncertainty_days,
            "confidence": self.confidence,
            "method": self.method,
        }


@dataclass(frozen=True)
class ExpectedSymptomSignal:
    signal: str
    label: str
    likelihood: str  # "low" | "moderate" | "elevated"
    direction: str   # "up" | "down" | "variable"
    rationale: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "signal": self.signal,
            "label": self.label,
            "likelihood": self.likelihood,
            "direction": self.direction,
            "rationale": self.rationale,
        }


@dataclass
class CycleRhythmForecast:
    predicted_cycle_length: float
    cycle_length_ci_days: float
    cycle_length_range: tuple[float, float]
    predicted_bleed_duration: float
    next_period_window: NextPeriodWindow
    fertile_window: FertileWindow | None
    ovulation_estimate_day: int | None
    ovulation_confidence: float
    ovulation_uncertainty_days: float | None
    current_phase: str
    phase_progress: float
    day_in_cycle: int | None
    expected_symptom_signals: list[ExpectedSymptomSignal]
    aria_clinical_explanation: str
    aria_simple_explanation: str
    aria_partner_guidance: str
    confidence: str
    confidence_score: float
    firm: bool
    abstained: bool
    abstention_reason: str | None
    irregularity_flag: bool
    regime_shift: bool
    method: str
    n_cycles: int
    biometric_signals_used: list[str]
    support_phase: str
    energy_band: str
    disclaimer: str = CYCLE_DISCLAIMER

    def to_dict(self) -> dict[str, Any]:
        ovulation_block: dict[str, Any] | None = None
        if self.ovulation_estimate_day is not None and self.fertile_window is not None:
            ovulation_block = {
                "day": self.ovulation_estimate_day,
                "date": self.fertile_window.peak_date,
                "confidence": self.ovulation_confidence,
                "uncertaintyDays": self.ovulation_uncertainty_days,
                "method": self.fertile_window.method,
            }
        return {
            "schemaVersion": SCHEMA_VERSION,
            "source": SOURCE,
            "firm": self.firm,
            "abstained": self.abstained,
            "abstentionReason": self.abstention_reason,
            "method": self.method,
            "nCycles": self.n_cycles,
            "confidence": self.confidence,
            "confidenceScore": self.confidence_score,
            "irregularityFlag": self.irregularity_flag,
            "regimeShift": self.regime_shift,
            "predictedCycleLength": self.predicted_cycle_length,
            "cycleLengthCIDays": self.cycle_length_ci_days,
            "cycleLengthRange": [self.cycle_length_range[0], self.cycle_length_range[1]],
            "predictedBleedDuration": self.predicted_bleed_duration,
            "dayInCycle": self.day_in_cycle,
            "currentPhase": self.current_phase,
            "phaseProgress": self.phase_progress,
            "nextPeriodWindow": self.next_period_window.to_dict(),
            "fertileWindow": self.fertile_window.to_dict() if self.fertile_window else None,
            "ovulationEstimate": ovulation_block,
            "ovulationEstimateDay": self.ovulation_estimate_day,
            "expectedSymptomSignals": [s.to_dict() for s in self.expected_symptom_signals],
            "biometricSignalsUsed": list(self.biometric_signals_used),
            "ariaClinicalExplanation": self.aria_clinical_explanation,
            "ariaSimpleExplanation": self.aria_simple_explanation,
            "ariaPartnerGuidance": self.aria_partner_guidance,
            "disclaimer": self.disclaimer,
        }

    def to_partner_dict(self) -> dict[str, Any]:
        """Strictly redacted partner projection.

        Never includes fertile window, ovulation, flow volume, raw symptoms,
        moods, temperatures, exact dates, cycle day, or clinical rationale.
        """
        extra_thoughtfulness = (
            self.support_phase == "bleeding"
            or (self.support_phase == "winding" and self.energy_band == "low")
        )
        return {
            "schemaVersion": SCHEMA_VERSION,
            "source": SOURCE,
            "supportPhase": self.support_phase,
            "energyBand": self.energy_band,
            "extraThoughtfulnessHelps": extra_thoughtfulness,
            "ariaPartnerGuidance": self.aria_partner_guidance,
            "confidence": self.confidence,
            "disclaimer": self.disclaimer,
        }


def _parse_iso_date(raw: str | None):
    if not isinstance(raw, str):
        return None
    text = raw.strip()
    if len(text) < 10:
        return None
    try:
        from datetime import date as _date

        return _date.fromisoformat(text[:10])
    except ValueError:
        return None


def _add_iso_days(anchor, days: int) -> str | None:
    if anchor is None:
        return None
    from datetime import timedelta as _timedelta

    return (anchor + _timedelta(days=int(days))).isoformat()


def _clean_bounded_series(
    values: list[Any] | None,
    lo: float,
    hi: float,
    *,
    newest_first: bool = False,
    limit: int = MAX_CYCLE_HISTORY,
) -> tuple[list[float], bool]:
    raw = list(values or [])
    if newest_first:
        raw = list(reversed(raw))
    raw = raw[-limit:]
    kept: list[float] = []
    saw_numeric = False
    for item in raw:
        number = _finite(item)
        if number is None:
            continue
        saw_numeric = True
        if lo <= number <= hi:
            kept.append(number)
    return kept, saw_numeric


def _normalize_tokens(items: list[Any] | None) -> set[str]:
    tokens: set[str] = set()
    for item in items or []:
        if isinstance(item, dict):
            item = item.get("symptom") or item.get("name") or item.get("mood") or ""
        if not isinstance(item, str):
            continue
        cleaned = "".join(ch for ch in item.strip().lower() if ch.isalnum())
        if cleaned:
            tokens.add(cleaned)
    return tokens


def _support_phase_for(phase: str) -> str:
    """Coarse partner-safe phase band.

    Deliberately merges follicular, fertileWindow, and ovulation into
    ``rebuilding`` so fertility timing can never be inferred by a partner.
    """
    if phase == "menstruation":
        return "bleeding"
    if phase in ("follicular", "fertileWindow", "ovulation"):
        return "rebuilding"
    if phase == "luteal":
        return "winding"
    return "unknown"


def _energy_band_for(phase: str, phase_progress: float) -> str:
    """Coarse energy band derived from phase only — never raw symptom/mood logs."""
    if phase == "menstruation":
        return "low" if phase_progress < 0.7 else "steady"
    if phase in ("follicular", "fertileWindow", "ovulation"):
        return "high" if phase in ("fertileWindow", "ovulation") or phase_progress >= 0.45 else "steady"
    if phase == "luteal":
        return "low" if phase_progress >= 0.65 else "steady"
    return "steady"


def _build_expected_signals(
    phase: str,
    phase_progress: float,
    *,
    symptoms: set[str],
    moods: set[str],
    resting_hr_delta_bpm: float | None,
    hrv_delta_pct: float | None,
    temp_delta_c: float | None,
) -> list[ExpectedSymptomSignal]:
    signals: list[ExpectedSymptomSignal] = []

    def _add(sig: str, label: str, likelihood: str, direction: str, rationale: str) -> None:
        if any(existing.signal == sig for existing in signals):
            return
        signals.append(
            ExpectedSymptomSignal(
                signal=sig,
                label=label,
                likelihood=likelihood,
                direction=direction,
                rationale=rationale,
            )
        )

    autonomic_strain = (
        (hrv_delta_pct is not None and hrv_delta_pct <= -6.0)
        or (resting_hr_delta_bpm is not None and resting_hr_delta_bpm >= 2.0)
    )
    temp_up = temp_delta_c is not None and temp_delta_c >= 0.20

    cramp_logged = bool(symptoms & {"cramps", "backache", "pelvicpain"})
    fatigue_logged = bool(symptoms & {"fatigue", "brainfog", "headache"})
    sleep_logged = bool(symptoms & {"insomnia", "nightsweats", "hotflash"})
    mood_logged = bool(
        (symptoms & {"moodlow", "anxietyhigh", "cravings", "bloating"})
        or (moods & {"low", "irritable", "anxious", "stressed", "sensitive"})
    )

    if phase == "menstruation":
        _add(
            "energy_dip",
            "Energy dip",
            "elevated" if (phase_progress < 0.6 or fatigue_logged) else "moderate",
            "down",
            "Low estrogen and progesterone early in menstruation commonly lower perceived energy and favor auto-regulated pacing.",
        )
        _add(
            "cramp_sensitivity",
            "Cramp & recovery sensitivity",
            "elevated" if (phase_progress < 0.65 or cramp_logged) else "moderate",
            "up",
            "Prostaglandin activity during early bleed days can increase uterine tension, lower-back tightness, and perceived soreness.",
        )
        _add(
            "hydration_need",
            "Hydration & iron focus",
            "elevated",
            "up",
            "Fluid balance and iron replenishment support steady circulation and post-bleed stamina.",
        )
        if autonomic_strain or sleep_logged:
            _add(
                "hrv_shift",
                "HRV & autonomic shift",
                "elevated" if autonomic_strain else "moderate",
                "down",
                "Recent autonomic readings show slightly tighter recovery headroom; prioritizing sleep duration helps rebound.",
            )
    elif phase == "follicular":
        _add(
            "recovery_rebound",
            "Recovery & energy rebound",
            "elevated",
            "up",
            "Rising estradiol after bleeding typically supports steadier sleep architecture and faster between-session recovery.",
        )
        _add(
            "strength_window",
            "Training readiness window",
            "elevated" if not autonomic_strain else "moderate",
            "up",
            "Follicular physiology generally supports progressive training, skill work, and sharper focus.",
        )
        _add(
            "hrv_shift",
            "Parasympathetic stability",
            "moderate",
            "up" if not autonomic_strain else "down",
            (
                "Current resting HR/HRV signals look slightly taxed despite the follicular window; match intensity to today's readiness."
                if autonomic_strain
                else "HRV often trends steadier or slightly higher relative to late-luteal baselines."
            ),
        )
    elif phase in ("fertileWindow", "ovulation"):
        _add(
            "strength_window",
            "Peak energy & drive",
            "elevated" if not fatigue_logged else "moderate",
            "up",
            "Estrogen peaks around mid-cycle, often pairing with higher motivation, focus, and high-output capacity.",
        )
        _add(
            "hydration_need",
            "Warm-up & hydration focus",
            "moderate",
            "up",
            "Higher intensity output and mid-cycle hormonal shifts reward thorough joint warm-ups and consistent electrolytes.",
        )
        _add(
            "hrv_shift",
            "Mid-cycle autonomic transition",
            "elevated" if autonomic_strain else "moderate",
            "variable",
            "Resting HR begins nudging upward around ovulation as the body prepares for the luteal phase.",
        )
        if temp_up:
            _add(
                "temp_elevation",
                "Post-ovulatory temperature rise",
                "elevated",
                "up",
                "An upward shift in baseline temperature aligns with rising progesterone right after ovulation.",
            )
    elif phase == "luteal":
        late_luteal = phase_progress >= 0.65
        _add(
            "hrv_shift",
            "HRV dip & RHR elevation",
            "elevated" if (late_luteal or autonomic_strain) else "moderate",
            "down",
            "Progesterone raises resting metabolic rate and heart rate, commonly nudging HRV slightly below follicular baselines.",
        )
        _add(
            "sleep_sensitivity",
            "Sleep & heat sensitivity",
            "elevated" if (late_luteal or temp_up or sleep_logged) else "moderate",
            "up",
            "Higher luteal core temperature can make sleep lighter or warmer; a cooler room and earlier wind-down help.",
        )
        if late_luteal or fatigue_logged:
            _add(
                "energy_dip",
                "Late-luteal energy dip",
                "elevated" if (late_luteal and (fatigue_logged or autonomic_strain)) else "moderate",
                "down",
                "Declining progesterone and estrogen late in the luteal phase can lower high-intensity tolerance and increase fatigue.",
            )
        if temp_up:
            _add(
                "temp_elevation",
                "Luteal temperature elevation",
                "elevated",
                "up",
                "Elevated skin/basal temperature reflects progesterone's thermogenic effect during the luteal phase.",
            )
        if late_luteal or mood_logged:
            _add(
                "mood_sensitivity",
                "Mood & stress sensitivity",
                "elevated" if mood_logged else "moderate",
                "variable",
                "Late-luteal hormone shifts can amplify stress reactivity and cravings; steady meals and lower friction help.",
            )
    else:
        _add(
            "energy_dip",
            "Baseline rhythm calibration",
            "low",
            "variable",
            "Log period start and end days across at least two cycles so ARIA can personalize phase-specific energy and recovery signals.",
        )
        if autonomic_strain:
            _add(
                "hrv_shift",
                "Autonomic strain signal",
                "elevated",
                "down",
                "Today's HRV/resting HR deviation points to extra recovery demand regardless of cycle phase.",
            )

    return signals[:4]


def _build_clinical_explanation(
    *,
    phase: str,
    day_in_cycle: int | None,
    predicted_cycle_length: float,
    ci_days: float,
    n_cycles: int,
    abstained: bool,
    abstention_reason: str | None,
    irregularity_flag: bool,
    regime_shift: bool,
    ovulation_day: int | None,
    ovu_uncertainty: float | None,
    ovu_method: str,
    hormonal_contraception: bool,
    biometrics_used: list[str],
    resting_hr_delta_bpm: float | None,
    hrv_delta_pct: float | None,
    temp_delta_c: float | None,
) -> str:
    parts: list[str] = []

    if abstained:
        if abstention_reason == "no_cycle_history" or abstention_reason == "out_of_range_history":
            parts.append(
                f"Using a 28.0 ± {ci_days:.1f} day population reference because fewer than two valid "
                "completed cycles are logged (low confidence; personal forecast withheld)."
            )
        elif abstention_reason == "insufficient_cycle_history":
            parts.append(
                f"Shrinking 1 logged cycle toward a 28-day prior yields {predicted_cycle_length:.1f} ± {ci_days:.1f} days "
                "(low confidence until at least 2 completed cycles establish personal variability)."
            )
        elif abstention_reason == "high_cycle_variability":
            parts.append(
                f"Across {n_cycles} logged cycles, high cycle-to-cycle spread produces a wide "
                f"{predicted_cycle_length:.1f} ± {ci_days:.1f} day band (low confidence; point timing withheld)."
            )
        else:
            parts.append(
                f"Baseline cycle estimate is {predicted_cycle_length:.1f} ± {ci_days:.1f} days (low confidence)."
            )
    else:
        shift_note = " after refitting to a recent length shift" if regime_shift else ""
        parts.append(
            f"Calibrated damped-trend and robust-median model over {n_cycles} completed cycles{shift_note} "
            f"projects a {predicted_cycle_length:.1f} ± {ci_days:.1f} day cycle."
        )

    day_prefix = f"Cycle Day {day_in_cycle} maps to the " if day_in_cycle is not None else "Current state maps to the "
    phase_phys = {
        "menstruation": (
            f"{day_prefix}menstrual phase, where estradiol and progesterone are at cycle lows "
            "and endometrial shedding is driven by local prostaglandin signaling."
        ),
        "follicular": (
            f"{day_prefix}follicular phase, where rising estradiol supports follicular maturation, "
            "lower resting cardiovascular load, and stronger neuromuscular recovery."
        ),
        "fertileWindow": (
            f"{day_prefix}pre-ovulatory fertile window, characterized by peaking estradiol ahead of "
            "the luteinizing hormone (LH) surge."
        ),
        "ovulation": (
            f"{day_prefix}estimated ovulatory window around the mid-cycle LH surge and transition "
            "from estradiol dominance toward luteal progesterone secretion."
        ),
        "luteal": (
            f"{day_prefix}luteal phase, where corpus luteum progesterone elevates core temperature "
            "and sympathetic tone, often nudging resting HR up and HRV down before tapering near menses."
        ),
        "unknown": (
            "Current cycle day is unknown without a recent period start date, so phase physiology "
            "cannot be localized yet."
        ),
    }
    parts.append(phase_phys.get(phase, phase_phys["unknown"]))

    if hormonal_contraception:
        parts.append(
            "Hormonal contraception mode is active, so natural ovulation and fertile-window timing "
            "are intentionally suppressed."
        )
    elif ovulation_day is not None and ovu_uncertainty is not None:
        method_label = ovu_method.replace("_", " ")
        parts.append(
            f"Ovulation is estimated near Day {ovulation_day} (±{ovu_uncertainty:.1f}d, {method_label})."
        )

    bio_notes: list[str] = []
    if temp_delta_c is not None:
        bio_notes.append(f"temperature {temp_delta_c:+.2f}°C vs baseline")
    if resting_hr_delta_bpm is not None:
        bio_notes.append(f"resting HR {resting_hr_delta_bpm:+.1f} bpm")
    if hrv_delta_pct is not None:
        bio_notes.append(f"HRV {hrv_delta_pct:+.1f}%")
    if bio_notes:
        parts.append("Observed physiological telemetry (" + ", ".join(bio_notes) + ") was integrated into phase signals.")
    elif biometrics_used:
        parts.append(f"Biomarker inputs integrated: {', '.join(biometrics_used)}.")

    if irregularity_flag:
        parts.append(
            "Wide cycle-length variation is present; treat window dates as broad planning ranges."
        )

    parts.append("For personal planning and educational telemetry only — not medical advice or contraception.")
    return " ".join(parts)


def _build_simple_explanation(
    *,
    phase: str,
    phase_progress: float,
    day_in_cycle: int | None,
    likely_days_remaining: int | None,
    abstained: bool,
    irregularity_flag: bool,
    hormonal_contraception: bool,
    is_overdue: bool,
) -> str:
    if phase == "menstruation":
        body = (
            "Your body is in its period phase right now, when hormones are at their lowest and "
            "energy can feel a bit quieter. Give yourself permission to pace workouts by feel, "
            "stay hydrated, and lean into warmth or extra rest."
        )
    elif phase == "follicular":
        body = (
            "You are in your follicular rebuild — estrogen is climbing back up, which often brings "
            "steadier energy, clearer focus, and easier recovery. It is usually a great stretch "
            "to build momentum on training or bigger projects."
        )
    elif phase == "fertileWindow":
        body = (
            "You are moving into your higher-energy mid-cycle stretch as estrogen builds toward "
            "its peak. Many people notice stronger drive and stamina here — just keep hydration "
            "and warm-ups steady."
        )
    elif phase == "ovulation":
        body = (
            "You are right around mid-cycle peak, when energy and focus often feel strongest. "
            "Enjoy the momentum while warming up thoroughly and keeping sleep steady as your body "
            "gets ready to shift gears."
        )
    elif phase == "luteal":
        if is_overdue:
            body = (
                "You are slightly past your usual cycle window — small shifts from sleep, travel, "
                "or stress are common. Keep things gentle and log Day 1 whenever bleeding begins "
                "so I can recalibrate your rhythm."
            )
        elif phase_progress >= 0.65:
            soon = (
                f"Your next period is likely about {likely_days_remaining} days away. "
                if likely_days_remaining is not None and likely_days_remaining > 0
                else ""
            )
            body = (
                f"You are in the home stretch of your luteal phase. {soon}"
                "Sleep can feel a little lighter and energy may dip, so a cooler bedroom, steady "
                "meals, and lighter recovery margins usually feel best."
            )
        else:
            body = (
                "You are in your luteal phase, where progesterone gently shifts your body toward "
                "a calmer, warmer pace. Steady aerobic work, quality technique, and protecting "
                "your wind-down routine tend to pay off most right now."
            )
    else:
        body = (
            "I do not have a recent period start date yet, so I am holding off on guessing your "
            "current phase. Once you log your last period start, I will tailor daily energy and "
            "planning guidance to your rhythm."
        )

    if abstained:
        if irregularity_flag:
            body += " Because your recent cycles have varied quite a bit, I am keeping dates as wide estimates rather than over-promising a single day."
        else:
            body += " I am still learning your personal pattern — logging at least two full cycles will noticeably sharpen your forecast."
    elif day_in_cycle is not None and likely_days_remaining is not None and likely_days_remaining > 0 and phase not in ("luteal", "unknown"):
        body += f" Right now you are on Day {day_in_cycle}, with your next period window likely about {likely_days_remaining} days out."

    if hormonal_contraception:
        body += " Since hormonal contraception is on, I keep the focus on your bleed and energy rhythm rather than ovulation timing."

    return body


def forecast_cycle_rhythm(
    inp: CycleRhythmInput | None = None,
    *,
    cycle_lengths: list[Any] | None = None,
    bleed_durations: list[Any] | None = None,
    day_in_cycle: int | None = None,
    last_period_start: str | None = None,
    as_of_date: str | None = None,
    symptoms: list[str] | None = None,
    moods: list[str] | None = None,
    resting_hr_delta_bpm: float | None = None,
    hrv_delta_pct: float | None = None,
    temp_delta_c: float | None = None,
    ovulation_test: str | None = None,
    mucus_quality: str | None = None,
    is_bleeding: bool | None = None,
    hormonal_contraception: bool = False,
    newest_first: bool = False,
) -> CycleRhythmForecast:
    """Calibrated Cycle Health forecast with graceful abstention on sparse history.

    Pure stdlib, deterministic, request-scoped (writes nothing to storage).
    Combines damped Holt local trend with robust median/MAD dispersion and
    optional physiological telemetry (RHR, HRV, temperature, LH/mucus cues).
    """
    if inp is not None:
        cycle_lengths = inp.cycle_lengths if cycle_lengths is None else cycle_lengths
        bleed_durations = inp.bleed_durations if bleed_durations is None else bleed_durations
        day_in_cycle = inp.day_in_cycle if day_in_cycle is None else day_in_cycle
        last_period_start = inp.last_period_start if last_period_start is None else last_period_start
        as_of_date = inp.as_of_date if as_of_date is None else as_of_date
        symptoms = inp.symptoms if symptoms is None else symptoms
        moods = inp.moods if moods is None else moods
        resting_hr_delta_bpm = (
            inp.resting_hr_delta_bpm if resting_hr_delta_bpm is None else resting_hr_delta_bpm
        )
        hrv_delta_pct = inp.hrv_delta_pct if hrv_delta_pct is None else hrv_delta_pct
        temp_delta_c = inp.temp_delta_c if temp_delta_c is None else temp_delta_c
        ovulation_test = inp.ovulation_test if ovulation_test is None else ovulation_test
        mucus_quality = inp.mucus_quality if mucus_quality is None else mucus_quality
        is_bleeding = inp.is_bleeding if is_bleeding is None else is_bleeding
        hormonal_contraception = bool(inp.hormonal_contraception or hormonal_contraception)
        newest_first = bool(inp.newest_first or newest_first)

    cleaned_cycles, saw_numeric_cycle = _clean_bounded_series(
        cycle_lengths, CYCLE_MIN_DAYS, CYCLE_MAX_DAYS, newest_first=newest_first
    )
    cleaned_bleeds, _ = _clean_bounded_series(
        bleed_durations, BLEED_MIN_DAYS, BLEED_MAX_DAYS, newest_first=newest_first
    )
    n_cycles = len(cleaned_cycles)

    # Resolve dates & current day in cycle
    anchor_date = _parse_iso_date(last_period_start)
    ref_date = _parse_iso_date(as_of_date)
    resolved_day: int | None = None
    if day_in_cycle is not None and not isinstance(day_in_cycle, bool):
        try:
            candidate_day = int(day_in_cycle)
            if 1 <= candidate_day <= 180:
                resolved_day = candidate_day
        except (TypeError, ValueError):
            resolved_day = None
    if resolved_day is None and anchor_date is not None and ref_date is not None:
        delta_days = (ref_date - anchor_date).days + 1
        if 1 <= delta_days <= 180:
            resolved_day = delta_days
    if anchor_date is None and ref_date is not None and resolved_day is not None:
        from datetime import timedelta as _timedelta

        anchor_date = ref_date - _timedelta(days=resolved_day - 1)

    # Bleed duration estimate
    if len(cleaned_bleeds) >= 2:
        bleed_base = st.robust_baseline(cleaned_bleeds)
        bleed_ewma = st.ewma(cleaned_bleeds, alpha=0.4)
        predicted_bleed = round(_clip(0.5 * bleed_base.median + 0.5 * bleed_ewma, 2.0, 10.0), 1)
    elif len(cleaned_bleeds) == 1:
        predicted_bleed = round(_clip(0.6 * cleaned_bleeds[0] + 0.4 * BLEED_DEFAULT_DAYS, 2.0, 10.0), 1)
    else:
        predicted_bleed = BLEED_DEFAULT_DAYS

    # Cycle length & calibrated variability
    abstained = False
    abstention_reason: str | None = None
    regime_shift = False
    irregularity_flag = False
    firm = False

    if n_cycles == 0:
        abstained = True
        abstention_reason = "out_of_range_history" if saw_numeric_cycle else "no_cycle_history"
        predicted_length = CYCLE_DEFAULT_DAYS
        ci_days = 5.0
        confidence = "low"
        confidence_score = 0.20
        method = "population_baseline"
    elif n_cycles == 1:
        abstained = True
        abstention_reason = "insufficient_cycle_history"
        predicted_length = round(0.55 * cleaned_cycles[0] + 0.45 * CYCLE_DEFAULT_DAYS, 1)
        ci_days = 4.0
        confidence = "low"
        confidence_score = 0.35
        method = "single_cycle_shrinkage"
    else:
        window = cleaned_cycles
        if len(cleaned_cycles) >= 6:
            change = st.detect_change_point(cleaned_cycles)
            if change.detected and change.index is not None:
                tail = cleaned_cycles[change.index:]
                if len(tail) >= 3:
                    window = tail
                    regime_shift = True

        base = st.robust_baseline(window)
        med = base.median
        if len(window) >= 3:
            level, trend, residuals = _holt(window)
            holt_next = _clip(_holt_step(level, trend, 1), med - 4.0, med + 4.0)
            w_holt = min(0.65, 0.35 + 0.06 * len(window))
            predicted_length = round(_clip(w_holt * holt_next + (1.0 - w_holt) * med, 18.0, 55.0), 1)
            rmse = math.sqrt(sum(r * r for r in residuals) / len(residuals)) if residuals else 0.0
            method = "damped_holt_robust"
        else:
            # 2 cycles: recency-weighted average blended slightly with prior for stability
            weighted = 0.60 * window[-1] + 0.40 * window[0]
            predicted_length = round(_clip(0.85 * weighted + 0.15 * CYCLE_DEFAULT_DAYS, 18.0, 55.0), 1)
            rmse = abs(window[-1] - window[0]) / 2.0
            method = "recency_weighted_empirical"

        robust_sigma = (
            1.4826 * base.mad
            if base.mad > 1e-6
            else (1.2533 * base.mean_ad if base.mean_ad > 1e-6 else st.stdev(window))
        )
        sigma = max(robust_sigma, rmse, 0.65)
        t_factor = (
            1.96 if len(window) >= 8 else (2.15 if len(window) >= 5 else (2.45 if len(window) >= 3 else 2.75))
        )
        ci_days = round(_clip(sigma * (t_factor / 1.5), 1.0, 8.0), 1)
        irregularity_flag = sigma >= 4.0 or ci_days >= 5.0

        if irregularity_flag:
            abstained = True
            abstention_reason = "high_cycle_variability"
            firm = False
            confidence = "low"
            confidence_score = round(_clip(0.32 - 0.02 * max(0.0, ci_days - 5.0), 0.18, 0.35), 2)
        else:
            firm = True
            base_score = 0.50 + min(0.32, 0.055 * len(window)) - 0.06 * max(0.0, ci_days - 1.0)
            if regime_shift:
                base_score -= 0.06
            confidence_score = round(_clip(base_score, 0.42, 0.90), 2)
            if len(window) >= 5 and ci_days <= 2.2 and not regime_shift:
                confidence = "high"
            elif ci_days <= 4.0:
                confidence = "medium"
            else:
                confidence = "low"

    cycle_range = (
        round(max(CYCLE_MIN_DAYS, predicted_length - ci_days), 1),
        round(min(CYCLE_MAX_DAYS, predicted_length + ci_days), 1),
    )

    # Biometrics & biomarkers normalization
    rhr_delta = _finite(resting_hr_delta_bpm)
    hrv_delta = _finite(hrv_delta_pct)
    temp_delta = _finite(temp_delta_c)
    if rhr_delta is not None:
        rhr_delta = _clip(rhr_delta, -25.0, 35.0)
    if hrv_delta is not None:
        hrv_delta = _clip(hrv_delta, -80.0, 120.0)
    if temp_delta is not None:
        temp_delta = _clip(temp_delta, -1.5, 2.5)

    ovu_test_norm = str(ovulation_test or "").strip()
    mucus_norm = str(mucus_quality or "").strip()
    biometrics_used: list[str] = []
    if rhr_delta is not None:
        biometrics_used.append("resting_hr_delta")
    if hrv_delta is not None:
        biometrics_used.append("hrv_delta")
    if temp_delta is not None:
        biometrics_used.append("temp_delta")

    # Ovulation & fertile window
    ovulation_estimate_day: int | None = None
    ovulation_confidence = 0.0
    ovulation_uncertainty_days: float | None = None
    fertile_window: FertileWindow | None = None
    ovu_method = "suppressed_hormonal" if hormonal_contraception else (
        "baseline_estimate" if abstained else "calendar_calibrated"
    )

    if not hormonal_contraception:
        luteal_est = _clip(13.5 + 0.05 * (predicted_length - 28.0), 12.0, 15.0)
        ovu_float = _clip(
            predicted_length - luteal_est,
            max(predicted_bleed + 2.0, 8.0),
            max(9.0, predicted_length - 10.0),
        )
        ovu_conf = confidence_score * 0.85
        biomarker_confirmed = False

        if ovu_test_norm in ("lhSurge", "positive"):
            biometrics_used.append("ovulation_test")
            if resolved_day is not None and abs(resolved_day - ovu_float) <= 6:
                ovu_float = _clip(resolved_day + 1.0, 8.0, predicted_length - 9.0)
            ovu_conf += 0.18
            biomarker_confirmed = True
            ovu_method = "lh_calibrated"
        elif ovu_test_norm == "estrogenSurge":
            biometrics_used.append("ovulation_test")
            ovu_conf += 0.08
            ovu_method = "estrogen_calibrated"

        if temp_delta is not None and temp_delta >= 0.20:
            if resolved_day is not None and resolved_day >= max(9, int(round(ovu_float)) - 3):
                if resolved_day <= int(round(ovu_float)) + 2:
                    ovu_float = _clip(float(resolved_day - 1), 8.0, predicted_length - 9.0)
                ovu_conf += 0.14
                biomarker_confirmed = True
                if ovu_method in ("calendar_calibrated", "baseline_estimate"):
                    ovu_method = "bbt_calibrated"

        if mucus_norm in ("eggWhite", "watery"):
            biometrics_used.append("cervical_mucus")
            if resolved_day is not None and abs(resolved_day - ovu_float) <= 4:
                ovu_conf += 0.08
                if ovu_method == "calendar_calibrated":
                    ovu_method = "biomarker_calibrated"

        if rhr_delta is not None and rhr_delta >= 1.5 and hrv_delta is not None and hrv_delta <= -4.0:
            ovu_conf += 0.06
            if ovu_method == "calendar_calibrated":
                ovu_method = "biometric_calibrated"

        ovulation_estimate_day = int(round(ovu_float))
        ovulation_uncertainty_days = round(
            _clip(ci_days * 0.70 + (0.0 if biomarker_confirmed else 0.9), 1.0, 5.0),
            1,
        )
        ovulation_confidence = round(_clip(ovu_conf, 0.15, 0.94), 2)
        if biomarker_confirmed and confidence_score < 0.85:
            confidence_score = round(_clip(confidence_score + 0.05, 0.20, 0.94), 2)

        bleed_int = max(1, int(round(predicted_bleed)))
        cycle_int = max(15, int(round(predicted_length)))
        fertile_start = max(bleed_int + 1, ovulation_estimate_day - 5)
        fertile_end = min(cycle_int - 1, ovulation_estimate_day + 1)
        if fertile_start > fertile_end:
            fertile_start = max(1, fertile_end - 2)
        fertile_window = FertileWindow(
            start_day=fertile_start,
            peak_day=ovulation_estimate_day,
            end_day=fertile_end,
            start_date=_add_iso_days(anchor_date, fertile_start - 1),
            peak_date=_add_iso_days(anchor_date, ovulation_estimate_day - 1),
            end_date=_add_iso_days(anchor_date, fertile_end - 1),
            uncertainty_days=ovulation_uncertainty_days,
            confidence=ovulation_confidence,
            method=ovu_method,
        )

    # Next period window
    earliest_day = max(int(CYCLE_MIN_DAYS), int(math.floor(predicted_length - ci_days)) + 1)
    likely_day = int(round(predicted_length)) + 1
    latest_day = int(math.ceil(predicted_length + ci_days)) + 1
    if resolved_day is not None:
        earliest_rem: int | None = earliest_day - resolved_day
        likely_rem: int | None = likely_day - resolved_day
        latest_rem: int | None = latest_day - resolved_day
        is_overdue = resolved_day > latest_day or (resolved_day > likely_day and not abstained)
    else:
        earliest_rem = None
        likely_rem = None
        latest_rem = None
        is_overdue = False

    next_window = NextPeriodWindow(
        earliest_day=earliest_day,
        likely_day=likely_day,
        latest_day=latest_day,
        earliest_days_remaining=earliest_rem,
        likely_days_remaining=likely_rem,
        latest_days_remaining=latest_rem,
        earliest_date=_add_iso_days(anchor_date, earliest_day - 1),
        likely_date=_add_iso_days(anchor_date, likely_day - 1),
        latest_date=_add_iso_days(anchor_date, latest_day - 1),
        is_overdue=is_overdue,
    )

    # Current phase & phase progress
    bleed_end = max(1, int(round(predicted_bleed)))
    cycle_int = max(15, int(round(predicted_length)))
    if resolved_day is None:
        if is_bleeding is True:
            current_phase = "menstruation"
            phase_progress = 0.25
        else:
            current_phase = "unknown"
            phase_progress = 0.0
    elif is_bleeding is True and resolved_day <= max(bleed_end + 3, 10):
        current_phase = "menstruation"
        phase_progress = round(_clip(resolved_day / max(1, bleed_end), 0.0, 1.0), 2)
    elif is_bleeding is not False and resolved_day <= bleed_end:
        current_phase = "menstruation"
        phase_progress = round(_clip(resolved_day / max(1, bleed_end), 0.0, 1.0), 2)
    elif hormonal_contraception or fertile_window is None or ovulation_estimate_day is None:
        midpoint = max(bleed_end + 2, cycle_int // 2)
        if resolved_day <= midpoint:
            current_phase = "follicular"
            phase_progress = round(
                _clip((resolved_day - bleed_end) / max(1, midpoint - bleed_end), 0.0, 1.0), 2
            )
        else:
            current_phase = "luteal"
            phase_progress = round(
                _clip((resolved_day - midpoint) / max(1, cycle_int - midpoint), 0.0, 1.0), 2
            )
    else:
        if resolved_day < fertile_window.start_day:
            current_phase = "follicular"
            phase_progress = round(
                _clip(
                    (resolved_day - bleed_end) / max(1, fertile_window.start_day - bleed_end),
                    0.0,
                    1.0,
                ),
                2,
            )
        elif resolved_day == ovulation_estimate_day:
            current_phase = "ovulation"
            phase_progress = 0.85 if (temp_delta is not None and temp_delta >= 0.20) else 0.5
        elif fertile_window.start_day <= resolved_day <= fertile_window.end_day:
            current_phase = "fertileWindow"
            span_fw = max(1, fertile_window.end_day - fertile_window.start_day + 1)
            phase_progress = round(_clip((resolved_day - fertile_window.start_day + 1) / span_fw, 0.0, 1.0), 2)
        else:
            current_phase = "luteal"
            luteal_span = max(1, cycle_int - fertile_window.end_day)
            phase_progress = round(_clip((resolved_day - fertile_window.end_day) / luteal_span, 0.0, 1.0), 2)

    symptom_tokens = _normalize_tokens(symptoms)
    mood_tokens = _normalize_tokens(moods)
    expected_signals = _build_expected_signals(
        current_phase,
        phase_progress,
        symptoms=symptom_tokens,
        moods=mood_tokens,
        resting_hr_delta_bpm=rhr_delta,
        hrv_delta_pct=hrv_delta,
        temp_delta_c=temp_delta,
    )

    # Strictly redacted partner guidance (coarse phase + coarse energy ONLY)
    support_phase = _support_phase_for(current_phase)
    energy_band = _energy_band_for(current_phase, phase_progress)
    partner_guidance = _PARTNER_GUIDANCE_BY_BAND.get(
        (support_phase, energy_band),
        _PARTNER_GUIDANCE_BY_BAND[("unknown", "steady")],
    )

    clinical_explanation = _build_clinical_explanation(
        phase=current_phase,
        day_in_cycle=resolved_day,
        predicted_cycle_length=predicted_length,
        ci_days=ci_days,
        n_cycles=n_cycles,
        abstained=abstained,
        abstention_reason=abstention_reason,
        irregularity_flag=irregularity_flag,
        regime_shift=regime_shift,
        ovulation_day=ovulation_estimate_day,
        ovu_uncertainty=ovulation_uncertainty_days,
        ovu_method=ovu_method,
        hormonal_contraception=hormonal_contraception,
        biometrics_used=biometrics_used,
        resting_hr_delta_bpm=rhr_delta,
        hrv_delta_pct=hrv_delta,
        temp_delta_c=temp_delta,
    )

    simple_explanation = _build_simple_explanation(
        phase=current_phase,
        phase_progress=phase_progress,
        day_in_cycle=resolved_day,
        likely_days_remaining=next_window.likely_days_remaining,
        abstained=abstained,
        irregularity_flag=irregularity_flag,
        hormonal_contraception=hormonal_contraception,
        is_overdue=is_overdue,
    )

    return CycleRhythmForecast(
        predicted_cycle_length=predicted_length,
        cycle_length_ci_days=ci_days,
        cycle_length_range=cycle_range,
        predicted_bleed_duration=predicted_bleed,
        next_period_window=next_window,
        fertile_window=fertile_window,
        ovulation_estimate_day=ovulation_estimate_day,
        ovulation_confidence=ovulation_confidence,
        ovulation_uncertainty_days=ovulation_uncertainty_days,
        current_phase=current_phase,
        phase_progress=phase_progress,
        day_in_cycle=resolved_day,
        expected_symptom_signals=expected_signals,
        aria_clinical_explanation=clinical_explanation,
        aria_simple_explanation=simple_explanation,
        aria_partner_guidance=partner_guidance,
        confidence=confidence,
        confidence_score=confidence_score,
        firm=firm,
        abstained=abstained,
        abstention_reason=abstention_reason,
        irregularity_flag=irregularity_flag,
        regime_shift=regime_shift,
        method=method,
        n_cycles=n_cycles,
        biometric_signals_used=biometrics_used,
        support_phase=support_phase,
        energy_band=energy_band,
    )

