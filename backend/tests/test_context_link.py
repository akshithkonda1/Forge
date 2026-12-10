import base64
import hashlib
import json
import os
import re
import unittest
from datetime import datetime, timedelta, timezone

import _bootstrap  # noqa: F401

from handler import handler  # noqa: E402
from responses import RouteError  # noqa: E402
from routes import context_link  # noqa: E402
from storage import dynamodb as dynamodb_store  # noqa: E402
from test_backend_handler import body, event  # noqa: E402

LINK_ID = "0123456789abcdef0123456789abcdef"
NOW = datetime(2026, 12, 10, 12, 0, tzinfo=timezone.utc)


class FakeS3:
    def __init__(self, *, created=None, missing=False):
        self.calls = []
        self.created = created
        self.missing = missing

    def generate_presigned_url(self, ClientMethod, Params, ExpiresIn):
        self.calls.append((ClientMethod, Params, ExpiresIn))
        return f"https://uploads.test/{Params['Key']}?{ClientMethod}={ExpiresIn}"

    def head_object(self, Bucket, Key):
        self.calls.append(("head_object", {"Bucket": Bucket, "Key": Key}, None))
        if self.missing:
            raise RuntimeError("404")
        return {"LastModified": self.created}


class ContextLinkUploadTests(unittest.TestCase):
    def setUp(self):
        dynamodb_store.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ["UPLOADS_BUCKET_NAME"] = "forge-uploads-test"
        os.environ.pop("PUBLIC_API_BASE_URL", None)

    def upload(self, payload, fake=None):
        return context_link.handle_post_context_link_upload(
            "user-abc",
            payload,
            base_url="https://api.forge.test/",
            s3_client=fake or FakeS3(),
            bucket_name="forge-uploads-test",
            now=NOW,
        )

    def test_mints_a_ciphertext_put_and_a_30_day_link_without_dynamo(self):
        fake = FakeS3()
        response = self.upload(
            {"contentType": "application/octet-stream", "encrypted": True, "byteLength": 40_000}, fake
        )
        self.assertEqual(response["statusCode"], 200)
        payload = json.loads(response["body"])
        self.assertRegex(payload["id"], r"^[0-9a-f]{32}$")
        self.assertEqual(payload["linkUrl"], f"https://api.forge.test/context/link/{payload['id']}")
        self.assertEqual(payload["expiresAt"], "2027-01-09T12:00:00Z")
        self.assertEqual(payload["expiresInSeconds"], 30 * 24 * 60 * 60)
        method, params, expires = fake.calls[0]
        self.assertEqual(method, "put_object")
        self.assertEqual(params["Key"], f"context-files/{payload['id']}.bin")
        self.assertEqual(params["ContentType"], "application/octet-stream")
        self.assertEqual(params["ContentLength"], 40_000)
        self.assertEqual(params["ServerSideEncryption"], "aws:kms")
        self.assertEqual(expires, 15 * 60)
        self.assertEqual(len(fake.calls), 1, "No download URL is minted up front")
        self.assertEqual(dynamodb_store._local_store, {})

    def test_every_link_gets_a_fresh_unguessable_id(self):
        ids = {
            json.loads(self.upload(
                {"contentType": "application/octet-stream", "encrypted": True, "byteLength": 10}
            )["body"])["id"]
            for _ in range(20)
        }
        self.assertEqual(len(ids), 20)

    def test_refuses_plaintext_missing_flag_and_bad_sizes(self):
        cases = [
            {"contentType": "application/json", "encrypted": True, "byteLength": 10},
            {"contentType": "application/octet-stream", "byteLength": 10},
            {"contentType": "application/octet-stream", "encrypted": True, "byteLength": 0},
            {"contentType": "application/octet-stream", "encrypted": True, "byteLength": 26 * 1024 * 1024},
            {"contentType": "application/octet-stream", "encrypted": True, "byteLength": "lots"},
        ]
        for case in cases:
            with self.subTest(case=case), self.assertRaises(RouteError) as caught:
                self.upload(case)
            self.assertEqual(caught.exception.status_code, 400)

    def test_handler_route_is_wired_and_fails_closed_without_a_bucket(self):
        os.environ["UPLOADS_BUCKET_NAME"] = ""
        os.environ["PUBLIC_API_BASE_URL"] = "https://api.forge.test"
        response = handler(
            event("POST", "/context/link-upload", {
                "contentType": "application/octet-stream", "encrypted": True, "byteLength": 100,
            }),
            None,
        )
        self.assertEqual(response["statusCode"], 503)
        self.assertEqual(body(response)["code"], "uploads_unconfigured")


class ContextLinkOpenTests(unittest.TestCase):
    def setUp(self):
        os.environ["ENVIRONMENT"] = "test"
        os.environ["UPLOADS_BUCKET_NAME"] = "forge-uploads-test"

    def file(self, fake, link_id=LINK_ID, now=NOW):
        return context_link.handle_get_context_link_file(
            link_id, s3_client=fake, bucket_name="forge-uploads-test", now=now
        )

    def test_live_file_redirects_to_a_five_minute_download(self):
        fake = FakeS3(created=NOW - timedelta(days=29, hours=23))
        response = self.file(fake)
        self.assertEqual(response["statusCode"], 302)
        self.assertEqual(response["headers"]["cache-control"], "no-store")
        method, params, expires = fake.calls[-1]
        self.assertEqual(method, "get_object")
        self.assertEqual(params["Key"], f"context-files/{LINK_ID}.bin")
        self.assertEqual(expires, 5 * 60)
        self.assertTrue(response["headers"]["location"].startswith("https://uploads.test/context-files/"))

    def test_file_is_gone_after_exactly_30_days(self):
        with self.assertRaises(RouteError) as caught:
            self.file(FakeS3(created=NOW - timedelta(days=30)))
        self.assertEqual(caught.exception.status_code, 410)
        self.assertEqual(caught.exception.code, "link_expired")

    def test_missing_file_and_bad_ids_are_404(self):
        with self.assertRaises(RouteError) as missing:
            self.file(FakeS3(missing=True))
        self.assertEqual(missing.exception.status_code, 404)
        for bad in ["../secrets", "ABCDEF0123456789ABCDEF0123456789", "short", ""]:
            with self.subTest(bad=bad), self.assertRaises(RouteError) as caught:
                self.file(FakeS3(created=NOW), link_id=bad)
            self.assertEqual(caught.exception.status_code, 404)

    def test_page_hands_the_fragment_to_the_app_and_never_reads_it_server_side(self):
        response = context_link.handle_get_context_link_page(
            LINK_ID, s3_client=FakeS3(created=NOW), bucket_name="forge-uploads-test", now=NOW
        )
        self.assertEqual(response["statusCode"], 200)
        html = response["body"]
        self.assertIn("forge://context/import?link=", html)
        self.assertIn("window.location.hash", html)
        self.assertIn(f'href="{LINK_ID}/file"', html)
        headers = response["headers"]
        self.assertEqual(headers["referrer-policy"], "no-referrer")
        self.assertEqual(headers["cache-control"], "no-store")
        self.assertEqual(headers["x-frame-options"], "DENY")
        csp = headers["content-security-policy"]
        self.assertIn("default-src 'none'", csp)
        script = re.search(r"<script>(.*?)</script>", html, re.S).group(1)
        digest = base64.b64encode(hashlib.sha256(script.encode()).digest()).decode()
        self.assertIn(f"'sha256-{digest}'", csp, "The CSP allows exactly the inline script")
        style = re.search(r"<style>(.*?)</style>", html, re.S).group(1)
        style_digest = base64.b64encode(hashlib.sha256(style.encode()).digest()).decode()
        self.assertIn(f"'sha256-{style_digest}'", csp)

    def test_page_says_expired_after_30_days(self):
        response = context_link.handle_get_context_link_page(
            LINK_ID, s3_client=FakeS3(created=NOW - timedelta(days=31)), bucket_name="forge-uploads-test", now=NOW
        )
        self.assertEqual(response["statusCode"], 410)
        self.assertIn("expired", response["body"])
        self.assertNotIn("forge://", response["body"])

    def test_public_routes_need_no_sign_in_and_fail_closed_without_a_bucket(self):
        os.environ["UPLOADS_BUCKET_NAME"] = ""
        previous = os.environ.pop("FORGE_ALLOW_ANON_TEST_USER", None)
        if previous is not None:
            self.addCleanup(os.environ.__setitem__, "FORGE_ALLOW_ANON_TEST_USER", previous)
        page = handler(event("GET", f"/context/link/{LINK_ID}"), None)
        self.assertEqual(page["statusCode"], 503)
        self.assertTrue(page["headers"]["content-type"].startswith("text/html"))
        file = handler(event("GET", f"/context/link/{LINK_ID}/file"), None)
        self.assertEqual(file["statusCode"], 503)
        self.assertEqual(body(file)["code"], "uploads_unconfigured")
        other = handler(event("GET", f"/context/link/{LINK_ID}/other"), None)
        self.assertEqual(other["statusCode"], 404)

    def test_base_url_comes_from_config_or_the_request(self):
        os.environ["PUBLIC_API_BASE_URL"] = "https://links.forge.test/"
        self.assertEqual(context_link.public_base_url({}), "https://links.forge.test")
        os.environ.pop("PUBLIC_API_BASE_URL")
        self.assertEqual(
            context_link.public_base_url({"requestContext": {"domainName": "abc.execute-api.test", "stage": "$default"}}),
            "https://abc.execute-api.test",
        )
        self.assertEqual(
            context_link.public_base_url({"requestContext": {"domainName": "abc.execute-api.test", "stage": "prod"}}),
            "https://abc.execute-api.test/prod",
        )


if __name__ == "__main__":
    unittest.main()
