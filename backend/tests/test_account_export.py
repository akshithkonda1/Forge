import json
import os
import unittest
from datetime import datetime, timedelta, timezone

import _bootstrap

_bootstrap.load()

from handler import handler  # noqa: E402
from http_responses import RouteError  # noqa: E402
from routes import account_export  # noqa: E402
from storage import dynamodb as dynamodb_store  # noqa: E402
from test_backend_handler import body, event  # noqa: E402


class FakeS3:
    def __init__(self):
        self.calls = []
        self.deleted = []
        self.versions = []

    def stage_version(self, version_id="v1"):
        self.versions.append(version_id)

    def generate_presigned_url(self, ClientMethod, Params, ExpiresIn):
        self.calls.append((ClientMethod, Params, ExpiresIn))
        key = Params["Key"]
        return f"https://uploads.test/{key}?{ClientMethod}={ExpiresIn}"

    def list_object_versions(self, Bucket, Prefix, KeyMarker=None, VersionIdMarker=None):
        rows = [{"Key": Prefix, "VersionId": version} for version in self.versions]
        return {"Versions": rows, "DeleteMarkers": [], "IsTruncated": False}

    def delete_object(self, Bucket, Key, VersionId=None):
        self.deleted.append((Bucket, Key, VersionId))
        if VersionId is not None:
            self.versions = [version for version in self.versions if version != VersionId]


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
        self.assertEqual(fake.calls[0][1]["ContentLength"], 4000)
        self.assertEqual(fake.calls[0][1]["ServerSideEncryption"], "aws:kms")
        self.assertTrue(payload["getUrl"].startswith("https://uploads.test/account-exports/"))

        fake.stage_version()
        consumed = account_export.handle_post_account_export_consume(
            "user-abc",
            {"exportId": payload["exportId"]},
            s3_client=fake,
            now=now,
        )
        done = json.loads(consumed["body"])
        self.assertTrue(done["destroyed"])
        self.assertTrue(done["eraseAccount"])
        self.assertEqual(
            fake.deleted,
            [("forge-uploads-test", f"account-exports/user-abc/{payload['exportId']}.bin", "v1")],
        )
        self.assertEqual(fake.versions, [])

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
        fake.stage_version()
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
        fake.stage_version()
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

    def test_impossible_day_and_crafted_export_id_are_rejected(self):
        fake = FakeS3()
        with self.assertRaises(RouteError) as bad_day:
            account_export.handle_post_account_export(
                "user-abc",
                {
                    "encrypted": True,
                    "byteLength": 10,
                    "purpose": "departure",
                    "membershipThroughDay": "2026-13-40",
                },
                s3_client=fake,
            )
        self.assertEqual(bad_day.exception.status_code, 400)
        with self.assertRaises(RouteError) as bad_id:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": "../cycle-reports/secret"},
                s3_client=fake,
            )
        self.assertEqual(bad_id.exception.status_code, 400)

    def test_versioned_bucket_deletes_every_version_before_destroy(self):
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "encrypted": True,
                "byteLength": 10,
                "purpose": "departure",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=FakeS3(),
        )
        export_id = json.loads(created["body"])["exportId"]
        fake = VersionedS3(["v1", "v2"])
        consumed = account_export.handle_post_account_export_consume(
            "user-abc",
            {"exportId": export_id},
            s3_client=fake,
        )
        self.assertTrue(json.loads(consumed["body"])["destroyed"])
        self.assertEqual(fake.versions, [])
        self.assertEqual(fake.deleted, ["v1", "v2"])

    def test_missing_upload_is_not_reported_destroyed(self):
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "encrypted": True,
                "byteLength": 10,
                "purpose": "transparency",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=FakeS3(),
        )
        export_id = json.loads(created["body"])["exportId"]
        fake = VersionedS3([])
        with self.assertRaises(RouteError) as missing:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": export_id},
                s3_client=fake,
            )
        self.assertEqual(missing.exception.status_code, 409)
        self.assertEqual(missing.exception.code, "export_not_uploaded")
        item = dynamodb_store.get_item(f"USER#user-abc", f"EXPORT#{export_id}")
        self.assertFalse(item["consumed"])

    def test_failed_version_delete_does_not_mark_consumed(self):
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "encrypted": True,
                "byteLength": 10,
                "purpose": "departure",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=FakeS3(),
        )
        export_id = json.loads(created["body"])["exportId"]
        fake = VersionedS3(["v1", "v2"], fail_version="v2")
        with self.assertRaises(RuntimeError):
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": export_id},
                s3_client=fake,
            )
        item = dynamodb_store.get_item(f"USER#user-abc", f"EXPORT#{export_id}")
        self.assertFalse(item["consumed"])
        self.assertEqual(fake.versions, ["v2"])

    def test_destroy_refuses_a_key_outside_account_exports(self):
        export_id = "ab" * 16
        dynamodb_store.put_item(
            {
                "pk": "USER#user-abc",
                "sk": f"EXPORT#{export_id}",
                "objectKey": "cycle-reports/secret.bin",
                "bucket": "forge-uploads-test",
                "purpose": "departure",
                "expiresAt": "2027-01-05T18:00:00Z",
                "consumed": False,
            }
        )
        fake = VersionedS3(["v1"])
        with self.assertRaises(RouteError) as refused:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": export_id},
                s3_client=fake,
            )
        self.assertEqual(refused.exception.code, "export_destroy_failed")
        self.assertEqual(fake.deleted, [])
        self.assertEqual(fake.versions, ["v1"])

    def test_consume_without_an_upload_does_not_report_destroyed(self):
        fake = FakeS3()
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "encrypted": True,
                "byteLength": 10,
                "purpose": "departure",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=fake,
        )
        export_id = json.loads(created["body"])["exportId"]
        with self.assertRaises(RouteError) as missing:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": export_id},
                s3_client=fake,
            )
        self.assertEqual(missing.exception.code, "export_not_uploaded")
        item = dynamodb_store.get_item("USER#user-abc", f"EXPORT#{export_id}")
        self.assertFalse(item["consumed"])
        self.assertFalse(json.loads(created["body"]).get("destroyed", False))

    def test_versionless_delete_does_not_report_destroyed(self):
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "encrypted": True,
                "byteLength": 10,
                "purpose": "departure",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=FakeS3(),
        )
        export_id = json.loads(created["body"])["exportId"]
        fake = MarkerOnlyS3()
        with self.assertRaises(RouteError) as refused:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": export_id},
                s3_client=fake,
            )
        self.assertEqual(refused.exception.code, "export_destroy_failed")
        self.assertEqual(fake.deleted, [])
        item = dynamodb_store.get_item("USER#user-abc", f"EXPORT#{export_id}")
        self.assertFalse(item["consumed"])

    def test_ciphertext_that_survives_delete_is_not_reported_destroyed(self):
        created = account_export.handle_post_account_export(
            "user-abc",
            {
                "encrypted": True,
                "byteLength": 10,
                "purpose": "departure",
                "membershipThroughDay": "2026-12-06",
            },
            s3_client=FakeS3(),
        )
        export_id = json.loads(created["body"])["exportId"]
        fake = StickyVersionedS3(["v1"])
        with self.assertRaises(RouteError) as refused:
            account_export.handle_post_account_export_consume(
                "user-abc",
                {"exportId": export_id},
                s3_client=fake,
            )
        self.assertEqual(refused.exception.code, "export_destroy_failed")
        self.assertEqual(fake.versions, ["v1"])
        item = dynamodb_store.get_item("USER#user-abc", f"EXPORT#{export_id}")
        self.assertFalse(item["consumed"])


class MarkerOnlyS3:
    """delete_object with no way to list versions. That is the delete-marker trap."""

    def __init__(self):
        self.deleted = []

    def delete_object(self, Bucket, Key, VersionId=None):
        self.deleted.append((Bucket, Key, VersionId))


class VersionedS3:
    def __init__(self, versions, fail_version=None):
        self.versions = list(versions)
        self.deleted = []
        self.fail_version = fail_version

    def list_object_versions(self, Bucket, Prefix, KeyMarker=None, VersionIdMarker=None):
        rows = [{"Key": Prefix, "VersionId": version} for version in self.versions]
        return {"Versions": rows, "DeleteMarkers": [], "IsTruncated": False}

    def delete_object(self, Bucket, Key, VersionId=None):
        if VersionId == self.fail_version:
            raise RuntimeError("delete failed")
        self.deleted.append(VersionId)
        self.versions = [version for version in self.versions if version != VersionId]


class StickyVersionedS3(VersionedS3):
    def delete_object(self, Bucket, Key, VersionId=None):
        self.deleted.append(VersionId)


if __name__ == "__main__":
    unittest.main()
