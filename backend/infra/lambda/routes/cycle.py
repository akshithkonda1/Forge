from __future__ import annotations

import os
import re
import uuid
from datetime import datetime, timedelta, timezone

from cycle_crypto import CycleCryptoError, upload_contract
from http_responses import RouteError, ok

# Ciphertext only. Key never arrives here. Objects expire in a day.
_MAX_PDF_BYTES = 2 * 1024 * 1024
_PUT_EXPIRES = 15 * 60
_GET_EXPIRES = 24 * 60 * 60
_PREFIX = "cycle-reports/"
_SAFE_USER = re.compile(r"[^A-Za-z0-9._-]+")
_CIPHER_TYPE = "application/octet-stream"


def handle_post_cycle_report_upload(
    user_id: str,
    body: dict,
    *,
    s3_client=None,
    bucket_name: str | None = None,
    now: datetime | None = None,
) -> dict:
    """Mint a presigned PUT/GET for a client-encrypted Cycle report.

    The Lambda never receives plaintext. Dynamo is not written. The object
    is AES-256-GCM ciphertext (``application/octet-stream``) under SSE-KMS.
    Lifecycle on ``cycle-reports/`` expires it within 24 hours. The key
    stays on the device.
    """
    content_type = (body.get("contentType") or "").strip() or _CIPHER_TYPE
    if content_type != _CIPHER_TYPE:
        raise RouteError(400, "Only application/octet-stream ciphertext is accepted.")
    if body.get("encrypted") is not True and str(body.get("encrypted") or "").lower() != "true":
        raise RouteError(400, "encrypted=true is required. The server never sees plaintext.")
    try:
        contract = upload_contract(body)
    except CycleCryptoError as exc:
        raise RouteError(400, str(exc)) from exc

    try:
        byte_length = int(body.get("byteLength") or 0)
    except (TypeError, ValueError) as exc:
        raise RouteError(400, "byteLength must be an integer.") from exc
    if byte_length <= 0 or byte_length > _MAX_PDF_BYTES:
        raise RouteError(400, f"PDF must be between 1 and {_MAX_PDF_BYTES} bytes.")

    bucket = bucket_name or os.getenv("UPLOADS_BUCKET_NAME")
    if not bucket:
        raise RouteError(
            503,
            "We can't make a link right now. You can still share the report from this iPhone.",
            code="uploads_unconfigured",
        )

    client = s3_client or _s3_client()
    safe_user = _SAFE_USER.sub("-", user_id)[:64] or "user"
    key = f"{_PREFIX}{safe_user}/{uuid.uuid4().hex}.bin"
    stamp = now or datetime.now(timezone.utc)
    expires_at = stamp + timedelta(seconds=_GET_EXPIRES)
    kms_key = os.getenv("UPLOADS_KMS_KEY_ARN")

    put_params = {
        "Bucket": bucket,
        "Key": key,
        "ContentType": _CIPHER_TYPE,
        "ServerSideEncryption": "aws:kms",
        # The box never arrives here, so this cannot prove the bytes are a
        # vault box. It does bind the PUT to the hash and the length the
        # phone named after sealing. A different body fails the signature.
        "ContentMD5": contract["contentMd5"],
        "ContentLength": contract["byteLength"],
        "Metadata": contract["metadata"],
    }
    if kms_key:
        put_params["SSEKMSKeyId"] = kms_key

    put_url = client.generate_presigned_url(
        "put_object",
        Params=put_params,
        ExpiresIn=_PUT_EXPIRES,
    )
    get_url = client.generate_presigned_url(
        "get_object",
        Params={
            "Bucket": bucket,
            "Key": key,
            "ResponseContentDisposition": 'attachment; filename="forge-cycle-report.bin"',
            "ResponseContentType": _CIPHER_TYPE,
        },
        ExpiresIn=_GET_EXPIRES,
    )

    return ok(
        {
            "putUrl": put_url,
            "getUrl": get_url,
            "expiresAt": expires_at.replace(microsecond=0).isoformat().replace("+00:00", "Z"),
            "objectKey": key,
            "expiresInSeconds": _GET_EXPIRES,
            "cipher": contract["cipher"],
            "keyBits": contract["keyBits"],
            "boxVersion": contract["boxVersion"],
            "contentMd5": contract["contentMd5"],
        }
    )


def _s3_client():
    from aws_todo import aws_enabled

    # TODO(aws): unset fails closed. No live S3/KMS without an explicit config.
    if not aws_enabled():
        raise RouteError(
            503,
            "We can't make a link right now. You can still share the report from this iPhone.",
            code="uploads_unconfigured",
        )
    try:
        import boto3
        from aws_clients import client_config

        config = client_config()
    except ModuleNotFoundError as exc:
        raise RouteError(
            503,
            "We can't make a link right now. You can still share the report from this iPhone.",
            code="s3_unavailable",
        ) from exc
    region = os.getenv("AWS_REGION") or os.getenv("AWS_DEFAULT_REGION") or "us-east-1"
    return boto3.client("s3", region_name=region, config=config)


_ALLOWED_OVU_TESTS = frozenset(
    {"negative", "lhSurge", "estrogenSurge", "positive", "indeterminate", "unknown"}
)
_ALLOWED_MUCUS = frozenset({"dry", "sticky", "creamy", "watery", "eggWhite", "unknown"})
_ALLOWED_AUDIENCES = frozenset({"personal", "partner"})
_MAX_SERIES_ITEMS = 60
_MAX_TAG_ITEMS = 40


def _pick(body: dict, camel: str, snake: str):
    if camel in body:
        return body.get(camel)
    return body.get(snake)


def _validate_iso_date(raw, field_name: str) -> str | None:
    if raw is None or raw == "":
        return None
    if not isinstance(raw, str):
        raise RouteError(400, f"{field_name} must be an ISO date string (YYYY-MM-DD).")
    text = raw.strip()
    if len(text) != 10:
        raise RouteError(400, f"{field_name} must be formatted as YYYY-MM-DD.")
    try:
        from datetime import date as _date

        _date.fromisoformat(text)
    except ValueError as exc:
        raise RouteError(400, f"{field_name} is not a valid calendar date.") from exc
    return text


def _validate_number_list(raw, field_name: str) -> list[float] | None:
    if raw is None:
        return None
    if not isinstance(raw, list):
        raise RouteError(400, f"{field_name} must be a list of numbers.")
    if len(raw) > _MAX_SERIES_ITEMS:
        raise RouteError(400, f"{field_name} may contain at most {_MAX_SERIES_ITEMS} entries.")
    out: list[float] = []
    for item in raw:
        if isinstance(item, bool) or not isinstance(item, (int, float)):
            raise RouteError(400, f"{field_name} entries must be numbers.")
        out.append(float(item))
    return out


def _validate_string_list(raw, field_name: str) -> list[str] | None:
    if raw is None:
        return None
    if not isinstance(raw, list):
        raise RouteError(400, f"{field_name} must be a list of strings.")
    if len(raw) > _MAX_TAG_ITEMS:
        raise RouteError(400, f"{field_name} may contain at most {_MAX_TAG_ITEMS} entries.")
    out: list[str] = []
    for item in raw:
        if not isinstance(item, str):
            raise RouteError(400, f"{field_name} entries must be strings.")
        trimmed = item.strip()
        if trimmed:
            out.append(trimmed[:48])
    return out


def _validate_optional_float(raw, field_name: str) -> float | None:
    if raw is None:
        return None
    if isinstance(raw, bool) or not isinstance(raw, (int, float)):
        raise RouteError(400, f"{field_name} must be a number.")
    import math

    value = float(raw)
    if not math.isfinite(value):
        raise RouteError(400, f"{field_name} must be a finite number.")
    return value


def _validate_optional_bool(raw, field_name: str) -> bool | None:
    if raw is None:
        return None
    if not isinstance(raw, bool):
        raise RouteError(400, f"{field_name} must be a boolean.")
    return raw


def handle_post_cycle_predict(user_id: str, body: dict) -> dict:
    """Stateless, calibrated Cycle Health forecast for ARIA.

    Pure request-scoped computation — never writes cycle history, biometrics,
    or rate-limit counters to DynamoDB. Returns either the personal forecast
    envelope or, when ``audience="partner"``, a strictly redacted partner view.
    """
    _ = user_id  # Verified by JWT in handler; never persisted.
    if not isinstance(body, dict):
        raise RouteError(400, "Request body must be a JSON object.")

    audience = str(body.get("audience") or "personal").strip().lower()
    if audience not in _ALLOWED_AUDIENCES:
        raise RouteError(400, "audience must be 'personal' or 'partner'.")

    cycle_lengths = _validate_number_list(_pick(body, "cycleLengths", "cycle_lengths"), "cycleLengths")
    bleed_durations = _validate_number_list(
        _pick(body, "bleedDurations", "bleed_durations"), "bleedDurations"
    )

    raw_day = _pick(body, "dayInCycle", "day_in_cycle")
    day_in_cycle: int | None = None
    if raw_day is not None:
        if isinstance(raw_day, bool) or not isinstance(raw_day, int):
            raise RouteError(400, "dayInCycle must be an integer between 1 and 180.")
        if raw_day < 1 or raw_day > 180:
            raise RouteError(400, "dayInCycle must be between 1 and 180.")
        day_in_cycle = raw_day

    last_period_start = _validate_iso_date(
        _pick(body, "lastPeriodStart", "last_period_start"), "lastPeriodStart"
    )
    as_of_date = _validate_iso_date(_pick(body, "asOfDate", "as_of_date"), "asOfDate")

    symptoms = _validate_string_list(body.get("symptoms"), "symptoms")
    moods = _validate_string_list(body.get("moods"), "moods")

    bio_raw = body.get("biometrics")
    if bio_raw is not None and not isinstance(bio_raw, dict):
        raise RouteError(400, "biometrics must be a JSON object.")
    bio = bio_raw if isinstance(bio_raw, dict) else {}

    rhr_delta = _validate_optional_float(
        _pick(bio, "restingHrDeltaBpm", "resting_hr_delta_bpm")
        if ("restingHrDeltaBpm" in bio or "resting_hr_delta_bpm" in bio)
        else _pick(body, "restingHrDeltaBpm", "resting_hr_delta_bpm"),
        "restingHrDeltaBpm",
    )
    hrv_delta = _validate_optional_float(
        _pick(bio, "hrvDeltaPct", "hrv_delta_pct")
        if ("hrvDeltaPct" in bio or "hrv_delta_pct" in bio)
        else _pick(body, "hrvDeltaPct", "hrv_delta_pct"),
        "hrvDeltaPct",
    )
    temp_delta = _validate_optional_float(
        _pick(bio, "tempDeltaC", "temp_delta_c")
        if ("tempDeltaC" in bio or "temp_delta_c" in bio)
        else _pick(body, "tempDeltaC", "temp_delta_c"),
        "tempDeltaC",
    )

    ovu_test = _pick(body, "ovulationTest", "ovulation_test")
    if ovu_test is not None:
        if not isinstance(ovu_test, str) or ovu_test.strip() not in _ALLOWED_OVU_TESTS:
            raise RouteError(400, "ovulationTest is not a recognized value.")
        ovu_test = ovu_test.strip()

    mucus = _pick(body, "mucusQuality", "mucus_quality")
    if mucus is not None:
        if not isinstance(mucus, str) or mucus.strip() not in _ALLOWED_MUCUS:
            raise RouteError(400, "mucusQuality is not a recognized value.")
        mucus = mucus.strip()

    is_bleeding = _validate_optional_bool(_pick(body, "isBleeding", "is_bleeding"), "isBleeding")
    hormonal = (
        _validate_optional_bool(
            _pick(body, "hormonalContraception", "hormonal_contraception"),
            "hormonalContraception",
        )
        or False
    )
    newest_first = (
        _validate_optional_bool(_pick(body, "newestFirst", "newest_first"), "newestFirst") or False
    )

    from aria_core import predictive

    forecast = predictive.forecast_cycle_rhythm(
        predictive.CycleRhythmInput(
            cycle_lengths=cycle_lengths,
            bleed_durations=bleed_durations,
            day_in_cycle=day_in_cycle,
            last_period_start=last_period_start,
            as_of_date=as_of_date,
            symptoms=symptoms,
            moods=moods,
            resting_hr_delta_bpm=rhr_delta,
            hrv_delta_pct=hrv_delta,
            temp_delta_c=temp_delta,
            ovulation_test=ovu_test,
            mucus_quality=mucus,
            is_bleeding=is_bleeding,
            hormonal_contraception=hormonal,
            newest_first=newest_first,
        )
    )
    if audience == "partner":
        return ok(forecast.to_partner_dict())
    return ok(forecast.to_dict())

