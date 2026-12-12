"""Account deletion and data export.

``DELETE /me`` removes everything the backend holds for the signed-in user:
every row in their DynamoDB partition, their uploaded objects, and then the
Cognito user itself. ``GET /me/export`` returns the same rows, a page at a
time, so a person can take their data with them first.

Order matters in the delete. Rows and objects go first and the identity goes
last: if the identity step fails the user can still sign in and retry, and
every step is safe to repeat. Deleting the identity first would leave data
behind with nobody able to ask for it to be removed.

Health samples are not part of this: they never leave the phone, so there is
nothing on the server to delete or export.
"""

from __future__ import annotations

import logging
import os
import re
from datetime import datetime, timezone
from typing import Any

from http_responses import RouteError, ok
from storage import dynamodb, keys

LOGGER = logging.getLogger("forge.account")

DEFAULT_EXPORT_PAGE = 200
MAX_EXPORT_PAGE = 500

# Counters and other bookkeeping the server keeps about a user, not data the
# user gave us. Deleted with the account; left out of an export.
_INTERNAL_PREFIXES = ("RATELIMIT#",)

_CURSOR = re.compile(r"[\x20-\x7e]{1,1024}")

_identity_client_cache: dict[str, Any] = {}
_s3_client_cache: dict[str, Any] = {}


def _boto_client(service: str, cache: dict[str, Any]):
    client = cache.get(service)
    if client is None:
        import boto3

        from aws_clients import client_config

        client = boto3.client(service, config=client_config())
        cache[service] = client
    return client


def _entity_kind(sk: str) -> str:
    """``WORKOUT#2026-...`` -> ``workout``; ``ARIA#VAULT#sleep#1`` -> ``aria.vault``."""
    parts = sk.split("#")
    if parts[0] == "ARIA" and len(parts) > 1:
        return f"aria.{parts[1].lower()}"
    return parts[0].lower()


def handle_get_me_export(user_id: str, query: dict[str, Any] | None = None) -> dict:
    """``GET /me/export?limit=200&cursor=<nextCursor>``."""
    params = query or {}
    try:
        limit = int(params.get("limit", DEFAULT_EXPORT_PAGE))
    except (TypeError, ValueError):
        limit = DEFAULT_EXPORT_PAGE
    limit = max(1, min(MAX_EXPORT_PAGE, limit))

    cursor = str(params.get("cursor") or "") or None
    if cursor is not None and not _CURSOR.fullmatch(cursor):
        raise RouteError(400, "'cursor' is not a valid cursor.", code="validation_error")

    rows, next_cursor = dynamodb.query_page(
        keys.user_pk(user_id), "", limit=limit, descending=False, cursor=cursor
    )
    items = []
    for row in rows:
        sk = str(row.get("sk") or "")
        if sk.startswith(_INTERNAL_PREFIXES):
            continue
        items.append({"kind": _entity_kind(sk), "key": sk, "data": keys.strip_reserved(row)})

    return ok(
        {
            "exportedAt": datetime.now(timezone.utc).isoformat(),
            "items": items,
            "nextCursor": next_cursor,
            "hasMore": next_cursor is not None,
        }
    )


def _delete_uploads(user_id: str, *, s3_client=None, bucket_name: str | None = None) -> dict[str, Any]:
    """Remove the user's server-minted uploads (cycle-report ciphertext).

    Objects the app wrote directly under ``private/<identity-id>/`` with its
    own Cognito identity credentials are not reachable from here: the Lambda
    only knows the user-pool ``sub``, not the identity-pool id. The client
    removes those itself before calling ``DELETE /me``.
    """
    from routes.cycle import _PREFIX, _SAFE_USER

    bucket = bucket_name or os.getenv("UPLOADS_BUCKET_NAME")
    if not bucket:
        return {"status": "skipped", "deleted": 0}

    safe_user = _SAFE_USER.sub("-", user_id)[:64]
    if not safe_user or safe_user != user_id:
        # The prefix is a lossy rewrite of this id, so it could also be some
        # other user's. Leave it to the one-day lifecycle rule rather than
        # delete objects that may not be this person's.
        return {"status": "skipped", "deleted": 0}

    client = s3_client or _boto_client("s3", _s3_client_cache)
    prefix = f"{_PREFIX}{safe_user}/"
    deleted = 0
    token: str | None = None
    while True:
        kwargs: dict[str, Any] = {"Bucket": bucket, "Prefix": prefix}
        if token:
            kwargs["ContinuationToken"] = token
        page = client.list_objects_v2(**kwargs)
        objects = [{"Key": entry["Key"]} for entry in page.get("Contents") or []]
        if objects:
            client.delete_objects(Bucket=bucket, Delete={"Objects": objects, "Quiet": True})
            deleted += len(objects)
        token = page.get("NextContinuationToken")
        if not token:
            break
    return {"status": "deleted", "deleted": deleted}


def _delete_identity(username: str, *, cognito_client=None, user_pool_id: str | None = None) -> str:
    pool = user_pool_id or os.getenv("USER_POOL_ID")
    if not pool:
        # Local dev and unit tests: there is no user pool to delete from.
        return "skipped"
    client = cognito_client or _boto_client("cognito-idp", _identity_client_cache)
    try:
        client.admin_delete_user(UserPoolId=pool, Username=username)
    except Exception as exc:  # noqa: BLE001 - classified below
        code = ((getattr(exc, "response", None) or {}).get("Error") or {}).get("Code")
        if code == "UserNotFoundException":
            # A retry after a partial success. Already gone is the goal.
            return "deleted"
        raise
    return "deleted"


def handle_delete_me(
    user_id: str,
    *,
    username: str | None = None,
    cognito_client=None,
    s3_client=None,
    bucket_name: str | None = None,
    user_pool_id: str | None = None,
) -> dict:
    """``DELETE /me`` — erase the account. Safe to call again after a failure."""
    # The Open Wearables lookup row lives outside the user's partition. Drop
    # it first, while the user's own row still says which one it is.
    from services.open_wearables.webhook import unlink_user

    unlink_user(user_id)
    removed_rows = dynamodb.delete_partition(keys.user_pk(user_id))

    try:
        uploads = _delete_uploads(user_id, s3_client=s3_client, bucket_name=bucket_name)
    except Exception as exc:  # noqa: BLE001 - reported to the client, not swallowed
        LOGGER.error("account_delete_uploads_failed error_type=%s", type(exc).__name__)
        raise RouteError(
            502,
            "Your data was removed, but stored files could not be. Try again to finish.",
            code="account_delete_incomplete",
        ) from exc

    try:
        identity = _delete_identity(
            username or user_id, cognito_client=cognito_client, user_pool_id=user_pool_id
        )
    except Exception as exc:  # noqa: BLE001 - reported to the client, not swallowed
        LOGGER.error("account_delete_identity_failed error_type=%s", type(exc).__name__)
        raise RouteError(
            502,
            "Your data was removed, but the sign-in could not be. Try again to finish.",
            code="account_delete_incomplete",
        ) from exc

    return ok(
        {
            "deleted": True,
            "items": removed_rows,
            "uploads": uploads,
            "identity": identity,
        }
    )
