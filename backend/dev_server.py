#!/usr/bin/env python3
"""Local HTTP server wrapping the Lambda handler — runs at http://127.0.0.1:3001."""

from __future__ import annotations

import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from backend._paths import ensure_lambda_on_path

ensure_lambda_on_path()

from handler import handler  # noqa: E402

from http.server import ThreadingHTTPServer  # noqa: E402

from stream_server import StreamingHandler  # noqa: E402

PORT = int(os.getenv("PORT", "3001"))
HOST = os.getenv("HOST", "127.0.0.1")


class ForgeDevHandler(StreamingHandler):
    """The same HTTP front the streaming Lambda runs behind the Web Adapter,
    so `curl -N -X POST .../ai/chat/stream` shows frames arriving one at a time."""

    lambda_handler = staticmethod(handler)


def main() -> None:
    server = ThreadingHTTPServer((HOST, PORT), ForgeDevHandler)
    print(f"Forge dev server listening on http://{HOST}:{PORT}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down.")
        server.server_close()


if __name__ == "__main__":
    main()
