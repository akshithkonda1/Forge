"""Hybrid Predictive Learning Orchestrator for ARIA and Forge.

Combines four coordinated layers in one deterministic, stateless, stdlib-only pass:

1. **Multi-Source Data Gatherer** — collects and validates signals across
   wearables/HealthKit, sleep architecture, training load, cycle health, and
   ARIA learner state.
2. **Context-Gated Neural Network** — a pure-Python 3-layer MLP (8 -> 6 -> 3)
   that runs **only once multiple data sources are gathered**, and can be
   independently turned ON or OFF based on context (source count, explicit
   ``neuralEnabled`` / ``privacyLocalOnly`` flags, or safety/recovery override).
3. **Logical Inference Engine** — symbolic & physiological rule engine fusing
   ``readiness_forecast``, ``tomorrow_budgets``, ``circadian_rhythm``,
   ``wind_down_predictor``, ``predictive`` (cycle), ``workout_suggestion``, and
   ``self_trainer``, enforcing hard safety/physiological guardrails over neural
   outputs.
4. **Agentic Harness** — plans the execution graph, records the step-by-step
   trace, and synthesizes the final coaching action and confidence.

Shadow mode (`orchestrate_with_shadow`) runs the hybrid candidate beside the
``logical_only`` baseline and promotes the candidate only when key outputs
agree inside a configurable tolerance band. Otherwise the baseline is returned.

Never persists raw health samples or cycle data server-side.
"""

from __future__ import annotations

import math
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

SCHEMA_VERSION = "1.2"
ORCHESTRATOR_VERSION = "1.2.0"
NEURAL_WEIGHT_VERSION = "mlp-8-6-3.v1"
SHADOW_SCHEMA_VERSION = "1.0"
SLEEP_URGENCY_THRESHOLD = 0.72
NEURAL_CONFIDENCE_BONUS = 0.04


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


def _sigmoid(x: float) -> float:
    x_clamped = max(-20.0, min(20.0, x))
    return 1.0 / (1.0 + math.exp(-x_clamped))


# ---------------------------------------------------------------------------
# Layer 1: Multi-Source Data Gatherer
# ---------------------------------------------------------------------------

def _gather_multi_source_context(raw: dict[str, Any]) -> dict[str, Any]:
    """Identify which distinct data sources are actually gathered and non-empty."""
    declared_sources = [str(s).strip() for s in (raw.get("sources") or []) if str(s).strip()]
    inferred: list[str] = list(dict.fromkeys(declared_sources))

    readiness = _opt_int(raw.get("currentReadiness") if raw.get("currentReadiness") is not None else raw.get("readiness")) or 0
    sleep_minutes = _opt_int(raw.get("sleepMinutes")) or 0
    hrv_ms = _opt_int(raw.get("hrvMs") if raw.get("hrvMs") is not None else raw.get("hrv")) or 0
    resting_hr = _opt_int(raw.get("restingHr")) or 0
    today_strain = _opt_float(raw.get("todayStrain")) or 0.0
    sleep_nights = raw.get("sleepNights") or raw.get("sleep_nights")
    raw_cycle = raw.get("cycle")

    if (readiness > 0 or hrv_ms > 0 or resting_hr > 0) and "biometrics" not in inferred:
        inferred.append("biometrics")
    if (sleep_minutes > 0 or (isinstance(sleep_nights, list) and len(sleep_nights) >= 2)) and "sleep" not in inferred:
        inferred.append("sleep")
    if today_strain > 0 and "training" not in inferred:
        inferred.append("training")
    if isinstance(raw_cycle, dict) and raw_cycle and "cycle" not in inferred:
        inferred.append("cycle")

    ready = len(inferred) >= 2 and (readiness > 0 or sleep_minutes > 0 or hrv_ms > 0)
    return {
        "sourcesPresent": inferred,
        "sourceCount": len(inferred),
        "dataGatheredReady": ready,
    }


# ---------------------------------------------------------------------------
# Layer 2: Context-Gated Neural Network (8 -> 6 -> 3 MLP)
# ---------------------------------------------------------------------------

# Fixed deterministic weights for the 3-layer physiological MLP:
# Inputs (8): readiness_norm, sleep_norm, hrv_norm, rhr_inv_norm, strain_norm,
#             stress_inv_norm, sleep_debt_inv_norm, luteal_flag
_W1: tuple[tuple[float, ...], ...] = (
    (0.75, 0.55, 0.60, 0.40, -0.35, 0.30, 0.35, -0.10),
    (0.40, 0.70, 0.35, 0.25, -0.20, 0.25, 0.65, -0.05),
    (0.65, 0.30, 0.75, 0.50, -0.55, 0.40, 0.20, -0.15),
    (-0.20, -0.45, -0.15, -0.10, 0.65, -0.30, -0.70, 0.15),
    (0.50, 0.45, 0.40, 0.35, 0.25, 0.20, 0.25, -0.05),
    (0.30, 0.60, 0.25, 0.20, -0.40, 0.55, 0.45, -0.10),
)
_B1: tuple[float, ...] = (-0.45, -0.35, -0.40, 0.25, -0.30, -0.35)

# Outputs (3): recoveryIndex, strainCapacity, sleepUrgency
_W2: tuple[tuple[float, ...], ...] = (
    (0.85, 0.45, 0.75, -0.40, 0.35, 0.45),
    (0.65, 0.30, 0.85, -0.55, 0.50, 0.30),
    (-0.45, -0.75, -0.30, 0.85, -0.20, -0.50),
)
_B2: tuple[float, ...] = (-0.25, -0.35, 0.10)


def _evaluate_neural_gate(
    raw: dict[str, Any],
    gathered: dict[str, Any],
    stress_level: int | None,
    readiness: int,
) -> tuple[bool, str]:
    """Independently decide whether the neural net should run in this context."""
    if raw.get("neuralEnabled") is False:
        return False, "explicitly_disabled"
    if raw.get("privacyLocalOnly") is True:
        return False, "privacy_local_only"
    if not gathered["dataGatheredReady"]:
        return False, "insufficient_sources"
    # 0 means "not measured yet", not a recovered score. Do not invent a
    # neural recovery read, and do not treat cold start as a safety override.
    if readiness <= 0:
        return False, "cold_start_unmeasured"
    if (stress_level is not None and stress_level >= 85) or (readiness < 30):
        return False, "safety_recovery_override"
    return True, "multi_source_active"


def _run_neural_network(
    *,
    readiness: int,
    sleep_minutes: int,
    sleep_need_minutes: int,
    hrv_ms: int,
    resting_hr: int,
    today_strain: float,
    stress_level: int | None,
    sleep_debt_hours: float,
    is_luteal: bool | None,
) -> dict[str, Any]:
    """Pure-Python 3-layer MLP inference over normalized multi-source features."""
    x = (
        max(0.0, min(1.0, readiness / 100.0)),
        max(0.0, min(1.2, sleep_minutes / max(300.0, float(sleep_need_minutes)))),
        max(0.0, min(1.0, hrv_ms / 100.0)) if hrv_ms > 0 else 0.5,
        max(0.0, min(1.0, (90.0 - resting_hr) / 45.0)) if resting_hr > 0 else 0.5,
        max(0.0, min(1.0, today_strain / 21.0)),
        max(0.0, min(1.0, (100.0 - stress_level) / 100.0)) if stress_level is not None else 0.6,
        max(0.0, min(1.0, 1.0 - (sleep_debt_hours / 8.0))),
        1.0 if is_luteal else 0.0,
    )
    hidden = [
        math.tanh(sum(w * xi for w, xi in zip(row, x)) + b)
        for row, b in zip(_W1, _B1)
    ]
    out = [
        _sigmoid(sum(w * hi for w, hi in zip(row, hidden)) + b)
        for row, b in zip(_W2, _B2)
    ]
    return {
        "architecture": "mlp-8-6-3",
        "recoveryIndex": round(out[0], 3),
        "strainCapacity": round(out[1], 3),
        "sleepUrgency": round(out[2], 3),
    }


# ---------------------------------------------------------------------------
# Layer 3: Logical Inference Engine & Self-Trainer
# ---------------------------------------------------------------------------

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
            nights.append(cr.Night(onset=start, wake=end, asleep_hours=asleep_h))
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


def _logical_inference_engine(
    *,
    forecast_obj: rf.Forecast,
    budgets_obj: tb.Snapshot,
    circadian_out: dict[str, Any] | None,
    cycle_out: dict[str, Any] | None,
    neural_out: dict[str, Any] | None,
) -> dict[str, Any]:
    """Symbolic & physiological rule engine with hard guardrails."""
    rules_fired: list[str] = [f"posture:{forecast_obj.posture}", f"budget:{budgets_obj.constraint}"]
    guardrail_active = forecast_obj.posture in (rf.PROTECT, rf.REST)

    if circadian_out is not None and float(circadian_out.get("sleepDebtHours", 0)) >= 2.0:
        rules_fired.append("circadian:sleep_debt_recovery")
    if cycle_out is not None:
        cycle_phase = cycle_out.get("currentPhase") or cycle_out.get("phase") or "unknown"
        rules_fired.append(f"cycle:{cycle_phase}")

    if neural_out is not None:
        if guardrail_active and float(neural_out["strainCapacity"]) > 0.65:
            rules_fired.append("guardrail:logical_cap_overrode_neural_strain")
        else:
            rules_fired.append("fusion:neural_logical_aligned")

    return {
        "rulesFired": rules_fired,
        "guardrailActive": guardrail_active,
        "logicalPosture": forecast_obj.posture,
    }


# ---------------------------------------------------------------------------
# Layer 4: Agentic Harness Entrypoint
# ---------------------------------------------------------------------------

def orchestrate(body: dict[str, Any] | None = None, *, now: datetime | None = None) -> dict[str, Any]:
    """Execute the Agentic + Logical + Context-Gated Neural Net orchestrator."""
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

    # Step 1: Gather multi-source context
    gathered = _gather_multi_source_context(raw)
    execution_trace: list[str] = ["gather_sources"]

    # Step 2: Run domain predictive models
    cycle_out = _orchestrate_cycle(raw)
    is_luteal: bool | None = raw.get("isLutealPhase") if isinstance(raw.get("isLutealPhase"), bool) else None
    if is_luteal is None and cycle_out is not None:
        is_luteal = str(cycle_out.get("phase") or "").lower() == "luteal"

    circadian_out = _orchestrate_circadian(raw, instant)
    sleep_debt_hours = float(circadian_out["sleepDebtHours"]) if circadian_out is not None else 0.0
    if circadian_out is not None and raw.get("sleepNeedMinutes") is None:
        sleep_need_minutes = int(round(float(circadian_out["sleepNeedHours"]) * 60.0))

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
    budgets_obj = tb.snapshot(forecast_obj.posture, stance, people_energy)
    watch_ctx = WatchContext(
        readiness_overall=readiness if readiness > 0 else None,
        readiness_confidence=0.85 if readiness > 0 else 0.0,
        hrv_recent_ms=float(hrv_ms) if hrv_ms > 0 else None,
        sleep_minutes=float(sleep_minutes) if sleep_minutes > 0 else None,
    )
    workout_obj = ws.suggest(watch_ctx)

    # Step 3: Context-gated Neural Net (runs only once multi-source data is gathered & gate is ON)
    execution_trace.append("evaluate_neural_gate")
    neural_active, gate_reason = _evaluate_neural_gate(raw, gathered, stress_level, readiness)
    neural_out: dict[str, Any] | None = None
    if neural_active:
        execution_trace.append("run_neural_network")
        neural_out = _run_neural_network(
            readiness=readiness,
            sleep_minutes=sleep_minutes,
            sleep_need_minutes=sleep_need_minutes,
            hrv_ms=hrv_ms,
            resting_hr=resting_hr,
            today_strain=today_strain,
            stress_level=stress_level,
            sleep_debt_hours=sleep_debt_hours,
            is_luteal=is_luteal,
        )

    # Step 4: Logical Inference Engine + Guardrails
    execution_trace.append("run_logical_inference")
    logical_out = _logical_inference_engine(
        forecast_obj=forecast_obj,
        budgets_obj=budgets_obj,
        circadian_out=circadian_out,
        cycle_out=cycle_out,
        neural_out=neural_out,
    )

    # Step 5: Self-trainer calibration
    execution_trace.append("calibrate_self_trainer")
    raw_learner = raw.get("learner") if isinstance(raw.get("learner"), dict) else {}
    learner_out = _run_self_trainer_step(
        raw_learner,
        has_body_signal=(readiness > 0 or sleep_minutes > 0 or hrv_ms > 0),
    )

    # Step 6: Agentic synthesis
    execution_trace.append("synthesize_action")
    models_active = ["logical_inference", "readiness_forecast", "tomorrow_budgets", "workout_suggestion", "self_trainer"]
    if circadian_out is not None:
        models_active.append("circadian_rhythm")
        if circadian_out.get("windDown") is not None:
            models_active.append("wind_down_predictor")
    if cycle_out is not None:
        models_active.append("cycle_predictive")
    if neural_out is not None:
        models_active.append("biometric_neural_net")

    conf_map = {"high": 0.88, "medium": 0.68, "low": 0.42}
    base_conf = conf_map.get(forecast_obj.confidence, 0.5)
    cal_blend = float(learner_out["calibration"])
    neural_bonus = NEURAL_CONFIDENCE_BONUS if neural_out is not None else 0.0
    overall_confidence = round(max(0.25, min(0.98, 0.62 * base_conf + 0.34 * cal_blend + neural_bonus)), 3)

    sleep_urgency = float(neural_out["sleepUrgency"]) if neural_out is not None else None
    sleep_urgency_reached = sleep_urgency is not None and sleep_urgency >= SLEEP_URGENCY_THRESHOLD
    guardrail_active = forecast_obj.posture in (rf.PROTECT, rf.REST)
    sleep_urgency_applied = bool(sleep_urgency_reached and not guardrail_active)
    sleep_urgency_suppressed = bool(sleep_urgency_reached and guardrail_active)
    strain_capacity_capped = bool(
        neural_out is not None
        and guardrail_active
        and float(neural_out["strainCapacity"]) > 0.65
    )

    if guardrail_active:
        prioritized_action = budgets_obj.coaching_line or forecast_obj.recommendation
    elif sleep_urgency_applied:
        prioritized_action = "Neural + circadian signals flag high sleep urgency — prioritize an early wind-down tonight."
    elif circadian_out is not None and sleep_debt_hours >= 2.0:
        prioritized_action = f"Protect tonight's wind-down to trim {sleep_debt_hours:.1f}h of sleep debt before tomorrow's session."
    else:
        prioritized_action = workout_obj.reason

    unified_headline = (
        f"{forecast_obj.glance_line} · {budgets_obj.headline}"
        if readiness > 0
        else "Calibrating your multi-model baseline from incoming signals."
    )

    imputed_features: list[str] = []
    if neural_out is not None:
        if hrv_ms <= 0:
            imputed_features.append("hrvMs")
        if resting_hr <= 0:
            imputed_features.append("restingHr")
        if stress_level is None:
            imputed_features.append("stressLevel")

    cycle_phase = None
    if cycle_out is not None:
        cycle_phase = cycle_out.get("currentPhase") or cycle_out.get("phase") or "unknown"

    inference_log = {
        "coldStart": readiness <= 0,
        "forecastConfidence": forecast_obj.confidence,
        "cyclePhase": cycle_phase,
        "sleepUrgencyThreshold": SLEEP_URGENCY_THRESHOLD,
        "sleepUrgencyValue": None if sleep_urgency is None else round(sleep_urgency, 3),
        "sleepUrgencyThresholdReached": bool(sleep_urgency_reached),
        "sleepUrgencySuppressedByGuardrail": sleep_urgency_suppressed,
        "neuralOutputsUsed": {
            "recoveryIndex": False,
            "strainCapacity": strain_capacity_capped,
            "sleepUrgency": sleep_urgency_applied,
        },
        "imputedNeuralFeatures": imputed_features,
        "learnerProvided": bool(raw_learner),
        "cycleProvided": isinstance(raw.get("cycle"), dict) and bool(raw.get("cycle")),
        "missingForecastBaselines": [
            name
            for name, present in (
                ("hrvBaselineMs", hrv_baseline is not None and hrv_baseline > 0),
                ("restingHrBaseline", resting_hr_baseline is not None and resting_hr_baseline > 0),
            )
            if not present
        ],
    }

    return {
        "schemaVersion": SCHEMA_VERSION,
        "orchestratorVersion": ORCHESTRATOR_VERSION,
        "neuralWeightVersion": NEURAL_WEIGHT_VERSION,
        "shadowSchemaVersion": SHADOW_SCHEMA_VERSION,
        "generatedAt": instant.isoformat(),
        "executionMode": "hybrid_neural_logical" if neural_active else "logical_only",
        "modelsActive": models_active,
        "overallConfidence": overall_confidence,
        "unifiedHeadline": unified_headline,
        "prioritizedAction": prioritized_action,
        "gatheredSources": gathered,
        "neuralGate": {
            "active": neural_active,
            "reason": gate_reason,
            "sourcesCount": gathered["sourceCount"],
        },
        "neuralPrediction": neural_out,
        "logicalInference": logical_out,
        "inferenceLog": inference_log,
        "agenticHarness": {
            "executionTrace": execution_trace,
            "stepsExecuted": len(execution_trace),
        },
        "readinessForecast": forecast_obj.to_dict(),
        "tomorrowBudgets": budgets_obj.to_dict(),
        "circadian": circadian_out,
        "cycle": cycle_out,
        "trainingGuidance": workout_obj.to_dict(),
        "learnerState": learner_out,
    }


DEFAULT_SHADOW_TOLERANCE: dict[str, Any] = {
    "maxConfidenceDelta": 0.08,
    "maxPredictedScoreDelta": 3,
    "requirePostureAgreement": True,
    "requireActionAgreement": True,
    "requireGuardrailAlignment": True,
    "requireTrainingGuidanceAgreement": True,
}


def _shadow_tolerance(raw: dict[str, Any]) -> dict[str, Any]:
    band = dict(DEFAULT_SHADOW_TOLERANCE)
    override = raw.get("shadowTolerance")
    if not isinstance(override, dict):
        return band
    for key in ("maxConfidenceDelta", "maxPredictedScoreDelta"):
        value = _opt_float(override.get(key))
        if value is not None and value >= 0:
            band[key] = value
    for key in (
        "requirePostureAgreement",
        "requireActionAgreement",
        "requireGuardrailAlignment",
        "requireTrainingGuidanceAgreement",
    ):
        if isinstance(override.get(key), bool):
            band[key] = override[key]
    return band


def _snapshot_for_shadow(out: dict[str, Any]) -> dict[str, Any]:
    forecast = out.get("readinessForecast") if isinstance(out.get("readinessForecast"), dict) else {}
    logical = out.get("logicalInference") if isinstance(out.get("logicalInference"), dict) else {}
    gate = out.get("neuralGate") if isinstance(out.get("neuralGate"), dict) else {}
    guidance = out.get("trainingGuidance") if isinstance(out.get("trainingGuidance"), dict) else {}
    neural = out.get("neuralPrediction") if isinstance(out.get("neuralPrediction"), dict) else None
    return {
        "executionMode": out.get("executionMode"),
        "overallConfidence": out.get("overallConfidence"),
        "predictedScore": forecast.get("predictedScore"),
        "posture": forecast.get("posture"),
        "prioritizedAction": out.get("prioritizedAction"),
        "guardrailActive": bool(logical.get("guardrailActive")),
        "neuralActive": bool(gate.get("active")),
        "neuralGateReason": gate.get("reason"),
        "trainingType": guidance.get("type"),
        "trainingZone": guidance.get("targetZone"),
        "sleepUrgency": None if neural is None else neural.get("sleepUrgency"),
        "recoveryIndex": None if neural is None else neural.get("recoveryIndex"),
        "strainCapacity": None if neural is None else neural.get("strainCapacity"),
    }


def compare_shadow_outputs(
    candidate: dict[str, Any],
    baseline: dict[str, Any],
    tolerance: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Compare candidate vs baseline coaching outputs against a tolerance band."""
    band = dict(DEFAULT_SHADOW_TOLERANCE)
    if isinstance(tolerance, dict):
        band.update({k: tolerance[k] for k in DEFAULT_SHADOW_TOLERANCE if k in tolerance})

    cand = _snapshot_for_shadow(candidate)
    base = _snapshot_for_shadow(baseline)
    conf_delta = round(float(cand["overallConfidence"] or 0) - float(base["overallConfidence"] or 0), 3)
    score_delta = int(cand["predictedScore"] or 0) - int(base["predictedScore"] or 0)
    posture_agreement = cand["posture"] == base["posture"]
    action_agreement = str(cand["prioritizedAction"] or "").strip() == str(base["prioritizedAction"] or "").strip()
    guardrail_alignment = cand["guardrailActive"] == base["guardrailActive"]
    training_agreement = (
        cand["trainingType"] == base["trainingType"] and cand["trainingZone"] == base["trainingZone"]
    )
    keep_light = {rf.PROTECT, rf.REST}
    safety_regression = (base["posture"] in keep_light) and (cand["posture"] not in keep_light)

    reasons: list[str] = []
    if abs(conf_delta) > float(band["maxConfidenceDelta"]):
        reasons.append("confidence_delta_exceeds_band")
    if abs(score_delta) > float(band["maxPredictedScoreDelta"]):
        reasons.append("predicted_score_delta_exceeds_band")
    if band["requirePostureAgreement"] and not posture_agreement:
        reasons.append("posture_mismatch")
    if band["requireActionAgreement"] and not action_agreement:
        reasons.append("action_mismatch")
    if band["requireGuardrailAlignment"] and not guardrail_alignment:
        reasons.append("guardrail_mismatch")
    if band["requireTrainingGuidanceAgreement"] and not training_agreement:
        reasons.append("training_guidance_mismatch")
    if safety_regression:
        reasons.append("safety_posture_regression")

    identical_paths = (
        cand["executionMode"] == base["executionMode"]
        and cand["neuralActive"] is False
        and base["neuralActive"] is False
        and not reasons
    )
    agreement = not reasons
    if agreement and identical_paths:
        decision = "identical_paths"
    elif agreement:
        decision = "promote_candidate"
    else:
        decision = "fallback_baseline"

    return {
        "mode": "shadow",
        "schemaVersion": SHADOW_SCHEMA_VERSION,
        "orchestratorVersion": ORCHESTRATOR_VERSION,
        "neuralWeightVersion": NEURAL_WEIGHT_VERSION,
        "agreement": agreement,
        "promoted": agreement,
        "promotionDecision": decision,
        "toleranceBand": band,
        "metrics": {
            "confidenceDelta": conf_delta,
            "predictedScoreDelta": score_delta,
            "postureAgreement": posture_agreement,
            "actionAgreement": action_agreement,
            "guardrailAlignment": guardrail_alignment,
            "trainingGuidanceAgreement": training_agreement,
            "safetyPostureRegression": safety_regression,
        },
        "divergenceReasons": reasons,
        "candidate": cand,
        "baseline": base,
    }


def orchestrate_with_shadow(body: dict[str, Any] | None = None, *, now: datetime | None = None) -> dict[str, Any]:
    """Run candidate and logical baseline, then promote only inside the tolerance band."""
    raw = body if isinstance(body, dict) else {}
    if raw.get("shadowMode") is False:
        out = orchestrate(raw, now=now)
        out["shadowComparison"] = {
            "mode": "off",
            "schemaVersion": SHADOW_SCHEMA_VERSION,
            "orchestratorVersion": ORCHESTRATOR_VERSION,
            "neuralWeightVersion": NEURAL_WEIGHT_VERSION,
            "agreement": True,
            "promoted": True,
            "promotionDecision": "shadow_disabled",
            "toleranceBand": _shadow_tolerance(raw),
            "metrics": {},
            "divergenceReasons": [],
        }
        trace = list((out.get("agenticHarness") or {}).get("executionTrace") or [])
        trace.append("shadow_disabled")
        out["agenticHarness"] = {"executionTrace": trace, "stepsExecuted": len(trace)}
        return out

    candidate = orchestrate(raw, now=now)
    baseline_body = dict(raw)
    baseline_body["neuralEnabled"] = False
    baseline = orchestrate(baseline_body, now=now)
    comparison = compare_shadow_outputs(candidate, baseline, _shadow_tolerance(raw))

    promoted = dict(candidate if comparison["promoted"] else baseline)
    promoted["shadowComparison"] = comparison
    trace = list((promoted.get("agenticHarness") or {}).get("executionTrace") or [])
    trace.extend(["shadow_compare", comparison["promotionDecision"]])
    promoted["agenticHarness"] = {"executionTrace": trace, "stepsExecuted": len(trace)}
    return promoted
