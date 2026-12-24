from __future__ import annotations

import json
import sys
import unittest
from datetime import datetime, timezone
from pathlib import Path

LAMBDA_DIR = Path(__file__).resolve().parents[1] / "infra" / "lambda"
if str(LAMBDA_DIR) not in sys.path:
    sys.path.insert(0, str(LAMBDA_DIR))

from aria_core import predictive_orchestrator
from routes import intelligence as intelligence_route


class PredictiveOrchestratorTests(unittest.TestCase):
    def _full_payload(self) -> dict:
        return {
            "sources": ["apple_health", "oura"],
            "currentReadiness": 78,
            "sleepMinutes": 450,
            "hrvMs": 62,
            "hrvBaselineMs": 55,
            "restingHr": 54,
            "restingHrBaseline": 56,
            "todayStrain": 11.2,
            "stressLevel": 32,
            "sleepNights": [
                {"start": "2026-12-20T23:00:00Z", "end": "2026-12-21T06:45:00Z", "asleepHours": 7.5},
                {"start": "2026-12-21T23:15:00Z", "end": "2026-12-22T07:00:00Z", "asleepHours": 7.4},
                {"start": "2026-12-22T22:50:00Z", "end": "2026-12-23T06:40:00Z", "asleepHours": 7.6},
            ],
            "cycle": {
                "cycleLengths": [28, 29, 28],
                "bleedDurations": [5, 5, 4],
                "dayInCycle": 18,
                "lastPeriodStart": "2026-12-05",
                "asOfDate": "2026-12-23",
            },
            "learner": {
                "tdAlpha": 0.25,
                "calibration": 0.72,
                "predictedReward": 0.4,
                "feedbackText": "that helped a lot",
                "hotSources": ["body", "conversation"],
            },
        }

    def test_orchestrate_hybrid_neural_active_when_multi_source_gathered(self) -> None:
        now = datetime(2026, 12, 23, 16, 0, tzinfo=timezone.utc)
        out = predictive_orchestrator.orchestrate(self._full_payload(), now=now)
        self.assertEqual(out["schemaVersion"], "1.1")
        self.assertEqual(out["executionMode"], "hybrid_neural_logical")
        self.assertTrue(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "multi_source_active")
        self.assertIsNotNone(out["neuralPrediction"])
        self.assertEqual(out["neuralPrediction"]["architecture"], "mlp-8-6-3")
        self.assertIn("biometric_neural_net", out["modelsActive"])
        self.assertIn("logical_inference", out["modelsActive"])
        self.assertIn("run_neural_network", out["agenticHarness"]["executionTrace"])
        self.assertEqual(out["learnerState"]["verdict"], "right")

    def test_neural_gate_turns_off_on_insufficient_sources(self) -> None:
        out = predictive_orchestrator.orchestrate({"currentReadiness": 78})
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertFalse(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "insufficient_sources")
        self.assertIsNone(out["neuralPrediction"])
        self.assertNotIn("run_neural_network", out["agenticHarness"]["executionTrace"])

    def test_neural_gate_turns_off_when_explicitly_disabled_or_privacy_local(self) -> None:
        payload = self._full_payload()
        payload["neuralEnabled"] = False
        out_disabled = predictive_orchestrator.orchestrate(payload)
        self.assertFalse(out_disabled["neuralGate"]["active"])
        self.assertEqual(out_disabled["neuralGate"]["reason"], "explicitly_disabled")
        self.assertIsNone(out_disabled["neuralPrediction"])

        payload2 = self._full_payload()
        payload2["privacyLocalOnly"] = True
        out_priv = predictive_orchestrator.orchestrate(payload2)
        self.assertFalse(out_priv["neuralGate"]["active"])
        self.assertEqual(out_priv["neuralGate"]["reason"], "privacy_local_only")

    def test_neural_gate_turns_off_on_safety_recovery_override(self) -> None:
        payload = self._full_payload()
        payload["stressLevel"] = 92
        out = predictive_orchestrator.orchestrate(payload)
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertFalse(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "safety_recovery_override")
        self.assertIsNone(out["neuralPrediction"])

    def test_cardiac_emergency_overrides_training(self) -> None:
        payload = self._full_payload()
        payload["cardiacEmergency"] = True
        out = predictive_orchestrator.orchestrate(payload)
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertTrue(out["inferenceLog"]["cardiacEmergency"])
        self.assertEqual(out["logicalInference"]["logicalPosture"], "REST")
        self.assertIn("Stop training", out["prioritizedAction"])

    def test_route_handler_returns_200_envelope(self) -> None:
        resp = intelligence_route.handle_post_intelligence_orchestrate(
            {"currentReadiness": 81, "sleepMinutes": 460},
            user_id="test-user",
        )
        self.assertEqual(resp["statusCode"], 200)
        payload = json.loads(resp["body"])
        self.assertEqual(payload["schemaVersion"], "1.1")
        self.assertTrue(payload["neuralGate"]["active"])
        self.assertGreaterEqual(payload["readinessForecast"]["predictedScore"], 1)


if __name__ == "__main__":
    unittest.main()
