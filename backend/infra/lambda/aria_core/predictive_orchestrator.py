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
    if (stress_level is not None and stress_level >= 85) or (0 < readiness < 30):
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
        rules_fired.append(f"cycle:{cycle_out.get('phase', 'unknown')}")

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

    if _cardiac_emergency_active(raw):
        return _cardiac_emergency_override(raw, instant)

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
    neural_bonus = 0.04 if neural_out is not None else 0.0
    overall_confidence = round(max(0.25, min(0.98, 0.62 * base_conf + 0.34 * cal_blend + neural_bonus)), 3)

    if forecast_obj.posture in (rf.PROTECT, rf.REST):
        prioritized_action = budgets_obj.coaching_line or forecast_obj.recommendation
    elif neural_out is not None and float(neural_out["sleepUrgency"]) >= 0.72:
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

    return {
        "schemaVersion": "1.1",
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
        "inferenceLog": {
            "rulesFired": logical_out.get("rulesFired", []),
            "guardrailActive": logical_out.get("guardrailActive", False),
            "cardiacEmergency": False,
        },
    }


def _cardiac_emergency_active(raw: dict[str, Any]) -> bool:
    if raw.get("cardiacEmergency") is True or raw.get("cardiac_emergency") is True:
        return True
    if raw.get("activeCardiacEmergency") is True:
        return True
    events = raw.get("cardiacEvents") or raw.get("cardiac_events")
    return bool(events)


def _cardiac_emergency_override(raw: dict[str, Any], instant: datetime) -> dict[str, Any]:
    kind = str(raw.get("cardiacEmergencyKind") or raw.get("cardiac_emergency_kind") or "cardiac")
    provenance = raw.get("cardiacEmergencyProvenance") or raw.get("emergency_provenance") or {}
    action = (
        "Stop training. A confirmed cardiac or vitals alert is active. "
        "Tap Call 911 if you need help; iPhone asks you to confirm. Forge never auto-dials."
    )
    inference = {
        "rulesFired": ["cardiac_emergency_override", "posture:REST", "guardrail:halt_training"],
        "guardrailActive": True,
        "cardiacEmergency": True,
        "kind": kind,
        "provenance": provenance,
    }
    return {
        "schemaVersion": "1.1",
        "generatedAt": instant.isoformat(),
        "executionMode": "logical_only",
        "modelsActive": ["cardiac_emergency_override"],
        "overallConfidence": 1.0,
        "unifiedHeadline": "Cardiac alert — rest and get help if you feel unsafe.",
        "prioritizedAction": action,
        "gatheredSources": {"sourceCount": 0, "sources": []},
        "neuralGate": {"active": False, "reason": "cardiac_emergency_override", "sourcesCount": 0},
        "neuralPrediction": None,
        "logicalInference": {
            "rulesFired": inference["rulesFired"],
            "guardrailActive": True,
            "logicalPosture": "REST",
        },
        "agenticHarness": {
            "executionTrace": ["cardiac_emergency_override"],
            "stepsExecuted": 1,
        },
        "readinessForecast": {
            "posture": "REST",
            "recommendation": action,
            "predictedScore": 0,
            "confidence": "high",
        },
        "tomorrowBudgets": {},
        "circadian": None,
        "cycle": None,
        "trainingGuidance": {
            "reason": "Training halted during an active cardiac/vitals emergency.",
            "suggested": None,
        },
        "learnerState": {},
        "inferenceLog": inference,
        "emergency": {
            "escalate": True,
            "client_action": "trigger_emergency_sos",
            "wants_escalation": True,
        },
    }
