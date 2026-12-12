"""``POST /ai/chat/stream`` — the chat reply as Server-Sent Events.

What is streamed is the **finished, checked reply**, sentence by sentence. It
is not the model's raw token stream, and that is deliberate: everything that
makes a reply safe to show (guidance banding, the speak guard, safety rails,
vault scrubbing) runs on the whole text in ``routes.aria.handle_post_ai_chat``.
Forwarding tokens as the model produces them would put words in front of a
person before any of that had seen them.

So this endpoint changes the transport, not the pipeline: same request body,
same gates, same reply. Events, in order:

* ``start``  — the request was accepted.
* ``delta``  — ``{"index": n, "text": "<one sentence>"}``, zero or more.
* ``done``   — the complete ``/ai/chat`` response object.
* ``error``  — only on the streaming transport, when a failure happens after
  the response has already started.

Behind the HTTP API this arrives as one buffered ``text/event-stream`` body
(API Gateway HTTP APIs cannot stream). Served by ``stream_server.py`` on a
streaming-capable front it is flushed frame by frame, with keep-alive comments
while ARIA is still thinking, which lifts the 15-second ceiling on a reply.
"""

from __future__ import annotations

import json
import re
from typing import Any, Iterator

SSE_CONTENT_TYPE = "text/event-stream; charset=utf-8"

# A sentence ends at ., ! or ? followed by whitespace. Line breaks are kept
# with the sentence before them so a client can append deltas verbatim.
_SENTENCE_END = re.compile(r"(?<=[.!?])\s+")


def sse_event(event: str, data: dict[str, Any]) -> str:
    """One SSE frame. JSON keeps ``data`` on a single line."""
    return f"event: {event}\ndata: {json.dumps(data, separators=(',', ':'))}\n\n"


def split_for_stream(text: str) -> list[str]:
    """Sentence-sized pieces that concatenate back to exactly ``text``."""
    if not text:
        return []
    pieces: list[str] = []
    start = 0
    for found in _SENTENCE_END.finditer(text):
        pieces.append(text[start:found.end()])
        start = found.end()
    if start < len(text):
        pieces.append(text[start:])
    return pieces


def chat_events(reply: dict[str, Any]) -> Iterator[str]:
    """SSE frames for one finished chat reply."""
    yield sse_event("start", {})
    for index, piece in enumerate(split_for_stream(str(reply.get("message") or ""))):
        yield sse_event("delta", {"index": index, "text": piece})
    yield sse_event("done", reply)


def handle_post_ai_chat_stream(body: dict[str, Any], *, user_id: str) -> dict:
    from routes import aria

    # Runs the whole chat pipeline first. Any RouteError it raises leaves as
    # an ordinary JSON error with its own status, before a single frame exists.
    result = aria.handle_post_ai_chat(body, user_id=user_id)
    if int(result.get("statusCode", 200)) != 200:
        return result
    reply = json.loads(result["body"])
    return {
        "statusCode": 200,
        "headers": {"content-type": SSE_CONTENT_TYPE, "cache-control": "no-store"},
        "body": "".join(chat_events(reply)),
    }
