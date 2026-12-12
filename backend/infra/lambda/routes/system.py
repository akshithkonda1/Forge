"""Routes that are about the service, not about a user's data."""

from __future__ import annotations

import os
from datetime import datetime, timezone

from http_responses import RouteError, error_response, ok
from security import is_production_like, redacted_health_payload


def handle_get_health() -> dict:
    """``GET /health`` (no auth). Never inventories infrastructure in production."""
    if is_production_like() and os.getenv("FORGE_HEALTH_VERBOSE", "").lower() not in {
        "1",
        "true",
        "yes",
    }:
        return ok(redacted_health_payload())
    from ai_router import bedrock_enabled, default_models, humanize_bytes

    models = default_models()
    return ok({
        "status": "ok",
        "service": "forge-backend",
        "environment": os.getenv("ENVIRONMENT", "unknown"),
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "resources": {
            "appDataTable": os.getenv("APP_DATA_TABLE_NAME"),
            "uploadsBucket": os.getenv("UPLOADS_BUCKET_NAME"),
            "userPoolId": os.getenv("USER_POOL_ID"),
        },
        "router": {
            "bedrockEnabled": bedrock_enabled(),
            "maxPackageBytes": 10 * 1024 * 1024 * 1024,
            "maxPackageHuman": humanize_bytes(10 * 1024 * 1024 * 1024),
            "defaultStartModel": {
                "slot": models[0].slot,
                "name": models[0].name,
                "modelId": models[0].model_id,
            },
            "models": [
                {"slot": m.slot, "name": m.name, "modelId": m.model_id}
                for m in models
            ],
        },
    })


def handle_post_ai_router(body: dict) -> dict:
    """``POST /ai/router``. The route table's precheck has already confirmed
    Bedrock is on, and the dispatcher has run the health-leak inspection on
    ``body`` — this route used to return before it, so a health payload reached
    Bedrock unguarded (BH-02)."""
    from ai_router import AIRouter, RouteRequest, RoutingError

    try:
        request = RouteRequest.from_payload(body)
        return ok(AIRouter().route(request))
    except RoutingError as exc:
        return error_response(RouteError(exc.status_code, exc.args[0]))
