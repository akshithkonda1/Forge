"""Sleep environment photos stay on the phone.

Form-check vision already refuses an upload with 451. This route does the
same: a bedroom photo is never decoded and never sent to Bedrock.
"""

import base64
import json
import os
import unittest

import _bootstrap

_bootstrap.load()

from handler import handler  # noqa: E402
from aria_core import aria_engine  # noqa: E402


def event(method, path, body=None, *, user_id=None):
    payload = {
        "requestContext": {"http": {"method": method, "path": path}},
        "queryStringParameters": {},
        "headers": {},
    }
    if user_id:
        payload["requestContext"]["authorizer"] = {"jwt": {"claims": {"sub": user_id}}}
    if body is not None:
        payload["body"] = json.dumps(body)
    return payload


def body_of(response):
    return json.loads(response["body"])


TINY_JPEG_BASE64 = base64.b64encode(b"\xff\xd8\xff\xdb\x00fake-jpeg-bytes").decode("ascii")


class SleepEnvironmentCheckAuthTests(unittest.TestCase):

    _GUARDED = ("ENVIRONMENT", "FORGE_ALLOW_ANON_TEST_USER")

    def setUp(self):
        self._saved = {k: os.environ.get(k) for k in self._GUARDED}

    def tearDown(self):
        for key, value in self._saved.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value

    def test_production_refuses_an_unauthenticated_check(self):
        os.environ["ENVIRONMENT"] = "production"
        os.environ.pop("FORGE_ALLOW_ANON_TEST_USER", None)
        resp = handler(
            event("POST", "/sleep/environment-check", {"image_base64": TINY_JPEG_BASE64}),
            None,
        )
        self.assertEqual(resp["statusCode"], 401)

    def test_a_spoofed_body_user_id_cannot_override_the_token(self):
        resp = handler(
            event("POST", "/sleep/environment-check",
                  {"image_base64": TINY_JPEG_BASE64, "user_id": "someone-else"}, user_id="u1"),
            None,
        )
        self.assertEqual(resp["statusCode"], 403)


class SleepEnvironmentCheckValidationTests(unittest.TestCase):

    def test_a_photo_is_refused_before_it_is_decoded(self):
        resp = handler(
            event("POST", "/sleep/environment-check",
                  {"image_base64": TINY_JPEG_BASE64}, user_id="u1"),
            None,
        )
        self.assertEqual(resp["statusCode"], 451)
        payload = body_of(resp)
        self.assertEqual(payload["code"], "sleep_environment_on_device")
        self.assertNotIn("assessment", payload)

    def test_a_missing_image_is_still_refused(self):
        resp = handler(event("POST", "/sleep/environment-check", {}, user_id="u1"), None)
        self.assertEqual(resp["statusCode"], 451)

    def test_an_oversized_frame_is_refused_before_the_route_reads_it(self):
        huge = "A" * 400_001
        resp = handler(
            event("POST", "/sleep/environment-check", {"image_base64": huge}, user_id="u1"), None
        )
        self.assertEqual(resp["statusCode"], 413)

    def test_malformed_base64_never_reaches_a_decoder(self):
        resp = handler(
            event("POST", "/sleep/environment-check", {"image_base64": "not-base64!!"}, user_id="u1"),
            None,
        )
        self.assertEqual(resp["statusCode"], 451)
        self.assertEqual(body_of(resp)["code"], "sleep_environment_on_device")


class SleepEnvironmentCheckLiveTests(unittest.TestCase):

    def test_bedrock_on_still_does_not_send_the_photo(self):
        called = {"vision": 0}

        def fake_converse_vision(model_id, system, user, image_bytes, image_format):
            called["vision"] += 1
            return "The lamp by the bed is the brightest thing in frame."

        original = aria_engine._default_converse_vision
        original_enabled = aria_engine.bedrock_enabled
        aria_engine._default_converse_vision = fake_converse_vision
        aria_engine.bedrock_enabled = lambda: True
        try:
            resp = handler(
                event("POST", "/sleep/environment-check",
                      {"image_base64": TINY_JPEG_BASE64}, user_id="u1"),
                None,
            )
        finally:
            aria_engine._default_converse_vision = original
            aria_engine.bedrock_enabled = original_enabled

        self.assertEqual(resp["statusCode"], 451)
        self.assertEqual(called["vision"], 0)
        self.assertNotIn("assessment", body_of(resp))


if __name__ == "__main__":
    unittest.main()
