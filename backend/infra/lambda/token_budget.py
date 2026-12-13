"""Per-user daily Bedrock request/token caps.

Caps are config (env). Defaults are conservative so a leaked JWT cannot
run up a Bedrock bill. Set a cap to ``0`` to disable that counter.

How a turn is charged:

* **Requests** — one per user turn, not one per model call. The ensemble tier
  runs three models and a critic for a single question; charging four of the
  day's forty requests for it meant ten hard questions emptied the day.
* **Tokens** — ``max_tokens`` is reserved *before* Converse (output tokens are
  not known until the model has spent them), then settled afterwards against
  the ``usage`` Bedrock reports: whatever was reserved and not generated goes
  back to the user.
* **Cache hits** spend nothing; the gateway checks its cache before reserving.
* **Rejected calls** — a call Bedrock refused outright (throttled, validation,
  access) is refunded. A call that *timed out* is not: the model may well have
  generated and billed the tokens, and the client chooses the timeout, so
  refunding timeouts would let a caller spend without ever being charged.

There is no voice-char cap — Kokoro is on-device.
"""

from __future__ import annotations

import os
import threading
from dataclasses import dataclass

from http_responses import RouteError

DEFAULT_DAILY_REQUEST_CAP = 40
DEFAULT_DAILY_TOKEN_CAP = 20_000

# Bedrock error codes that mean the request was refused before any tokens were
# generated. Anything else (timeouts above all) is treated as possibly billed.
UNBILLED_ERROR_CODES = frozenset(
    {
        "AccessDeniedException",
        "ModelNotReadyException",
        "ResourceNotFoundException",
        "ServiceQuotaExceededException",
        "ServiceUnavailableException",
        "ThrottlingException",
        "ValidationException",
    }
)


@dataclass
class Reservation:
    """What one model call reserved, so it can be settled afterwards."""

    user_id: str
    tokens: int
    token_key: dict | None
    turn: int


# One request is in flight per Lambda execution environment, and the router's
# worker threads must all see the same turn, so this is module state behind a
# lock rather than a context variable (which threads do not inherit).
_lock = threading.Lock()
_active_user = ""
_turn = 0
_turn_request_key: dict | None = None
_turn_billed = False
_turn_usage = {"calls": 0, "input": 0, "output": 0}


def set_user(user_id: str | None) -> None:
    """Bind the authenticated principal for this invoke and start a new turn."""
    global _active_user, _turn, _turn_request_key, _turn_billed, _turn_usage
    with _lock:
        _active_user = (user_id or "").strip()
        _turn += 1
        _turn_request_key = None
        _turn_billed = False
        _turn_usage = {"calls": 0, "input": 0, "output": 0}


def current_user() -> str:
    return _active_user


def daily_request_cap() -> int:
    return _env_int("ARIA_DAILY_REQUEST_CAP", DEFAULT_DAILY_REQUEST_CAP)


def daily_token_cap() -> int:
    return _env_int("ARIA_DAILY_TOKEN_CAP", DEFAULT_DAILY_TOKEN_CAP)


def is_unbilled_error(exc: BaseException) -> bool:
    """True when Bedrock rejected the call before generating anything."""
    code = ((getattr(exc, "response", None) or {}).get("Error") or {}).get("Code")
    return code in UNBILLED_ERROR_CODES


def reserve(*, tokens: int, user_id: str | None = None) -> Reservation | None:
    """Reserve one model call. Raises ``RouteError(429)`` when it would exceed a cap.

    Returns a ``Reservation`` to pass to ``settle`` once the call has finished,
    or ``None`` when there is nothing to account for (no user, caps disabled).
    """
    global _turn_request_key
    uid = (user_id or current_user()).strip()
    if not uid:
        return None
    request_cap = daily_request_cap()
    token_cap = daily_token_cap()
    if request_cap <= 0 and token_cap <= 0:
        return None
    tokens = max(0, int(tokens))
    if token_cap > 0 and tokens > token_cap:
        raise RouteError(
            429,
            "Daily ARIA token budget exceeded.",
            code="aria_daily_token_cap",
        )

    with _lock:
        turn = _turn
        # Held across the counter write so the ensemble's worker threads, which
        # reserve at the same moment, charge the turn once between them.
        if request_cap > 0 and _turn_request_key is None:
            _turn_request_key = _bump(
                uid,
                action="aria-daily-requests",
                delta=1,
                limit=request_cap,
                code="aria_daily_request_cap",
            )

    token_key = None
    if token_cap > 0 and tokens:
        token_key = _bump(
            uid,
            action="aria-daily-tokens",
            delta=tokens,
            limit=token_cap,
            code="aria_daily_token_cap",
        )
    return Reservation(user_id=uid, tokens=tokens, token_key=token_key, turn=turn)


def settle(
    reservation: Reservation | None,
    *,
    succeeded: bool,
    output_tokens: int | None = None,
    input_tokens: int | None = None,
    billed: bool = True,
) -> None:
    """Close out a reservation after the model call.

    ``succeeded`` with ``output_tokens`` refunds the unused part of the
    reservation. A failure refunds all of it only when ``billed`` is false
    (see ``is_unbilled_error``). Never raises: accounting must not turn an
    answer the user already has into an error.
    """
    global _turn_billed
    if reservation is None:
        if succeeded:
            _note_usage(input_tokens, output_tokens)
        return

    refund = 0
    if succeeded:
        if output_tokens is not None:
            used = min(reservation.tokens, max(0, int(output_tokens)))
            refund = reservation.tokens - used
    elif not billed:
        refund = reservation.tokens

    with _lock:
        same_turn = reservation.turn == _turn
        if same_turn and (succeeded or billed):
            _turn_billed = True
    if succeeded:
        _note_usage(input_tokens, output_tokens)

    if refund > 0 and reservation.token_key is not None:
        _adjust(reservation.token_key, -refund)


def finish_turn() -> dict[str, int]:
    """End the turn. Called once by the handler as the request completes.

    Hands back the request that was charged when no model call in the turn
    produced (or may have produced) billable output, and returns the turn's
    token usage for the request log.
    """
    global _turn_request_key, _turn_billed, _turn_usage
    with _lock:
        request_key = _turn_request_key
        billed = _turn_billed
        usage = dict(_turn_usage)
        _turn_request_key = None
        _turn_billed = False
        _turn_usage = {"calls": 0, "input": 0, "output": 0}
    if request_key is not None and not billed:
        _adjust(request_key, -1)
    return usage


def _note_usage(input_tokens: int | None, output_tokens: int | None) -> None:
    with _lock:
        _turn_usage["calls"] += 1
        _turn_usage["input"] += max(0, int(input_tokens or 0))
        _turn_usage["output"] += max(0, int(output_tokens or 0))


def _env_int(name: str, default: int) -> int:
    raw = (os.getenv(name) or "").strip()
    if not raw:
        return default
    try:
        return int(raw)
    except ValueError:
        return default


def _bump(user_id: str, *, action: str, delta: int, limit: int, code: str) -> dict:
    """Add ``delta`` to today's counter if it stays within ``limit``. Returns the counter's key."""
    from security import _rate_window
    from storage import dynamodb
    from storage.keys import rate_limit_key

    window_id, ttl = _rate_window(hours=24)
    bucket = f"{action}:{window_id}"
    key = rate_limit_key(user_id, bucket)
    room = limit - delta
    try:
        dynamodb.update_item(
            key["pk"],
            key["sk"],
            {
                "action": action,
                "window": bucket,
                "entity_type": "rate_limit",
                "ttl": ttl,
            },
            add={"count": delta},
            condition_expression="attribute_not_exists(#c) OR #c <= :room",
            expression_attribute_names={"#c": "count"},
            expression_attribute_values={":room": room},
        )
    except dynamodb.ConditionalCheckFailed as exc:
        raise RouteError(429, "Daily ARIA usage budget exceeded.", code=code) from exc
    return key


def _adjust(key: dict, delta: int) -> None:
    """Unconditional counter correction (a refund). Addressed by the key that
    was charged, so a refund after midnight UTC lands on yesterday's counter
    rather than opening today's below zero."""
    from storage import dynamodb

    try:
        dynamodb.update_item(
            key["pk"],
            key["sk"],
            {},
            add={"count": delta},
            # Only an existing counter: once TTL has removed the row there is
            # nothing to refund, and an upsert would leave a negative counter
            # behind with no expiry.
            condition_expression="attribute_exists(#c)",
            expression_attribute_names={"#c": "count"},
        )
    except Exception:  # noqa: BLE001 - a missed refund must not fail the request
        pass
