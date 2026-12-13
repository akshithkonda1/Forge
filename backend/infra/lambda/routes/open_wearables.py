"""``POST /integrations/open-wearables/webhook`` — Open Wearables sync events.

All the work is in ``services.open_wearables.webhook``. This maps its outcome
onto what Svix expects: 2xx means delivered (including events deliberately
not stored), anything else is retried with backoff.
"""

from __future__ import annotations

from http_responses import RouteError, ok
from services.open_wearables import webhook


def handle_post_webhook(event: dict) -> dict:
    try:
        result = webhook.handle(event)
    except webhook.WebhookRejected as exc:
        # One message for every reason, so the response does not help anyone
        # tell a stale timestamp from a wrong key. The log has the reason.
        webhook.LOGGER.warning("open_wearables_webhook_rejected reason=%s", exc)
        raise RouteError(401, "Webhook signature is not valid.", code="invalid_signature") from exc
    return ok(result.summary())
