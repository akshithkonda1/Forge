"""General predictive framework: series, tomorrow, follow-through, abstain."""

from __future__ import annotations

import re
import unittest
from datetime import datetime, timezone
from types import SimpleNamespace

import _bootstrap

# The import configures sys.path before aria_core loads. Read it so the
# side effect is a real use, not an unused import.
assert _bootstrap.__name__ == "_bootstrap"

from aria_core import contextual_learner  # noqa: E402
from aria_core import predictive  # noqa: E402
from aria_core import readiness_forecast as rf  # noqa: E402
from aria_core import shared_intelligence as si  # noqa: E402
from aria_core.health_privacy import strip_health_from_persona  # noqa: E402


_NO_DIGIT = re.compile(r"\d")
_BANNED = re.compile(r"(?i)recovery|diagnos|injury")


def _target(bundle: predictive.Bundle, name: str) -> predictive.Forecast:
    for item in bundle.forecasts:
        if item.target == name:
            return item
    raise AssertionError(name)


class SeriesForecastTests(unittest.TestCase):
    def test_thin_history_withholds_the_point(self):
        item = predictive.forecast_series("readiness", [40, 80])
        self.assertFalse(item.firm)
        self.assertIsNone(item.point)
        self.assertEqual(item.reason, "thin_history")
        self.assertEqual(item.n, 2)

    def test_no_observations_is_distinct_from_thin(self):
        item = predictive.forecast_series("sleep_hours", [])
        self.assertEqual(item.reason, "no_observations")
        self.assertEqual(item.n, 0)

    def test_out_of_range_values_are_dropped(self):
        item = predictive.forecast_series("readiness", [140, 180, 200, -5])
        self.assertEqual(item.reason, "out_of_range")
        self.assertFalse(item.firm)

    def test_interval_widens_further_out(self):
        item = predictive.forecast_series("readiness", [50, 55, 52, 58, 56, 62, 60, 66])
        self.assertTrue(item.firm)
        widths = [step["upper"] - step["lower"] for step in item.horizon]
        self.assertGreater(widths[-1], widths[0])

    def test_rising_series_projects_up_and_stays_in_bounds(self):
        item = predictive.forecast_series("readiness", [50, 52, 54, 56, 58, 60, 62, 64])
        self.assertTrue(item.firm)
        self.assertEqual(item.direction, "rising")
        self.assertGreater(item.point, 64)
        self.assertLessEqual(item.point, 100)
        self.assertEqual(len(item.horizon), 3)
        self.assertLess(item.horizon[0]["lower"], item.horizon[-1]["upper"] + 1)
        self.assertEqual(item.confidence, "high")

    def test_flat_series_holds(self):
        item = predictive.forecast_series("sleep_score", [70, 70, 70, 70, 70, 70])
        self.assertTrue(item.firm)
        self.assertEqual(item.direction, "flat")
        self.assertEqual(item.point, 70.0)

    def test_noisy_hold_stays_firm(self):
        item = predictive.forecast_series(
            "sleep_hours", [7.0, 7.4, 6.9, 7.3, 7.1, 7.5, 6.8, 7.2]
        )
        self.assertTrue(item.firm)
        self.assertEqual(item.direction, "flat")
        self.assertIn("holding", predictive.forecast_bundle(
            {"sleep_hours": [7.0, 7.4, 6.9, 7.3, 7.1, 7.5, 6.8, 7.2]}
        ).line())

    def test_projection_past_the_scale_is_withheld(self):
        item = predictive.forecast_series("readiness", [40, 60, 80, 100])
        self.assertFalse(item.firm)
        self.assertEqual(item.reason, "beyond_scale")
        self.assertIsNone(item.point)

    def test_wide_interval_is_not_a_point(self):
        item = predictive.forecast_series("readiness", [10, 90, 10, 90, 10, 90, 10, 90])
        self.assertFalse(item.firm)
        self.assertEqual(item.reason, "interval_too_wide")
        self.assertIsNone(item.point)

    def test_newest_first_matches_oldest_first(self):
        oldest = [40, 45, 50, 55, 60, 65, 70, 75]
        forward = predictive.forecast_series("readiness", oldest)
        backward = predictive.forecast_series("readiness", list(reversed(oldest)), newest_first=True)
        self.assertEqual(forward.point, backward.point)
        self.assertEqual(forward.direction, backward.direction)

    def test_regime_shift_follows_the_new_window(self):
        item = predictive.forecast_series("readiness", [50, 50, 50, 50, 50, 50, 82, 84, 86, 88])
        self.assertTrue(item.firm)
        self.assertEqual(item.reason, "regime_shift")
        self.assertGreaterEqual(item.point, 80)

    def test_deterministic(self):
        values = [48, 50, 53, 55, 58, 60, 63]
        first = predictive.forecast_series("sleep_hours", [v / 10 for v in values]).to_dict()
        second = predictive.forecast_series("sleep_hours", [v / 10 for v in values]).to_dict()
        self.assertEqual(first, second)

    def test_line_has_no_digits_or_clinical_words(self):
        bundle = predictive.forecast_bundle({"readiness": [50, 52, 54, 56, 58, 60, 62, 64]})
        text = bundle.line() + " " + " ".join(bundle.to_dict()["tags"])
        self.assertIsNone(_NO_DIGIT.search(bundle.line()))
        self.assertIsNone(_BANNED.search(text))


class SpecialistAndFollowTests(unittest.TestCase):
    def test_unknown_today_is_not_a_default_score(self):
        missing = predictive.forecast_tomorrow(None)
        zero = predictive.forecast_tomorrow(rf.ForecastInput(current_readiness=0, sleep_minutes=480))
        self.assertEqual(missing.reason, "no_today_score")
        self.assertEqual(zero.reason, "no_today_score")
        self.assertIsNone(missing.point)
        self.assertIsNone(zero.point)

    def test_measured_night_firms_without_the_full_specialist_checklist(self):
        # Chat context carries today, sleep, and HRV versus baseline.
        # Stress and a personal readiness baseline are not on that payload.
        item = predictive.forecast_tomorrow(rf.ForecastInput(
            current_readiness=72,
            sleep_minutes=430,
            hrv_ms=58,
            hrv_baseline_ms=62,
        ))
        self.assertTrue(item.firm)
        self.assertEqual(item.confidence, "medium")
        self.assertNotIn("low confidence", predictive.Bundle(forecasts=[item]).line())
        self.assertIsNotNone(item.point)
        self.assertIsNotNone(item.posture)

    def test_today_alone_stays_withheld(self):
        item = predictive.forecast_tomorrow(rf.ForecastInput(
            current_readiness=72, sleep_minutes=0,
        ))
        self.assertFalse(item.firm)
        self.assertIsNone(item.point)

    def test_live_context_fields_reach_the_specialist(self):
        ctx = SimpleNamespace(
            readiness=SimpleNamespace(recovery_score=74, hrv_30day_baseline=60),
            sleep=SimpleNamespace(duration_minutes=450, hrv=55, resting_hr=58),
            training=SimpleNamespace(acwr=1.1),
        )
        bundle = predictive.from_turn(ctx, None)
        tomorrow = _target(bundle, "readiness_tomorrow")
        self.assertTrue(tomorrow.firm)

    def test_low_coverage_withholds_tomorrows_point(self):
        item = predictive.forecast_tomorrow(rf.ForecastInput(
            current_readiness=62, sleep_minutes=430,
        ))
        self.assertFalse(item.firm)
        self.assertEqual(item.reason, "low_confidence")
        self.assertIsNone(item.point)
        self.assertIsNone(item.posture)

    def test_covered_today_is_firm(self):
        item = predictive.forecast_tomorrow(rf.ForecastInput(
            current_readiness=75,
            sleep_minutes=480,
            hrv_ms=60,
            hrv_baseline_ms=60,
            resting_hr=55,
            resting_hr_baseline=55,
            readiness_baseline=78,
            acwr=1.0,
        ))
        self.assertTrue(item.firm)
        self.assertEqual(item.method, "readiness_carry_over")
        self.assertIsNotNone(item.posture)
        self.assertGreaterEqual(item.point, 5)
        self.assertLessEqual(item.point, 98)

    def test_prior_follow_through_is_not_personal(self):
        cold = predictive.forecast_follow_through(2.0, 1.0, 0)
        self.assertFalse(cold.firm)
        self.assertEqual(cold.reason, "prior_only")
        self.assertIsNone(cold.mode)

    def test_observed_follow_through_can_be_firm(self):
        item = predictive.forecast_follow_through(0.8, 0.2, 4)
        self.assertTrue(item.firm)
        self.assertEqual(item.mode, "complete")
        self.assertEqual(item.method, "dirichlet_posterior")


class GeneralizedPathTests(unittest.TestCase):
    def test_empty_turn_abstains_and_stays_generalized(self):
        brief = contextual_learner.adapt("hey", _ctx())
        self.assertEqual(brief.grounding, "generalized")
        self.assertEqual(brief.predictions["firm"], [])
        self.assertIn("too thin", brief.predictions["line"])
        self.assertIn("predictive:", brief.aria_instructions())
        self.assertIsNone(_NO_DIGIT.search(brief.predictions["line"]))

    def test_history_on_a_generalized_turn_can_firm_a_series(self):
        ctx = _ctx()
        ctx.readiness_history = [50, 52, 54, 56, 58, 60, 62, 64]
        brief = contextual_learner.adapt("hey", ctx)
        self.assertEqual(brief.grounding, "generalized")
        self.assertIn("readiness", brief.predictions["firm"])
        self.assertIn("rising", brief.predictions["line"])
        self.assertNotIn("readiness_tomorrow", brief.predictions["firm"])

    def test_workout_counts_firm_follow_through_without_storing_series(self):
        state = contextual_learner.PersonaState()
        state.n_workout = 5
        state.follow = {"complete": 9.0, "skip": 2.0}
        ctx = _ctx()
        ctx.sleep_hour_history = [7.0, 7.2, 7.4, 7.5, 7.6, 7.8]
        brief = contextual_learner.adapt("should I train?", ctx, state)
        self.assertIn("follow_through", brief.predictions["firm"])
        self.assertIn("finishing", brief.predictions["line"])
        saved = state.as_dict()
        self.assertNotIn("predictive", saved)
        self.assertNotIn("sleep_hour_history", saved)
        stripped = strip_health_from_persona(state, ctx)
        self.assertNotIn("predictive", stripped.as_dict())

    def test_measured_today_can_firm_tomorrow_on_the_same_bundle(self):
        ctx = SimpleNamespace(
            readiness=SimpleNamespace(
                recovery_score=75,
                hrv_30day_baseline=60,
                resting_hr_baseline=None,
            ),
            sleep=SimpleNamespace(duration_minutes=480, hrv=60, resting_hr=55),
            training=SimpleNamespace(acwr=1.0),
        )
        # Resting baseline is missing, so coverage stays under the firm line
        # unless the baseline is present. Supply it.
        ctx.readiness.resting_hr_baseline = 55
        bundle = predictive.from_turn(ctx, contextual_learner.PersonaState())
        self.assertTrue(_target(bundle, "readiness_tomorrow").firm)


class SidecarTests(unittest.TestCase):
    def test_empty_sidecar_abstains(self):
        payload = si.compute(now=datetime(2026, 9, 20, 10, 0, tzinfo=timezone.utc))
        model = payload["predictive"]
        self.assertEqual(model["schemaVersion"], 1)
        self.assertEqual(model["source"], "aria_core.predictive")
        self.assertEqual(model["firm"], [])
        self.assertIn("too thin", model["line"])
        self.assertEqual(len(model["forecasts"]), 5)

    def test_payload_history_is_oldest_first(self):
        payload = si.from_payload({
            "timestamp": "2026-09-20T10:00:00+00:00",
            "readinessHistory": [50, 52, 54, 56, 58, 60, 62, 64],
        })
        self.assertIn("readiness", payload["predictive"]["firm"])
        self.assertIn("rising", payload["predictive"]["line"])

    def test_dashboard_nights_are_newest_first(self):
        nights = [
            {"date": f"2026-10-{day:02d}", "score": score, "totalHours": 7.5}
            for day, score in (
                (8, 50), (7, 55), (6, 60), (5, 66), (4, 72), (3, 78), (2, 84), (1, 90),
            )
        ]
        payload = si.from_dashboard(
            recent_sleep=nights,
            readiness={"overall": 70},
            now=datetime(2026, 10, 8, 12, 0, tzinfo=timezone.utc),
        )
        sleep = next(
            item for item in payload["predictive"]["forecasts"] if item["target"] == "sleep_score"
        )
        self.assertTrue(sleep["firm"])
        self.assertEqual(sleep["direction"], "falling")


class ActionLearningTests(unittest.TestCase):
    def _state(self):
        return contextual_learner.PersonaState()

    def test_two_actions_stay_withheld(self):
        state = self._state()
        for _ in range(2):
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training",
                context="clear|mixed|evening|proceed",
            )
        item = predictive.forecast_follow_model(state.action_model, "clear|mixed|evening|proceed")
        slot = predictive.forecast_next_slot(state.action_model)
        self.assertFalse(item.firm)
        self.assertEqual(item.reason, "prior_only")
        self.assertFalse(slot.firm)

    def test_context_cells_disagree(self):
        state = self._state()
        for _ in range(6):
            predictive.observe_action(
                state, completed=True, slot="morning", domain="training",
                context="clear|recovered|morning|proceed",
            )
        for _ in range(6):
            predictive.observe_action(
                state, completed=False, slot="evening", domain="training",
                context="evening_busy|depleted|evening|protect",
            )
        morning = predictive.forecast_follow_model(
            state.action_model, "clear|recovered|morning|proceed",
        )
        evening = predictive.forecast_follow_model(
            state.action_model, "evening_busy|depleted|evening|protect",
        )
        self.assertEqual(morning.mode, "complete")
        self.assertEqual(evening.mode, "skip")
        self.assertEqual(predictive.forecast_next_slot(state.action_model).mode, "evening")

    def test_one_sample_does_not_overfit_a_cell(self):
        state = self._state()
        for _ in range(6):
            predictive.observe_action(
                state, completed=True, slot="morning", domain="training",
                context="clear|mixed|morning|proceed",
            )
        predictive.observe_action(
            state, completed=False, slot="evening", domain="training",
            context="clear|mixed|evening|protect",
        )
        fresh = predictive.forecast_follow_model(
            state.action_model, "clear|mixed|evening|protect",
        )
        self.assertFalse(fresh.firm and fresh.mode == "skip")

    def test_recent_flip_overtakes_an_old_streak(self):
        state = self._state()
        for _ in range(8):
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training",
                context="clear|mixed|evening|proceed",
            )
        for _ in range(4):
            predictive.observe_action(
                state, completed=False, slot="evening", domain="training",
                context="clear|mixed|evening|proceed",
            )
        item = predictive.forecast_follow_model(
            state.action_model, "clear|mixed|evening|proceed",
        )
        self.assertTrue(item.firm)
        self.assertEqual(item.mode, "skip")

    def test_three_workouts_name_the_next_slot_and_domain(self):
        state = self._state()
        for hour in (19, 20, 18):
            contextual_learner.observe_workout(state, completed=True, hour=hour)
        contextual_learner.observe_conversation(state, "let's train again tonight")
        bundle = predictive.from_turn(object(), state, context_key="clear|mixed|evening|proceed")
        self.assertIn("next_slot", bundle.to_dict()["firm"])
        self.assertIn("next_domain", bundle.to_dict()["firm"])
        self.assertIn("evening", bundle.line())
        self.assertIn("training", bundle.line())
        self.assertIsNone(_NO_DIGIT.search(bundle.line()))

    def test_error_widens_then_a_steady_run_sharpens(self):
        state = self._state()
        state.action_model = predictive.empty_action_model()
        state.action_model["last_follow_p"] = 0.9
        for actual in (0.0, 0.0, 0.0):
            state.action_model["last_follow_p"] = 0.9
            predictive.score_follow(state, actual)
        wide = state.action_model["follow_scale"]
        self.assertGreater(wide, 1.2)
        for _ in range(6):
            state.action_model["last_follow_p"] = 0.2
            predictive.score_follow(state, 0.0)
        self.assertLess(state.action_model["follow_scale"], wide)

    def test_series_bias_moves_the_point_and_scale_can_withhold(self):
        steady = [60] * 8
        base = predictive.forecast_series("readiness", steady)
        memory = predictive.empty_action_model()
        memory["bias_frac"]["readiness"] = 0.08
        memory["series_seen"]["readiness"] = 8
        nudged = predictive.forecast_series("readiness", steady, memory=memory)
        self.assertGreater(nudged.point, base.point)
        mild = [50, 62, 48, 64, 52, 60, 47, 63]
        wild = predictive.empty_action_model()
        wild["scale"]["readiness"] = 2.8
        wild["series_seen"]["readiness"] = 8
        withheld = predictive.forecast_series("readiness", mild, memory=wild)
        self.assertFalse(withheld.firm)
        self.assertEqual(withheld.reason, "interval_too_wide")

    def test_damped_trend_stays_closer_to_a_recent_level_than_ols(self):
        from aria_core.biometrics import statistics as stats

        values = [40, 48, 56, 64, 70, 74, 76, 77, 77, 78, 78, 78]
        holt = predictive.forecast_series("readiness", values)
        ols = stats.forecast(values, horizon=1).projected[0]
        self.assertTrue(holt.firm)
        self.assertLess(abs(holt.point - 78), abs(ols - 78))

    def test_thin_action_model_keeps_a_firm_workout_posterior(self):
        state = self._state()
        state.n_workout = 5
        state.follow = {"complete": 9.0, "skip": 2.0}
        predictive.note_talk(state, ["training"])
        brief = contextual_learner.adapt("hey", _ctx(), state)
        self.assertIn("follow_through", brief.predictions["firm"])

    def test_same_length_window_still_updates_calibration(self):
        memory = predictive.empty_action_model()
        predictive.forecast_series("readiness", [60] * 8, memory=memory)
        held = memory["bias_frac"]["readiness"]
        predictive.forecast_series("readiness", [60] * 7 + [90], memory=memory)
        self.assertNotEqual(memory["bias_frac"]["readiness"], held)
        stable = memory["bias_frac"]["readiness"]
        predictive.forecast_series("readiness", [60] * 7 + [90], memory=memory)
        self.assertEqual(memory["bias_frac"]["readiness"], stable)

    def test_domain_chat_does_not_erode_the_session_slot(self):
        state = self._state()
        for _ in range(4):
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training",
                context="clear|mixed|evening|proceed",
            )
        before = state.action_model["slots"]["evening"]
        for _ in range(8):
            predictive.note_talk(state, ["nutrition"])
        self.assertEqual(state.action_model["slots"]["evening"], before)
        self.assertEqual(predictive.forecast_next_slot(state.action_model).mode, "evening")

    def test_hourless_action_is_readable_at_the_preferred_slot(self):
        state = self._state()
        state.last_bucket = "clear|mixed"
        state.last_stance = "proceed"
        for _ in range(4):
            contextual_learner.observe_workout(state, completed=False)
        self.assertFalse(any("|unknown|" in key for key in state.action_model["cells"]))
        key = f"clear|mixed|{state.preferred_slot()}|proceed"
        item = predictive.forecast_follow_model(state.action_model, key)
        self.assertEqual(item.mode, "skip")

    def test_new_context_cell_is_not_pruned(self):
        state = self._state()
        keys = [
            f"{cal}|{body}|{slot}|{stance}"
            for cal in ("clear", "evening_busy", "headline")
            for body in ("depleted", "mixed", "recovered")
            for slot in ("morning", "midday", "evening")
            for stance in ("protect", "proceed", "fuel", "clarify")
        ]
        for key in keys[:24]:
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training", context=key,
            )
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training", context=key,
            )
        fresh = keys[24]
        predictive.observe_action(
            state, completed=True, slot="morning", domain="training", context=fresh,
        )
        self.assertIn(fresh, state.action_model["cells"])
        self.assertLessEqual(len(state.action_model["cells"]), 24)

    def test_sleep_nudge_does_not_rewrite_workout_follow_through(self):
        state = self._state()
        state.action_model = predictive.empty_action_model()
        state.action_model["last_follow_p"] = 0.8
        for _ in range(4):
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training",
                context="clear|mixed|evening|proceed",
            )
        before = predictive.forecast_follow_model(
            state.action_model, "clear|mixed|evening|proceed",
        ).mode
        state.action_model["last_follow_p"] = 0.8
        contextual_learner.observe_sleep_nudge(state, followed=False)
        self.assertEqual(state.action_model["last_follow_p"], 0.8)
        self.assertEqual(
            predictive.forecast_follow_model(
                state.action_model, "clear|mixed|evening|proceed",
            ).mode,
            before,
        )

    def test_slotless_action_does_not_erase_the_session_slot(self):
        state = self._state()
        for _ in range(4):
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training",
                context="clear|mixed|evening|proceed",
            )
        before = state.action_model["slots"]["evening"]
        predictive.observe_action(
            state, completed=False, slot=None, domain="training",
            context="clear|mixed|evening|proceed",
        )
        self.assertEqual(state.action_model["slots"]["evening"], before)

    def test_adapt_does_not_change_on_repeat(self):
        state = self._state()
        for _ in range(4):
            predictive.observe_action(
                state, completed=True, slot="evening", domain="training",
                context="clear|mixed|evening|proceed",
            )
        ctx = _ctx()
        ctx.readiness_history = [50, 55, 60, 62, 64, 66, 68, 70]
        first = contextual_learner.adapt("hey", ctx, state)
        saved = predictive.sanitize_action_model(state.action_model)
        second = contextual_learner.adapt("hey", ctx, state)
        self.assertEqual(first.predictions, second.predictions)
        self.assertEqual(predictive.sanitize_action_model(state.action_model), saved)

    def test_health_series_never_land_on_the_persona(self):
        state = self._state()
        for _ in range(4):
            predictive.observe_action(
                state, completed=True, slot="morning", domain="training",
                context="clear|mixed|morning|proceed",
            )
        state.action_model["readiness_history"] = [40, 50, 60, 70]
        state.action_model["sleep_hours"] = [7.1, 6.4, 8.0]
        ctx = _ctx(sleep_minutes=400, recovery=55)
        ctx.sleep_hour_history = [7.1, 6.4, 8.0, 7.5]
        brief = contextual_learner.adapt("train tonight?", ctx, state)
        stripped = strip_health_from_persona(state, ctx)
        saved = stripped.as_dict()["action_model"]
        blob = str(saved)
        self.assertNotIn("readiness_history", saved)
        self.assertNotIn("sleep_hours", saved)
        self.assertNotIn("[40", blob)
        self.assertNotIn("7.1", blob)
        self.assertTrue(all(not isinstance(value, list) for value in saved.values()))
        self.assertIsNone(_NO_DIGIT.search(brief.predictions["line"]))
        self.assertNotIn("recovery", brief.predictions["line"].lower())


class CoachPackageTests(unittest.TestCase):
    def test_picture_tags_stay_on_the_home_vocab(self):
        from services import coach_context

        ctx = {
            "readiness": {"overall": 74, "hrv": 60, "restingHR": 55},
            "recentSleep": [
                {"date": f"2026-10-{8 - i:02d}", "score": 80 - i * 3, "totalHours": 7.5}
                for i in range(8)
            ],
            "recentWorkouts": [],
        }
        out = coach_context._attach_predictions(ctx)
        for tag in out["pictureAriaTags"]:
            self.assertTrue(
                tag.startswith(("forecast:", "working:", "tomorrow_budget:")),
                tag,
            )
        self.assertTrue(
            all(not tag.startswith("predictive:") for tag in out["pictureAriaTags"])
        )
        self.assertIn("sleep_score", out["predictiveModel"]["firm"])
        self.assertIn("sleep_hours", out["predictiveModel"]["firm"])
        block = coach_context.context_to_prompt_block(out)
        self.assertIn("predictiveModel", block)
        self.assertIn("pictureAriaTags", block)
        self.assertIsNone(_BANNED.search(out["predictiveModel"]["line"]))


def _ctx(**kwargs):
    lifestyle = SimpleNamespace(tags=list(kwargs.pop("tags", [])), recent_patterns=[], goals=[])
    sleep = SimpleNamespace(duration_minutes=kwargs.pop("sleep_minutes", None))
    readiness = SimpleNamespace(recovery_score=kwargs.pop("recovery", None))
    return SimpleNamespace(
        lifestyle=lifestyle,
        sleep=sleep,
        readiness=readiness,
        missing_fields=[],
        has_sleep=sleep.duration_minutes is not None,
        last_insights=[],
        constraints=[],
        current_goals=[],
    )


if __name__ == "__main__":
    unittest.main()
