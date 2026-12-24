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
    def test_orchestrate_fuses_all_active_models(self) -> None:
        now = datetime(2026, 12, 23, 16, 0, tzinfo=timezone.utc)
        body = {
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
        out = predictive_orchestrator.orchestrate(body, now=now)
        self.assertEqual(out["schemaVersion"], "1.0")
        self.assertIn("readiness_forecast", out["modelsActive"])
        self.assertIn("tomorrow_budgets", out["modelsActive"])
        self.assertIn("workout_suggestion", out["modelsActive"])
        self.assertIn("self_trainer", out["modelsActive"])
        self.assertIn("circadian_rhythm", out["modelsActive"])
        self.assertIn("wind_down_predictor", out["modelsActive"])
        self.assertIn("cycle_predictive", out["modelsActive"])
        self.assertIsNotNone(out["circadian"])
        self.assertIsNotNone(out["circadian"]["windDown"])
        self.assertIsNotNone(out["cycle"])
        self.assertEqual(out["learnerState"]["verdict"], "right")
        self.assertGreater(out["overallConfidence"], 0.4)
        self.assertTrue(out["unifiedHeadline"])
        self.assertTrue(out["prioritizedAction"])

    def test_orchestrate_sparse_cold_start_remains_honest(self) -> None:
        out = predictive_orchestrator.orchestrate({})
        self.assertEqual(out["schemaVersion"], "1.0")
        self.assertIsNone(out["circadian"])
        self.assertIsNone(out["cycle"])
        self.assertEqual(out["learnerState"]["verdict"], "unjudged")
        self.assertIn("Calibrating", out["unifiedHeadline"])

    def test_route_handler_returns_200_envelope(self) -> None:
        resp = intelligence_route.handle_post_intelligence_orchestrate(
            {"currentReadiness": 81, "sleepMinutes": 460},
            user_id="test-user",
        )
        self.assertEqual(resp["statusCode"], 200)
        payload = json.loads(resp["body"])
        self.assertEqual(payload["schemaVersion"], "1.0")
        self.assertGreaterEqual(payload["readinessForecast"]["predictedScore"], 1)


if __name__ == "__main__":
    unittest.main()
