"""``DELETE /me`` and ``GET /me/export``."""

from __future__ import annotations

import os
import unittest
from unittest.mock import patch

import _bootstrap

_bootstrap.load()

from _dynamo import DynamoBackedMixin  # noqa: E402
from handler import handler  # noqa: E402
from routes import account  # noqa: E402
from security import enforce_user_rate_limit  # noqa: E402
from storage import dynamodb  # noqa: E402
from test_backend_handler import body, event  # noqa: E402


class _FakeCognito:
    def __init__(self, error_code: str | None = None):
        self.error_code = error_code
        self.deleted: list[tuple[str, str]] = []

    def admin_delete_user(self, *, UserPoolId, Username):
        if self.error_code:
            exc = RuntimeError(self.error_code)
            exc.response = {"Error": {"Code": self.error_code}}
            raise exc
        self.deleted.append((UserPoolId, Username))


class _FakeS3:
    def __init__(self, objects: dict[str, list[str]]):
        self.objects = objects
        self.deleted: list[str] = []

    def list_objects_v2(self, *, Bucket, Prefix, ContinuationToken=None):
        names = [k for k in self.objects.get(Bucket, []) if k.startswith(Prefix)]
        return {"Contents": [{"Key": k} for k in names]}

    def delete_objects(self, *, Bucket, Delete):
        for entry in Delete["Objects"]:
            self.deleted.append(entry["Key"])
            self.objects[Bucket].remove(entry["Key"])


class AccountRouteTests(unittest.TestCase):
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
        os.environ.pop("USER_POOL_ID", None)
        os.environ.pop("UPLOADS_BUCKET_NAME", None)

    def call(self, method, path, payload=None, *, user_id, query=None, claims=None):
        response = handler(event(method, path, payload, query, user_id=user_id, claims=claims), None)
        return response["statusCode"], body(response)

    def _seed(self, user_id: str) -> None:
        self.call("PUT", "/me/profile", {"profile": {"name": user_id}}, user_id=user_id)
        self.call(
            "POST", "/workouts/logs", {"workout": {"startedAt": "2026-11-29T10:00:00Z", "duration": 30}}, user_id=user_id
        )
        self.call("POST", "/sleep/sessions", {"session": {"date": "2026-11-29", "score": 80}}, user_id=user_id)
        self.call("POST", "/chat/threads/current/messages", {"content": "hello"}, user_id=user_id)

    # --- export -------------------------------------------------------------------

    def test_export_returns_the_users_rows_and_nothing_internal(self):
        self._seed("alice")
        self._seed("bob")
        status, payload = self.call("GET", "/me/export", user_id="alice")
        self.assertEqual(status, 200)
        kinds = sorted({item["kind"] for item in payload["items"]})
        self.assertEqual(kinds, ["chat", "profile", "sleep", "workout"])
        for item in payload["items"]:
            self.assertNotIn("pk", item["data"])
            self.assertNotIn("sk", item["data"])
            self.assertFalse(item["key"].startswith("RATELIMIT#"))
        profile = next(i for i in payload["items"] if i["kind"] == "profile")
        self.assertEqual(profile["data"]["name"], "alice")
        self.assertFalse(payload["hasMore"])

    def test_export_pages_cover_every_row_exactly_once(self):
        for index in range(25):
            self.call(
                "POST",
                "/workouts/logs",
                {"workout": {"startedAt": f"2026-11-{index + 1:02d}T10:00:00Z"}},
                user_id="alice",
            )
        seen: list[str] = []
        cursor = None
        for _ in range(20):
            query = {"limit": "7"}
            if cursor:
                query["cursor"] = cursor
            status, payload = self.call("GET", "/me/export", user_id="alice", query=query)
            self.assertEqual(status, 200)
            seen.extend(item["key"] for item in payload["items"])
            cursor = payload["nextCursor"]
            if not cursor:
                break
        workouts = [key for key in seen if key.startswith("WORKOUT#")]
        self.assertEqual(len(workouts), 25)
        self.assertEqual(len(set(seen)), len(seen))

    def test_export_rejects_a_malformed_cursor(self):
        status, _ = self.call("GET", "/me/export", user_id="alice", query={"cursor": "a\nb"})
        self.assertEqual(status, 400)

    # --- delete -------------------------------------------------------------------

    def test_delete_removes_every_row_for_that_user_only(self):
        self._seed("alice")
        self._seed("bob")
        status, payload = self.call("DELETE", "/me", user_id="alice")
        self.assertEqual(status, 200)
        self.assertTrue(payload["deleted"])
        self.assertGreaterEqual(payload["items"], 5)
        self.assertEqual(payload["identity"], "skipped")  # no user pool configured here

        # Only the limiter row for this very call may exist afterwards.
        left = [row["sk"] for row in dynamodb.query_prefix("USER#alice", "")]
        self.assertEqual(left, [])
        self.assertTrue(dynamodb.query_prefix("USER#bob", "PROFILE"))
        self.assertTrue(dynamodb.query_prefix("USER#bob", "WORKOUT#"))

    def test_delete_is_safe_to_repeat(self):
        self._seed("alice")
        self.assertEqual(self.call("DELETE", "/me", user_id="alice")[0], 200)
        status, payload = self.call("DELETE", "/me", user_id="alice")
        self.assertEqual(status, 200)
        self.assertTrue(payload["deleted"])

    def test_delete_removes_the_sign_in_by_cognito_username(self):
        self._seed("alice-sub")
        cognito = _FakeCognito()
        result = account.handle_delete_me(
            "alice-sub", username="signinwithapple_001", cognito_client=cognito, user_pool_id="pool-1"
        )
        self.assertEqual(result["statusCode"], 200)
        self.assertEqual(cognito.deleted, [("pool-1", "signinwithapple_001")])
        self.assertEqual(body(result)["identity"], "deleted")

    def test_delete_treats_an_already_missing_sign_in_as_done(self):
        cognito = _FakeCognito(error_code="UserNotFoundException")
        result = account.handle_delete_me("alice-sub", cognito_client=cognito, user_pool_id="pool-1")
        self.assertEqual(body(result)["identity"], "deleted")

    def test_identity_failure_reports_incomplete_after_data_is_gone(self):
        self._seed("alice-sub")
        cognito = _FakeCognito(error_code="InternalErrorException")
        from http_responses import RouteError

        with self.assertRaises(RouteError) as caught:
            account.handle_delete_me("alice-sub", cognito_client=cognito, user_pool_id="pool-1")
        self.assertEqual(caught.exception.status_code, 502)
        self.assertEqual(caught.exception.code, "account_delete_incomplete")
        # Data first, identity last: the rows are already gone, and the user can retry.
        self.assertEqual(dynamodb.query_prefix("USER#alice-sub", ""), [])

    def test_delete_removes_only_that_users_uploads(self):
        s3 = _FakeS3({"bucket": ["cycle-reports/alice/a.bin", "cycle-reports/alice/b.bin", "cycle-reports/alicia/c.bin"]})
        result = account.handle_delete_me("alice", s3_client=s3, bucket_name="bucket")
        self.assertEqual(body(result)["uploads"], {"status": "deleted", "deleted": 2})
        self.assertEqual(s3.objects["bucket"], ["cycle-reports/alicia/c.bin"])

    def test_uploads_are_left_alone_when_the_prefix_is_not_exactly_the_user(self):
        # "a/b" is stored under "a-b", which is also where a user literally
        # named "a-b" stores theirs.
        s3 = _FakeS3({"bucket": ["cycle-reports/a-b/x.bin"]})
        report = account._delete_uploads("a/b", s3_client=s3, bucket_name="bucket")
        self.assertEqual(report["status"], "skipped")
        self.assertEqual(s3.deleted, [])

    def test_delete_takes_the_username_from_verified_claims(self):
        captured = {}
        original = account.handle_delete_me

        def spy(user_id, **kwargs):
            captured.update(kwargs, user_id=user_id)
            return original(user_id)

        account.handle_delete_me = spy
        try:
            status, _ = self.call(
                "DELETE", "/me", user_id="sub-1", claims={"cognito:username": "google_42"}
            )
        finally:
            account.handle_delete_me = original
        self.assertEqual(status, 200)
        self.assertEqual(captured["user_id"], "sub-1")
        self.assertEqual(captured["username"], "google_42")

    def test_delete_requires_a_signed_in_user_in_production(self):
        os.environ["ENVIRONMENT"] = "prod"
        try:
            response = handler(event("DELETE", "/me"), None)
        finally:
            os.environ["ENVIRONMENT"] = "test"
        self.assertEqual(response["statusCode"], 401)

    def test_delete_clears_rate_limit_counters_too(self):
        enforce_user_rate_limit("alice", action="aria-chat", limit=60)
        self.assertTrue(dynamodb.query_prefix("USER#alice", "RATELIMIT#aria-chat"))
        account.handle_delete_me("alice")
        self.assertEqual(dynamodb.query_prefix("USER#alice", ""), [])


class AccountRoutesOnDynamoTests(DynamoBackedMixin, AccountRouteTests):
    """Partition delete and paged export against DynamoDB's own query semantics."""

    def test_delete_handles_more_rows_than_one_batch(self):
        for index in range(60):
            dynamodb.put_item({"pk": "USER#big", "sk": f"WORKOUT#{index:03d}", "n": index})
        self.assertEqual(dynamodb.delete_partition("USER#big"), 60)
        self.assertEqual(dynamodb.query_prefix("USER#big", ""), [])


if __name__ == "__main__":
    unittest.main()
