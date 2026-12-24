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
        self.assertEqual(out["schemaVersion"], "1.2")
        self.assertEqual(out["orchestratorVersion"], "1.2.0")
        self.assertEqual(out["neuralWeightVersion"], "mlp-8-6-3.v1")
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

    def test_route_handler_returns_200_envelope(self) -> None:
        resp = intelligence_route.handle_post_intelligence_orchestrate(
            {"currentReadiness": 81, "sleepMinutes": 460},
            user_id="test-user",
        )
        self.assertEqual(resp["statusCode"], 200)
        payload = json.loads(resp["body"])
        self.assertEqual(payload["schemaVersion"], "1.2")
        self.assertEqual(payload["orchestratorVersion"], "1.2.0")
        self.assertIn("shadowComparison", payload)
        self.assertEqual(payload["shadowComparison"]["mode"], "shadow")
        self.assertTrue(payload["neuralGate"]["active"])
        self.assertGreaterEqual(payload["readinessForecast"]["predictedScore"], 1)

    def test_versions_and_inference_log_are_present_and_non_sensitive(self) -> None:
        out = predictive_orchestrator.orchestrate(self._full_payload())
        log = out["inferenceLog"]
        self.assertEqual(out["shadowSchemaVersion"], "1.0")
        self.assertIn("neuralOutputsUsed", log)
        self.assertFalse(log["neuralOutputsUsed"]["recoveryIndex"])
        self.assertIn("sleepUrgencyThreshold", log)
        self.assertEqual(log["sleepUrgencyThreshold"], 0.72)
        self.assertIn("cyclePhase", log)
        self.assertEqual(log["cyclePhase"], "luteal")
        dumped = json.dumps(out)
        self.assertNotIn("2026-12-20T23:00:00Z", dumped)
        self.assertNotIn("cycleLengths", dumped)

    def test_cold_start_readiness_zero_does_not_run_neural(self) -> None:
        payload = self._full_payload()
        payload["currentReadiness"] = 0
        out = predictive_orchestrator.orchestrate(payload)
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertFalse(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "cold_start_unmeasured")
        self.assertIsNone(out["neuralPrediction"])
        self.assertTrue(out["inferenceLog"]["coldStart"])

    def test_shadow_promotes_when_candidate_and_baseline_agree_in_band(self) -> None:
        now = datetime(2026, 12, 23, 16, 0, tzinfo=timezone.utc)
        out = predictive_orchestrator.orchestrate_with_shadow(self._full_payload(), now=now)
        shadow = out["shadowComparison"]
        self.assertEqual(shadow["mode"], "shadow")
        self.assertEqual(shadow["schemaVersion"], "1.0")
        self.assertTrue(shadow["agreement"])
        self.assertTrue(shadow["promoted"])
        self.assertEqual(shadow["promotionDecision"], "promote_candidate")
        self.assertEqual(out["executionMode"], "hybrid_neural_logical")
        self.assertLessEqual(abs(shadow["metrics"]["confidenceDelta"]), shadow["toleranceBand"]["maxConfidenceDelta"])
        self.assertEqual(shadow["metrics"]["predictedScoreDelta"], 0)
        self.assertTrue(shadow["metrics"]["postureAgreement"])
        self.assertTrue(shadow["metrics"]["actionAgreement"])
        self.assertTrue(shadow["metrics"]["guardrailAlignment"])
        self.assertEqual(shadow["divergenceReasons"], [])
        self.assertEqual(shadow["candidate"]["executionMode"], "hybrid_neural_logical")
        self.assertEqual(shadow["baseline"]["executionMode"], "logical_only")

    def test_shadow_falls_back_when_confidence_delta_exceeds_tight_band(self) -> None:
        payload = self._full_payload()
        payload["shadowTolerance"] = {"maxConfidenceDelta": 0.01}
        out = predictive_orchestrator.orchestrate_with_shadow(payload)
        shadow = out["shadowComparison"]
        self.assertFalse(shadow["agreement"])
        self.assertFalse(shadow["promoted"])
        self.assertEqual(shadow["promotionDecision"], "fallback_baseline")
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertIsNone(out["neuralPrediction"])
        self.assertIn("confidence_delta_exceeds_band", shadow["divergenceReasons"])
        self.assertGreater(abs(shadow["metrics"]["confidenceDelta"]), 0.01)
        self.assertEqual(shadow["candidate"]["executionMode"], "hybrid_neural_logical")

    def test_shadow_safety_override_keeps_logical_path_and_promotes_agreement(self) -> None:
        payload = self._full_payload()
        payload["stressLevel"] = 92
        payload["currentReadiness"] = 28
        out = predictive_orchestrator.orchestrate_with_shadow(payload)
        shadow = out["shadowComparison"]
        self.assertEqual(out["neuralGate"]["reason"], "safety_recovery_override")
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertTrue(out["logicalInference"]["guardrailActive"])
        self.assertIn(out["readinessForecast"]["posture"], ("protect", "rest"))
        self.assertTrue(shadow["agreement"])
        self.assertTrue(shadow["promoted"])
        self.assertEqual(shadow["promotionDecision"], "identical_paths")
        self.assertTrue(shadow["metrics"]["guardrailAlignment"])

    def test_shadow_privacy_and_quiet_mode_stay_logical_only(self) -> None:
        quiet = self._full_payload()
        quiet["neuralEnabled"] = False
        quiet_out = predictive_orchestrator.orchestrate_with_shadow(quiet)
        self.assertEqual(quiet_out["neuralGate"]["reason"], "explicitly_disabled")
        self.assertEqual(quiet_out["shadowComparison"]["promotionDecision"], "identical_paths")
        self.assertTrue(quiet_out["shadowComparison"]["promoted"])

        privacy = self._full_payload()
        privacy["privacyLocalOnly"] = True
        privacy_out = predictive_orchestrator.orchestrate_with_shadow(privacy)
        self.assertEqual(privacy_out["neuralGate"]["reason"], "privacy_local_only")
        self.assertEqual(privacy_out["executionMode"], "logical_only")
        self.assertTrue(privacy_out["shadowComparison"]["promoted"])
        self.assertIsNone(privacy_out["neuralPrediction"])

    def test_shadow_mode_can_be_disabled_on_request(self) -> None:
        payload = self._full_payload()
        payload["shadowMode"] = False
        out = predictive_orchestrator.orchestrate_with_shadow(payload)
        self.assertEqual(out["executionMode"], "hybrid_neural_logical")
        self.assertEqual(out["shadowComparison"]["mode"], "off")
        self.assertEqual(out["shadowComparison"]["promotionDecision"], "shadow_disabled")
        self.assertTrue(out["shadowComparison"]["promoted"])

    def test_route_shadow_fallback_returns_baseline_when_out_of_band(self) -> None:
        body = self._full_payload()
        body["shadowTolerance"] = {"maxConfidenceDelta": 0.01}
        resp = intelligence_route.handle_post_intelligence_orchestrate(body, user_id="test-user")
        self.assertEqual(resp["statusCode"], 200)
        payload = json.loads(resp["body"])
        self.assertEqual(payload["shadowComparison"]["promotionDecision"], "fallback_baseline")
        self.assertEqual(payload["executionMode"], "logical_only")
        self.assertFalse(payload["shadowComparison"]["promoted"])

    def test_sleep_urgency_threshold_is_logged_when_guardrail_suppresses_it(self) -> None:
        payload = {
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
            "sleepNights": [
                {"start": "2026-12-19T02:00:00Z", "end": "2026-12-19T05:00:00Z", "asleepHours": 3.0},
                {"start": "2026-12-20T02:00:00Z", "end": "2026-12-20T05:00:00Z", "asleepHours": 3.0},
                {"start": "2026-12-21T02:00:00Z", "end": "2026-12-21T05:00:00Z", "asleepHours": 3.0},
                {"start": "2026-12-22T02:00:00Z", "end": "2026-12-22T05:00:00Z", "asleepHours": 3.0},
                {"start": "2026-12-23T02:00:00Z", "end": "2026-12-23T05:00:00Z", "asleepHours": 3.0},
            ],
        }
        now = datetime(2026, 12, 23, 22, 0, tzinfo=timezone.utc)
        out = predictive_orchestrator.orchestrate(payload, now=now)
        self.assertIsNotNone(out["neuralPrediction"])
        self.assertGreaterEqual(out["neuralPrediction"]["sleepUrgency"], 0.72)
        self.assertIn(out["readinessForecast"]["posture"], ("protect", "rest"))
        self.assertTrue(out["inferenceLog"]["sleepUrgencyThresholdReached"])
        self.assertTrue(out["inferenceLog"]["sleepUrgencySuppressedByGuardrail"])
        self.assertFalse(out["inferenceLog"]["neuralOutputsUsed"]["sleepUrgency"])


if __name__ == "__main__":
    unittest.main()
