"""Encrypted account-export links.

The phone seals the archive. This route only ever sees ciphertext. A link
lives at most 30 days. The first consume deletes the object. A departure
export tells the phone to erase the account after that download. A
transparency export deletes the ciphertext and leaves the account in place.
"""

from __future__ import annotations

import os
import re
import uuid
from datetime import datetime, timedelta, timezone

from http_responses import RouteError, ok
from storage import dynamodb

_MAX_BYTES = 8 * 1024 * 1024
_PUT_EXPIRES = 15 * 60
_LINK_SECONDS = 30 * 24 * 60 * 60
_PREFIX = "account-exports/"
_SAFE_USER = re.compile(r"[^A-Za-z0-9._-]+")
_EXPORT_ID = re.compile(r"[0-9a-f]{32}")
_DAY = re.compile(r"\d{4}-\d{2}-\d{2}")
_CIPHER_TYPE = "application/octet-stream"
_PURPOSES = frozenset({"transparency", "departure"})


def handle_post_account_export(
    user_id: str,
    body: dict,
    *,
    s3_client=None,
    bucket_name: str | None = None,
    now: datetime | None = None,
) -> dict:
    purpose = (body.get("purpose") or "").strip().lower()
    if purpose not in _PURPOSES:
        raise RouteError(400, "purpose must be transparency or departure.")
    content_type = (body.get("contentType") or "").strip() or _CIPHER_TYPE
    if content_type != _CIPHER_TYPE:
        raise RouteError(400, "Only application/octet-stream ciphertext is accepted.")
    if body.get("encrypted") is not True and str(body.get("encrypted") or "").lower() != "true":
        raise RouteError(400, "encrypted=true is required. The server never sees plaintext.")

    try:
        byte_length = int(body.get("byteLength") or 0)
    except (TypeError, ValueError) as exc:
        raise RouteError(400, "byteLength must be an integer.") from exc
    if byte_length <= 0 or byte_length > _MAX_BYTES:
        raise RouteError(400, f"Export must be between 1 and {_MAX_BYTES} bytes.")

    through = (body.get("membershipThroughDay") or "").strip()
    if not _valid_day(through):
        raise RouteError(400, "membershipThroughDay must be YYYY-MM-DD.")

    bucket = bucket_name or os.getenv("UPLOADS_BUCKET_NAME")
    if not bucket:
        raise RouteError(
            503,
            "Temporary links are unavailable. Save the file from this iPhone.",
            code="uploads_unconfigured",
        )

    client = s3_client or _s3_client()
    export_id = uuid.uuid4().hex
    safe_user = _SAFE_USER.sub("-", user_id)[:64] or "user"
    key = f"{_PREFIX}{safe_user}/{export_id}.bin"
    stamp = now or datetime.now(timezone.utc)
    expires_at = stamp + timedelta(seconds=_LINK_SECONDS)
    kms_key = os.getenv("UPLOADS_KMS_KEY_ARN")

    put_params = {
        "Bucket": bucket,
        "Key": key,
        "ContentType": _CIPHER_TYPE,
        "ContentLength": byte_length,
        "ServerSideEncryption": "aws:kms",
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
            "ResponseContentDisposition": 'attachment; filename="forge-account-export.bin"',
            "ResponseContentType": _CIPHER_TYPE,
        },
        ExpiresIn=_LINK_SECONDS,
    )

    dynamodb.put_item(
        {
            "pk": f"USER#{user_id}",
            "sk": f"EXPORT#{export_id}",
            "objectKey": key,
            "bucket": bucket,
            "purpose": purpose,
            "membershipThroughDay": through,
            "expiresAt": expires_at.replace(microsecond=0).isoformat().replace("+00:00", "Z"),
            "consumed": False,
        }
    )

    return ok(
        {
            "putUrl": put_url,
            "getUrl": get_url,
            "exportId": export_id,
            "expiresAt": expires_at.replace(microsecond=0).isoformat().replace("+00:00", "Z"),
            "expiresInSeconds": _LINK_SECONDS,
            "erasesAccountOnDownload": purpose == "departure",
        }
    )


def handle_post_account_export_consume(
    user_id: str,
    body: dict,
    *,
    s3_client=None,
    now: datetime | None = None,
) -> dict:
    export_id = (body.get("exportId") or "").strip()
    if not _EXPORT_ID.fullmatch(export_id):
        raise RouteError(400, "exportId is required.")

    item = dynamodb.get_item(f"USER#{user_id}", f"EXPORT#{export_id}")
    if not item:
        raise RouteError(404, "That export is not on this account.", code="export_missing")
    if item.get("consumed"):
        raise RouteError(410, "That export was already downloaded.", code="export_consumed")

    expires_at = _parse_time(item.get("expiresAt"))
    stamp = now or datetime.now(timezone.utc)
    if expires_at is not None and stamp >= expires_at:
        _destroy_ciphertext(s3_client, item, require_present=False)
        dynamodb.delete_item(f"USER#{user_id}", f"EXPORT#{export_id}")
        raise RouteError(410, "That link has ended.", code="export_expired")

    _destroy_ciphertext(s3_client, item, require_present=True)
    item["consumed"] = True
    dynamodb.put_item(item)
    purpose = item.get("purpose") or ""
    return ok(
        {
            "destroyed": True,
            "eraseAccount": purpose == "departure",
            "exportId": export_id,
        }
    )


def _valid_day(value: str) -> bool:
    if not _DAY.fullmatch(value):
        return False
    try:
        datetime.strptime(value, "%Y-%m-%d")
    except ValueError:
        return False
    return True


def _safe_export_key(key: str) -> bool:
    if not key.startswith(_PREFIX) or ".." in key or "//" in key or not key.endswith(".bin"):
        return False
    rest = key[len(_PREFIX):]
    return "/" in rest and not rest.endswith("/")


def _destroy_ciphertext(s3_client, item: dict, *, require_present: bool) -> None:
    """Remove every version of the ciphertext.

    The uploads bucket is versioned. ``delete_object`` without a version id
    only writes a delete marker, and the bytes stay until the noncurrent
    expiration. A missing object is not "destroyed" when the caller still
    needs the upload to have landed: the presigned PUT would otherwise
    recreate the file after this route said it was gone.
    """
    bucket = item.get("bucket") or os.getenv("UPLOADS_BUCKET_NAME")
    key = item.get("objectKey")
    if not bucket or not isinstance(key, str) or not _safe_export_key(key):
        raise RouteError(
            500,
            "Could not destroy the encrypted file.",
            code="export_destroy_failed",
        )
    client = s3_client or _s3_client()
    # A versionless delete_object only writes a delete marker on this bucket.
    # Reporting that as destroyed leaves the ciphertext. Refuse unless we can
    # list versions and then see none.
    if not hasattr(client, "list_object_versions"):
        raise RouteError(
            500,
            "Could not destroy the encrypted file.",
            code="export_destroy_failed",
        )
    removed = _delete_all_versions(client, bucket, key)
    if require_present and removed == 0:
        raise RouteError(
            409,
            "The encrypted file is not uploaded yet.",
            code="export_not_uploaded",
        )
    if _list_versions(client, bucket, key):
        raise RouteError(
            500,
            "Could not destroy the encrypted file.",
            code="export_destroy_failed",
        )


def _delete_all_versions(client, bucket: str, key: str) -> int:
    removed = 0
    key_marker = None
    version_marker = None
    for _ in range(20):
        kwargs = {"Bucket": bucket, "Prefix": key}
        if key_marker is not None:
            kwargs["KeyMarker"] = key_marker
            kwargs["VersionIdMarker"] = version_marker
        page = client.list_object_versions(**kwargs)
        for entry in (page.get("Versions") or []) + (page.get("DeleteMarkers") or []):
            if entry.get("Key") != key:
                continue
            version_id = entry.get("VersionId")
            if not version_id:
                raise RouteError(
                    500,
                    "Could not destroy the encrypted file.",
                    code="export_destroy_failed",
                )
            client.delete_object(Bucket=bucket, Key=key, VersionId=version_id)
            removed += 1
        if not page.get("IsTruncated"):
            return removed
        key_marker = page.get("NextKeyMarker")
        version_marker = page.get("NextVersionIdMarker")
        if not key_marker or not version_marker:
            break
    raise RouteError(
        500,
        "Could not destroy the encrypted file.",
        code="export_destroy_failed",
    )


def _list_versions(client, bucket: str, key: str) -> list:
    page = client.list_object_versions(Bucket=bucket, Prefix=key)
    if page.get("IsTruncated"):
        raise RouteError(
            500,
            "Could not destroy the encrypted file.",
            code="export_destroy_failed",
        )
    found = []
    for entry in (page.get("Versions") or []) + (page.get("DeleteMarkers") or []):
        if entry.get("Key") == key:
            found.append(entry.get("VersionId"))
    return found


def _parse_time(value) -> datetime | None:
    if not value or not isinstance(value, str):
        return None
    text = value.replace("Z", "+00:00")
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed


def _s3_client():
    from aws_todo import aws_enabled

    if not aws_enabled():
        raise RouteError(
            503,
            "Temporary links are unavailable. Save the file from this iPhone.",
            code="uploads_unconfigured",
        )
    try:
        import boto3
        from aws_clients import client_config

        config = client_config()
    except ModuleNotFoundError as exc:
        raise RouteError(
            503,
            "Temporary links are unavailable. Save the file from this iPhone.",
            code="s3_unavailable",
        ) from exc
    region = os.getenv("AWS_REGION") or os.getenv("AWS_DEFAULT_REGION") or "us-east-1"
    return boto3.client("s3", region_name=region, config=config)
