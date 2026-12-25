"""A client object can never choose whose row is written, or when it expires.

Both write routes used to build their item as ``{**server_key, **client_object}``,
so a ``pk``/``sk`` inside the client's object replaced the key and any signed-in
user could overwrite any row in the table. These tests are the regression for
that, plus the validation that now sits in front of every stored client object.
"""

from __future__ import annotations

import os
import re
import unittest
from unittest.mock import patch
from pathlib import Path

import _bootstrap

_bootstrap.load()

from _dynamo import DynamoBackedMixin  # noqa: E402
from handler import handler  # noqa: E402
from storage import dynamodb, keys  # noqa: E402
from test_backend_handler import body, event  # noqa: E402

LAMBDA_DIR = Path(__file__).resolve().parents[1] / "infra" / "lambda"


class _Base(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ.pop("FORGE_TEST_USER_ID", None)

    def call(self, method, path, payload=None, *, user_id, query=None):
        response = handler(event(method, path, payload, query, user_id=user_id), None)
        return response["statusCode"], body(response)


class CrossUserWriteTests(_Base):
    def _seed_victim(self):
        status, _ = self.call("PUT", "/me/profile", {"profile": {"name": "Victim"}}, user_id="victim")
        self.assertEqual(status, 200)

    def test_workout_log_cannot_overwrite_another_users_profile(self):
        self._seed_victim()
        status, payload = self.call(
            "POST",
            "/workouts/logs",
            {
                "workout": {
                    "startedAt": "2026-11-29T10:00:00Z",
                    "pk": "USER#victim",
                    "sk": "PROFILE",
                    "name": "pwned",
                    "duration": 5,
                }
            },
            user_id="attacker",
        )
        self.assertEqual(status, 200)
        self.assertNotIn("pk", payload["workout"])
        self.assertNotIn("sk", payload["workout"])

        _, victim = self.call("GET", "/me", user_id="victim")
        self.assertEqual(victim["profile"]["name"], "Victim")
        # The log landed where the token says it belongs.
        stored = dynamodb.get_item("USER#attacker", "WORKOUT#2026-11-29T10:00:00Z")
        self.assertEqual(stored["name"], "pwned")

    def test_sleep_session_cannot_overwrite_another_users_profile(self):
        self._seed_victim()
        status, _ = self.call(
            "POST",
            "/sleep/sessions",
            {
                "session": {
                    "date": "2026-11-29",
                    "source": "manual",
                    "pk": "USER#victim",
                    "sk": "PROFILE",
                    "score": 1,
                }
            },
            user_id="attacker",
        )
        self.assertEqual(status, 200)
        _, victim = self.call("GET", "/me", user_id="victim")
        self.assertEqual(victim["profile"]["name"], "Victim")
        self.assertIsNotNone(dynamodb.get_item("USER#attacker", "SLEEP#2026-11-29#manual"))

    def test_client_cannot_set_an_expiry_on_a_row(self):
        self.call(
            "POST",
            "/workouts/logs",
            {"workout": {"startedAt": "2026-11-29T10:00:00Z", "ttl": 1}},
            user_id="u1",
        )
        self.call("PUT", "/me/profile", {"profile": {"name": "A", "ttl": 1, "pk": "x", "sk": "y"}}, user_id="u1")
        self.assertNotIn("ttl", dynamodb.get_item("USER#u1", "WORKOUT#2026-11-29T10:00:00Z"))
        profile = dynamodb.get_item("USER#u1", "PROFILE")
        self.assertNotIn("ttl", profile)
        self.assertEqual(profile["pk"], "USER#u1")
        self.assertEqual(profile["sk"], "PROFILE")

    def test_owned_item_applies_the_key_last(self):
        item = keys.owned_item(
            {"pk": "USER#me", "sk": "X"},
            {"pk": "USER#you", "sk": "PROFILE", "ttl": 5, "value": 1},
        )
        self.assertEqual(item, {"pk": "USER#me", "sk": "X", "value": 1})
        self.assertEqual(keys.owned_item({"pk": "a", "sk": "b"}, {}, ttl=9)["ttl"], 9)


class CrossUserWriteOnDynamoTests(DynamoBackedMixin, CrossUserWriteTests):
    """The same attack against the DynamoDB path, which runs the same line."""


class WriteValidationTests(_Base):
    def test_unknown_workout_fields_are_dropped_not_stored(self):
        status, payload = self.call(
            "POST",
            "/workouts/logs",
            {"workout": {"startedAt": "2026-11-29T10:00:00Z", "name": "Push", "isAdmin": True, "blob": "x" * 50}},
            user_id="u1",
        )
        self.assertEqual(status, 200)
        self.assertEqual(payload["workout"], {"startedAt": "2026-11-29T10:00:00Z", "name": "Push"})

    def test_one_instant_has_one_sort_key(self):
        for stamp in ("2026-11-29T18:00:00+00:00", "2026-11-29T13:00:00-05:00", "2026-11-29T18:00:00Z"):
            status, _ = self.call("POST", "/workouts/logs", {"workout": {"startedAt": stamp}}, user_id="u1")
            self.assertEqual(status, 200, stamp)
        rows = dynamodb.query_prefix("USER#u1", "WORKOUT#")
        self.assertEqual([r["sk"] for r in rows], ["WORKOUT#2026-11-29T18:00:00Z"])

    def test_free_text_cannot_become_a_sort_key(self):
        for bad in ("yesterday", "2026-13-45", "#PROFILE", "2026-11-29T10:00:00Z#x", "x" * 60):
            status, payload = self.call("POST", "/workouts/logs", {"workout": {"startedAt": bad}}, user_id="u1")
            self.assertEqual(status, 400, bad)
            self.assertEqual(payload["code"], "validation_error")
        self.assertEqual(dynamodb.query_prefix("USER#u1", "WORKOUT#"), [])

    def test_sleep_date_and_source_are_checked(self):
        cases = [
            {"date": "last night", "source": "oura"},
            {"date": "2026-02-30", "source": "oura"},
            {"date": "2026-11-29", "source": "PROFILE#x"},
            {"date": "2026-11-29#manual", "source": "oura"},
        ]
        for session in cases:
            status, _ = self.call("POST", "/sleep/sessions", {"session": session}, user_id="u1")
            self.assertEqual(status, 400, session)
        self.assertEqual(dynamodb.query_prefix("USER#u1", "SLEEP#"), [])

    def test_out_of_range_and_wrong_type_values_are_rejected(self):
        bad_sessions = [
            {"date": "2026-11-29", "score": 101},
            {"date": "2026-11-29", "totalHours": -1},
            {"date": "2026-11-29", "score": True},
            {"date": "2026-11-29", "sources": "oura"},
        ]
        for session in bad_sessions:
            status, _ = self.call("POST", "/sleep/sessions", {"session": session}, user_id="u1")
            self.assertEqual(status, 400, session)
        status, _ = self.call(
            "POST",
            "/workouts/logs",
            {"workout": {"startedAt": "2026-11-29T10:00:00Z", "exercises": [{"name": "Squat", "weight": "heavy"}]}},
            user_id="u1",
        )
        self.assertEqual(status, 400)

    def test_exercises_keep_contract_fields_only(self):
        status, payload = self.call(
            "POST",
            "/workouts/logs",
            {
                "workout": {
                    "startedAt": "2026-11-29T10:00:00Z",
                    "exercises": [{"name": "Squat", "sets": 3, "reps": "8-10", "weight": 100.5, "pk": "x"}],
                }
            },
            user_id="u1",
        )
        self.assertEqual(status, 200)
        self.assertEqual(
            payload["workout"]["exercises"],
            [{"name": "Squat", "sets": 3, "reps": "8-10", "weight": 100.5}],
        )

    def test_oversized_objects_are_refused(self):
        status, payload = self.call(
            "POST",
            "/workouts/logs",
            {
                "workout": {
                    "startedAt": "2026-11-29T10:00:00Z",
                    "exercises": [{"name": "n" * 120, "notes": "x" * 500} for _ in range(100)],
                }
            },
            user_id="u1",
        )
        self.assertEqual(status, 413)
        self.assertEqual(payload["code"], "item_too_large")

        status, _ = self.call("PUT", "/me/profile", {"profile": {"bio": "x" * 20_000}}, user_id="u1")
        self.assertEqual(status, 413)

    def test_profile_patch_rejects_unaddressable_field_names(self):
        for name in ("a.b", "#x", "", "with space", "x" * 80):
            status, _ = self.call("PUT", "/me/profile", {"profile": {name: 1}}, user_id="u1")
            self.assertEqual(status, 400, name)
        status, _ = self.call(
            "PUT", "/me/profile", {"profile": {f"f{i}": i for i in range(65)}}, user_id="u1"
        )
        self.assertEqual(status, 400)


class NoClientKeyedItemsTests(unittest.TestCase):
    """A static guard so the pattern cannot come back in a new route."""

    def test_no_item_is_built_with_the_key_before_a_spread(self):
        offenders = []
        pattern = re.compile(r"\{\s*\*\*\s*(?:keys\.\w+\([^{}]*\)|key)\s*,\s*\*\*")
        for path in LAMBDA_DIR.rglob("*.py"):
            lines = path.read_text(encoding="utf-8").splitlines()
            for number, line in enumerate(lines, start=1):
                # Comments and docstrings that describe the old pattern are fine.
                if line.lstrip().startswith("#") or "``" in line:
                    continue
                if pattern.search(line):
                    offenders.append(f"{path.relative_to(LAMBDA_DIR)}:{number}")
        self.assertEqual(
            offenders,
            [],
            "Build stored items with keys.owned_item(key, payload): a spread after the key "
            "lets the payload replace pk/sk.",
        )


if __name__ == "__main__":
    unittest.main()
