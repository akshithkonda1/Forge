#!/usr/bin/env python3
"""Side-by-side benchmark: logical baseline vs hybrid neural orchestrator.

Runs both ARIA predictive paths on realistic sample scenarios, then applies
shadow-mode tolerance comparison. Prints a JSON report to stdout.

Usage:
  python3 backend/tools/benchmark_predictive_orchestrator_shadow.py
"""

from __future__ import annotations

import json
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

LAMBDA_DIR = Path(__file__).resolve().parents[1] / "infra" / "lambda"
if str(LAMBDA_DIR) not in sys.path:
    sys.path.insert(0, str(LAMBDA_DIR))

from aria_core import predictive_orchestrator as po  # noqa: E402

NOW = datetime(2026, 12, 23, 16, 0, tzinfo=timezone.utc)
NIGHTS_GOOD = [
    {"start": "2026-12-20T23:00:00Z", "end": "2026-12-21T07:00:00Z", "asleepHours": 8.0},
    {"start": "2026-12-21T23:00:00Z", "end": "2026-12-22T07:00:00Z", "asleepHours": 8.0},
    {"start": "2026-12-22T23:00:00Z", "end": "2026-12-23T07:00:00Z", "asleepHours": 8.0},
]
NIGHTS_DEBT = [
    {"start": "2026-12-20T00:30:00Z", "end": "2026-12-20T05:30:00Z", "asleepHours": 5.0},
    {"start": "2026-12-21T00:45:00Z", "end": "2026-12-21T05:45:00Z", "asleepHours": 5.0},
    {"start": "2026-12-22T01:00:00Z", "end": "2026-12-22T06:00:00Z", "asleepHours": 5.0},
]
NIGHTS_EXTREME = [
    {"start": "2026-12-19T02:00:00Z", "end": "2026-12-19T05:00:00Z", "asleepHours": 3.0},
    {"start": "2026-12-20T02:00:00Z", "end": "2026-12-20T05:00:00Z", "asleepHours": 3.0},
    {"start": "2026-12-21T02:00:00Z", "end": "2026-12-21T05:00:00Z", "asleepHours": 3.0},
    {"start": "2026-12-22T02:00:00Z", "end": "2026-12-22T05:00:00Z", "asleepHours": 3.0},
    {"start": "2026-12-23T02:00:00Z", "end": "2026-12-23T05:00:00Z", "asleepHours": 3.0},
]


def _base(**overrides: Any) -> dict[str, Any]:
    payload = {
        "sources": ["apple_health", "oura"],
        "currentReadiness": 76,
        "sleepMinutes": 445,
        "sleepNeedMinutes": 480,
        "hrvMs": 58,
        "hrvBaselineMs": 55,
        "restingHr": 55,
        "restingHrBaseline": 56,
        "todayStrain": 7.0,
        "plannedStrain": 0.0,
        "stressLevel": 34,
        "sleepNights": NIGHTS_GOOD,
    }
    payload.update(overrides)
    return payload


SCENARIOS: list[tuple[str, dict[str, Any]]] = [
    ("peak_readiness_high_recovery", _base(
        currentReadiness=92, sleepMinutes=490, hrvMs=78, hrvBaselineMs=70,
        restingHr=48, restingHrBaseline=50, todayStrain=3.0, stressLevel=18,
    )),
    ("moderate_readiness_high_sleep_debt", _base(
        currentReadiness=68, sleepMinutes=300, hrvMs=48, restingHr=62,
        todayStrain=8.0, stressLevel=40, sleepNights=NIGHTS_DEBT,
    )),
    ("low_readiness_high_stress_safety_override", _base(
        currentReadiness=28, sleepMinutes=280, hrvMs=32, restingHr=72,
        todayStrain=14.0, stressLevel=92, sleepNights=NIGHTS_DEBT,
    )),
    ("readiness_zero_cold_start", _base(
        currentReadiness=0, sleepMinutes=420, todayStrain=6.0, stressLevel=30,
    )),
    ("single_source_readiness_only", {"currentReadiness": 78}),
    ("multi_source_full", _base()),
    ("missing_hrv_rhr", _base(hrvMs=0, restingHr=0, hrvBaselineMs=None, restingHrBaseline=None)),
    ("high_strain_protect_guardrail", _base(
        currentReadiness=58, sleepMinutes=360, hrvMs=40, restingHr=64,
        todayStrain=18.0, stressLevel=55, sleepNights=NIGHTS_DEBT,
    )),
    ("sleep_urgency_borderline_guardrail", {
        "sources": ["apple_health", "oura"],
        "currentReadiness": 31,
        "sleepMinutes": 1,
        "hrvMs": 28,
        "hrvBaselineMs": 55,
        "restingHr": 74,
        "restingHrBaseline": 56,
        "todayStrain": 21.0,
        "stressLevel": 84,
        "isLutealPhase": True,
        "sleepNights": NIGHTS_EXTREME,
    }),
    ("luteal_phase_with_cycle", _base(
        currentReadiness=72, sleepMinutes=440, hrvMs=50, restingHr=58,
        isLutealPhase=True,
        cycle={
            "cycleLengths": [28, 29, 28],
            "bleedDurations": [5, 5, 4],
            "dayInCycle": 22,
            "lastPeriodStart": "2026-12-01",
            "asOfDate": "2026-12-23",
        },
    )),
    ("quiet_mode", _base(currentReadiness=80, neuralEnabled=False)),
    ("privacy_local_only", _base(currentReadiness=80, privacyLocalOnly=True)),
    ("apple_health_ingesting_blocked", {
        "sources": ["apple_health"],
        "sourceStatus": {"apple_health": "ingesting"},
        "currentReadiness": 76,
        "sleepMinutes": 445,
        "hrvMs": 58,
        "restingHr": 55,
        "sleepNights": NIGHTS_GOOD,
    }),
    ("apple_health_ready_single_source", {
        "sources": ["apple_health"],
        "sourceStatus": {"apple_health": "ready"},
        "currentReadiness": 76,
        "sleepMinutes": 445,
        "hrvMs": 58,
        "restingHr": 55,
        "sleepNights": NIGHTS_GOOD,
    }),
    ("apple_health_ready_strava_ingesting", {
        "sources": ["apple_health", "strava"],
        "sourceStatus": {"apple_health": "ready", "strava": "ingesting"},
        "currentReadiness": 76,
        "sleepMinutes": 445,
        "hrvMs": 58,
        "restingHr": 55,
        "todayStrain": 8.0,
        "sleepNights": NIGHTS_GOOD,
    }),
    ("apple_health_ready_strava_ready", {
        "sources": ["apple_health", "strava"],
        "sourceStatus": {"apple_health": "ready", "strava": "ready"},
        "currentReadiness": 76,
        "sleepMinutes": 445,
        "hrvMs": 58,
        "restingHr": 55,
        "todayStrain": 8.0,
        "sleepNights": NIGHTS_GOOD,
    }),
    ("ready_sources_hold_out_garmin_oura_ingesting", {
        "sources": ["apple_health", "strava", "garmin", "oura"],
        "sourceStatus": {
            "apple_health": "ready",
            "strava": "ready",
            "garmin": "ingesting",
            "oura": "pending",
        },
        "currentReadiness": 76,
        "sleepMinutes": 445,
        "hrvMs": 58,
        "restingHr": 55,
        "todayStrain": 8.0,
        "sleepNights": NIGHTS_GOOD,
    }),
    ("ios_realistic_missing_learner_cycle", {
        "sources": ["Apple Health"],
        "neuralEnabled": True,
        "currentReadiness": 76,
        "sleepMinutes": 445,
        "sleepNeedMinutes": 480,
        "hrvMs": 58,
        "restingHr": 55,
        "todayStrain": 4.2,
        "plannedStrain": 0,
        "stressLevel": 34,
        "isLutealPhase": False,
        "sleepNights": NIGHTS_GOOD,
    }),
]


def _path_summary(out: dict[str, Any]) -> dict[str, Any]:
    forecast = out.get("readinessForecast") or {}
    logical = out.get("logicalInference") or {}
    neural = out.get("neuralPrediction")
    log = out.get("inferenceLog") or {}
    gate = out.get("neuralGate") or {}
    return {
        "executionMode": out.get("executionMode"),
        "overallConfidence": out.get("overallConfidence"),
        "predictedScore": forecast.get("predictedScore"),
        "posture": forecast.get("posture"),
        "forecastConfidence": forecast.get("confidence"),
        "prioritizedAction": out.get("prioritizedAction"),
        "guardrailActive": logical.get("guardrailActive"),
        "rulesFired": logical.get("rulesFired"),
        "neuralGate": gate,
        "neuralPrediction": neural,
        "inferenceLog": log,
        "executionTrace": (out.get("agenticHarness") or {}).get("executionTrace"),
        "selectedAgents": (out.get("agenticHarness") or {}).get("selectedAgents"),
        "directiveSurfaces": sorted(((out.get("agenticHarness") or {}).get("directives") or {})),
        "proactiveTaskIds": [task.get("id") for task in ((out.get("agenticHarness") or {}).get("proactiveTasks") or [])],
        "neuralContribution": log.get("neuralContribution"),
        "readySources": log.get("readySources"),
        "ingestingSources": log.get("ingestingSources"),
        "heldOutSources": log.get("heldOutSources"),
        "cyclePhase": None if not out.get("cycle") else (out["cycle"].get("currentPhase") or out["cycle"].get("phase")),
        "sleepDebtHours": None if not out.get("circadian") else out["circadian"].get("sleepDebtHours"),
    }


def run() -> dict[str, Any]:
    rows = []
    for name, payload in SCENARIOS:
        candidate = po.orchestrate(payload, now=NOW)
        baseline_payload = dict(payload)
        baseline_payload["neuralEnabled"] = False
        baseline = po.orchestrate(baseline_payload, now=NOW)
        shadow = po.orchestrate_with_shadow(payload, now=NOW)
        comparison = shadow.get("shadowComparison") or {}
        cand_s = _path_summary(candidate)
        base_s = _path_summary(baseline)
        rows.append({
            "scenario": name,
            "candidate": cand_s,
            "baseline": base_s,
            "deltas": {
                "confidence": round(float(cand_s["overallConfidence"]) - float(base_s["overallConfidence"]), 3),
                "predictedScore": int(cand_s["predictedScore"] or 0) - int(base_s["predictedScore"] or 0),
                "actionSame": cand_s["prioritizedAction"] == base_s["prioritizedAction"],
                "postureSame": cand_s["posture"] == base_s["posture"],
                "guardrailSame": cand_s["guardrailActive"] == base_s["guardrailActive"],
            },
            "shadow": {
                "promotionDecision": comparison.get("promotionDecision"),
                "promoted": comparison.get("promoted"),
                "agreement": comparison.get("agreement"),
                "divergenceReasons": comparison.get("divergenceReasons"),
                "metrics": comparison.get("metrics"),
                "neuralContribution": comparison.get("neuralContribution"),
                "servedMode": shadow.get("executionMode"),
            },
        })
    promoted = sum(1 for row in rows if row["shadow"]["promoted"])
    hybrid = sum(1 for row in rows if row["candidate"]["executionMode"] == "hybrid_neural_logical")
    action_changes = sum(1 for row in rows if not row["deltas"]["actionSame"])
    return {
        "generatedAt": NOW.isoformat(),
        "orchestratorVersion": po.ORCHESTRATOR_VERSION,
        "neuralWeightVersion": po.NEURAL_WEIGHT_VERSION,
        "schemaVersion": po.SCHEMA_VERSION,
        "shadowSchemaVersion": po.SHADOW_SCHEMA_VERSION,
        "toleranceBand": po.DEFAULT_SHADOW_TOLERANCE,
        "scenarioCount": len(rows),
        "hybridCandidateCount": hybrid,
        "shadowPromotedCount": promoted,
        "actionChangeCount": action_changes,
        "scenarios": rows,
    }


def main() -> int:
    report = run()
    json.dump(report, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
