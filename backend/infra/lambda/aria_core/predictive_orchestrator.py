"""Unified Predictive Learning Orchestrator for ARIA and Forge.

Wires together every predictive and learning model in ``aria_core`` into one
deterministic, stateless, stdlib-only orchestration pass:

1. ``readiness_forecast`` — tomorrow-morning readiness, posture & drivers
2. ``tomorrow_budgets`` — body-budget vs. people-budget constraint
3. ``circadian_rhythm`` — sleep need, sleep debt, energy window & melatonin onset
4. ``wind_down_predictor`` — tonight's wind-down & bedtime window
5. ``predictive`` — Cycle Health phase, next period & fertile window (optional)
6. ``workout_suggestion`` — readiness- & QoL-aware training zone & type
7. ``self_trainer`` — TD/RPROP meta-learning calibration & source attribution

Never persists raw health samples or cycle data server-side. Pure request-scoped
synthesis with epistemic honesty: missing inputs stay absent/low-confidence.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

from . import circadian_rhythm as cr
from . import predictive
from . import readiness_forecast as rf
from . import self_trainer
from . import tomorrow_budgets as tb
from . import wind_down_predictor as wdp
from . import workout_suggestion as ws
from .watch_context import WatchContext


def _opt_float(value: Any) -> float | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def _opt_int(value: Any) -> int | None:
    f = _opt_float(value)
    return int(round(f)) if f is not None else None


def _parse_dt(value: Any) -> datetime | None:
    if isinstance(value, datetime):
        return value if value.tzinfo is not None else value.replace(tzinfo=timezone.utc)
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return datetime.fromtimestamp(float(value), tz=timezone.utc)
    if isinstance(value, str) and value.strip():
        try:
            return datetime.fromisoformat(value.strip().replace("Z", "+00:00"))
        except ValueError:
            return None
    return None


@dataclass
class _LearnerSnapshot:
    td_alpha: float
    calibration: float
    source_w: dict[str, float]
    last_predicted_reward: float = 0.0
    last_td_sign: int = 0
    last_sources: list[str] | None = None
    last_verdict: str = ""
    n_self_train: int = 0
    n_right: int = 0
    n_wrong: int = 0


def _run_self_trainer_step(raw_learner: dict[str, Any], has_body_signal: bool) -> dict[str, Any]:
    """Run one deterministic TD/RPROP calibration step from client learner state."""
    base_alpha = _opt_float(raw_learner.get("tdAlpha")) or 0.22
    base_cal = _opt_float(raw_learner.get("calibration")) or 0.55
    raw_weights = raw_learner.get("sourceWeights") if isinstance(raw_learner.get("sourceWeights"), dict) else {}

    weights = self_trainer.default_source_w()
    for key in self_trainer.SOURCE_KEYS:
        w = _opt_float(raw_weights.get(key))
        if w is not None:
            weights[key] = max(self_trainer.SOURCE_W_MIN, min(self_trainer.SOURCE_W_MAX, w))

    state = _LearnerSnapshot(
        td_alpha=max(self_trainer.ALPHA_MIN, min(self_trainer.ALPHA_MAX, base_alpha)),
        calibration=max(0.0, min(1.0, base_cal)),
        source_w=weights,
    )

    predicted_q = _opt_float(raw_learner.get("predictedReward"))
    actual_q = _opt_float(raw_learner.get("actualReward"))
    feedback_text = str(raw_learner.get("feedbackText") or "").strip()

    if actual_q is None and feedback_text:
        actual_q = self_trainer.conversation_reward(feedback_text)

    hot_sources = [str(s) for s in (raw_learner.get("hotSources") or []) if str(s) in self_trainer.SOURCE_KEYS]
    if not hot_sources and has_body_signal:
        hot_sources = ["body", "ingest"]

    verdict = "unjudged"
    if predicted_q is not None and actual_q is not None:
        state.last_predicted_reward = predicted_q
        state.last_sources = hot_sources
        delta = actual_q - predicted_q
        verdict = self_trainer.apply_judgment(
            state,
            actual_reward=actual_q,
            td_delta=delta,
            default_alpha=base_alpha,
        )

    temperature = self_trainer.heat_from_calibration(state.calibration)
    return {
        "tdAlpha": round(state.td_alpha, 4),
        "calibration": round(state.calibration, 4),
        "temperature": round(temperature, 4),
        "verdict": verdict,
        "sourceWeights": {k: round(v, 4) for k, v in state.source_w.items()},
    }


def _orchestrate_circadian(body: dict[str, Any], now: datetime) -> dict[str, Any] | None:
    raw_nights = body.get("sleepNights") or body.get("sleep_nights")
    if not isinstance(raw_nights, list) or len(raw_nights) < 2:
        return None

    nights: list[cr.Night] = []
    onsets: list[datetime] = []
    sleep_mins: list[float] = []
    for item in raw_nights:
        if not isinstance(item, dict):
            continue
        start = _parse_dt(item.get("start") or item.get("bedtime"))
        end = _parse_dt(item.get("end") or item.get("wake"))
        asleep_h = _opt_float(item.get("asleepHours") or item.get("totalHours"))
        if asleep_h is None and start is not None and end is not None:
            asleep_h = max(0.0, (end - start).total_seconds() / 3600.0)
        if asleep_h is None or asleep_h <= 0:
            continue
        if start is not None and end is not None:
            nights.append(cr.Night(
                onset=start,
                wake=end,
                asleep_hours=asleep_h,
            ))
            onsets.append(start)
        sleep_mins.append(asleep_h * 60.0)

    if len(nights) < 2:
        return None

    phase = cr.phase(nights)
    if phase is None:
        return None

    need = cr.sleep_need_hours(nights)
    debt = cr.sleep_debt_hours(nights, need)
    now_hour = cr.hour_of_day(now)
    awake = cr.hours_awake(now_hour, phase)
    current_energy = cr.energy(now_hour, phase, awake, debt, need)
    current_window = cr.window(now_hour, phase)
    melatonin_hour = cr.melatonin_onset_hour(phase)
    upcoming = cr.next_window(now_hour, phase)

    wind_down_dict: dict[str, Any] | None = None
    if len(onsets) >= 3:
        plan = wdp.plan(onsets, sleep_mins, need * 60.0, now)
        if plan is not None:
            wind_down_dict = {
                "windDownStart": plan.wind_down_start.isoformat(),
                "bedtimeWindowStart": plan.bedtime_window_start.isoformat(),
                "bedtimeWindowEnd": plan.bedtime_window_end.isoformat(),
            }

    return {
        "nightsAnalyzed": len(nights),
        "sleepNeedHours": round(need, 2),
        "sleepDebtHours": round(debt, 2),
        "currentEnergy": round(current_energy, 3),
        "currentWindow": current_window,
        "melatoninOnsetHour": round(melatonin_hour, 2),
        "nextWindow": None if upcoming is None else {"window": upcoming[0], "startsInHours": round(upcoming[1], 2)},
        "phaseConfidence": round(phase.confidence, 3),
        "windDown": wind_down_dict,
    }


def _orchestrate_cycle(body: dict[str, Any]) -> dict[str, Any] | None:
    raw_cycle = body.get("cycle")
    if not isinstance(raw_cycle, dict) or not raw_cycle:
        return None

    cycle_lengths = [int(x) for x in (raw_cycle.get("cycleLengths") or []) if isinstance(x, (int, float))]
    bleed_durations = [int(x) for x in (raw_cycle.get("bleedDurations") or []) if isinstance(x, (int, float))]
    forecast = predictive.forecast_cycle_rhythm(
        predictive.CycleRhythmInput(
            cycle_lengths=cycle_lengths,
            bleed_durations=bleed_durations,
            day_in_cycle=_opt_int(raw_cycle.get("dayInCycle")),
            last_period_start=raw_cycle.get("lastPeriodStart"),
            as_of_date=raw_cycle.get("asOfDate"),
            symptoms=[str(s) for s in (raw_cycle.get("symptoms") or [])],
            moods=[str(m) for m in (raw_cycle.get("moods") or [])],
            resting_hr_delta_bpm=_opt_float(raw_cycle.get("restingHrDeltaBpm")),
            hrv_delta_pct=_opt_float(raw_cycle.get("hrvDeltaPct")),
            temp_delta_c=_opt_float(raw_cycle.get("tempDeltaC")),
            is_bleeding=raw_cycle.get("isBleeding") if isinstance(raw_cycle.get("isBleeding"), bool) else None,
            hormonal_contraception=bool(raw_cycle.get("hormonalContraception", False)),
            newest_first=bool(raw_cycle.get("newestFirst", False)),
        )
    )
    return forecast.to_dict()


def orchestrate(body: dict[str, Any] | None = None, *, now: datetime | None = None) -> dict[str, Any]:
    """Run all ARIA & Forge predictive learning models in a single coordinated pass."""
    raw = body if isinstance(body, dict) else {}
    instant = now or _parse_dt(raw.get("now")) or datetime.now(timezone.utc)

    readiness = _opt_int(raw.get("currentReadiness") if raw.get("currentReadiness") is not None else raw.get("readiness")) or 0
    sleep_minutes = _opt_int(raw.get("sleepMinutes")) or 0
    sleep_need_minutes = _opt_int(raw.get("sleepNeedMinutes")) or 480
    hrv_ms = _opt_int(raw.get("hrvMs") if raw.get("hrvMs") is not None else raw.get("hrv")) or 0
    hrv_baseline = _opt_int(raw.get("hrvBaselineMs"))
    resting_hr = _opt_int(raw.get("restingHr")) or 0
    resting_hr_baseline = _opt_int(raw.get("restingHrBaseline"))
    today_strain = _opt_float(raw.get("todayStrain")) or 0.0
    planned_strain = _opt_float(raw.get("plannedStrain")) or 0.0
    acwr = _opt_float(raw.get("acwr"))
    stress_level = _opt_int(raw.get("stressLevel"))
    readiness_baseline = _opt_int(raw.get("readinessBaseline"))
    stance = str(raw.get("stance") or "steady").strip() or "steady"
    people_energy = str(raw.get("peopleEnergy") or "normal").strip() or "normal"

    # 1. Cycle predictive model (if enabled/provided)
    cycle_out = _orchestrate_cycle(raw)
    is_luteal: bool | None = raw.get("isLutealPhase") if isinstance(raw.get("isLutealPhase"), bool) else None
    if is_luteal is None and cycle_out is not None:
        is_luteal = str(cycle_out.get("phase") or "").lower() == "luteal"

    # 2. Circadian rhythm & wind-down predictor
    circadian_out = _orchestrate_circadian(raw, instant)
    if circadian_out is not None and raw.get("sleepNeedMinutes") is None:
        sleep_need_minutes = int(round(float(circadian_out["sleepNeedHours"]) * 60.0))

    # 3. Tomorrow readiness forecast
    forecast_obj = rf.forecast(
        rf.ForecastInput(
            current_readiness=readiness,
            sleep_minutes=sleep_minutes,
            sleep_need_minutes=sleep_need_minutes,
            hrv_ms=hrv_ms,
            hrv_baseline_ms=hrv_baseline,
            resting_hr=resting_hr,
            resting_hr_baseline=resting_hr_baseline,
            today_strain=today_strain,
            planned_strain=planned_strain,
            acwr=acwr,
            stress_level=stress_level,
            is_luteal_phase=is_luteal,
            readiness_baseline=readiness_baseline,
        )
    )
    forecast_dict = forecast_obj.to_dict()

    # 4. Tomorrow's two budgets
    budgets_obj = tb.snapshot(forecast_obj.posture, stance, people_energy)
    budgets_dict = budgets_obj.to_dict()

    # 5. Adaptive workout suggestion
    watch_ctx = WatchContext(
        readiness_overall=readiness if readiness > 0 else None,
        readiness_confidence=0.85 if readiness > 0 else 0.0,
        hrv_recent_ms=float(hrv_ms) if hrv_ms > 0 else None,
        sleep_minutes=float(sleep_minutes) if sleep_minutes > 0 else None,
    )
    workout_obj = ws.suggest(watch_ctx)
    workout_dict = workout_obj.to_dict()

    # 6. ARIA self-trainer & contextual calibration
    raw_learner = raw.get("learner") if isinstance(raw.get("learner"), dict) else {}
    learner_out = _run_self_trainer_step(raw_learner, has_body_signal=(readiness > 0 or sleep_minutes > 0 or hrv_ms > 0))

    # Track active models & fused confidence
    models_active = ["readiness_forecast", "tomorrow_budgets", "workout_suggestion", "self_trainer"]
    if circadian_out is not None:
        models_active.append("circadian_rhythm")
        if circadian_out.get("windDown") is not None:
            models_active.append("wind_down_predictor")
    if cycle_out is not None:
        models_active.append("cycle_predictive")

    conf_map = {"high": 0.88, "medium": 0.68, "low": 0.42}
    base_conf = conf_map.get(forecast_obj.confidence, 0.5)
    cal_blend = float(learner_out["calibration"])
    overall_confidence = round(max(0.25, min(0.98, 0.65 * base_conf + 0.35 * cal_blend)), 3)

    # Fused headline & prioritized action across all active models
    if forecast_obj.posture in (rf.PROTECT, rf.REST):
        prioritized_action = budgets_obj.coaching_line or forecast_obj.recommendation
    elif circadian_out is not None and float(circadian_out.get("sleepDebtHours", 0)) >= 2.0:
        debt_h = circadian_out["sleepDebtHours"]
        prioritized_action = f"Protect tonight's wind-down to trim {debt_h:.1f}h of sleep debt before tomorrow's session."
    else:
        prioritized_action = workout_obj.reason

    unified_headline = (
        f"{forecast_obj.glance_line} · {budgets_obj.headline}"
        if readiness > 0
        else "Calibrating your multi-model baseline from incoming signals."
    )

    return {
        "schemaVersion": "1.0",
        "generatedAt": instant.isoformat(),
        "modelsActive": models_active,
        "overallConfidence": overall_confidence,
        "unifiedHeadline": unified_headline,
        "prioritizedAction": prioritized_action,
        "readinessForecast": forecast_dict,
        "tomorrowBudgets": budgets_dict,
        "circadian": circadian_out,
        "cycle": cycle_out,
        "trainingGuidance": workout_dict,
        "learnerState": learner_out,
    }
