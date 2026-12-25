"""Offline mode: the pack Python plans, the rules the phone follows, the recap."""

from __future__ import annotations

import json
import os
import unittest
from datetime import date, timedelta
from pathlib import Path
from unittest.mock import patch

import _bootstrap

_bootstrap.load()

from aria_core import offline_pack  # noqa: E402
from handler import handler  # noqa: E402
from services.aria_context import CoachContextEngine  # noqa: E402
from storage import dynamodb as dynamodb_store  # noqa: E402
from test_backend_handler import body, event  # noqa: E402

CASES = Path(__file__).resolve().parents[2] / "shared" / "offline-pack-cases.json"
TODAY = date(2027, 1, 2)


def _iso(day: date) -> str:
    return day.isoformat()


class SharedCasesTests(unittest.TestCase):
    """The same rows the Swift evaluator asserts. Change both or neither."""

    def test_every_shared_case(self):
        data = json.loads(CASES.read_text(encoding="utf-8"))
        self.assertGreaterEqual(len(data["cases"]), 9)
        for case in data["cases"]:
            with self.subTest(case["name"]):
                day = data["days"][case["day"]]
                self.assertEqual(offline_pack.pick_rule(day, case["readings"])["id"], case["expect"])

    def test_built_days_use_only_the_shared_vocabulary(self):
        window = offline_pack.OfflineWindow(date(2027, 1, 7), date(2027, 1, 13))
        pack = offline_pack.build_pack(window, generated_at="t")
        for day in pack["days"]:
            self.assertIsNone(day["rules"][-1]["when"], "last rule must always match")
            for rule in day["rules"]:
                self.assertIn(rule["id"], offline_pack.RULE_IDS)
                if rule["when"] is not None:
                    self.assertIn(rule["when"]["metric"], {"sleepHours", "readinessScore"})
                    self.assertEqual(rule["when"]["op"], "lt")

    def test_a_day_without_a_catch_all_is_refused(self):
        with self.assertRaises(ValueError):
            offline_pack.pick_rule({"rules": []}, {})


class WindowTests(unittest.TestCase):
    def parse(self, **body):
        return offline_pack.parse_window(body, today=TODAY)

    def test_valid_window(self):
        window = self.parse(start="2027-01-07", end="2027-01-10", reason="  camping\nat Yosemite ")
        self.assertEqual(window.days, 4)
        self.assertEqual(window.reason, "camping at Yosemite")

    def test_refusals(self):
        bad = [
            {"start": "2027-01-10", "end": "2027-01-07"},
            {"start": "2026-12-20", "end": "2026-12-25"},
            {"start": "2027-01-07", "end": "2027-01-30"},
            {"start": _iso(TODAY + timedelta(days=61)), "end": _iso(TODAY + timedelta(days=62))},
            {"start": "Jan 7", "end": "2027-01-10"},
            {"end": "2027-01-10"},
        ]
        for case in bad:
            with self.subTest(case), self.assertRaises(offline_pack.OfflineWindowError):
                self.parse(**case)

    def test_a_window_already_running_is_fine(self):
        window = self.parse(start="2026-12-30", end="2027-01-03")
        self.assertEqual(window.days, 5)

    def test_long_reason_is_cut(self):
        window = self.parse(start="2027-01-07", end="2027-01-07", reason="x" * 500)
        self.assertEqual(len(window.reason), offline_pack.MAX_REASON_CHARS)


class PackTests(unittest.TestCase):
    def test_one_day_per_date_in_order(self):
        window = offline_pack.OfflineWindow(date(2027, 1, 7), date(2027, 1, 10), "camping")
        pack = offline_pack.build_pack(window, generated_at="t")
        self.assertEqual([d["date"] for d in pack["days"]],
                         ["2027-01-07", "2027-01-08", "2027-01-09", "2027-01-10"])
        self.assertEqual(pack["safety"], "on-device")
        self.assertEqual(pack["window"]["days"], 4)

    def test_weekday_follows_the_split(self):
        # 2027-01-10 is a Sunday; the default week rests on Sunday.
        window = offline_pack.OfflineWindow(date(2027, 1, 10), date(2027, 1, 10))
        day = offline_pack.build_pack(window, generated_at="t")["days"][0]
        self.assertEqual(day["weekday"], 0)
        self.assertTrue(day["isRest"])
        self.assertEqual([r["id"] for r in day["rules"]], ["planned"])

    def test_custom_split_changes_the_session(self):
        window = offline_pack.OfflineWindow(date(2027, 1, 10), date(2027, 1, 10))
        split = [{"weekday": 0, "primary": "legs", "exerciseCount": 5}]
        day = offline_pack.build_pack(window, weekly_split=split, generated_at="t")["days"][0]
        self.assertFalse(day["isRest"])
        self.assertEqual([r["id"] for r in day["rules"]], ["short_sleep", "low_readiness", "planned"])

    def test_recap_carries_rule_ids_not_numbers(self):
        window = offline_pack.OfflineWindow(date(2027, 1, 7), date(2027, 1, 10), "camping")
        line = offline_pack.recap_line(window, ["planned", "short_sleep", "planned", "planned"], 3)
        self.assertIn("Back from camping", line)
        self.assertIn("3 day(s) as planned", line)
        self.assertIn("1 short-sleep easy day(s)", line)
        self.assertIn("3 chat(s)", line)


class OfflineRouteTests(unittest.TestCase):
    def setUp(self):
        dynamodb_store.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ.pop("FORGE_TEST_USER_ID", None)
        patcher = patch("request_context.user_today", return_value=TODAY)
        patcher.start()
        self.addCleanup(patcher.stop)

    def post(self, path, payload, user="offline-user"):
        return handler(event("POST", path, payload, user_id=user), None)

    def memories(self, user="offline-user"):
        return CoachContextEngine().short_term_memories(user, include_expired=True)

    def test_pack_plans_the_window_and_remembers_the_reason(self):
        response = self.post("/ai/offline-pack", {
            "start": "2027-01-07", "end": "2027-01-10", "reason": "camping at Yosemite",
        })
        self.assertEqual(response["statusCode"], 200, response["body"])
        payload = body(response)
        self.assertEqual(len(payload["days"]), 4)
        self.assertTrue(payload["remembered"])
        texts = [m.text for m in self.memories()]
        self.assertIn("Offline 2027-01-07 to 2027-01-10: camping at Yosemite.", texts)

    def test_pack_respects_remember_me_off(self):
        with patch("services.editable_memory.auto_ingest_allowed", return_value=False):
            response = self.post("/ai/offline-pack", {"start": "2027-01-07", "end": "2027-01-08"})
        self.assertEqual(response["statusCode"], 200)
        self.assertFalse(body(response)["remembered"])
        self.assertEqual(self.memories(), [])

    def test_bad_window_is_a_400(self):
        response = self.post("/ai/offline-pack", {"start": "2027-01-10", "end": "2027-01-07"})
        self.assertEqual(response["statusCode"], 400)
        self.assertEqual(body(response)["code"], "validation_error")

    def test_kill_switch_pauses_the_pack(self):
        with patch("handler.is_aria_paused", return_value=True):
            response = self.post("/ai/offline-pack", {"start": "2027-01-07", "end": "2027-01-08"})
        self.assertEqual(response["statusCode"], 503)

    def test_recap_after_the_trip(self):
        response = self.post("/ai/offline-recap", {
            "start": "2026-12-28", "end": "2026-12-31", "reason": "camping",
            "followed": ["planned", "short_sleep", "nonsense", "planned"], "localTurns": 5,
        })
        self.assertEqual(response["statusCode"], 200, response["body"])
        recap = body(response)["recap"]
        self.assertIn("2 day(s) as planned", recap)
        self.assertIn("1 short-sleep easy day(s)", recap)
        self.assertNotIn("nonsense", recap)
        self.assertTrue(any(m.text == recap for m in self.memories()))

    def test_recap_needs_followed(self):
        response = self.post("/ai/offline-recap", {"start": "2026-12-28", "end": "2026-12-31"})
        self.assertEqual(response["statusCode"], 400)


if __name__ == "__main__":
    unittest.main()
