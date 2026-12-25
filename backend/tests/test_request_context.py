""""Today" is the user's day, not the server's."""

from __future__ import annotations

import os
import unittest
from datetime import datetime, timezone
from unittest.mock import patch

import _bootstrap

_bootstrap.load()

import request_context  # noqa: E402
import seed_data  # noqa: E402
from handler import handler  # noqa: E402
from storage import dynamodb  # noqa: E402
from test_backend_handler import body, event  # noqa: E402

# 02:30 UTC on 30 Nov is still the evening of 29 Nov in US Central.
_INSTANT = datetime(2026, 11, 30, 2, 30, tzinfo=timezone.utc)


class _FrozenDatetime(datetime):
    @classmethod
    def now(cls, tz=None):
        return _INSTANT.astimezone(tz) if tz else _INSTANT.replace(tzinfo=None)


def _begin(headers=None, user_id=""):
    context = request_context.begin({"headers": headers or {}})
    if user_id:
        request_context.set_user(user_id)
    return context


class UserTodayTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        self._clock = patch.object(request_context, "datetime", _FrozenDatetime)
        self._clock.start()
        self.addCleanup(self._clock.stop)
        self.addCleanup(request_context.end)

    def test_zone_header_moves_the_day(self):
        _begin({"X-Forge-Timezone": "America/Chicago"})
        self.assertEqual(request_context.user_today().isoformat(), "2026-11-29")
        self.assertEqual(seed_data.today_iso(), "2026-11-29")

    def test_a_zone_ahead_of_utc(self):
        _begin({"x-forge-timezone": "Asia/Tokyo"})
        self.assertEqual(request_context.user_today().isoformat(), "2026-11-30")

    def test_offset_header_is_the_fallback(self):
        context = _begin({"X-Forge-UTC-Offset-Minutes": "-360"})
        self.assertEqual(request_context.user_today().isoformat(), "2026-11-29")
        self.assertEqual(context.zone_source, "header_offset")

    def test_unknown_zone_falls_back_to_the_offset(self):
        context = _begin({"X-Forge-Timezone": "Mars/Olympus", "X-Forge-UTC-Offset-Minutes": "-360"})
        self.assertEqual(request_context.user_today().isoformat(), "2026-11-29")
        self.assertEqual(context.zone_source, "header_offset")

    def test_hostile_header_values_are_ignored(self):
        for headers in (
            {"X-Forge-Timezone": "../../etc/passwd"},
            {"X-Forge-Timezone": "America/Chicago\nX-Evil: 1"},
            {"X-Forge-UTC-Offset-Minutes": "99999"},
            {"X-Forge-UTC-Offset-Minutes": "six"},
        ):
            context = _begin(headers)
            self.assertIsNone(request_context.user_zone(), headers)
            self.assertEqual(context.zone_source, "server")

    def test_profile_zone_is_used_when_no_header_is_sent(self):
        dynamodb.put_item({"pk": "USER#u1", "sk": "PROFILE", "timezone": "America/Chicago"})
        context = _begin(user_id="u1")
        self.assertEqual(request_context.user_today().isoformat(), "2026-11-29")
        self.assertEqual(context.zone_source, "profile")

    def test_profile_is_read_at_most_once_per_request(self):
        _begin(user_id="u-without-zone")
        with patch.object(dynamodb, "get_item", wraps=dynamodb.get_item) as reads:
            for _ in range(5):
                request_context.user_today()
        self.assertEqual(reads.call_count, 1)

    def test_header_wins_over_profile(self):
        dynamodb.put_item({"pk": "USER#u1", "sk": "PROFILE", "timezone": "Asia/Tokyo"})
        _begin({"X-Forge-Timezone": "America/Chicago"}, user_id="u1")
        self.assertEqual(request_context.user_today().isoformat(), "2026-11-29")

    def test_outside_a_request_the_server_date_is_used(self):
        request_context.end()
        self.assertIsNone(request_context.user_zone())
        self.assertEqual(seed_data.today_iso(), request_context.user_today().isoformat())


class TimezoneThroughTheHandlerTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        self._clock = patch.object(request_context, "datetime", _FrozenDatetime)
        self._clock.start()
        self.addCleanup(self._clock.stop)

    def _plan_for(self, headers):
        """The plan GET /workouts/today finds, with one stored for each candidate day."""
        for day in ("2026-11-29", "2026-11-30"):
            dynamodb.put_item({"pk": "USER#tz-user", "sk": f"PLAN#{day}", "name": f"plan-{day}"})
        ev = event("GET", "/workouts/today", user_id="tz-user")
        ev["headers"] = headers
        return body(handler(ev, None))["workout"]["name"]

    def test_evening_in_chicago_gets_todays_plan_not_tomorrows(self):
        self.assertEqual(self._plan_for({"x-forge-timezone": "America/Chicago"}), "plan-2026-11-29")

    def test_morning_in_tokyo_gets_the_next_day(self):
        self.assertEqual(self._plan_for({"x-forge-timezone": "Asia/Tokyo"}), "plan-2026-11-30")

    def test_context_does_not_leak_into_the_next_request(self):
        self._plan_for({"x-forge-timezone": "America/Chicago"})
        self.assertIsNone(request_context.current())

    def test_profile_timezone_must_be_a_real_zone(self):
        bad = handler(event("PUT", "/me/profile", {"profile": {"timezone": "Not/AZone"}}, user_id="tz-user"), None)
        self.assertEqual(bad["statusCode"], 400)
        good = handler(
            event("PUT", "/me/profile", {"profile": {"timezone": "America/Chicago"}}, user_id="tz-user"), None
        )
        self.assertEqual(good["statusCode"], 200)
        self.assertEqual(body(good)["profile"]["timezone"], "America/Chicago")


if __name__ == "__main__":
    unittest.main()
