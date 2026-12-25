"""Body-region libraries + next-session suggestion."""

from __future__ import annotations

import unittest

import _bootstrap

_bootstrap.load()

from aria_core import body_library as B  # noqa: E402
from aria_core import aria_engine  # noqa: E402


class LibraryTests(unittest.TestCase):
    def test_every_region_has_a_library(self):
        for region in B.REGIONS:
            rows = B.library(region, experience="beginner", limit=8)
            self.assertGreaterEqual(len(rows), 3, region)
            self.assertTrue(all(isinstance(m.name, str) and m.name for m in rows))

    def test_beginner_library_skips_advanced_moves(self):
        names = [m.name for m in B.library("core", experience="beginner", limit=8)]
        self.assertNotIn("Ab Wheel Rollout", names)

    def test_infer_region_from_name_and_type(self):
        self.assertEqual(B.infer_region("Tuesday Leg Day"), "legs")
        self.assertEqual(B.infer_region("Bench + overhead"), "push")
        self.assertEqual(B.infer_region("easy run", "cardio"), "conditioning")
        self.assertEqual(B.infer_region("full-body circuit"), "conditioning")
        self.assertIsNone(B.infer_region("how did I sleep"))


class SuggestionTests(unittest.TestCase):
    def test_tuesday_legs_wednesday_is_chest_and_abs(self):
        s = B.suggest_session(
            last_region="legs",
            last_label="leg day",
            hours_since=20,
            weekday=2,  # Wednesday
            experience="intermediate",
            readiness=72,
        )
        self.assertIn("push", s.combo)
        self.assertIn("core", s.combo)
        self.assertEqual(s.avoided, "legs")
        names = [m.name.lower() for m in s.exercises]
        self.assertTrue(any("bench" in n or "push-up" in n or "press" in n for n in names))
        self.assertTrue(any("plank" in n or "crunch" in n or "raise" in n for n in names))
        self.assertNotIn("Back Squat", [m.name for m in s.exercises])
        spoken = s.spoken()
        self.assertNotRegex(spoken, r"\d")
        self.assertIn("leg", spoken.lower())

    def test_same_region_ask_is_redirected_while_fresh(self):
        s = B.suggest_session(
            last_region="legs",
            last_label="squats",
            hours_since=12,
            asked_region="legs",
            experience="intermediate",
            readiness=80,
        )
        self.assertEqual(s.avoided, "legs")
        self.assertNotEqual(s.region, "legs")

    def test_asked_chest_is_honored_when_fresh_is_legs(self):
        s = B.suggest_session(
            last_region="legs",
            hours_since=20,
            asked_region="push",
            experience="intermediate",
        )
        self.assertEqual(s.region, "push")
        self.assertTrue(s.exercises)

    def test_beginner_prefers_full_body_after_a_gap(self):
        s = B.suggest_session(
            last_region=None,
            hours_since=80,
            experience="beginner",
            readiness=70,
        )
        self.assertEqual(s.region, "full_body")
        regions = {m.muscles[0] for m in s.exercises}
        self.assertGreaterEqual(len(regions), 2)

    def test_low_readiness_keeps_it_to_easy_core(self):
        s = B.suggest_session(
            last_region="push",
            hours_since=30,
            readiness=40,
            experience="advanced",
        )
        self.assertEqual(s.region, "core")
        self.assertIn("care", s.reason.lower())

    def test_maybe_suggest_ignores_sleep_questions(self):
        self.assertIsNone(B.maybe_suggest("How did I sleep last night?"))

    def test_maybe_suggest_uses_last_workout_name(self):
        s = B.maybe_suggest(
            "What should I train today?",
            last_workout_name="Lower Body Strength",
            last_workout_type="strength",
            hours_since=22,
            experience="intermediate",
            readiness=74,
        )
        self.assertIsNotNone(s)
        self.assertEqual(s.avoided, "legs")
        self.assertIn("push", s.combo)


class WeeklySplitTests(unittest.TestCase):
    def test_default_week_is_tuesday_legs_wednesday_chest_abs(self):
        week = B.default_week()
        self.assertEqual(len(week), 7)
        self.assertEqual(week[0].primary, "rest")
        self.assertEqual(week[0].exercise_count, 0)
        self.assertEqual(week[2].primary, "legs")
        self.assertEqual(week[2].exercise_count, 6)
        self.assertEqual(week[3].primary, "push")
        self.assertEqual(week[3].extra, "core")

    def test_wednesday_without_history_opens_chest_and_abs(self):
        s = B.suggest_session(
            last_region=None,
            sun0_weekday=3,
            experience="intermediate",
            readiness=72,
        )
        self.assertIn("push", s.combo)
        self.assertIn("core", s.combo)
        self.assertEqual(s.weekday, 3)
        self.assertEqual(len(s.exercises), 6)
        spoken = s.spoken()
        self.assertNotRegex(spoken, r"\d")
        self.assertIn("wednesday", spoken.lower())

    def test_tuesday_without_history_opens_legs(self):
        s = B.suggest_session(
            last_region=None,
            sun0_weekday=2,
            experience="intermediate",
            readiness=70,
        )
        self.assertEqual(s.region, "legs")
        self.assertEqual(s.weekday, 2)
        self.assertEqual(len(s.exercises), 6)
        self.assertTrue(any("squat" in m.name.lower() or "lunge" in m.name.lower() for m in s.exercises))

    def test_fixed_week_honors_today_even_after_legs(self):
        s = B.suggest_session(
            last_region="legs",
            hours_since=20,
            sun0_weekday=4,  # Thursday = pull
            planning_mode="fixed",
            experience="intermediate",
            readiness=74,
        )
        self.assertEqual(s.region, "pull")
        self.assertEqual(s.weekday, 4)
        self.assertEqual(s.planning_mode, "fixed")

    def test_pick_tuesday_replays_legs_on_a_wednesday(self):
        s = B.suggest_session(
            last_region="legs",
            hours_since=20,
            sun0_weekday=3,
            pick_weekday=2,
            experience="intermediate",
            readiness=74,
        )
        self.assertEqual(s.region, "legs")
        self.assertEqual(s.weekday, 2)
        self.assertIn("fresh", s.reason.lower())

    def test_replay_prior_opens_yesterdays_slot(self):
        s = B.suggest_session(
            sun0_weekday=3,
            replay_prior=True,
            experience="intermediate",
            readiness=70,
        )
        self.assertEqual(s.region, "legs")
        self.assertEqual(s.weekday, 2)
        self.assertIn("back", s.reason.lower())

    def test_maybe_suggest_reads_do_tuesday(self):
        s = B.maybe_suggest(
            "Do Tuesday's session",
            sun0_weekday=3,
            experience="intermediate",
            readiness=70,
        )
        self.assertIsNotNone(s)
        self.assertEqual(s.region, "legs")
        self.assertEqual(s.weekday, 2)

    def test_custom_split_overrides_default_wednesday(self):
        custom = [
            {"weekday": 3, "primary": "pull", "extra": None, "exerciseCount": 4},
        ]
        s = B.suggest_session(
            sun0_weekday=3,
            planning_mode="fixed",
            weekly_split=custom,
            experience="advanced",
            readiness=80,
        )
        self.assertEqual(s.region, "pull")
        self.assertEqual(len(s.exercises), 4)


class EngineWiringTests(unittest.TestCase):
    def test_recommendation_carries_a_body_session(self):
        ctx = aria_engine.ARIAContext.from_payload({
            "user_id": "u",
            "context": {
                "training": {
                    "lastWorkoutType": "strength",
                    "lastWorkoutName": "Tuesday Leg Day",
                    "hoursSinceLastWorkout": 20,
                },
                "profile": {"experienceLevel": "intermediate"},
                "readiness": {"recoveryScore": 72},
                "sleep": {"durationMinutes": 450, "nightsAvailable": 7},
            },
        })
        r = aria_engine.generate_response("What should I train today?", ctx)
        self.assertEqual(r["response_type"], "recommendation")
        session = r.get("session")
        self.assertIsInstance(session, dict)
        self.assertTrue(session["exercises"])
        self.assertNotEqual(session.get("avoided"), None)

    def test_sleep_question_does_not_grow_a_session(self):
        ctx = aria_engine.ARIAContext.from_payload({"user_id": "u"})
        r = aria_engine.generate_response("How did I sleep last night?", ctx)
        self.assertNotIn("session", r)

    def test_do_tuesday_uses_the_week_slot(self):
        ctx = aria_engine.ARIAContext.from_payload({
            "user_id": "u",
            "timestamp": "2026-09-09T15:00:00Z",
            "context": {
                "training": {
                    "schedulePlanningMode": "fixed",
                    "sun0Weekday": 3,
                },
                "profile": {"experienceLevel": "intermediate"},
                "readiness": {"recoveryScore": 72},
            },
        })
        r = aria_engine.generate_response("What should I train today? Do Tuesday's session", ctx)
        session = r.get("session")
        self.assertIsInstance(session, dict)
        self.assertEqual(session.get("region"), "legs")
        self.assertEqual(session.get("weekday"), 2)
        self.assertEqual(session.get("exerciseCount"), 6)


if __name__ == "__main__":
    unittest.main()
