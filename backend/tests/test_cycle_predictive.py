"""Tests for Cycle Health predictive modeling and POST /cycle/predict."""

from __future__ import annotations

import json
import os
import re
import unittest

import _bootstrap

_bootstrap.load()

from aria_core import predictive  # noqa: E402
from handler import handler  # noqa: E402
from http_responses import RouteError  # noqa: E402
from routes import cycle as cycle_routes  # noqa: E402
from storage import dynamodb as dynamodb_store  # noqa: E402
from test_backend_handler import body, event  # noqa: E402


_PARTNER_FORBIDDEN = re.compile(
    r"(?i)\b(?:ovulat\w*|fertile|fertility|lh\b|surge|mucus|egg\s*white|"
    r"bbt|temperature|cramp\w*|bloat\w*|nausea|headache|insomnia|anxiety|"
    r"acne|backache|spotting|heavy\s+flow|light\s+flow|day\s+\d+|2026-)\b"
)
_CLINICAL_DIAGNOSIS = re.compile(r"(?i)\b(?:diagnos\w*|pcos|endometriosis|pmdd|prescrib\w*)\b")


class CyclePredictiveEngineTests(unittest.TestCase):
    def test_zero_cycles_abstains_with_honest_baseline(self):
        fc = predictive.forecast_cycle_rhythm(cycle_lengths=[], day_in_cycle=10)
        self.assertTrue(fc.abstained)
        self.assertFalse(fc.firm)
        self.assertEqual(fc.abstention_reason, "no_cycle_history")
        self.assertEqual(fc.confidence, "low")
        self.assertEqual(fc.predicted_cycle_length, 28.0)
        self.assertGreaterEqual(fc.cycle_length_ci_days, 4.5)
        self.assertEqual(fc.method, "population_baseline")
        self.assertIn("fewer than two", fc.aria_clinical_explanation.lower())
        self.assertIn("two full cycles", fc.aria_simple_explanation.lower())

    def test_out_of_range_cycles_distinguished_from_empty(self):
        fc = predictive.forecast_cycle_rhythm(cycle_lengths=[4, 95, -2])
        self.assertTrue(fc.abstained)
        self.assertEqual(fc.abstention_reason, "out_of_range_history")
        self.assertEqual(fc.n_cycles, 0)
        self.assertEqual(fc.current_phase, "unknown")

    def test_single_cycle_abstains_and_shrinks_toward_prior(self):
        fc = predictive.forecast_cycle_rhythm(cycle_lengths=[32], day_in_cycle=6)
        self.assertTrue(fc.abstained)
        self.assertFalse(fc.firm)
        self.assertEqual(fc.abstention_reason, "insufficient_cycle_history")
        self.assertEqual(fc.confidence, "low")
        self.assertGreater(fc.predicted_cycle_length, 28.0)
        self.assertLess(fc.predicted_cycle_length, 32.0)
        self.assertEqual(fc.method, "single_cycle_shrinkage")

    def test_regular_multi_cycle_history_produces_high_confidence_forecast(self):
        fc = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 29, 28, 28, 29, 28],
            bleed_durations=[5, 4, 5, 5],
            last_period_start="2026-05-01",
            as_of_date="2026-05-18",
        )
        self.assertFalse(fc.abstained)
        self.assertTrue(fc.firm)
        self.assertEqual(fc.confidence, "high")
        self.assertGreaterEqual(fc.confidence_score, 0.70)
        self.assertAlmostEqual(fc.predicted_cycle_length, 28.2, delta=0.8)
        self.assertLessEqual(fc.cycle_length_ci_days, 2.2)
        self.assertEqual(fc.day_in_cycle, 18)
        self.assertEqual(fc.current_phase, "luteal")
        self.assertGreater(fc.phase_progress, 0.0)
        self.assertLess(fc.phase_progress, 1.0)
        # Next period window integrity + ISO dates
        win = fc.next_period_window
        self.assertLess(win.earliest_day, win.likely_day)
        self.assertLess(win.likely_day, win.latest_day)
        self.assertEqual(win.likely_days_remaining, win.likely_day - 18)
        self.assertIsNotNone(win.earliest_date)
        self.assertIsNotNone(win.likely_date)
        self.assertIsNotNone(win.latest_date)
        self.assertFalse(win.is_overdue)
        # Fertile window & ovulation
        self.assertIsNotNone(fc.fertile_window)
        self.assertIsNotNone(fc.ovulation_estimate_day)
        self.assertLess(fc.fertile_window.start_day, fc.fertile_window.peak_day)
        self.assertLessEqual(fc.fertile_window.peak_day, fc.fertile_window.end_day)
        self.assertGreater(fc.ovulation_confidence, 0.5)

    def test_two_cycles_meets_minimum_firm_threshold(self):
        fc = predictive.forecast_cycle_rhythm(cycle_lengths=[29, 30], day_in_cycle=10)
        self.assertFalse(fc.abstained)
        self.assertTrue(fc.firm)
        self.assertEqual(fc.confidence, "medium")
        self.assertEqual(fc.method, "recency_weighted_empirical")

    def test_irregular_cycles_trigger_variability_abstention(self):
        fc = predictive.forecast_cycle_rhythm(
            cycle_lengths=[22, 37, 23, 39, 24],
            day_in_cycle=16,
        )
        self.assertTrue(fc.irregularity_flag)
        self.assertTrue(fc.abstained)
        self.assertFalse(fc.firm)
        self.assertEqual(fc.abstention_reason, "high_cycle_variability")
        self.assertEqual(fc.confidence, "low")
        self.assertGreaterEqual(fc.cycle_length_ci_days, 5.0)

    def test_regime_shift_refits_to_new_cycle_length(self):
        fc = predictive.forecast_cycle_rhythm(
            cycle_lengths=[27, 27, 27, 27, 34, 34, 34, 34],
            day_in_cycle=10,
        )
        self.assertTrue(fc.regime_shift)
        self.assertGreaterEqual(fc.predicted_cycle_length, 32.0)

    def test_newest_first_matches_oldest_first_and_is_deterministic(self):
        series = [27, 28, 29, 28, 30, 29]
        a = predictive.forecast_cycle_rhythm(cycle_lengths=series, day_in_cycle=14).to_dict()
        b = predictive.forecast_cycle_rhythm(
            cycle_lengths=list(reversed(series)), day_in_cycle=14, newest_first=True
        ).to_dict()
        self.assertEqual(a, b)

    def test_biometrics_and_lh_surge_calibrate_ovulation_and_signals(self):
        baseline = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 29, 28, 28],
            day_in_cycle=15,
        )
        calibrated = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 29, 28, 28],
            day_in_cycle=15,
            ovulation_test="lhSurge",
            mucus_quality="eggWhite",
            temp_delta_c=0.32,
            resting_hr_delta_bpm=2.6,
            hrv_delta_pct=-8.5,
            symptoms=["insomnia", "fatigue"],
        )
        self.assertEqual(calibrated.fertile_window.method, "lh_calibrated")
        self.assertGreater(calibrated.ovulation_confidence, baseline.ovulation_confidence)
        self.assertLessEqual(
            calibrated.ovulation_uncertainty_days, baseline.ovulation_uncertainty_days
        )
        self.assertIn("ovulation_test", calibrated.biometric_signals_used)
        self.assertIn("temp_delta", calibrated.biometric_signals_used)
        self.assertIn("resting_hr_delta", calibrated.biometric_signals_used)
        self.assertIn("hrv_delta", calibrated.biometric_signals_used)
        self.assertIn("+0.32", calibrated.aria_clinical_explanation)
        self.assertIn("+2.6", calibrated.aria_clinical_explanation)
        self.assertIn("-8.5", calibrated.aria_clinical_explanation)

    def test_late_luteal_biometrics_surface_expected_signals(self):
        fc = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 28, 28, 28],
            day_in_cycle=26,
            resting_hr_delta_bpm=3.0,
            hrv_delta_pct=-11.0,
            temp_delta_c=0.28,
            symptoms=["fatigue", "insomnia"],
            moods=["irritable"],
        )
        self.assertEqual(fc.current_phase, "luteal")
        self.assertGreaterEqual(fc.phase_progress, 0.7)
        signal_keys = {s.signal for s in fc.expected_symptom_signals}
        self.assertIn("hrv_shift", signal_keys)
        self.assertIn("sleep_sensitivity", signal_keys)
        self.assertIn("energy_dip", signal_keys)
        self.assertLessEqual(len(fc.expected_symptom_signals), 4)

    def test_hormonal_contraception_suppresses_ovulation_and_fertile_window(self):
        fc = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 28, 28],
            day_in_cycle=14,
            hormonal_contraception=True,
        )
        self.assertIsNone(fc.ovulation_estimate_day)
        self.assertIsNone(fc.fertile_window)
        self.assertEqual(fc.ovulation_confidence, 0.0)
        self.assertNotIn(fc.current_phase, ("fertileWindow", "ovulation"))
        self.assertIn("hormonal contraception", fc.aria_clinical_explanation.lower())
        self.assertIn("hormonal contraception", fc.aria_simple_explanation.lower())

    def test_phase_transitions_and_early_bleed_finish(self):
        # Day 4 with is_bleeding=False transitions to follicular
        early_end = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 28, 28],
            bleed_durations=[5, 5],
            day_in_cycle=4,
            is_bleeding=False,
        )
        self.assertEqual(early_end.current_phase, "follicular")

        # Day 2 is menstruation
        bleed = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 28, 28], bleed_durations=[5, 5], day_in_cycle=2
        )
        self.assertEqual(bleed.current_phase, "menstruation")

        # Day 14 (ovulation peak for 28d cycle)
        ovu = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 28, 28, 28], bleed_durations=[5, 5], day_in_cycle=14
        )
        self.assertEqual(ovu.current_phase, "ovulation")

        # Day 32 is overdue luteal
        late = predictive.forecast_cycle_rhythm(
            cycle_lengths=[28, 28, 28, 28], day_in_cycle=32
        )
        self.assertEqual(late.current_phase, "luteal")
        self.assertTrue(late.next_period_window.is_overdue)
        self.assertLess(late.next_period_window.likely_days_remaining, 0)

    def test_partner_guidance_is_strictly_redacted_across_all_phases(self):
        # Feed maximum sensitive personal data across every phase day
        seen_support_for_midcycle = set()
        for day in (2, 7, 11, 14, 20, 26):
            fc = predictive.forecast_cycle_rhythm(
                cycle_lengths=[28, 28, 28, 28],
                bleed_durations=[5, 5],
                day_in_cycle=day,
                last_period_start="2026-05-01",
                symptoms=["cramps", "bloating", "nausea", "insomnia", "anxietyHigh", "headache"],
                moods=["irritable", "anxious"],
                ovulation_test="lhSurge",
                mucus_quality="eggWhite",
                temp_delta_c=0.42,
                resting_hr_delta_bpm=3.5,
                hrv_delta_pct=-12.0,
            )
            self.assertIsNone(
                _PARTNER_FORBIDDEN.search(fc.aria_partner_guidance),
                f"Partner guidance leaked sensitive content on day {day}: {fc.aria_partner_guidance}",
            )
            self.assertIsNone(
                _CLINICAL_DIAGNOSIS.search(fc.aria_clinical_explanation),
                f"Clinical explanation contained diagnostic term: {fc.aria_clinical_explanation}",
            )
            self.assertIsNone(
                _CLINICAL_DIAGNOSIS.search(fc.aria_simple_explanation),
                f"Simple explanation contained diagnostic term: {fc.aria_simple_explanation}",
            )
            if fc.current_phase in ("follicular", "fertileWindow", "ovulation"):
                seen_support_for_midcycle.add(fc.support_phase)
        # Follicular, fertileWindow, and ovulation MUST collapse identically to 'rebuilding'
        self.assertEqual(seen_support_for_midcycle, {"rebuilding"})


class CyclePredictRouteTests(unittest.TestCase):
    def setUp(self):
        dynamodb_store.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"

    def test_post_cycle_predict_via_handler_succeeds_and_leaves_zero_dynamo_trace(self):
        payload = {
            "cycleLengths": [28, 29, 28, 27, 28],
            "bleedDurations": [5, 5, 4],
            "dayInCycle": 24,
            "lastPeriodStart": "2026-05-01",
            "symptoms": ["fatigue", "cravings"],
            "moods": ["calm"],
            "biometrics": {
                "restingHrDeltaBpm": 2.4,
                "hrvDeltaPct": -7.5,
                "tempDeltaC": 0.31,
            },
        }
        response = handler(event("POST", "/cycle/predict", payload, user_id="cycle-user-1"), None)
        self.assertEqual(response["statusCode"], 200)
        data = body(response)
        self.assertEqual(data["schemaVersion"], 1)
        self.assertTrue(data["firm"])
        self.assertFalse(data["abstained"])
        self.assertEqual(data["currentPhase"], "luteal")
        self.assertIn("predictedCycleLength", data)
        self.assertIn("cycleLengthCIDays", data)
        self.assertIn("nextPeriodWindow", data)
        self.assertIn("fertileWindow", data)
        self.assertIn("ovulationEstimate", data)
        self.assertIn("expectedSymptomSignals", data)
        self.assertIn("ariaClinicalExplanation", data)
        self.assertIn("ariaSimpleExplanation", data)
        self.assertIn("ariaPartnerGuidance", data)
        self.assertIn("disclaimer", data)
        # Strictly zero rows in DynamoDB — no user rows, no rate limit rows, no health leak audits!
        self.assertEqual(dynamodb_store._local_store, {})

    def test_post_cycle_predict_partner_audience_redacts_all_personal_fields(self):
        payload = {
            "audience": "partner",
            "cycleLengths": [28, 28, 28, 28],
            "dayInCycle": 14,
            "lastPeriodStart": "2026-05-01",
            "symptoms": ["cramps", "nausea"],
            "ovulationTest": "lhSurge",
            "mucusQuality": "eggWhite",
            "biometrics": {"tempDeltaC": 0.35},
        }
        response = handler(event("POST", "/cycle/predict", payload, user_id="partner-view"), None)
        self.assertEqual(response["statusCode"], 200)
        data = body(response)
        self.assertEqual(data["supportPhase"], "rebuilding")
        self.assertIn("ariaPartnerGuidance", data)
        self.assertIsNone(_PARTNER_FORBIDDEN.search(data["ariaPartnerGuidance"]))
        for forbidden_key in (
            "fertileWindow",
            "ovulationEstimate",
            "ovulationEstimateDay",
            "expectedSymptomSignals",
            "dayInCycle",
            "nextPeriodWindow",
            "ariaClinicalExplanation",
            "ariaSimpleExplanation",
            "biometricSignalsUsed",
            "predictedCycleLength",
        ):
            self.assertNotIn(forbidden_key, data)
        self.assertEqual(dynamodb_store._local_store, {})

    def test_post_cycle_predict_accepts_snake_case_aliases(self):
        response = cycle_routes.handle_post_cycle_predict(
            "snake-user",
            {
                "cycle_lengths": [29, 28, 29],
                "bleed_durations": [4, 5],
                "day_in_cycle": 12,
                "last_period_start": "2026-06-01",
                "resting_hr_delta_bpm": 1.2,
                "hrv_delta_pct": -3.0,
                "temp_delta_c": 0.1,
                "hormonal_contraception": False,
            },
        )
        self.assertEqual(response["statusCode"], 200)
        data = json.loads(response["body"])
        self.assertEqual(data["dayInCycle"], 12)
        self.assertTrue(data["firm"])

    def test_post_cycle_predict_requires_auth_in_prod(self):
        os.environ["ENVIRONMENT"] = "prod"
        try:
            response = handler(event("POST", "/cycle/predict", {"cycleLengths": [28, 29]}), None)
            self.assertEqual(response["statusCode"], 401)
        finally:
            os.environ["ENVIRONMENT"] = "test"

    def test_post_cycle_predict_validation_errors(self):
        bad_payloads = [
            {"cycleLengths": "28,29"},
            {"cycleLengths": [28, True]},
            {"cycleLengths": [28] * 61},
            {"dayInCycle": 0},
            {"dayInCycle": 200},
            {"dayInCycle": True},
            {"lastPeriodStart": "2026-02-31"},
            {"asOfDate": "05/01/2026"},
            {"symptoms": "cramps"},
            {"symptoms": ["cramps"] * 45},
            {"biometrics": "bad"},
            {"biometrics": {"tempDeltaC": "warm"}},
            {"ovulationTest": "maybe"},
            {"mucusQuality": "unknown_val"},
            {"isBleeding": "yes"},
            {"audience": "admin"},
        ]
        for bad in bad_payloads:
            with self.assertRaises(RouteError) as ctx:
                cycle_routes.handle_post_cycle_predict("val-user", bad)
            self.assertEqual(ctx.exception.status_code, 400, f"Expected 400 for {bad}")


if __name__ == "__main__":
    unittest.main()
