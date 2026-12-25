"""POST /integrations/open-wearables/webhook, end to end through handler.handler."""

from __future__ import annotations

import base64
import json
import os
import time
import unittest
from pathlib import Path
from unittest import mock

import _bootstrap

_bootstrap.load()

import handler
from services import health_leak_guard
from services.open_wearables import webhook
from storage import dynamodb, keys

_FIXTURES = Path(__file__).resolve().parent / "fixtures" / "open_wearables"
_OW_USER = "550e8400-e29b-41d4-a716-446655440000"  # the fixtures' user_id
_SUB = "11111111-2222-3333-4444-555555555555"
_SECRET_BYTES = b"forge-open-wearables-test-key-32b"
_SECRET = "whsec_" + base64.b64encode(_SECRET_BYTES).decode()
_PATH = "/integrations/open-wearables/webhook"


def _fixture(name: str) -> bytes:
    return (_FIXTURES / name).read_bytes()


def _event(body: bytes, *, event_id: str = "msg_1", timestamp: int | None = None,
           secret: bytes = _SECRET_BYTES, signature: str | None = None, base64_body: bool = False) -> dict:
    ts = str(int(time.time()) if timestamp is None else timestamp)
    sig = signature if signature is not None else webhook.sign(secret, event_id, ts, body)
    return {
        "requestContext": {"http": {"method": "POST", "path": _PATH}},
        "headers": {"svix-id": event_id, "svix-timestamp": ts, "svix-signature": sig},
        "body": base64.b64encode(body).decode() if base64_body else body.decode("utf-8"),
        "isBase64Encoded": base64_body,
    }


def _call(event: dict) -> tuple[int, dict]:
    response = handler.handler(event)
    return response["statusCode"], json.loads(response.get("body") or "{}")


class _Base(unittest.TestCase):
    def setUp(self):
        dynamodb.clear_local_store()
        webhook.clear_secret_cache()
        patcher = mock.patch.dict(os.environ, {"OPEN_WEARABLES_WEBHOOK_SECRET": _SECRET})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(webhook.clear_secret_cache)

    def _rows(self, prefix: str) -> list[dict]:
        return [
            item for item in dynamodb._local_store.values()
            if item["pk"] == keys.user_pk(_SUB) and item["sk"].startswith(prefix)
        ]


class SignatureTests(_Base):
    def setUp(self):
        super().setUp()
        webhook.link_user(_SUB, _OW_USER)

    def test_a_genuine_event_is_accepted(self):
        status, body = _call(_event(_fixture("connection.created.json")))
        self.assertEqual(status, 200)
        self.assertTrue(body["linked"])

    def test_a_base64_body_is_verified_on_its_decoded_bytes(self):
        status, _ = _call(_event(_fixture("connection.created.json"), base64_body=True))
        self.assertEqual(status, 200)

    def test_forged_stale_or_unsigned_requests_are_refused_and_store_nothing(self):
        body = _fixture("sleep.created.json")
        cases = {
            "wrong key": _event(body, secret=b"not-the-key"),
            "stale": _event(body, timestamp=int(time.time()) - 6 * 60),
            "future": _event(body, timestamp=int(time.time()) + 6 * 60),
            "garbage signature": _event(body, signature="v1,AAAA"),
            "no v1 entry": _event(body, signature="v2," + webhook.sign(_SECRET_BYTES, "msg_1", str(int(time.time())), body)[3:]),
        }
        tampered = _event(body)
        tampered["body"] = tampered["body"].replace("oura", "garmin", 1)
        cases["tampered body"] = tampered
        unsigned = _event(body)
        unsigned["headers"] = {}
        cases["no headers"] = unsigned
        for name, event in cases.items():
            with self.subTest(name):
                status, response = _call(event)
                self.assertEqual(status, 401)
                self.assertEqual(response.get("code"), "invalid_signature")
        self.assertEqual(self._rows("SLEEP#"), [])

    def test_any_matching_signature_in_a_rotation_list_passes(self):
        body = _fixture("connection.created.json")
        event = _event(body)
        good = event["headers"]["svix-signature"]
        event["headers"]["svix-signature"] = f"v1,b2xkLWtleQ== {good}"
        self.assertEqual(_call(event)[0], 200)

    def test_standard_webhooks_header_names_work(self):
        event = _event(_fixture("connection.created.json"))
        event["headers"] = {k.replace("svix-", "webhook-"): v for k, v in event["headers"].items()}
        self.assertEqual(_call(event)[0], 200)

    def test_no_secret_fails_closed_so_the_sender_retries(self):
        with mock.patch.dict(os.environ, {"OPEN_WEARABLES_WEBHOOK_SECRET": "UNSET"}):
            webhook.clear_secret_cache()
            status, body = _call(_event(_fixture("sleep.created.json")))
        self.assertEqual(status, 503)
        self.assertEqual(self._rows("SLEEP#"), [])

    def test_the_secret_is_read_from_ssm_and_cached(self):
        calls = []

        def fetch(name):
            calls.append(name)
            return _SECRET

        env = {"OPEN_WEARABLES_WEBHOOK_SECRET": "", "OPEN_WEARABLES_WEBHOOK_PARAMETER_NAME": "/forge-dev/open-wearables/WEBHOOK_SECRET"}
        with mock.patch.dict(os.environ, env):
            webhook.clear_secret_cache()
            self.assertEqual(webhook.signing_secret(fetch=fetch, now=100.0), _SECRET_BYTES)
            self.assertEqual(webhook.signing_secret(fetch=fetch, now=200.0), _SECRET_BYTES)
            webhook.signing_secret(fetch=fetch, now=100.0 + webhook.SECRET_CACHE_SECONDS + 1)
        self.assertEqual(calls, ["/forge-dev/open-wearables/WEBHOOK_SECRET"] * 2)


class StorageTests(_Base):
    def setUp(self):
        super().setUp()
        webhook.link_user(_SUB, _OW_USER)

    def test_sleep_is_stored_as_the_app_stores_it_with_no_heart_data(self):
        status, body = _call(_event(_fixture("sleep.created.json")))
        self.assertEqual(status, 200)
        self.assertEqual(body["stored"], ["sleep"])
        (row,) = self._rows("SLEEP#")
        self.assertEqual(row["sk"], "SLEEP#2025-12-19#oura")
        self.assertAlmostEqual(float(row["totalHours"]), 29400 / 3600, places=3)
        self.assertEqual(health_leak_guard.findings_in(row), [])

    def test_a_workout_keeps_the_log_and_drops_heart_rate_calories_and_distance(self):
        status, body = _call(_event(_fixture("workout.created.json")))
        self.assertEqual(status, 200)
        self.assertEqual(body["stored"], ["workout"])
        (row,) = self._rows("WORKOUT#")
        for dropped in ("avgHeartRate", "maxHeartRate", "calories", "distance", "device"):
            self.assertNotIn(dropped, row)
        self.assertGreater(float(row["duration"]), 0)

    def test_raw_samples_are_dropped_and_nothing_is_written_for_them(self):
        for name in ("heart_rate.created.json", "body_composition.created.json"):
            with self.subTest(name):
                before = dict(dynamodb._local_store)
                status, body = _call(_event(_fixture(name), event_id=f"msg_{name}"))
                self.assertEqual(status, 200)
                self.assertEqual(body["stored"], [])
                self.assertGreater(body["droppedSamples"], 0)
                written = {k: v for k, v in dynamodb._local_store.items() if k not in before}
                self.assertEqual([v["pk"] for v in written.values()], ["OWEVENT#msg_" + name])
        self.assertEqual(health_leak_guard.scan_local_store(), [])

    def test_connection_events_set_the_provider_status(self):
        _call(_event(_fixture("connection.created.json")))
        row = dynamodb.get_item(**keys.connection_key(_SUB, "garmin"))
        self.assertEqual(row["status"], "connected")
        self.assertEqual(row["displayName"], "Garmin")
        self.assertEqual(row["via"], "open-wearables")
        revoked = json.loads(_fixture("connection.created.json"))
        revoked["type"] = "connection.revoked"
        _call(_event(json.dumps(revoked).encode(), event_id="msg_2"))
        self.assertEqual(dynamodb.get_item(**keys.connection_key(_SUB, "garmin"))["status"], "needs-auth")

    def test_an_unknown_event_type_is_acknowledged_and_ignored(self):
        status, body = _call(_event(_fixture("unknown_type.json")))
        self.assertEqual(status, 200)
        self.assertEqual(body["stored"], [])

    def test_a_resent_event_is_acknowledged_but_not_applied_twice(self):
        body = _fixture("connection.created.json")
        self.assertEqual(_call(_event(body, event_id="msg_dup"))[1]["duplicate"], False)
        dynamodb.delete_item(**keys.connection_key(_SUB, "garmin"))
        status, response = _call(_event(body, event_id="msg_dup"))
        self.assertEqual(status, 200)
        self.assertTrue(response["duplicate"])
        self.assertIsNone(dynamodb.get_item(**keys.connection_key(_SUB, "garmin")))

    def test_a_failed_write_lets_the_retry_through(self):
        body = _fixture("sleep.created.json")
        with mock.patch("routes.sleep.handle_post_sleep_sessions", side_effect=RuntimeError("dynamo down")):
            self.assertEqual(_call(_event(body, event_id="msg_retry"))[0], 500)
        status, response = _call(_event(body, event_id="msg_retry"))
        self.assertEqual(status, 200)
        self.assertEqual(response["stored"], ["sleep"])

    def test_the_quarantine_block_refuses_the_write_so_it_is_retried_later(self):
        health_leak_guard.set_block(True)
        try:
            status, _ = _call(_event(_fixture("sleep.created.json")))
        finally:
            health_leak_guard.set_block(False)
        self.assertEqual(status, 423)
        self.assertEqual(self._rows("SLEEP#"), [])

    def test_responses_and_logs_carry_no_values(self):
        with self.assertLogs("forge.open_wearables", level="INFO") as logs:
            _, body = _call(_event(_fixture("heart_rate.created.json")))
        text = json.dumps(body) + "\n".join(logs.output)
        self.assertNotIn("62", text.replace("2025", ""))  # a heart-rate value in the fixture
        self.assertNotIn(_OW_USER, text)
        self.assertNotIn(_SUB, text)


class IdentityTests(_Base):
    def test_an_unlinked_user_gets_nothing_stored(self):
        status, body = _call(_event(_fixture("sleep.created.json")))
        self.assertEqual(status, 200)
        self.assertFalse(body["linked"])
        self.assertEqual(self._rows("SLEEP#"), [])

    def test_the_body_cannot_name_a_forge_user(self):
        webhook.link_user(_SUB, _OW_USER)
        other = "99999999-0000-0000-0000-000000000000"
        payload = json.loads(_fixture("sleep.created.json"))
        payload["data"]["user_id"] = other
        payload["user_id"] = _SUB
        payload["cognito_sub"] = _SUB
        status, body = _call(_event(json.dumps(payload).encode()))
        self.assertEqual(status, 200)
        self.assertFalse(body["linked"])
        self.assertEqual(self._rows("SLEEP#"), [])

    def test_a_deleted_account_stops_receiving_and_its_lookup_row_is_removed(self):
        from routes import account

        webhook.link_user(_SUB, _OW_USER)
        with mock.patch.object(account, "_delete_uploads", return_value={"deleted": 0}), \
                mock.patch.object(account, "_delete_identity", return_value="deleted"):
            account.handle_delete_me(_SUB)
        self.assertIsNone(dynamodb.get_item(**keys.open_wearables_link_key(_OW_USER)))
        self.assertIsNone(webhook.resolve_user(_OW_USER))

    def test_a_stale_lookup_row_is_not_trusted(self):
        webhook.link_user(_SUB, _OW_USER)
        dynamodb.delete_item(**keys.open_wearables_user_link_key(_SUB))
        self.assertIsNone(webhook.resolve_user(_OW_USER))

    def test_the_link_is_never_listed_as_a_device_connection(self):
        webhook.link_user(_SUB, _OW_USER)
        listed = dynamodb.query_prefix(keys.user_pk(_SUB), "CONNECTION#")
        self.assertEqual(listed, [])

    def test_link_user_refuses_empty_ids(self):
        with self.assertRaises(ValueError):
            webhook.link_user("", _OW_USER)
        with self.assertRaises(ValueError):
            webhook.link_user(_SUB, " ")


if __name__ == "__main__":
    unittest.main()
