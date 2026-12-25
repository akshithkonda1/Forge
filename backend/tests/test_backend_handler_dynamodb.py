"""The handler's route tests, run again on a mocked DynamoDB table.

Every class here is an existing test class from ``test_backend_handler`` with
the storage swapped from the in-memory dict to DynamoDB. Nothing about the
assertions changes; what changes is that floats have to survive a write and
Decimals have to survive a read.

The base module is imported by name (``base.X``) on purpose: importing the
classes themselves would make unittest collect and run each of them twice.
"""

from __future__ import annotations

import json
import os
import unittest
from unittest.mock import patch
from decimal import Decimal

import _bootstrap

_bootstrap.load()

import test_backend_handler as base  # noqa: E402
from _dynamo import DynamoBackedMixin  # noqa: E402
from handler import handler  # noqa: E402
from storage import dynamodb  # noqa: E402

event = base.event
body = base.body


class BackendHandlerOnDynamoTests(DynamoBackedMixin, base.BackendHandlerTests):
    pass


class IngestionRoutesOnDynamoTests(DynamoBackedMixin, base.IngestionRouteTests):
    pass


class IntegrationSyncOnDynamoTests(DynamoBackedMixin, base.IntegrationSyncTests):
    pass


class CoachRoutesOnDynamoTests(DynamoBackedMixin, base.CoachRouteTests):
    pass


class AuthAndAISecurityOnDynamoTests(DynamoBackedMixin, base.AuthAndAISecurityTests):
    pass


class NumbersOnDynamoTests(DynamoBackedMixin, unittest.TestCase):
    """The exact requests that returned 500 before numbers were converted."""

    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        super().setUp()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ.pop("FORGE_TEST_USER_ID", None)

    def _call(self, method, path, payload=None, query=None, user_id="numbers-user"):
        response = handler(event(method, path, payload, query, user_id=user_id), None)
        return response["statusCode"], body(response)

    def test_float_workout_duration_round_trips(self):
        status, _ = self._call(
            "POST",
            "/workouts/logs",
            {"workout": {"id": "w1", "startedAt": "2026-11-29T10:00:00Z", "duration": 45.5}},
        )
        self.assertEqual(status, 200)
        status, payload = self._call("GET", "/workouts/history")
        self.assertEqual(status, 200)
        self.assertEqual(payload["workouts"][0]["duration"], 45.5)

    def test_integer_values_come_back_as_integers_not_decimals(self):
        self._call(
            "POST",
            "/sleep/sessions",
            {"session": {"date": "2026-11-29", "source": "oura", "score": 82, "totalHours": 7.1}},
        )
        status, payload = self._call("GET", "/sleep")
        self.assertEqual(status, 200)
        night = payload["sleep"][0]
        self.assertEqual(night["score"], 82)
        self.assertIsInstance(night["score"], int)
        self.assertEqual(night["totalHours"], 7.1)

    def test_dashboard_and_profile_read_after_numeric_writes(self):
        self.assertEqual(self._call("PUT", "/me/profile", {"profile": {"age": 30, "weeklyHoursGoal": 4.5}})[0], 200)
        self._call("POST", "/sleep/sessions", {"session": {"date": "2026-11-29", "score": 77.5}})
        self._call(
            "POST",
            "/workouts/logs",
            {"workout": {"startedAt": "2026-11-29T10:00:00Z", "duration": 30, "volume": 1250.5}},
        )
        for path in ("/me", "/dashboard/today", "/progress/summary", "/workouts/history", "/sleep"):
            status, payload = self._call("GET", path)
            self.assertEqual(status, 200, path)
            json.dumps(payload)  # nothing un-serializable survived
        status, payload = self._call("GET", "/me")
        self.assertEqual(payload["profile"]["age"], 30)
        self.assertEqual(payload["profile"]["weeklyHoursGoal"], 4.5)

    def test_floats_are_stored_as_dynamo_numbers(self):
        self._call(
            "POST",
            "/workouts/logs",
            {"workout": {"startedAt": "2026-11-29T10:00:00Z", "duration": 45.5}},
        )
        raw = self.raw_item("USER#numbers-user", "WORKOUT#2026-11-29T10:00:00Z")
        self.assertEqual(raw["duration"], Decimal("45.5"))

    def test_nan_and_infinity_are_rejected_at_the_door(self):
        for literal in ("NaN", "Infinity", "-Infinity"):
            ev = event("POST", "/workouts/logs", user_id="numbers-user")
            ev["body"] = '{"workout": {"startedAt": "2026-11-29T10:00:00Z", "duration": %s}}' % literal
            response = handler(ev, None)
            self.assertEqual(response["statusCode"], 400, literal)

    def test_nested_floats_in_stored_context_survive(self):
        dynamodb.put_item(
            {
                "pk": "USER#numbers-user",
                "sk": "ARIA#CONTEXT",
                "payload": {"scores": [0.25, 1, 2.5], "nested": {"ratio": 0.1}},
            }
        )
        item = dynamodb.get_item("USER#numbers-user", "ARIA#CONTEXT")
        self.assertEqual(item["payload"], {"scores": [0.25, 1, 2.5], "nested": {"ratio": 0.1}})
        json.dumps(item)

    def test_update_item_returns_plain_numbers(self):
        updated = dynamodb.update_item("USER#numbers-user", "PROFILE", {"weeklyHoursGoal": 4.5}, add={"logins": 2})
        self.assertEqual(updated["weeklyHoursGoal"], 4.5)
        self.assertEqual(updated["logins"], 2)
        json.dumps(updated)


if __name__ == "__main__":
    unittest.main()
