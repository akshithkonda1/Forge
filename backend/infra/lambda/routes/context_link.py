"""30-day context-file links.

"Delete local data" can save a Forge context file behind a temporary link.
The phone encrypts the file with a random key before upload (AES-GCM). The
key and nonce live only in the link's URL fragment (``#k=…&n=…``), which a
browser never sends to a server, so this backend only ever holds ciphertext
it cannot read. That keeps the privacy policy's promise: health data never
reaches Forge's servers in readable form.

Three routes:

- ``POST /context/link-upload`` (signed in): mints a 15-minute presigned PUT
  for ciphertext under ``context-files/<id>.bin`` and returns the link.
- ``GET /context/link/{id}`` (public): a small page that hands the link,
  fragment included, to the Forge app (``forge://context/import``), or
  downloads the encrypted file.
- ``GET /context/link/{id}/file`` (public): checks the object is under 30 days
  old and redirects to a 5-minute presigned GET.

S3 presigned URLs can't last 30 days (SigV4 caps them at 7, and the Lambda
role's temporary credentials cap them further), which is why the link points
here and each open mints a fresh short URL. A lifecycle rule on
``context-files/`` deletes the objects; this route enforces the exact 30 days.
Nothing is written to DynamoDB.
"""

from __future__ import annotations

import base64
import hashlib
import os
import re
import secrets
from datetime import datetime, timedelta, timezone

from responses import RouteError, ok

MAX_BYTES = 25 * 1024 * 1024
LIFETIME = timedelta(days=30)
PUT_EXPIRES = 15 * 60
GET_EXPIRES = 5 * 60
PREFIX = "context-files/"
CIPHER_TYPE = "application/octet-stream"
_LINK_ID = re.compile(r"^[0-9a-f]{32}$")
UNAVAILABLE = "Temporary links are unavailable. Save the context file to Files instead."


def handle_post_context_link_upload(
    user_id: str,
    body: dict,
    *,
    base_url: str,
    s3_client=None,
    bucket_name: str | None = None,
    now: datetime | None = None,
) -> dict:
    """Mint an upload slot for an encrypted context file and its 30-day link."""
    if not user_id:
        raise RouteError(401, "Sign in to create a link.")
    content_type = (body.get("contentType") or "").strip() or CIPHER_TYPE
    if content_type != CIPHER_TYPE:
        raise RouteError(400, "Only application/octet-stream ciphertext is accepted.")
    if body.get("encrypted") is not True and str(body.get("encrypted") or "").lower() != "true":
        raise RouteError(400, "encrypted=true is required. The server never sees plaintext.")
    try:
        byte_length = int(body.get("byteLength") or 0)
    except (TypeError, ValueError) as exc:
        raise RouteError(400, "byteLength must be an integer.") from exc
    if byte_length <= 0 or byte_length > MAX_BYTES:
        raise RouteError(400, f"The file must be between 1 and {MAX_BYTES} bytes.")

    bucket = bucket_name or os.getenv("UPLOADS_BUCKET_NAME")
    if not bucket:
        raise RouteError(503, UNAVAILABLE, code="uploads_unconfigured")

    client = s3_client or _s3_client()
    link_id = secrets.token_hex(16)
    put_params = {
        "Bucket": bucket,
        "Key": object_key(link_id),
        "ContentType": CIPHER_TYPE,
        "ContentLength": byte_length,
        "ServerSideEncryption": "aws:kms",
    }
    kms_key = os.getenv("UPLOADS_KMS_KEY_ARN")
    if kms_key:
        put_params["SSEKMSKeyId"] = kms_key
    put_url = client.generate_presigned_url("put_object", Params=put_params, ExpiresIn=PUT_EXPIRES)

    stamp = now or datetime.now(timezone.utc)
    return ok(
        {
            "id": link_id,
            "putUrl": put_url,
            "linkUrl": f"{base_url.rstrip('/')}/context/link/{link_id}",
            "expiresAt": _iso(stamp + LIFETIME),
            "expiresInSeconds": int(LIFETIME.total_seconds()),
        }
    )


def handle_get_context_link_file(
    link_id: str,
    *,
    s3_client=None,
    bucket_name: str | None = None,
    now: datetime | None = None,
) -> dict:
    """Redirect to a short-lived download of the ciphertext, if still live."""
    if not _LINK_ID.match(link_id or ""):
        raise RouteError(404, "This link doesn't exist.", code="link_not_found")
    bucket = bucket_name or os.getenv("UPLOADS_BUCKET_NAME")
    if not bucket:
        raise RouteError(503, UNAVAILABLE, code="uploads_unconfigured")
    client = s3_client or _s3_client()
    _require_live(client, bucket, link_id, now or datetime.now(timezone.utc))
    url = client.generate_presigned_url(
        "get_object",
        Params={
            "Bucket": bucket,
            "Key": object_key(link_id),
            "ResponseContentDisposition": 'attachment; filename="forge-context.bin"',
            "ResponseContentType": CIPHER_TYPE,
        },
        ExpiresIn=GET_EXPIRES,
    )
    return {
        "statusCode": 302,
        "headers": {
            "location": url,
            "cache-control": "no-store",
            "referrer-policy": "no-referrer",
        },
        "body": "",
    }


def handle_get_context_link_page(
    link_id: str,
    *,
    s3_client=None,
    bucket_name: str | None = None,
    now: datetime | None = None,
) -> dict:
    """The page the shared link opens. It never sees the key: the script
    reads the fragment in the browser and passes it straight to the app."""
    if not _LINK_ID.match(link_id or ""):
        return _page(404, _GONE_HTML.format(title="Link not found", text="This link doesn't exist."))
    bucket = bucket_name or os.getenv("UPLOADS_BUCKET_NAME")
    if not bucket:
        return _page(503, _GONE_HTML.format(title="Links unavailable", text="Temporary links are unavailable right now."))
    client = s3_client or _s3_client()
    try:
        _require_live(client, bucket, link_id, now or datetime.now(timezone.utc))
    except RouteError as exc:
        title = "Link expired" if exc.status_code == 410 else "Link not found"
        text = (
            "This link was valid for 30 days and has expired."
            if exc.status_code == 410
            else "This link doesn't exist or was removed."
        )
        return _page(exc.status_code, _GONE_HTML.format(title=title, text=text))
    return _page(200, _OPEN_HTML.replace("__FILE_HREF__", f"{link_id}/file"))


def object_key(link_id: str) -> str:
    return f"{PREFIX}{link_id}.bin"


def link_id_from_path(path: str, *, file: bool) -> str | None:
    """``/context/link/<id>`` or ``/context/link/<id>/file`` → ``<id>``."""
    pattern = r"^/context/link/([^/]+)/file$" if file else r"^/context/link/([^/]+)$"
    match = re.match(pattern, path or "")
    return match.group(1) if match else None


def public_base_url(event: dict) -> str:
    """Where links point. ``PUBLIC_API_BASE_URL`` wins; otherwise the API
    Gateway domain the request came in on, plus a named stage."""
    configured = (os.getenv("PUBLIC_API_BASE_URL") or "").strip()
    if configured:
        return configured.rstrip("/")
    context = (event or {}).get("requestContext") or {}
    domain = context.get("domainName") or ""
    if not domain:
        raise RouteError(503, UNAVAILABLE, code="link_base_unknown")
    stage = context.get("stage") or ""
    suffix = "" if stage in ("", "$default") else f"/{stage}"
    return f"https://{domain}{suffix}"


def _require_live(client, bucket: str, link_id: str, now: datetime) -> None:
    try:
        head = client.head_object(Bucket=bucket, Key=object_key(link_id))
    except Exception as exc:  # noqa: BLE001 - botocore ClientError 404/403 alike
        raise RouteError(404, "This link doesn't exist.", code="link_not_found") from exc
    created = head.get("LastModified")
    if not isinstance(created, datetime):
        raise RouteError(404, "This link doesn't exist.", code="link_not_found")
    if created.tzinfo is None:
        created = created.replace(tzinfo=timezone.utc)
    if now - created >= LIFETIME:
        raise RouteError(410, "This link has expired.", code="link_expired")


def _iso(moment: datetime) -> str:
    return moment.replace(microsecond=0).isoformat().replace("+00:00", "Z")


def _s3_client():
    from aws_todo import aws_enabled

    if not aws_enabled():
        raise RouteError(503, UNAVAILABLE, code="uploads_unconfigured")
    try:
        import boto3
        from aws_clients import client_config

        config = client_config()
    except ModuleNotFoundError as exc:
        raise RouteError(503, UNAVAILABLE, code="s3_unavailable") from exc
    region = os.getenv("AWS_REGION") or os.getenv("AWS_DEFAULT_REGION") or "us-east-1"
    return boto3.client("s3", region_name=region, config=config)


# --- Page -------------------------------------------------------------------

# Builds forge://context/import?link=<this page>#<fragment> in the browser.
# The fragment (the key) goes from the address bar to the app and nowhere else.
_OPEN_SCRIPT = (
    "(function(){"
    "var h=window.location.hash||'';"
    "var page=window.location.origin+window.location.pathname;"
    "var open=document.getElementById('open');"
    "var file=document.getElementById('file');"
    "if(!/[#&]k=[0-9a-f]{64}/.test(h)||!/[#&]n=[0-9a-f]{24}/.test(h)){"
    "document.getElementById('missing').hidden=false;open.hidden=true;return;}"
    "open.href='forge://context/import?link='+encodeURIComponent(page)+h;"
    "file.href=window.location.pathname+'/file';"
    "})();"
)
_SCRIPT_HASH = base64.b64encode(hashlib.sha256(_OPEN_SCRIPT.encode("utf-8")).digest()).decode("ascii")

_STYLE = (
    "body{font:17px -apple-system,system-ui,sans-serif;background:#0b0b0d;color:#f2f2f2;"
    "margin:0;padding:32px 20px;max-width:560px}"
    "a.button{display:block;text-align:center;padding:14px;border-radius:12px;margin:12px 0;"
    "text-decoration:none;font-weight:600}"
    "#open{background:#ff6a3d;color:#111}#file{border:1px solid #555;color:#f2f2f2}"
    "p{color:#c8c8c8;line-height:1.45}"
)
_STYLE_HASH = base64.b64encode(hashlib.sha256(_STYLE.encode("utf-8")).digest()).decode("ascii")

_OPEN_HTML = (
    "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
    "<meta name=\"robots\" content=\"noindex\">"
    "<title>Forge context file</title><style>" + _STYLE + "</style></head><body>"
    "<h1>Your Forge context file</h1>"
    "<p>This file is encrypted. The key is in this link, not on Forge's servers. "
    "Open it in Forge on your iPhone to import it.</p>"
    "<a class=\"button\" id=\"open\" href=\"#\">Open in Forge</a>"
    "<a class=\"button\" id=\"file\" href=\"__FILE_HREF__\">Download encrypted file</a>"
    "<p id=\"missing\" hidden>This link is missing its key. Use the full link exactly as Forge showed it.</p>"
    "<p>The link works for 30 days from when it was made. Anyone with the full link can open the file, "
    "so share it only with yourself.</p>"
    "<script>" + _OPEN_SCRIPT + "</script></body></html>"
)

_GONE_HTML = (
    "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
    "<meta name=\"robots\" content=\"noindex\">"
    "<title>{title}</title><style>" + _STYLE.replace("{", "{{").replace("}", "}}") + "</style></head><body>"
    "<h1>{title}</h1><p>{text}</p></body></html>"
)


def _page(status: int, html: str) -> dict:
    return {
        "statusCode": status,
        "headers": {
            "content-type": "text/html; charset=utf-8",
            "cache-control": "no-store",
            "referrer-policy": "no-referrer",
            "x-content-type-options": "nosniff",
            "x-frame-options": "DENY",
            "content-security-policy": (
                "default-src 'none'; "
                f"script-src 'sha256-{_SCRIPT_HASH}'; "
                f"style-src 'sha256-{_STYLE_HASH}'; "
                "base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
            ),
        },
        "body": html,
    }
