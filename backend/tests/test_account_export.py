import json
import os
import unittest
from datetime import datetime, timedelta, timezone

import _bootstrap  # noqa: F401

from handler import handler  # noqa: E402
from http_responses import RouteError  # noqa: E402
from routes import account_export  # noqa: E402
from storage import dynamodb as dynamodb_store  # noqa: E402
from test_backend_handler import body, event  # noqa: E402


class FakeS3:
    def __init__(self):
        self.calls = []
        self.deleted = []

    def generate_presigned_url(self, ClientMethod, Params, ExpiresIn):
        self.calls.append((ClientMethod, Params, ExpiresIn))
        key = Params["Key"]
        return f"https://uploads.test/{key}?{ClientMethod}={ExpiresIn}"

    def delete_object(self, Bucket, Key):
        self.deleted.append((Bucket, Key))


class AccountExportTests(unittest.TestCase):
    def setUp(self):
        dynamodb_store.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ["UPLOADS_BUCKET_NAME"] = "forge-uploads-test"
        os.environ.pop("TODO_AWS", None)
        os.environ.pop("TODO(aws)", None)

    def tearDown(self):
        # A leftover anon flag lets later auth tests pass as the shared test
        # user instead of receiving 401.
        os.environ.pop("FORGE_ALLOW_ANON_TEST_USER", None)

    def test_departure_link_lasts_thirty_days_and_first_download_destroys_it(self):
        fake = FakeS3()
        now = datetime(2026, 12, 6, 18, 0, tzinfo=timezone.utc)
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "contentType": "application/octet-stream",
                "encrypted": True,
                "byteLength": 4000,
                "purpose": "departure",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=fake,
            bucket_name="forge-uploads-test",
            now=now,
        )
        payload = json.loads(created["body"])
        self.assertEqual(payload["expiresInSeconds"], 30 * 24 * 60 * 60)
        self.assertEqual(payload["expiresAt"], "2027-01-05T18:00:00Z")
        self.assertTrue(payload["erasesAccountOnDownload"])
        self.assertEqual(fake.calls[1][2], 30 * 24 * 60 * 60)
        self.assertTrue(payload["getUrl"].startswith("https://uploads.test/account-exports/"))

        consumed = account_export.handle_post_account_export_consume(
            "user-abc",
            {"exportId": payload["exportId"]},
            s3_client=fake,
            now=now,
        )
        done = json.loads(consumed["body"])
        self.assertTrue(done["destroyed"])
        self.assertTrue(done["eraseAccount"])
        self.assertEqual(fake.deleted, [("forge-uploads-test", f"account-exports/user-abc/{payload['exportId']}.bin")])

        with self.assertRaises(RouteError) as again:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": payload["exportId"]},
                s3_client=fake,
                now=now,
            )
        self.assertEqual(again.exception.status_code, 410)
        self.assertEqual(again.exception.code, "export_consumed")

    def test_transparency_download_does_not_erase_the_account(self):
        fake = FakeS3()
        now = datetime(2026, 12, 6, 18, 0, tzinfo=timezone.utc)
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "encrypted": True,
                "byteLength": 100,
                "purpose": "transparency",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=fake,
            now=now,
        )
        payload = json.loads(created["body"])
        self.assertFalse(payload["erasesAccountOnDownload"])
        consumed = account_export.handle_post_account_export_consume(
            "user-abc",
            {"exportId": payload["exportId"]},
            s3_client=fake,
            now=now,
        )
        self.assertFalse(json.loads(consumed["body"])["eraseAccount"])

    def test_other_account_cannot_consume(self):
        fake = FakeS3()
        created = account_export.handle_post_account_export(
            "user-abc",
            {"encrypted": True, "byteLength": 10, "purpose": "departure", "membershipThroughDay": "2026-12-06"},
            s3_client=fake,
        )
        export_id = json.loads(created["body"])["exportId"]
        with self.assertRaises(RouteError) as missing:
            account_export.handle_post_account_export_consume(
                "someone-else",
                {"exportId": export_id},
                s3_client=fake,
            )
        self.assertEqual(missing.exception.status_code, 404)

    def test_expired_link_is_destroyed(self):
        fake = FakeS3()
        created_at = datetime(2026, 12, 6, 18, 0, tzinfo=timezone.utc)
        created = account_export.handle_post_account_export(
            "user-abc",
            {"encrypted": True, "byteLength": 10, "purpose": "departure", "membershipThroughDay": "2026-12-06"},
            s3_client=fake,
            now=created_at,
        )
        export_id = json.loads(created["body"])["exportId"]
        later = created_at + timedelta(days=30, seconds=1)
        with self.assertRaises(RouteError) as expired:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": export_id},
                s3_client=fake,
                now=later,
            )
        self.assertEqual(expired.exception.status_code, 410)
        self.assertEqual(expired.exception.code, "export_expired")
        self.assertEqual(len(fake.deleted), 1)

    def test_plaintext_is_rejected_and_unset_aws_fails_closed(self):
        fake = FakeS3()
        with self.assertRaises(RouteError) as plain:
            account_export.handle_post_account_export(
                "user-abc",
                {"encrypted": False, "byteLength": 10, "purpose": "departure", "membershipThroughDay": "2026-12-06"},
                s3_client=fake,
            )
        self.assertEqual(plain.exception.status_code, 400)
        with self.assertRaises(RouteError) as closed:
            account_export.handle_post_account_export(
                "user-abc",
                {"encrypted": True, "byteLength": 10, "purpose": "departure", "membershipThroughDay": "2026-12-06"},
            )
        self.assertEqual(closed.exception.status_code, 503)
        self.assertEqual(closed.exception.code, "uploads_unconfigured")

    def test_handler_route_fails_closed_without_a_bucket(self):
        os.environ["UPLOADS_BUCKET_NAME"] = ""
        response = handler(
            event(
                "POST",
                "/account/export",
                {
                    "encrypted": True,
                    "byteLength": 10,
                    "purpose": "transparency",
                    "membershipThroughDay": "2026-12-06",
                },
                user_id="user-abc",
            ),
            None,
        )
        self.assertEqual(response["statusCode"], 503)
        self.assertEqual(body(response)["code"], "uploads_unconfigured")


if __name__ == "__main__":
    unittest.main()
