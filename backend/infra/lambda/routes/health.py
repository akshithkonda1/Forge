from __future__ import annotations

from http_responses import RouteError, ok
from services import normalization
from storage import dynamodb, keys

_VALID_METRIC_TYPES = {
    "steps",
    "active-calories",
    "hrv",
    "resting-heart-rate",
    "heart-rate",
    "sleep-stage",
    "body-weight",
    "distance",
    "vo2-max",
    "chronological-age",
    "biological-age",
    "fitness-age",
    "phenotypic-age",
    "vascular-age",
    "metabolic-age",
    "inner-age",
    "cardio-age",
    "hrv-age",
}

_VALID_SOURCES = {
    "apple-health",
    "oura",
    "whoop",
    "garmin",
    "strava",
    "manual",
    "ultrahuman",
    "withings",
    "inbody",
    "fitbit",
    "eight-sleep",
    "polar",
}


def handle_post_health_batch(user_id: str, body: dict) -> dict:
    metrics = body.get("metrics")
    if not isinstance(metrics, list):
        raise RouteError(400, "Request body must include a 'metrics' array.")

    accepted = 0
    rejected = 0
    errors = []

    for i, metric in enumerate(metrics):
        if not isinstance(metric, dict):
            rejected += 1
            errors.append({"message": f"metrics[{i}] must be an object."})
            continue

        metric_type = metric.get("metricType", "")
        source = metric.get("source", "")
        started_at = metric.get("startedAt", "")
        value = metric.get("value")

        if metric_type not in _VALID_METRIC_TYPES:
            rejected += 1
            errors.append({"message": f"metrics[{i}].metricType '{metric_type}' is not supported."})
            continue

        if source not in _VALID_SOURCES:
            rejected += 1
            errors.append({"message": f"metrics[{i}].source '{source}' is not supported."})
            continue

        if not started_at:
            rejected += 1
            errors.append({"message": f"metrics[{i}].startedAt is required."})
            continue

        if value is None:
            rejected += 1
            errors.append({"message": f"metrics[{i}].value is required."})
            continue

        # HealthKit-derived metrics are not stored. Count as rejected.
        rejected += 1
        errors.append({
            "message": "Health data always stays on device, never goes to a server.",
        })

    return ok({"accepted": accepted, "rejected": rejected, "errors": errors})
