"""HTTP front for the Lambda handler that can flush a response as it is written.

A Python Lambda cannot stream a response on its own: response streaming is
native only to Node.js, and other managed runtimes get it through the AWS
Lambda Web Adapter, which runs an ordinary web server inside the function and
relays what it writes. This module is that web server. It is stdlib only, like
the rest of the Lambda package.

It adds no routing or policy of its own. Every request is turned into the
same API Gateway event shape the Lambda handler already takes and handed to
``handler.handler``, so the kill switch, auth, rate limits and the health-leak
guard apply exactly as they do behind the HTTP API. What it changes is how the
answer is written:

* A ``text/event-stream`` reply is flushed one SSE frame at a time.
* If a reply is not ready within ``KEEPALIVE_AFTER_SECONDS``, the response is
  opened and SSE comments are sent every ``KEEPALIVE_EVERY_SECONDS`` until it
  is. That keeps the connection alive past the point a buffered API would
  have given up.

The local dev server (``backend/dev_server.py``) uses the same class, so the
streaming route can be exercised with ``curl -N`` on a laptop.
"""

from __future__ import annotations

import contextvars
import json
import os
import queue
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, urlparse

# Header the Lambda Web Adapter uses to pass the invoke event's requestContext
# (which carries the API Gateway authorizer's verified claims) to the web app.
REQUEST_CONTEXT_HEADER = "x-amzn-request-context"

KEEPALIVE_AFTER_SECONDS = 2.0
KEEPALIVE_EVERY_SECONDS = 5.0
MAX_REQUEST_BYTES = 512 * 1024

_STREAM_SUFFIX = "/stream"


def behind_web_adapter() -> bool:
    """True only inside a Lambda that the Web Adapter is fronting."""
    return bool(os.getenv("AWS_LWA_INVOKE_MODE")) and bool(os.getenv("AWS_LAMBDA_FUNCTION_NAME"))


def trusted_request_context(header_values: list[str]) -> dict[str, Any] | None:
    """The adapter-supplied requestContext, or ``None`` if it cannot be trusted.

    The header is only meaningful behind the Web Adapter, which writes it from
    the invoke event. Anywhere else it is client input and is ignored.

    No header at all is not an error: the adapter's own readiness probe has
    none, and a request without it simply has no identity (every route but
    the public ones then answers 401). More than one is refused: it would
    mean a caller's own copy travelled alongside the adapter's, and there is
    no safe way to pick between them.
    """
    if not behind_web_adapter() or not header_values:
        return None
    if len(header_values) > 1:
        raise ValueError("ambiguous request context")
    try:
        context = json.loads(header_values[0])
    except (TypeError, ValueError) as exc:
        raise ValueError("unreadable request context") from exc
    if not isinstance(context, dict):
        raise ValueError("unreadable request context")
    return context


def build_event(method: str, raw_path: str, headers: dict[str, str], body: bytes,
                request_context: dict[str, Any] | None) -> dict[str, Any]:
    """An API Gateway HTTP API v2-shaped event for ``handler.handler``."""
    parsed = urlparse(raw_path)
    path = parsed.path.rstrip("/") or "/"
    context: dict[str, Any] = {"http": {"method": method, "path": path}}
    authorizer = (request_context or {}).get("authorizer")
    if isinstance(authorizer, dict):
        context["authorizer"] = authorizer
    event: dict[str, Any] = {
        "requestContext": context,
        "headers": {key.lower(): value for key, value in headers.items()
                    if key.lower() != REQUEST_CONTEXT_HEADER},
        "queryStringParameters": {
            key: values[0] for key, values in parse_qs(parsed.query).items() if values
        },
    }
    if body:
        event["body"] = body.decode("utf-8", errors="replace")
    return event


def sse_frames(body: str) -> list[str]:
    """Split a buffered SSE body back into frames, each ending in a blank line."""
    return [frame + "\n\n" for frame in body.split("\n\n") if frame]


class StreamingHandler(BaseHTTPRequestHandler):
    """Serves every method by dispatching to the Lambda handler."""

    protocol_version = "HTTP/1.1"
    lambda_handler = None  # set by make_server(); a class attribute so tests can inject one
    access_log = True

    def log_message(self, format: str, *args) -> None:  # noqa: A002 - stdlib signature
        # Inside Lambda the handler's own request line is the record.
        if type(self).access_log and not behind_web_adapter():
            sys.stdout.write(f"[dev] {self.address_string()} - {format % args}\n")

    # -- request -----------------------------------------------------------------

    def _read_body(self) -> bytes | None:
        try:
            length = int(self.headers.get("Content-Length", "0") or 0)
        except ValueError:
            length = 0
        if length > MAX_REQUEST_BYTES:
            return None
        return self.rfile.read(length) if length > 0 else b""

    def _dispatch(self) -> None:
        body = self._read_body()
        if body is None:
            # The body was not read, so this connection cannot be reused.
            self.close_connection = True
            self._write_plain(413, {"message": "Request body too large."})
            return
        try:
            request_context = trusted_request_context(
                self.headers.get_all(REQUEST_CONTEXT_HEADER) or []
            )
        except ValueError:
            self._write_plain(400, {"message": "Bad request."})
            return

        event = build_event(self.command, self.path, dict(self.headers.items()), body, request_context)
        path = event["requestContext"]["http"]["path"]
        if path.endswith(_STREAM_SUFFIX):
            self._serve_stream(event)
        else:
            self._write_response(self._invoke(event))

    def _invoke(self, event: dict[str, Any]) -> dict[str, Any]:
        return type(self).lambda_handler(event, None)

    # -- buffered responses --------------------------------------------------------

    def _write_plain(self, status: int, payload: dict[str, Any]) -> None:
        self._write_response({
            "statusCode": status,
            "headers": {"content-type": "application/json"},
            "body": json.dumps(payload),
        })

    def _write_response(self, response: dict[str, Any]) -> None:
        raw = response.get("body", "")
        if response.get("isBase64Encoded"):
            import base64

            data = base64.b64decode(raw)
        else:
            data = raw.encode("utf-8") if isinstance(raw, str) else bytes(raw)
        try:
            self.send_response(int(response.get("statusCode", 500)))
            for key, value in (response.get("headers") or {}).items():
                self.send_header(key, value)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass  # the client went away; there is nobody to tell

    # -- streamed responses ----------------------------------------------------------

    def _serve_stream(self, event: dict[str, Any]) -> None:
        """Run the handler on a worker and write its SSE reply as it lands."""
        results: queue.Queue = queue.Queue(maxsize=1)
        context = contextvars.copy_context()

        def work() -> None:
            try:
                results.put(("ok", context.run(self._invoke, event)))
            except Exception as exc:  # noqa: BLE001 - reported on the stream
                results.put(("error", exc))

        threading.Thread(target=work, daemon=True, name="forge-stream").start()

        try:
            outcome = results.get(timeout=KEEPALIVE_AFTER_SECONDS)
        except queue.Empty:
            outcome = None

        if outcome is not None:
            kind, value = outcome
            if kind == "ok" and self._is_event_stream(value):
                self._open_stream(value.get("headers") or {})
                self._write_frames(value)
                self._close_stream()
            elif kind == "ok":
                # A JSON error (401, 429, 503 ...) keeps its real status.
                self._write_response(value)
            else:
                self._write_plain(500, {"message": "Something went wrong on our side.",
                                        "code": "internal_error"})
            return

        # Not ready yet: open the stream now and hold it open.
        self._open_stream({})
        while True:
            try:
                kind, value = results.get(timeout=KEEPALIVE_EVERY_SECONDS)
                break
            except queue.Empty:
                if not self._write_chunk(": keepalive\n\n"):
                    return  # the client went away
        if kind == "ok" and self._is_event_stream(value):
            self._write_frames(value)
        elif kind == "ok":
            self._write_error_frame(value)
        else:
            self._write_chunk(_error_frame(500, {"message": "Something went wrong on our side.",
                                                 "code": "internal_error"}))
        self._close_stream()

    @staticmethod
    def _is_event_stream(response: dict[str, Any]) -> bool:
        content_type = str((response.get("headers") or {}).get("content-type", ""))
        return int(response.get("statusCode", 500)) == 200 and content_type.startswith("text/event-stream")

    def _open_stream(self, headers: dict[str, str]) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Accel-Buffering", "no")
        self.send_header("Transfer-Encoding", "chunked")
        request_id = headers.get("x-request-id")
        if request_id:
            self.send_header("x-request-id", request_id)
        self.end_headers()

    def _write_chunk(self, text: str) -> bool:
        data = text.encode("utf-8")
        try:
            self.wfile.write(f"{len(data):X}\r\n".encode("ascii") + data + b"\r\n")
            self.wfile.flush()
            return True
        except (BrokenPipeError, ConnectionResetError):
            return False

    def _write_frames(self, response: dict[str, Any]) -> None:
        for frame in sse_frames(str(response.get("body") or "")):
            if not self._write_chunk(frame):
                return

    def _write_error_frame(self, response: dict[str, Any]) -> None:
        try:
            payload = json.loads(response.get("body") or "{}")
        except ValueError:
            payload = {}
        self._write_chunk(_error_frame(int(response.get("statusCode", 500)), payload))

    def _close_stream(self) -> None:
        try:
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_GET(self) -> None:  # noqa: N802
        self._dispatch()

    def do_POST(self) -> None:  # noqa: N802
        self._dispatch()

    def do_PUT(self) -> None:  # noqa: N802
        self._dispatch()

    def do_PATCH(self) -> None:  # noqa: N802
        self._dispatch()

    def do_DELETE(self) -> None:  # noqa: N802
        self._dispatch()


def _error_frame(status: int, payload: dict[str, Any]) -> str:
    data = dict(payload) if isinstance(payload, dict) else {}
    data["status"] = status
    return f"event: error\ndata: {json.dumps(data, separators=(',', ':'))}\n\n"


def make_server(host: str, port: int, lambda_handler, *, access_log: bool = True) -> ThreadingHTTPServer:
    handler_class = type(
        "ForgeStreamingHandler",
        (StreamingHandler,),
        {"lambda_handler": staticmethod(lambda_handler), "access_log": access_log},
    )
    return ThreadingHTTPServer((host, port), handler_class)


def main() -> None:
    """Entry point inside Lambda: the Web Adapter forwards to this port."""
    from handler import handler

    # AWS_LWA_PORT is the adapter's name for the port; PORT is its older alias.
    port = int(os.getenv("AWS_LWA_PORT") or os.getenv("PORT") or "8080")
    make_server("127.0.0.1", port, handler).serve_forever()


if __name__ == "__main__":
    main()
