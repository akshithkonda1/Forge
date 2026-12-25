"""Every response is traceable, and the request log says nothing private."""

from __future__ import annotations

import io
import json
import os
import unittest
from unittest.mock import patch
from contextlib import redirect_stdout

import _bootstrap

_bootstrap.load()

import telemetry  # noqa: E402
from handler import handler  # noqa: E402
from storage import dynamodb  # noqa: E402
from test_backend_handler import body, event  # noqa: E402


class _Context:
    aws_request_id = "req-abc-123"


class RequestIdTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"

    def test_every_kind_of_response_carries_the_request_id(self):
        cases = [
            event("GET", "/health"),
            event("GET", "/me", user_id="u1"),
            event("GET", "/nope", user_id="u1"),
            event("POST", "/workouts/logs", {}, user_id="u1"),
        ]
        for ev in cases:
            response = handler(ev, _Context())
            self.assertEqual(response["headers"]["x-request-id"], "req-abc-123")
            self.assertEqual(response["headers"]["content-type"], "application/json")

    def test_an_id_is_minted_when_lambda_supplies_none(self):
        first = handler(event("GET", "/health"), None)["headers"]["x-request-id"]
        second = handler(event("GET", "/health"), None)["headers"]["x-request-id"]
        self.assertEqual(len(first), 32)
        self.assertNotEqual(first, second)

    def test_a_500_tells_the_client_which_request_failed(self):
        from routes import profile as profile_routes

        original = profile_routes.handle_get_me
        profile_routes.handle_get_me = lambda _uid: 1 / 0
        try:
            with self.assertLogs("forge.handler", level="ERROR") as logs:
                response = handler(event("GET", "/me", user_id="u1"), _Context())
        finally:
            profile_routes.handle_get_me = original
        self.assertEqual(response["statusCode"], 500)
        self.assertEqual(body(response)["requestId"], "req-abc-123")
        self.assertTrue(any("req-abc-123" in line for line in logs.output))

    def test_handler_survives_a_non_dict_event(self):
        for junk in (None, [], "event"):
            response = handler(junk, None)
            self.assertIn(response["statusCode"], (401, 404))
            self.assertIn("x-request-id", response["headers"])


class RequestLogTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ["FORGE_REQUEST_LOG"] = "1"
        self.addCleanup(lambda: os.environ.pop("FORGE_REQUEST_LOG", None))

    def _logged(self, ev) -> dict:
        out = io.StringIO()
        with redirect_stdout(out):
            handler(ev, _Context())
        lines = [json.loads(line) for line in out.getvalue().splitlines() if line.startswith('{"_aws"')]
        records = [line for line in lines if line.get("event") == "request"]
        self.assertEqual(len(records), 1)
        return records[0]

    def test_one_line_per_request_with_the_route_template(self):
        record = self._logged(event("POST", "/integrations/oura/sync", {}, user_id="person-1"))
        self.assertEqual(record["route"], "POST /integrations/{provider}/sync")
        self.assertEqual(record["group"], "write")
        self.assertEqual(record["RouteClass"], "data")
        self.assertEqual(record["status"], 200)
        self.assertEqual(record["requestId"], "req-abc-123")
        self.assertGreaterEqual(record["LatencyMs"], 0)
        self.assertEqual(record["ServerErrors"], 0)

    def test_the_log_never_contains_the_user_id_or_the_body(self):
        out = io.StringIO()
        secret = "my-private-note-zebra"
        with redirect_stdout(out):
            handler(
                event("PUT", "/me/profile", {"profile": {"name": secret}}, user_id="person-private-1"),
                _Context(),
            )
        text = out.getvalue()
        self.assertNotIn("person-private-1", text)
        self.assertNotIn(secret, text)
        self.assertIn(telemetry.user_hash("person-private-1"), text)

    def test_unmatched_and_failed_requests_are_logged_too(self):
        record = self._logged(event("GET", "/nope", user_id="u1"))
        self.assertEqual((record["route"], record["status"]), ("unmatched", 404))

        from routes import profile as profile_routes

        original = profile_routes.handle_get_me
        profile_routes.handle_get_me = lambda _uid: 1 / 0
        try:
            with self.assertLogs("forge.handler", level="ERROR"):
                record = self._logged(event("GET", "/me", user_id="u1"))
        finally:
            profile_routes.handle_get_me = original
        self.assertEqual((record["status"], record["ServerErrors"]), (500, 1))

    def test_timezone_source_is_recorded(self):
        ev = event("GET", "/me", user_id="u1")
        ev["headers"] = {"x-forge-timezone": "America/Chicago"}
        self.assertEqual(self._logged(ev)["timezoneSource"], "header")


class TelemetryShapeTests(unittest.TestCase):
    def test_record_is_valid_embedded_metric_format(self):
        record = telemetry.build_record(
            request_id="r", method="GET", route="GET /me", group="read", status=200, latency_ms=12.345
        )
        directive = record["_aws"]["CloudWatchMetrics"][0]
        self.assertEqual(directive["Namespace"], "Forge/Backend")
        for dimension in directive["Dimensions"][0]:
            self.assertIn(dimension, record)
        for metric in directive["Metrics"]:
            self.assertIsInstance(record[metric["Name"]], (int, float))

    def test_metric_cardinality_stays_inside_the_free_tier(self):
        # Custom metrics bill per unique (name, dimension value). Ten are free.
        classes = {telemetry._ROUTE_CLASS[g] for g in ("read", "write", "aria", "system")}
        request_metrics = 2 * len(classes)
        token_metrics = 2
        coach_failure_metric = 1  # routes/coach.py
        api_429_metric = 1  # the access-log metric filter in infra/alarms.tf
        self.assertLessEqual(
            request_metrics + token_metrics + coach_failure_metric + api_429_metric, 10
        )

    def test_token_metrics_appear_only_when_a_model_was_called(self):
        base = dict(request_id="r", method="POST", route="POST /ai/chat", group="aria", status=200, latency_ms=1)
        self.assertNotIn("BedrockOutputTokens", telemetry.build_record(**base))
        record = telemetry.build_record(**base, model_usage={"calls": 2, "input": 900, "output": 120})
        self.assertEqual((record["BedrockInputTokens"], record["BedrockOutputTokens"]), (900, 120))
        self.assertEqual(len(record["_aws"]["CloudWatchMetrics"]), 2)

    def test_logging_is_on_in_lambda_and_off_elsewhere_unless_asked(self):
        saved = {k: os.environ.pop(k, None) for k in ("FORGE_REQUEST_LOG", "AWS_LAMBDA_FUNCTION_NAME")}
        try:
            self.assertFalse(telemetry.enabled())
            os.environ["AWS_LAMBDA_FUNCTION_NAME"] = "forge-dev-api"
            self.assertTrue(telemetry.enabled())
            os.environ["FORGE_REQUEST_LOG"] = "off"
            self.assertFalse(telemetry.enabled())
        finally:
            for key, value in saved.items():
                os.environ.pop(key, None)
                if value is not None:
                    os.environ[key] = value


if __name__ == "__main__":
    unittest.main()
