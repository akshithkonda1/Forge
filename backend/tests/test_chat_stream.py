"""``POST /ai/chat/stream`` and the HTTP front that flushes it."""

from __future__ import annotations

import http.client
import json
import os
import threading
import time
import unittest
from unittest.mock import patch

import _bootstrap

_bootstrap.load()

import stream_server  # noqa: E402
from handler import handler  # noqa: E402
from routes import aria_stream  # noqa: E402
from storage import dynamodb  # noqa: E402
from test_backend_handler import event  # noqa: E402


def parse_sse(text: str) -> list[tuple[str, dict]]:
    events = []
    for frame in text.split("\n\n"):
        name, data = None, None
        for line in frame.splitlines():
            if line.startswith("event: "):
                name = line[len("event: "):]
            elif line.startswith("data: "):
                data = json.loads(line[len("data: "):])
        if name:
            events.append((name, data))
    return events


class SentenceSplitTests(unittest.TestCase):
    def test_pieces_join_back_to_the_original_text(self):
        samples = [
            "",
            "One.",
            "First thing. Second thing! Third?  Fourth\nwith a break. Trailing",
            "Sleep was 6.5 h. Not 7. e.g. this one.",
            "What I notice\nQuick one first. One next step\nTell me more?",
        ]
        for text in samples:
            self.assertEqual("".join(aria_stream.split_for_stream(text)), text)

    def test_a_decimal_point_is_not_a_sentence_end(self):
        self.assertEqual(aria_stream.split_for_stream("You slept 6.5 hours."), ["You slept 6.5 hours."])


class StreamRouteTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ.pop("ARIA_BEDROCK_ENABLED", None)

    def _post(self, route, payload, user_id="stream-user"):
        return handler(event("POST", route, payload, user_id=user_id), None)

    def test_stream_carries_exactly_the_reply_ai_chat_gives(self):
        payload = {"message": "How should I train today?"}
        plain = json.loads(self._post("/ai/chat", payload, user_id="a")["body"])
        response = self._post("/ai/chat/stream", payload, user_id="b")
        self.assertEqual(response["statusCode"], 200)
        self.assertTrue(response["headers"]["content-type"].startswith("text/event-stream"))
        events = parse_sse(response["body"])
        self.assertEqual(events[0], ("start", {}))
        self.assertEqual(events[-1][0], "done")
        deltas = [data for name, data in events if name == "delta"]
        self.assertEqual([d["index"] for d in deltas], list(range(len(deltas))))
        final = events[-1][1]
        # The streamed text is the finished reply, nothing more and nothing less.
        self.assertEqual("".join(d["text"] for d in deltas), final["message"])
        self.assertEqual(final["message"], plain["message"])
        self.assertEqual(final["response_type"], plain["response_type"])

    def test_errors_keep_their_status_and_json_shape(self):
        response = self._post("/ai/chat/stream", {"message": ""})
        self.assertEqual(response["statusCode"], 400)
        self.assertEqual(response["headers"]["content-type"], "application/json")

    def test_stream_cannot_act_for_another_user(self):
        response = self._post("/ai/chat/stream", {"message": "hi", "user_id": "someone-else"})
        self.assertEqual(response["statusCode"], 403)

    def test_stream_shares_the_chat_rate_limit(self):
        from security import enforce_user_rate_limit

        for _ in range(60):
            enforce_user_rate_limit("stream-user", action="aria-chat", limit=60)
        self.assertEqual(self._post("/ai/chat/stream", {"message": "hi"})["statusCode"], 429)

    def test_stream_is_paused_by_the_kill_switch(self):
        with patch("handler.is_aria_paused", return_value=True):
            response = self._post("/ai/chat/stream", {"message": "hi"})
        self.assertEqual(response["statusCode"], 503)


class TrustedContextTests(unittest.TestCase):
    CLAIMS = json.dumps({"authorizer": {"claims": {"sub": "real-user"}}})

    def test_header_is_ignored_outside_the_web_adapter(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("AWS_LWA_INVOKE_MODE", None)
            self.assertIsNone(stream_server.trusted_request_context([self.CLAIMS]))

    def test_header_is_used_behind_the_web_adapter(self):
        env = {"AWS_LWA_INVOKE_MODE": "response_stream", "AWS_LAMBDA_FUNCTION_NAME": "forge-dev-stream"}
        with patch.dict(os.environ, env):
            context = stream_server.trusted_request_context([self.CLAIMS])
            self.assertEqual(context["authorizer"]["claims"]["sub"], "real-user")

    def test_two_copies_or_garbage_are_refused(self):
        env = {"AWS_LWA_INVOKE_MODE": "response_stream", "AWS_LAMBDA_FUNCTION_NAME": "forge-dev-stream"}
        with patch.dict(os.environ, env):
            for values in ([self.CLAIMS, self.CLAIMS], ["not json"], ["[1,2]"]):
                with self.assertRaises(ValueError):
                    stream_server.trusted_request_context(values)

    def test_no_header_means_no_identity_not_an_error(self):
        # The adapter's readiness probe carries no request context.
        env = {"AWS_LWA_INVOKE_MODE": "response_stream", "AWS_LAMBDA_FUNCTION_NAME": "forge-dev-stream"}
        with patch.dict(os.environ, env):
            self.assertIsNone(stream_server.trusted_request_context([]))

    def test_behind_the_adapter_health_is_ready_and_user_routes_need_claims(self):
        env = {
            "AWS_LWA_INVOKE_MODE": "response_stream",
            "AWS_LAMBDA_FUNCTION_NAME": "forge-prod-chat-stream",
            "ENVIRONMENT": "prod",
            "FORGE_REQUEST_LOG": "0",
        }
        with patch.dict(os.environ, env):
            probe = stream_server.build_event("GET", "/health", {}, b"", stream_server.trusted_request_context([]))
            self.assertEqual(handler(probe, None)["statusCode"], 200)

            anonymous = stream_server.build_event(
                "POST", "/ai/chat/stream", {}, b'{"message":"hi"}', stream_server.trusted_request_context([])
            )
            self.assertEqual(handler(anonymous, None)["statusCode"], 401)

            signed_in = stream_server.build_event(
                "POST", "/ai/chat/stream", {}, b'{"message":"hi"}',
                stream_server.trusted_request_context([self.CLAIMS]),
            )
            self.assertEqual(handler(signed_in, None)["statusCode"], 200)

    def test_event_carries_claims_and_drops_the_raw_header(self):
        built = stream_server.build_event(
            "POST",
            "/ai/chat/stream?x=1",
            {"X-Amzn-Request-Context": self.CLAIMS, "X-Forge-Timezone": "America/Chicago"},
            b'{"message":"hi"}',
            json.loads(self.CLAIMS),
        )
        self.assertEqual(built["requestContext"]["http"], {"method": "POST", "path": "/ai/chat/stream"})
        self.assertEqual(built["requestContext"]["authorizer"]["claims"]["sub"], "real-user")
        self.assertNotIn("x-amzn-request-context", built["headers"])
        self.assertEqual(built["headers"]["x-forge-timezone"], "America/Chicago")
        self.assertEqual(built["queryStringParameters"], {"x": "1"})


class StreamingServerTests(unittest.TestCase):
    """The real server on a loopback port, with a stand-in Lambda handler."""

    def _serve(self, lambda_handler):
        server = stream_server.make_server("127.0.0.1", 0, lambda_handler, access_log=False)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(thread.join, 2)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return server.server_address[1]

    def _request(self, port, method, path, payload=None):
        connection = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        data = json.dumps(payload).encode() if payload is not None else None
        connection.request(method, path, body=data, headers={"content-type": "application/json"})
        response = connection.getresponse()
        text = response.read().decode("utf-8")
        connection.close()
        return response, text

    @staticmethod
    def _sse_reply(text="Hello there. All good."):
        reply = {"message": text, "response_type": "coaching"}
        return {
            "statusCode": 200,
            "headers": {"content-type": aria_stream.SSE_CONTENT_TYPE, "x-request-id": "rid-1"},
            "body": "".join(aria_stream.chat_events(reply)),
        }

    def test_ordinary_routes_pass_straight_through(self):
        seen = {}

        def fake(ev, _ctx):
            seen.update(ev)
            return {"statusCode": 201, "headers": {"content-type": "application/json"}, "body": '{"ok":true}'}

        port = self._serve(fake)
        response, text = self._request(port, "POST", "/workouts/logs?days=3", {"workout": {}})
        self.assertEqual(response.status, 201)
        self.assertEqual(json.loads(text), {"ok": True})
        self.assertEqual(seen["requestContext"]["http"], {"method": "POST", "path": "/workouts/logs"})
        self.assertEqual(seen["queryStringParameters"], {"days": "3"})
        self.assertEqual(json.loads(seen["body"]), {"workout": {}})

    def test_stream_route_is_sent_chunked_frame_by_frame(self):
        port = self._serve(lambda ev, ctx: self._sse_reply())
        response, text = self._request(port, "POST", "/ai/chat/stream", {"message": "hi"})
        self.assertEqual(response.status, 200)
        self.assertEqual(response.getheader("Transfer-Encoding"), "chunked")
        self.assertTrue(response.getheader("Content-Type").startswith("text/event-stream"))
        self.assertEqual(response.getheader("x-request-id"), "rid-1")
        names = [name for name, _ in parse_sse(text)]
        self.assertEqual(names, ["start", "delta", "delta", "done"])

    def test_slow_reply_gets_keepalives_then_the_frames(self):
        def slow(ev, ctx):
            time.sleep(0.5)
            return self._sse_reply()

        with patch.object(stream_server, "KEEPALIVE_AFTER_SECONDS", 0.05), patch.object(
            stream_server, "KEEPALIVE_EVERY_SECONDS", 0.1
        ):
            port = self._serve(slow)
            response, text = self._request(port, "POST", "/ai/chat/stream", {"message": "hi"})
        self.assertEqual(response.status, 200)
        self.assertGreaterEqual(text.count(": keepalive"), 2)
        self.assertEqual([name for name, _ in parse_sse(text)][-1], "done")

    def test_fast_error_keeps_its_real_status(self):
        def refuse(ev, ctx):
            return {"statusCode": 429, "headers": {"content-type": "application/json"},
                    "body": '{"message":"Too many requests.","code":"rate_limited"}'}

        port = self._serve(refuse)
        response, text = self._request(port, "POST", "/ai/chat/stream", {"message": "hi"})
        self.assertEqual(response.status, 429)
        self.assertEqual(json.loads(text)["code"], "rate_limited")

    def test_late_error_arrives_as_an_error_event(self):
        def slow_refusal(ev, ctx):
            time.sleep(0.3)
            return {"statusCode": 503, "headers": {"content-type": "application/json"},
                    "body": '{"message":"ARIA is paused","error":"aria_paused"}'}

        with patch.object(stream_server, "KEEPALIVE_AFTER_SECONDS", 0.05), patch.object(
            stream_server, "KEEPALIVE_EVERY_SECONDS", 0.1
        ):
            port = self._serve(slow_refusal)
            response, text = self._request(port, "POST", "/ai/chat/stream", {"message": "hi"})
        self.assertEqual(response.status, 200)  # headers were already sent
        name, data = parse_sse(text)[-1]
        self.assertEqual(name, "error")
        self.assertEqual(data["status"], 503)

    def test_a_crashing_handler_never_leaks_its_message(self):
        def boom(ev, ctx):
            raise RuntimeError("secret-table-name")

        port = self._serve(boom)
        response, text = self._request(port, "POST", "/ai/chat/stream", {"message": "hi"})
        self.assertEqual(response.status, 500)
        self.assertNotIn("secret-table-name", text)

    def test_oversized_request_is_refused(self):
        port = self._serve(lambda ev, ctx: self._sse_reply())
        connection = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        connection.putrequest("POST", "/ai/chat/stream")
        connection.putheader("Content-Length", str(stream_server.MAX_REQUEST_BYTES + 1))
        connection.endheaders()
        response = connection.getresponse()
        self.assertEqual(response.status, 413)
        connection.close()

    def test_real_handler_end_to_end(self):
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        port = self._serve(handler)
        response, text = self._request(port, "POST", "/ai/chat/stream", {"message": "How should I train today?"})
        self.assertEqual(response.status, 200)
        events = parse_sse(text)
        self.assertEqual(events[-1][0], "done")
        self.assertEqual(
            "".join(d["text"] for n, d in events if n == "delta"), events[-1][1]["message"]
        )


if __name__ == "__main__":
    unittest.main()
