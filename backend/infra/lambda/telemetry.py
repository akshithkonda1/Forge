"""One structured log line per request, with metrics embedded in it.

Before this the only record of a request was API Gateway's access log (status
and route key, no latency from inside the function) and whatever a route
happened to log. Diagnosing a slow or failing route meant guessing.

Each request now writes a single JSON line: request id, route template,
status, latency, cold start, and the model tokens it spent. The same line is
a CloudWatch Embedded Metric Format record, so CloudWatch extracts metrics
from it with no PutMetricData call and no extra latency.

Cost shape, on purpose: custom metrics bill per unique dimension value, so
the metric dimension is the route *class* (three values), not the route. Two
metrics across three classes plus the two token metrics stay inside the ten
custom metrics the free tier covers. Per-route numbers come from the log line
itself through the saved Logs Insights queries in ``infra/observability.tf``.

Nothing here logs a body, a header value or a raw user id.
"""

from __future__ import annotations

import hashlib
import json
import os
import sys
import time
from typing import Any

NAMESPACE = "Forge/Backend"

_TRUTHY = frozenset({"1", "true", "yes", "on"})
_FALSY = frozenset({"0", "false", "no", "off"})

# Metric dimension values. ``read`` and ``write`` share one class: the split
# is in the log line, and a class costs two custom metrics.
_ROUTE_CLASS = {"read": "data", "write": "data", "aria": "aria", "system": "system"}

_cold_start = True


def enabled() -> bool:
    """On inside Lambda, off elsewhere, and ``FORGE_REQUEST_LOG`` overrides both."""
    flag = (os.getenv("FORGE_REQUEST_LOG") or "").strip().lower()
    if flag in _TRUTHY:
        return True
    if flag in _FALSY:
        return False
    return bool((os.getenv("AWS_LAMBDA_FUNCTION_NAME") or "").strip())


def user_hash(user_id: str) -> str:
    """A stable, non-reversible tag so one person's requests can be grouped."""
    if not user_id:
        return ""
    return hashlib.sha256(user_id.encode("utf-8")).hexdigest()[:12]


def consume_cold_start() -> bool:
    """True for the first request an execution environment serves."""
    global _cold_start
    was_cold = _cold_start
    _cold_start = False
    return was_cold


def build_record(
    *,
    request_id: str,
    method: str,
    route: str,
    group: str,
    status: int,
    latency_ms: float,
    user_id: str = "",
    cold_start: bool = False,
    zone_source: str = "",
    model_usage: dict[str, int] | None = None,
) -> dict[str, Any]:
    usage = model_usage or {}
    route_class = _ROUTE_CLASS.get(group, "system")
    record: dict[str, Any] = {
        "_aws": {
            "Timestamp": int(time.time() * 1000),
            "CloudWatchMetrics": [
                {
                    "Namespace": NAMESPACE,
                    "Dimensions": [["RouteClass"]],
                    "Metrics": [
                        {"Name": "LatencyMs", "Unit": "Milliseconds"},
                        {"Name": "ServerErrors", "Unit": "Count"},
                    ],
                }
            ],
        },
        "event": "request",
        "requestId": request_id,
        "method": method,
        "route": route,
        "group": group,
        "RouteClass": route_class,
        "status": int(status),
        "LatencyMs": round(float(latency_ms), 2),
        "ServerErrors": 1 if int(status) >= 500 else 0,
        "coldStart": bool(cold_start),
        "user": user_hash(user_id),
        "timezoneSource": zone_source,
    }
    if usage.get("calls"):
        record["_aws"]["CloudWatchMetrics"].append(
            {
                "Namespace": NAMESPACE,
                "Dimensions": [["Service"]],
                "Metrics": [
                    {"Name": "BedrockInputTokens", "Unit": "Count"},
                    {"Name": "BedrockOutputTokens", "Unit": "Count"},
                ],
            }
        )
        record["Service"] = "forge-backend"
        record["BedrockInputTokens"] = int(usage.get("input", 0))
        record["BedrockOutputTokens"] = int(usage.get("output", 0))
        record["bedrockCalls"] = int(usage.get("calls", 0))
    return record


def record_request(**fields: Any) -> None:
    """Write the request line. Never raises: telemetry must not change a response."""
    if not enabled():
        return
    try:
        sys.stdout.write(json.dumps(build_record(**fields), separators=(",", ":")) + "\n")
        sys.stdout.flush()
    except Exception:  # noqa: BLE001 - see docstring
        pass
