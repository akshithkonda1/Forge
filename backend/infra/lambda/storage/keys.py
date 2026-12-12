from __future__ import annotations

from typing import Any

# Attributes the server owns on every item. A client object merged into an
# item must never supply them: ``pk``/``sk`` choose whose row is written, and
# ``ttl`` decides when DynamoDB deletes it.
RESERVED_ATTRIBUTES = frozenset({"pk", "sk", "ttl"})


def owned_item(key: dict, attributes: dict[str, Any], *, ttl: int | None = None) -> dict[str, Any]:
    """Build an item whose key (and TTL) come from the server, never the payload.

    ``{**key, **client_object}`` lets a ``pk``/``sk`` inside the client object
    replace the key, so any signed-in user could overwrite any other user's
    row. Here reserved attributes are dropped from the payload and the key is
    applied last.
    """
    item = {k: v for k, v in attributes.items() if k not in RESERVED_ATTRIBUTES}
    item["pk"] = key["pk"]
    item["sk"] = key["sk"]
    if ttl is not None:
        item["ttl"] = int(ttl)
    return item


def strip_reserved(item: dict[str, Any]) -> dict[str, Any]:
    """An item as a client should see it: no key attributes, no TTL."""
    return {k: v for k, v in item.items() if k not in RESERVED_ATTRIBUTES}



def profile_key(user_id: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": "PROFILE"}


def connection_key(user_id: str, provider: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"CONNECTION#{provider}"}


def open_wearables_link_key(open_wearables_user_id: str) -> dict:
    """Open Wearables user id -> Forge user. Written only by server code
    (``services.open_wearables.webhook.link_user``), never from a request body."""
    return {"pk": f"OWUSER#{open_wearables_user_id}", "sk": "LINK"}


def open_wearables_user_link_key(user_id: str) -> dict:
    """The user's side of that link. In the user's partition, so account
    deletion removes it; not ``CONNECTION#``, so no client lists it."""
    return {"pk": f"USER#{user_id}", "sk": "LINK#open-wearables"}


def open_wearables_event_key(event_id: str) -> dict:
    """A webhook event already applied. Expires by TTL after the retry window."""
    return {"pk": f"OWEVENT#{event_id}", "sk": "SEEN"}


def metric_key(user_id: str, metric_type: str, started_at: str) -> dict:
    """Key shape of the retired health-metric rows.

    No route writes these any more (``POST /health/batch`` rejects every
    sample). The builder stays because the health-leak detector and its tests
    plant rows under this prefix to prove they are found and destroyed.
    """
    return {"pk": f"USER#{user_id}", "sk": f"METRIC#{metric_type}#{started_at}"}


def sleep_key(user_id: str, date: str, source: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"SLEEP#{date}#{source}"}


def workout_log_key(user_id: str, started_at: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"WORKOUT#{started_at}"}


def workout_plan_key(user_id: str, date: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"PLAN#{date}"}


def readiness_key(user_id: str, date: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"READINESS#{date}"}


def chat_message_key(user_id: str, thread_id: str, created_at: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"CHAT#{thread_id}#MSG#{created_at}"}


def user_pk(user_id: str) -> str:
    return f"USER#{user_id}"


def aria_context_key(user_id: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": "ARIA#CONTEXT"}


def aria_persona_key(user_id: str) -> dict:
    """Durable how-you-work model. Survives dummy-orchestrator removal."""
    return {"pk": f"USER#{user_id}", "sk": "ARIA#PERSONA"}


def aria_voice_profile_key(user_id: str) -> dict:
    """Selected Fish voice. Independent of ARIA#PERSONA / personality."""
    return {"pk": f"USER#{user_id}", "sk": "ARIA#VOICE_PROFILE"}


def aria_memory_settings_key(user_id: str) -> dict:
    """Dummy-offline Rowan contract: memory_enabled, disabled_folders,
    persona_enabled, tone, check_in. Not wired into CoachContextEngine.
    """
    return {"pk": f"USER#{user_id}", "sk": "ARIA#MEMORY_SETTINGS"}


def aria_body_snapshot_key(user_id: str) -> dict:
    """Last BodyModel projection so /ai/chat shares /ai/observe's ingested truth."""
    return {"pk": f"USER#{user_id}", "sk": "ARIA#BODY_SNAPSHOT"}


def weekly_review_key(user_id: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": "ARIA#WEEKLY_REVIEW"}


SHORT_TERM_MEMORY_PREFIX = "ARIA#STM#"


def aria_short_term_key(user_id: str, mem_id: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"{SHORT_TERM_MEMORY_PREFIX}{mem_id}"}


def aria_short_term_prefix() -> str:
    return SHORT_TERM_MEMORY_PREFIX


# Durable vault folder notes. STM may point at these; TTL on STM must not
# delete the vault row. Folder ids match editable_memory.MEMORY_FOLDERS.
VAULT_NOTE_PREFIX = "ARIA#VAULT#"


def aria_vault_note_key(user_id: str, folder: str, note_id: str) -> dict:
    return {"pk": f"USER#{user_id}", "sk": f"{VAULT_NOTE_PREFIX}{folder}#{note_id}"}


def aria_vault_folder_prefix(folder: str) -> str:
    return f"{VAULT_NOTE_PREFIX}{folder}#"


EMERGENCY_EVENT_PREFIX = "EMERGENCY#"


def emergency_event_key(user_id: str, at_iso: str) -> dict:
    """Audit record for an emergency escalation decision (vitals monitor)."""
    return {"pk": f"USER#{user_id}", "sk": f"{EMERGENCY_EVENT_PREFIX}{at_iso}"}


CATALOG_PK = "CATALOG#DEVICES"


def catalog_device_key(device_id: str) -> dict:
    return {"pk": CATALOG_PK, "sk": f"DEVICE#{device_id}"}


def user_seen_device_key(user_id: str, device_id: str) -> dict:
    """A phone reported this id. Not a public catalog row."""
    return {"pk": f"USER#{user_id}", "sk": f"SEEN#DEVICE#{device_id}"}


def catalog_device_sk_prefix() -> str:
    return "DEVICE#"


def rate_limit_key(user_id: str, bucket: str) -> dict:
    """Per-user rate-limit counter. ``bucket`` is a coarse window id (e.g. aria-chat:2026-09-14T03)."""
    return {"pk": f"USER#{user_id}", "sk": f"RATELIMIT#{bucket}"}
