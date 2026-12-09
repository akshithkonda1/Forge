import base64
import gzip
import hashlib
import json
import os
import unittest
from datetime import datetime, timezone

import _bootstrap  # noqa: F401

from cycle_crypto import generate_key, seal  # noqa: E402
from handler import handler  # noqa: E402
from responses import RouteError  # noqa: E402
from routes import cycle as cycle_routes  # noqa: E402
from storage import dynamodb as dynamodb_store  # noqa: E402
from test_backend_handler import body, event  # noqa: E402


def sealed_report(**extra):
    """Box sealed with the route key. Payload is not a readable report."""
    key = os.urandom(32)
    os.environ["FORGE_CYCLE_VAULT_KEY"] = base64.b64encode(key).decode()
    blob = seal(bytes(range(64)), key)
    payload = {
        "contentType": "application/octet-stream",
        "encrypted": True,
        "cipher": "AES-256-GCM",
        "keyBits": 256,
        "byteLength": len(blob),
        "ciphertext": base64.b64encode(blob).decode(),
    }
    payload.update(extra)
    return payload, blob


class FakeS3:
    def __init__(self):
        self.calls = []

    def generate_presigned_url(self, ClientMethod, Params, ExpiresIn):
        self.calls.append((ClientMethod, Params, ExpiresIn))
        key = Params["Key"]
        return f"https://uploads.test/{key}?{ClientMethod}={ExpiresIn}"


class CycleReportUploadTests(unittest.TestCase):
    def setUp(self):
        dynamodb_store.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ["UPLOADS_BUCKET_NAME"] = "forge-uploads-test"
        os.environ.pop("FORGE_CYCLE_VAULT_KEY", None)

    def test_mints_expiring_urls_without_dynamo(self):
        fake = FakeS3()
        now = datetime(2026, 9, 5, 12, 0, tzinfo=timezone.utc)
        report, blob = sealed_report(windowMonths=12)
        response = cycle_routes.handle_post_cycle_report_upload(
            "user-abc",
            report,
            s3_client=fake,
            bucket_name="forge-uploads-test",
            now=now,
        )
        self.assertEqual(response["statusCode"], 200)
        payload = json.loads(response["body"])
        self.assertTrue(payload["objectKey"].startswith("cycle-reports/user-abc/"))
        self.assertTrue(payload["objectKey"].endswith(".bin"))
        self.assertEqual(fake.calls[0][1]["ContentType"], "application/octet-stream")
        self.assertEqual(fake.calls[0][1]["ServerSideEncryption"], "aws:kms")
        self.assertEqual(
            fake.calls[0][1]["ContentMD5"],
            base64.b64encode(hashlib.md5(blob).digest()).decode(),
        )
        self.assertEqual(payload["expiresAt"], "2026-09-06T12:00:00Z")
        self.assertEqual(payload["expiresInSeconds"], 24 * 60 * 60)
        methods = [c[0] for c in fake.calls]
        self.assertEqual(methods, ["put_object", "get_object"])
        self.assertEqual(dynamodb_store._local_store, {})

    def test_rejects_non_pdf_and_oversize(self):
        fake = FakeS3()
        with self.assertRaises(RouteError) as too_wide:
            cycle_routes.handle_post_cycle_report_upload(
                "user-abc",
                {"contentType": "application/pdf", "byteLength": 100},
                s3_client=fake,
            )
        self.assertEqual(too_wide.exception.status_code, 400)
        with self.assertRaises(RouteError) as huge:
            cycle_routes.handle_post_cycle_report_upload(
                "user-abc",
                {"contentType": "application/octet-stream", "encrypted": True, "byteLength": 9_000_000},
                s3_client=fake,
            )
        self.assertEqual(huge.exception.status_code, 400)

    def test_handler_route_is_authenticated(self):
        # Anonymous test principal is allowed in this env, but the path must exist.
        os.environ["UPLOADS_BUCKET_NAME"] = ""
        report, _blob = sealed_report()
        response = handler(
            event("POST", "/cycle/report-upload", report),
            None,
        )
        self.assertEqual(response["statusCode"], 503)
        self.assertEqual(body(response)["code"], "uploads_unconfigured")
        self.assertEqual(dynamodb_store._local_store, {})

    def test_todo_aws_unset_fails_closed_even_with_bucket(self):
        os.environ["UPLOADS_BUCKET_NAME"] = "forge-uploads-test"
        os.environ.pop("TODO_AWS", None)
        os.environ.pop("TODO(aws)", None)
        with self.assertRaises(RouteError) as missing:
            cycle_routes.handle_post_cycle_report_upload(
                "user-abc",
                sealed_report()[0],
            )
        self.assertEqual(missing.exception.status_code, 503)
        self.assertEqual(missing.exception.code, "uploads_unconfigured")

    def test_rejects_plaintext_and_missing_box_without_a_put_url(self):
        fake = FakeS3()
        with self.assertRaises(RouteError) as missing_box:
            cycle_routes.handle_post_cycle_report_upload(
                "user-abc",
                {
                    "contentType": "application/octet-stream",
                    "encrypted": True,
                    "cipher": "AES-256-GCM",
                    "keyBits": 256,
                    "byteLength": 12000,
                },
                s3_client=fake,
                bucket_name="forge-uploads-test",
            )
        self.assertEqual(missing_box.exception.status_code, 400)
        self.assertEqual(fake.calls, [])
        pdf = base64.b64encode(b"%PDF-1.4 readable cycle report").decode()
        with self.assertRaises(RouteError) as readable:
            cycle_routes.handle_post_cycle_report_upload(
                "user-abc",
                {
                    "contentType": "application/octet-stream",
                    "encrypted": True,
                    "cipher": "AES-256-GCM",
                    "keyBits": 256,
                    "byteLength": len(b"%PDF-1.4 readable cycle report"),
                    "ciphertext": pdf,
                },
                s3_client=fake,
                bucket_name="forge-uploads-test",
            )
        self.assertEqual(readable.exception.status_code, 400)
        self.assertNotIn("putUrl", str(readable.exception))
        self.assertNotIn("readable cycle", str(readable.exception))
        self.assertEqual(fake.calls, [])

    def test_rejects_prefixed_pdf_and_gzip_without_a_put_url(self):
        fake = FakeS3()
        prefixed = bytes([1]) + (b"\x00" * 64) + b"%PDF-1.4 readable cycle report"
        gzipped = bytes([1]) + gzip.compress(b"%PDF-1.4 readable cycle report")
        for blob in (prefixed, gzipped, b"\x00" * 64 + b"%PDF-1.4 readable cycle report"):
            fake.calls.clear()
            with self.assertRaises(RouteError) as rejected:
                cycle_routes.handle_post_cycle_report_upload(
                    "user-abc",
                    {
                        "contentType": "application/octet-stream",
                        "encrypted": True,
                        "cipher": "AES-256-GCM",
                        "keyBits": 256,
                        "byteLength": len(blob),
                        "ciphertext": base64.b64encode(blob).decode(),
                    },
                    s3_client=fake,
                    bucket_name="forge-uploads-test",
                )
            self.assertEqual(rejected.exception.status_code, 400)
            self.assertNotIn("putUrl", str(rejected.exception))
            self.assertNotIn("readable cycle", str(rejected.exception))
            self.assertNotIn("cipher", str(rejected.exception))
            self.assertEqual(fake.calls, [])

    def test_route_key_rejects_forged_bytes_and_does_not_echo_a_sealed_pdf(self):
        fake = FakeS3()
        key = os.urandom(32)
        os.environ["FORGE_CYCLE_VAULT_KEY"] = base64.b64encode(key).decode()
        prefixed = bytes([1]) + (b"\x00" * 64) + b"%PDF-1.4 readable cycle report"
        gzipped = bytes([1]) + gzip.compress(b"%PDF-1.4 readable cycle report")
        plain = bytes([1]) + b"Day 14, period started, fertile window open."
        for blob in (prefixed, gzipped, plain):
            fake.calls.clear()
            with self.assertRaises(RouteError) as rejected:
                cycle_routes.handle_post_cycle_report_upload(
                    "user-abc",
                    {
                        "contentType": "application/octet-stream",
                        "encrypted": True,
                        "cipher": "AES-256-GCM",
                        "keyBits": 256,
                        "byteLength": len(blob),
                        "ciphertext": base64.b64encode(blob).decode(),
                    },
                    s3_client=fake,
                    bucket_name="forge-uploads-test",
                )
            self.assertEqual(rejected.exception.status_code, 400)
            self.assertNotIn("readable cycle", str(rejected.exception))
            self.assertNotIn("fertile", str(rejected.exception))
            self.assertEqual(fake.calls, [])
        blob = seal(b"%PDF-1.4 readable cycle report", key)
        response = cycle_routes.handle_post_cycle_report_upload(
            "user-abc",
            {
                "contentType": "application/octet-stream",
                "encrypted": True,
                "cipher": "AES-256-GCM",
                "keyBits": 256,
                "byteLength": len(blob),
                "ciphertext": base64.b64encode(blob).decode(),
            },
            s3_client=fake,
            bucket_name="forge-uploads-test",
        )
        self.assertEqual(response["statusCode"], 200)
        rendered = response["body"]
        self.assertNotIn("readable cycle", rendered)
        self.assertNotIn("%PDF", rendered)
        self.assertNotIn(base64.b64encode(key).decode(), rendered)
        payload = json.loads(rendered)
        self.assertEqual(
            payload["contentMd5"],
            base64.b64encode(hashlib.md5(blob).digest()).decode(),
        )

    def test_key_unset_rejects_version_byte_plus_base64_pdf_or_plain_text(self):
        os.environ.pop("FORGE_CYCLE_VAULT_KEY", None)
        fake = FakeS3()
        pdf = b"%PDF-1.4 readable cycle report"
        wrapped = bytes([1]) + base64.b64encode(pdf)
        plain = bytes([1]) + b"Day 14, period started, fertile window open."
        for blob in (wrapped, plain):
            fake.calls.clear()
            with self.assertRaises(RouteError) as rejected:
                cycle_routes.handle_post_cycle_report_upload(
                    "user-abc",
                    {
                        "contentType": "application/octet-stream",
                        "encrypted": True,
                        "cipher": "AES-256-GCM",
                        "keyBits": 256,
                        "byteLength": len(blob),
                        "ciphertext": base64.b64encode(blob).decode(),
                    },
                    s3_client=fake,
                    bucket_name="forge-uploads-test",
                )
            self.assertEqual(rejected.exception.status_code, 400)
            self.assertNotIn("putUrl", str(rejected.exception))
            self.assertNotIn("cipher", str(rejected.exception))
            self.assertNotIn("readable cycle", str(rejected.exception))
            self.assertNotIn("fertile", str(rejected.exception))
            self.assertEqual(fake.calls, [])


if __name__ == "__main__":
    unittest.main()
