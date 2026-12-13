"""Scout's HTTP surface.

The process stays up. A full prompt is gated: anything health related wakes
Scout, other topics need a lookup cue. A query-only body is an
already-decided handoff: scrubbed again, then searched. The safety line
from guidance.py leads the answer so a client clip cannot drop it.
Self-harm tiers return the fixed 988 reply and never search. Rate limits
and lookup errors still return 200 with the line and a fixed source.
Pages and the mission are dumped when the run ends. Query text is never
logged.

Routes:
  POST /gate       {prompt|query} -> activate decision, no search
  POST /research   {prompt|query, topic?} -> brief, or activate=false
  GET  /healthz
"""

from __future__ import annotations

import hmac
import json
import logging
import os
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from .agent import Scout
from .gate import evaluate, from_handoff, safety_source, with_safety
from .retention import working_set

_log = logging.getLogger("forge.scout")

MAX_BODY_BYTES = 4096
MAX_CONCURRENT_JOBS = 4
PER_USER_PER_HOUR = 30
# Auth failures per source IP before that IP is refused outright for a
# while. Scout is internet-facing and the shared key is the only gate on
# direct calls, so guessing must be slow, visible, and self-limiting.
AUTH_FAILURE_LIMIT = 20
AUTH_FAILURE_WINDOW_SECONDS = 600
AUTH_BLOCK_SECONDS = 600


class RateLimiter:
    def __init__(self, *, per_hour: int = PER_USER_PER_HOUR, concurrent: int = MAX_CONCURRENT_JOBS, clock=time.monotonic) -> None:
        self._per_hour = per_hour
        self._clock = clock
        self._hits: dict[str, list[float]] = {}
        self._lock = threading.Lock()
        self._slots = threading.BoundedSemaphore(concurrent)

    def allow(self, user: str) -> bool:
        now = self._clock()
        with self._lock:
            window = [t for t in self._hits.get(user, []) if now - t < 3600]
            if len(window) >= self._per_hour:
                self._hits[user] = window
                return False
            window.append(now)
            self._hits[user] = window
            return True

    def acquire(self) -> bool:
        return self._slots.acquire(blocking=False)

    def release(self) -> None:
        self._slots.release()


def authorized(header_value: str | None, expected: str | None) -> bool:
    if not expected or not header_value:
        return False
    return hmac.compare_digest(header_value.encode(), expected.encode())


def parse_keys(raw: str | None) -> list[tuple[str, str]]:
    """Parse ``SCOUT_SHARED_KEYS``: comma-separated ``label:key`` or bare keys.

    Multiple keys exist so rotation overlaps instead of flag-days: deploy
    the new key alongside the old, move callers, then drop the old. Labels
    name the caller in logs; they are not secret. A bare key is labelled
    ``key``. Empty entries are ignored; no keys means fail-closed.
    """
    keys: list[tuple[str, str]] = []
    for entry in (raw or "").split(","):
        entry = entry.strip()
        if not entry:
            continue
        label, sep, key = entry.partition(":")
        if not sep:
            label, key = "key", entry
        label = "".join(ch for ch in label.strip() if ch.isalnum() or ch in "-_")[:32] or "key"
        key = key.strip()
        if key:
            keys.append((label, key))
    return keys


def authorize(header_value: str | None, keys: list[tuple[str, str]]) -> str | None:
    """Return the matching key's label, or None. Compares every key so the
    timing does not reveal which slot matched."""
    if not header_value or not keys:
        return None
    matched: str | None = None
    for label, key in keys:
        if hmac.compare_digest(header_value.encode(), key.encode()):
            matched = label
    return matched


class AuthThrottle:
    """Per-source-IP auth-failure throttle.

    After ``AUTH_FAILURE_LIMIT`` failures inside the window, the IP is
    refused (even with a correct key) until the block expires. A success
    clears the IP's failure history, so a caller who fat-fingers a key
    rotation is not punished once they present the right key.
    """

    def __init__(
        self,
        *,
        limit: int = AUTH_FAILURE_LIMIT,
        window_seconds: float = AUTH_FAILURE_WINDOW_SECONDS,
        block_seconds: float = AUTH_BLOCK_SECONDS,
        clock=time.monotonic,
    ) -> None:
        self._limit = limit
        self._window = window_seconds
        self._block_seconds = block_seconds
        self._clock = clock
        self._failures: dict[str, list[float]] = {}
        self._blocked_until: dict[str, float] = {}
        self._lock = threading.Lock()

    def blocked(self, ip: str) -> bool:
        now = self._clock()
        with self._lock:
            until = self._blocked_until.get(ip, 0.0)
            if until <= now:
                self._blocked_until.pop(ip, None)
                return False
            return True

    def record_failure(self, ip: str) -> tuple[int, bool]:
        """Record a failure; return (failures in window, newly blocked)."""
        now = self._clock()
        with self._lock:
            # Bound memory: an attacker rotating IPs must not grow the map
            # forever. Prune expired entries when it gets large.
            if len(self._failures) > 4096:
                self._failures = {
                    k: [t for t in v if now - t < self._window]
                    for k, v in self._failures.items()
                }
                self._failures = {k: v for k, v in self._failures.items() if v}
            window = [t for t in self._failures.get(ip, []) if now - t < self._window]
            window.append(now)
            self._failures[ip] = window
            newly_blocked = False
            if len(window) >= self._limit and self._blocked_until.get(ip, 0.0) <= now:
                self._blocked_until[ip] = now + self._block_seconds
                newly_blocked = True
            return len(window), newly_blocked

    def record_success(self, ip: str) -> None:
        with self._lock:
            self._failures.pop(ip, None)


def _log_safe(value: str) -> str:
    """Strip control characters so a request line cannot forge log entries.

    Command and path are client-controlled; without this, embedded CR/LF or
    ANSI escapes could fake log lines or hijack a terminal viewing the logs
    (CWE-117). Normal methods and paths pass through unchanged.
    """
    cleaned = "".join(ch for ch in value if ch.isprintable())
    return cleaned.replace("\r", "").replace("\n", "")


def make_handler(
    scout: Scout,
    limiter: RateLimiter,
    shared_key: str | list[tuple[str, str]] | None,
    brain_name: str,
    throttle: AuthThrottle | None = None,
):
    keys = shared_key if isinstance(shared_key, list) else parse_keys(shared_key)
    auth_throttle = throttle or AuthThrottle()

    class Handler(BaseHTTPRequestHandler):
        server_version = "ForgeScout/1.1"

        def _client_ip(self) -> str:
            # Scout is reachable only through Caddy (its port is never
            # published), and the Caddyfile overwrites X-Forwarded-For with
            # the real peer. Take the last entry if a chain ever appears —
            # that is the hop Caddy itself appended.
            forwarded = self.headers.get("x-forwarded-for") or ""
            ip = forwarded.rsplit(",", 1)[-1].strip() or self.client_address[0]
            return _log_safe(ip)[:64]

        def log_message(self, fmt: str, *args) -> None:
            safe_cmd = re.sub(r"[\x00-\x1f\x7f]", "", str(self.command or "")).replace("\r", "").replace("\n", "")
            safe_path = re.sub(r"[\x00-\x1f\x7f]", "", str(self.path or "").split("?", 1)[0]).replace("\r", "").replace("\n", "")
            _log.info("%s %s", safe_cmd, safe_path)

        def _send(self, status: int, payload: dict) -> None:
            body = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            if self.path == "/healthz":
                self._send(200, {"ok": True, "brain": brain_name})
                return
            self._send(404, {"message": "Not found."})

        def _read_body(self) -> dict | None:
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                length = -1
            if length <= 0 or length > MAX_BODY_BYTES:
                self._send(400, {"message": "Body must be JSON under 4 KB."})
                return None
            try:
                body = json.loads(self.rfile.read(length).decode("utf-8"))
            except (ValueError, UnicodeDecodeError):
                self._send(400, {"message": "Body must be JSON."})
                return None
            if not isinstance(body, dict):
                self._send(400, {"message": "Body must be a JSON object."})
                return None
            return body

        def _prompt(self, body: dict) -> str | None:
            raw = body.get("prompt") if isinstance(body.get("prompt"), str) else body.get("query")
            if not isinstance(raw, str) or not raw.strip():
                self._send(400, {"message": "Body must include a 'prompt' or 'query' string."})
                return None
            return raw

        def do_POST(self) -> None:
            path = self.path.split("?", 1)[0]
            if path not in ("/research", "/gate"):
                self._send(404, {"message": "Not found."})
                return
            ip = self._client_ip()
            if auth_throttle.blocked(ip):
                self._send(429, {"message": "Too many failed attempts."})
                return
            key_label = authorize(self.headers.get("x-scout-key"), keys)
            if key_label is None:
                failures, newly_blocked = auth_throttle.record_failure(ip)
                # The metric filter in scout.tf keys on "auth failure".
                _log.warning(
                    "auth failure ip=%s path=%s failures=%d%s",
                    ip, _log_safe(path), failures,
                    " blocked" if newly_blocked else "",
                )
                self._send(401, {"message": "Unauthorized."})
                return
            auth_throttle.record_success(ip)
            user = (self.headers.get("x-forge-user") or "anonymous").strip()[:128]
            body = self._read_body()
            if body is None:
                return
            prompt = self._prompt(body)
            if prompt is None:
                return
            # A full prompt is gated. A query-only body is an already-decided handoff.
            already = body.get("handoff") is True or not isinstance(body.get("prompt"), str)
            decision = from_handoff(prompt) if already and path == "/research" else evaluate(prompt)
            if path == "/gate" or not decision.activate:
                self._send(200, decision.as_dict())
                return
            safety = decision.safety
            source = safety_source(safety or "", tier=decision.tier)

            if safety and not decision.search:
                # Reviewed self-harm copy. Never search.
                self._send(200, {
                    "activate": True, "reason": decision.reason, "answer": safety,
                    "sources": [source], "confidence": 0.5,
                    "safety": safety, "tier": decision.tier,
                    "search": False, "actions": list(decision.actions),
                })
                return
            if decision.mission is None:
                self._send(200, decision.as_dict())
                return

            def refuse(status: int, message: str) -> None:
                if safety:
                    # A crisis never loses its safety line to a limit or an error.
                    # 200 with a fixed source, because both clients drop anything else.
                    self._send(200, {
                        "activate": True, "reason": decision.reason, "answer": safety,
                        "sources": [source], "confidence": 0.5,
                        "safety": safety, "tier": decision.tier, "message": message,
                    })
                    return
                self._send(status, {"message": message})

            if not limiter.allow(user):
                refuse(429, "Scout is resting — try again later.")
                return
            if not limiter.acquire():
                refuse(429, "Scout is busy — try again shortly.")
                return
            try:
                started = time.monotonic()
                with working_set() as held:
                    held.mission = decision.mission.question
                    brief = scout.research(held.mission, topic=str(body.get("topic") or ""))
                brief["activate"] = True
                brief["reason"] = decision.reason
                brief["mission"] = decision.mission.as_dict()
                if safety:
                    brief["answer"] = with_safety(str(brief.get("answer") or ""), safety)
                    brief["safety"] = safety
                    brief["tier"] = decision.tier
                    if not brief.get("sources"):
                        brief["sources"] = [source]
                _log.info(
                    "research key=%s brain=%s sources=%d cached=%s ms=%d",
                    key_label,
                    brief.get("brain"), len(brief.get("sources") or []), brief.get("cached"),
                    int((time.monotonic() - started) * 1000),
                )
                self._send(200, brief)
            except Exception:
                _log.exception("research failed")
                refuse(502, "Scout could not finish that lookup.")
            finally:
                limiter.release()

    return Handler


def serve(host: str = "0.0.0.0", port: int | None = None) -> None:
    from .brain import default_brain

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
    keys = parse_keys(os.getenv("SCOUT_SHARED_KEYS") or os.getenv("SCOUT_SHARED_KEY"))
    if not keys:
        _log.warning("No Scout shared key configured — every /research call will be refused (fail-closed).")
    brain = default_brain()
    scout = Scout(brain=brain)
    handler = make_handler(scout, RateLimiter(), keys, getattr(brain, "name", "rules"))
    port = port or int(os.getenv("SCOUT_PORT") or 8088)
    httpd = ThreadingHTTPServer((host, port), handler)
    _log.info("Scout listening on %s:%d (brain=%s)", host, port, getattr(brain, "name", "rules"))
    httpd.serve_forever()
