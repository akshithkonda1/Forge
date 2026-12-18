"""Aria's general predictive framework.

The generalized learner (conversation and priors, no calendar and no body)
still has to say what is likely next — or abstain. Contextual specialists
stay specialists: ``readiness_forecast`` is tomorrow's one-step posture,
``user_working_model`` is how this person tends to work. This module is
the shared contract both paths speak.

Three model kinds, one bundle:

* **series** — OLS projection with a residual prediction interval
  (``biometrics.statistics.forecast``). A detected regime shift refits on
  the new window instead of dragging the old level forward.
* **specialist** — tomorrow's readiness, and only when today's score was
  actually measured. Low coverage withholds the point. A missing today
  is not a score of 75.
* **categorical** — follow-through from the Dirichlet posterior already
  on the persona. The cold-start prior is not a personal forecast.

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
            if item.kind == "categorical" and item.mode:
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


def forecast_series(target: str, values: list[Any] | None, *, newest_first: bool = False) -> Forecast:
    """Project one numeric target. Abstains until the history can support it."""
    if target not in BOUNDS:
        return _abstain(target, "series", "unknown_target", 0, "ols_interval")
    cleaned, early = _clean(values, target, newest_first)
    if early is not None and early != "thin_history":
        return _abstain(target, "series", early, len(cleaned), "ols_interval")
    if early == "thin_history":
        return _abstain(target, "series", "thin_history", len(cleaned), "ols_interval")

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

    projected = st.forecast(window, horizon=HORIZON, confidence=0.80)
    lo, hi = BOUNDS[target]
    span = hi - lo or 1.0
    # Firmness uses the raw interval. Clamping to the scale afterwards
    # would shrink a wide or out-of-range forecast and make it look certain.
    raw_point = projected.projected[0]
    raw_width = abs(projected.upper[0] - projected.lower[0])
    relative = raw_width / span
    r2 = float(projected.trend.r2)
    direction = projected.trend.direction
    if raw_point < lo or raw_point > hi:
        withheld = _abstain(target, "series", "beyond_scale", len(window), "ols_interval")
        withheld.direction = direction
        return withheld
    if relative > WIDE_RELATIVE:
        withheld = _abstain(target, "series", "interval_too_wide", len(window), "ols_interval")
        withheld.direction = direction
        return withheld

    horizon: list[dict[str, Any]] = []
    for step, point, lower, upper in zip(
        range(1, HORIZON + 1), projected.projected, projected.lower, projected.upper
    ):
        bounded_point = _round_for(target, max(lo, min(hi, point)))
        bounded_lower = _round_for(target, max(lo, min(hi, lower)))
        bounded_upper = _round_for(target, max(lo, min(hi, upper)))
        if bounded_lower > bounded_upper:
            bounded_lower, bounded_upper = bounded_upper, bounded_lower
        horizon.append({
            "step": step,
            "point": bounded_point,
            "lower": bounded_lower,
            "upper": bounded_upper,
        })
    head = horizon[0]

    level = _confidence(len(window), relative, r2, regime, direction)
    firm = level != "low"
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
        method="ols_interval",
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


def forecast_bundle(
    series: dict[str, list[Any]] | None = None,
    *,
    newest_first: bool = False,
    readiness: rf.ForecastInput | None = None,
    follow: tuple[float, float, int] | None = None,
) -> Bundle:
    """One bundle covering every registered target, firm or withheld."""
    provided = series or {}
    forecasts = [
        forecast_series(target, provided.get(target), newest_first=newest_first)
        for target in SERIES_TARGETS
    ]
    forecasts.append(forecast_tomorrow(readiness))
    if follow is None:
        forecasts.append(_abstain(
            "follow_through", "categorical", "no_observations", 0, "dirichlet_prior"
        ))
    else:
        forecasts.append(forecast_follow_through(*follow))
    return Bundle(forecasts=forecasts)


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


def from_turn(ctx: Any, persona: Any = None) -> Bundle:
    """What ``adapt`` attaches. Generalized turns still get this bundle."""
    return forecast_bundle(
        _series_from_ctx(ctx),
        readiness=readiness_input_from_ctx(ctx),
        follow=follow_from_persona(persona),
    )
