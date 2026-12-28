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
        self.assertEqual(out["schemaVersion"], "1.3")
        self.assertEqual(out["orchestratorVersion"], "1.3.0")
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
        out = predictive_orchestrator.orchestrate({})
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertFalse(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "insufficient_sources")
        self.assertIsNone(out["neuralPrediction"])
        self.assertNotIn("run_neural_network", out["agenticHarness"]["executionTrace"])

    def test_single_source_apple_health_can_activate_neural(self) -> None:
        payload = {
            "sources": ["Apple Health"],
            "currentReadiness": 76,
            "sleepMinutes": 445,
            "hrvMs": 58,
            "restingHr": 55,
            "sleepNights": [
                {"start": "2026-12-20T23:00:00Z", "end": "2026-12-21T07:00:00Z", "asleepHours": 8.0},
                {"start": "2026-12-21T23:00:00Z", "end": "2026-12-22T07:00:00Z", "asleepHours": 8.0},
            ],
        }
        out = predictive_orchestrator.orchestrate(payload)
        self.assertEqual(out["executionMode"], "hybrid_neural_logical")
        self.assertTrue(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "single_source_active")
        self.assertEqual(out["neuralGate"]["activationTier"], "single_source")
        self.assertEqual(out["neuralGate"]["grantedSources"], ["Apple Health"])
        self.assertIn("biometrics", out["inferenceLog"]["ingestedDomains"])
        self.assertIn("sleep", out["inferenceLog"]["ingestedDomains"])
        self.assertEqual(out["inferenceLog"]["grantedSources"], ["Apple Health"])

    def test_additional_granted_sources_upgrade_activation_tier(self) -> None:
        payload = {
            "sources": ["Apple Health"],
            "currentReadiness": 76,
            "sleepMinutes": 445,
            "hrvMs": 58,
            "restingHr": 55,
            "todayStrain": 8.0,
        }
        single = predictive_orchestrator.orchestrate(payload)
        self.assertEqual(single["neuralGate"]["reason"], "single_source_active")

        payload["sources"] = ["Apple Health", "Strava", "Garmin"]
        multi = predictive_orchestrator.orchestrate(payload)
        self.assertEqual(multi["executionMode"], "hybrid_neural_logical")
        self.assertEqual(multi["neuralGate"]["reason"], "multi_source_active")
        self.assertEqual(multi["neuralGate"]["activationTier"], "multi_source")
        self.assertEqual(multi["inferenceLog"]["grantedSources"], ["Apple Health", "Strava", "Garmin"])
        self.assertIn("training", multi["inferenceLog"]["ingestedDomains"])
        self.assertGreaterEqual(len(multi["inferenceLog"]["grantedSources"]), 3)

    def _ready_body(self, **overrides: dict) -> dict:
        payload = {
            "sources": ["apple_health"],
            "currentReadiness": 76,
            "sleepMinutes": 445,
            "hrvMs": 58,
            "restingHr": 55,
            "todayStrain": 6.0,
        }
        payload.update(overrides)
        return payload

    def test_single_source_ingesting_blocks_neural(self) -> None:
        out = predictive_orchestrator.orchestrate(self._ready_body(
            sourceStatus={"apple_health": "ingesting"},
        ))
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertFalse(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "sources_ingesting_blocked")
        self.assertEqual(out["inferenceLog"]["ingestingSources"], ["apple_health"])
        self.assertEqual(out["inferenceLog"]["readySources"], [])
        self.assertIsNone(out["neuralPrediction"])

    def test_apple_health_ready_activates_single_source(self) -> None:
        out = predictive_orchestrator.orchestrate(self._ready_body(
            sourceStatus={"apple_health": "ready"},
        ))
        self.assertTrue(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "single_source_active")
        self.assertEqual(out["inferenceLog"]["readySources"], ["apple_health"])
        self.assertEqual(out["inferenceLog"]["heldOutSources"], [])

    def test_source_status_keys_are_granted_even_when_omitted_from_sources(self) -> None:
        out = predictive_orchestrator.orchestrate(self._ready_body(
            sources=["apple_health"],
            sourceStatus={"apple_health": "ready", "strava": "ingesting"},
        ))
        self.assertTrue(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "single_source_active")
        self.assertEqual(out["inferenceLog"]["readySources"], ["apple_health"])
        self.assertEqual(out["inferenceLog"]["ingestingSources"], ["strava"])
        self.assertEqual(out["inferenceLog"]["heldOutSources"], ["strava"])
        self.assertEqual(out["inferenceLog"]["grantedSources"], ["apple_health", "strava"])

    def test_ready_apple_health_holds_out_ingesting_strava(self) -> None:
        out = predictive_orchestrator.orchestrate(self._ready_body(
            sources=["apple_health", "strava"],
            sourceStatus={"apple_health": "ready", "strava": "ingesting"},
        ))
        self.assertTrue(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "single_source_active")
        self.assertEqual(out["inferenceLog"]["readySources"], ["apple_health"])
        self.assertEqual(out["inferenceLog"]["ingestingSources"], ["strava"])
        self.assertEqual(out["inferenceLog"]["heldOutSources"], ["strava"])

    def test_two_ready_sources_activate_multi_source(self) -> None:
        out = predictive_orchestrator.orchestrate(self._ready_body(
            sources=["apple_health", "strava"],
            sourceStatus={"apple_health": "ready", "strava": "ready"},
        ))
        self.assertTrue(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "multi_source_active")
        self.assertEqual(out["inferenceLog"]["readySources"], ["apple_health", "strava"])
        self.assertEqual(out["inferenceLog"]["activationTier"], "multi_source")

    def test_new_ingesting_providers_stay_held_out_until_ready(self) -> None:
        out = predictive_orchestrator.orchestrate(self._ready_body(
            sources=["apple_health", "strava", "garmin", "oura"],
            sourceStatus={
                "apple_health": "ready",
                "strava": "ready",
                "garmin": "syncing",
                "oura": "pending",
            },
        ))
        self.assertTrue(out["neuralGate"]["active"])
        self.assertEqual(out["neuralGate"]["reason"], "multi_source_active")
        self.assertEqual(out["inferenceLog"]["readySources"], ["apple_health", "strava"])
        self.assertEqual(out["inferenceLog"]["ingestingSources"], ["garmin"])
        self.assertEqual(out["inferenceLog"]["heldOutSources"], ["garmin", "oura"])

    def test_failed_agents_degrade_instead_of_crashing(self) -> None:
        original = predictive_orchestrator._build_registry

        def _broken_registry():
            registry = original()
            registry.register("readiness", lambda req: (_ for _ in ()).throw(RuntimeError("readiness down")))
            registry.register(
                "neural",
                lambda req: (_ for _ in ()).throw(RuntimeError("neural down")),
                transport="neural",
                required_inputs=("readiness",),
            )
            registry.register("budgets", lambda req: (_ for _ in ()).throw(RuntimeError("budgets down")))
            registry.register("training", lambda req: (_ for _ in ()).throw(RuntimeError("training down")))
            registry.register("learner", lambda req: (_ for _ in ()).throw(RuntimeError("learner down")))
            registry.register("guardrail", lambda req: (_ for _ in ()).throw(RuntimeError("guardrail down")))
            return registry

        predictive_orchestrator._build_registry = _broken_registry
        try:
            out = predictive_orchestrator.orchestrate(self._full_payload())
        finally:
            predictive_orchestrator._build_registry = original
        self.assertIn(out["readinessForecast"]["posture"], ("push", "steady", "protect", "rest"))
        self.assertIsNone(out["neuralPrediction"])
        self.assertEqual(out["executionMode"], "logical_only")
        self.assertEqual(out["neuralGate"]["reason"], "neural_agent_failed")
        self.assertIn("calibration", out["learnerState"])
        self.assertIn("constraint", out["tomorrowBudgets"])
        self.assertIn("reason", out["trainingGuidance"])
        self.assertTrue(out["logicalInference"]["rulesFired"])
        self.assertIn("fallback:readiness", out["agenticHarness"]["executionTrace"])
        self.assertIn("fallback:neural_failed", out["agenticHarness"]["executionTrace"])
        self.assertIn("fallback:budgets", out["agenticHarness"]["executionTrace"])
        self.assertIn("fallback:training", out["agenticHarness"]["executionTrace"])
        self.assertIn("fallback:learner", out["agenticHarness"]["executionTrace"])
        self.assertIn("fallback:guardrail", out["agenticHarness"]["executionTrace"])

    def test_omitted_source_status_treats_granted_sources_as_ready(self) -> None:
        out = predictive_orchestrator.orchestrate(self._ready_body(
            sources=["apple_health", "oura"],
        ))
        self.assertEqual(out["neuralGate"]["reason"], "multi_source_active")
        self.assertEqual(out["inferenceLog"]["readySources"], ["apple_health", "oura"])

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
        self.assertEqual(payload["schemaVersion"], "1.3")
        self.assertEqual(payload["orchestratorVersion"], "1.3.0")
        self.assertIn("shadowComparison", payload)
        self.assertEqual(payload["shadowComparison"]["mode"], "shadow")
        self.assertFalse(payload["neuralGate"]["active"])
        self.assertEqual(payload["neuralGate"]["reason"], "imputed_biometrics_blocked")
        self.assertGreaterEqual(payload["readinessForecast"]["predictedScore"], 1)
        self.assertIn("directives", payload["agenticHarness"])
        self.assertTrue(payload["agenticHarness"]["proactiveTasks"])

    def test_versions_and_inference_log_are_present_and_non_sensitive(self) -> None:
        out = predictive_orchestrator.orchestrate(self._full_payload())
        log = out["inferenceLog"]
        self.assertEqual(out["shadowSchemaVersion"], "1.1")
        self.assertIn("neuralOutputsUsed", log)
        self.assertIn("neuralContribution", log)
        self.assertIn(log["neuralContribution"], ("none", "confidence", "decision", "directive"))
        self.assertIn("sleepUrgencyThreshold", log)
        self.assertEqual(log["sleepUrgencyThreshold"], 0.72)
        self.assertIn("cyclePhase", log)
        self.assertEqual(log["cyclePhase"], "luteal")
        # The log is one dict: rule and guardrail fields sit beside the neural ones.
        self.assertIn("rulesFired", log)
        self.assertIn("guardrailActive", log)
        self.assertFalse(log["cardiacEmergency"])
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
        self.assertEqual(shadow["schemaVersion"], "1.1")
        self.assertIn("neuralContribution", shadow)
        self.assertIn("directives", out["agenticHarness"])
        self.assertIn("proactiveTasks", out["agenticHarness"])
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
        self.assertTrue(out["inferenceLog"]["neuralOutputsUsed"]["sleepUrgency"])
        self.assertEqual(out["agenticHarness"]["directives"]["sleep"]["action"], "early_wind_down")
        self.assertEqual(out["agenticHarness"]["directives"]["train"]["intensityCap"], "easy")


    def test_imputed_biometrics_block_neural_when_hrv_and_rhr_missing(self) -> None:
        payload = self._full_payload()
        payload["hrvMs"] = 0
        payload["restingHr"] = 0
        out = predictive_orchestrator.orchestrate(payload)
        self.assertEqual(out["neuralGate"]["reason"], "imputed_biometrics_blocked")
        self.assertIsNone(out["neuralPrediction"])
        self.assertIn("hrvMs", out["inferenceLog"]["imputedNeuralFeatures"])
        self.assertIn("restingHr", out["inferenceLog"]["imputedNeuralFeatures"])

    def test_persona_health_keys_are_stripped_and_llm_slots_stay_local(self) -> None:
        payload = self._full_payload()
        payload["characterProfile"] = {
            "stance": "cap_heroics",
            "experience": "intermediate",
            "hrvMs": 62,
            "sleepNights": payload["sleepNights"],
            "preferredSurfaces": ["sleep"],
        }
        out = predictive_orchestrator.orchestrate(payload)
        persona = out["agenticHarness"]["persona"]
        self.assertEqual(persona["stance"], "cap_heroics")
        self.assertNotIn("hrvMs", persona)
        self.assertNotIn("sleepNights", persona)
        self.assertEqual(out["agenticHarness"]["llm"]["slots"]["claude"]["transport"], "local_fallback")
        self.assertFalse(out["agenticHarness"]["llm"]["slots"]["grok"]["usedRemote"])
        self.assertTrue(any(task["surface"] == "chat" for task in out["agenticHarness"]["proactiveTasks"]))

    def test_dispatch_selects_cycle_only_when_cycle_payload_present(self) -> None:
        with_cycle = predictive_orchestrator.orchestrate(self._full_payload())
        self.assertIn("cycle", with_cycle["agenticHarness"]["selectedAgents"])
        without = self._full_payload()
        without.pop("cycle")
        no_cycle = predictive_orchestrator.orchestrate(without)
        self.assertNotIn("cycle", no_cycle["agenticHarness"]["selectedAgents"])
        modes = {row["capability"]: row["mode"] for row in with_cycle["agenticHarness"]["dispatchLog"]}
        self.assertEqual(modes.get("cycle"), "concurrent")
        self.assertEqual(modes.get("circadian"), "concurrent")


if __name__ == "__main__":
    unittest.main()
