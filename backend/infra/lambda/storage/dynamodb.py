from __future__ import annotations

import math
import os
import re
import threading
from decimal import Decimal
from typing import Any

_TABLE_NAME = os.getenv("APP_DATA_TABLE_NAME")

# In-memory store used when no DynamoDB table is configured (local dev / tests).
_local_store: dict[str, dict] = {}
_local_lock = threading.Lock()

# moto's UpdateItem is a get-merge-put. Serialize per item so ADD +
# ConditionExpression cannot over-admit in-process. Real Dynamo still
# serializes the same item on its side.
#
# A fixed stripe of locks, not one lock per key: the old dict gained an entry
# for every user and hour a warm container ever saw and never shrank. Two keys
# sharing a stripe only wait on each other; correctness is unchanged.
_LOCK_STRIPES = 64
_remote_locks: tuple[threading.Lock, ...] = tuple(threading.Lock() for _ in range(_LOCK_STRIPES))


def striped_lock(key: str) -> threading.Lock:
    """Lock for ``key`` out of a fixed pool. Bounded by construction."""
    return _remote_locks[hash(key) % _LOCK_STRIPES]


def _remote_item_lock(pk: str, sk: str) -> threading.Lock:
    return striped_lock(_local_composite(pk, sk))


# boto3 resource + Table are built once per table name and reused across
# invokes. Building them on every storage call cost a client construction per
# read -- six of them on a single GET /dashboard/today.
_table_cache: dict[str, Any] = {}
_table_cache_lock = threading.Lock()

# BatchWriteItem takes at most 25 requests per call.
_BATCH_WRITE_SIZE = 25

_ATTR_NOT_EXISTS = re.compile(r"attribute_not_exists\(\s*([^)]+?)\s*\)\s*$", re.I)
_ATTR_EXISTS = re.compile(r"attribute_exists\(\s*([^)]+?)\s*\)\s*$", re.I)
_LE = re.compile(r"(\S+)\s*<=\s*(\S+)\s*$")
_LT = re.compile(r"(\S+)\s*<\s*(\S+)\s*$")


class ConditionalCheckFailed(Exception):
    """Raised when an UpdateItem condition fails (local store or DynamoDB)."""


def _get_table():
    name = _TABLE_NAME
    table = _table_cache.get(name)
    if table is not None:
        return table
    with _table_cache_lock:
        table = _table_cache.get(name)
        if table is None:
            import boto3  # type: ignore[import]

            from aws_clients import client_config

            table = boto3.resource("dynamodb", config=client_config()).Table(name)
            _table_cache[name] = table
        return table


def reset_table_cache() -> None:
    """Drop cached boto3 tables. Tests call this between mocked AWS contexts."""
    with _table_cache_lock:
        _table_cache.clear()


# --- Number conversion at the storage boundary --------------------------------
#
# The boto3 resource API refuses Python floats on write ("Float types are not
# supported. Use Decimal types instead.") and hands every number back as a
# Decimal, which json.dumps cannot serialize. Nothing above this module should
# have to know either fact: floats go in, ints and floats come out.


def to_storage(value: Any) -> Any:
    """Convert a JSON-shaped Python value into what DynamoDB accepts."""
    if isinstance(value, bool) or value is None or isinstance(value, (str, int, Decimal)):
        return value
    if isinstance(value, float):
        if not math.isfinite(value):
            raise ValueError("NaN and Infinity cannot be stored.")
        # str() first: Decimal(0.1) is the binary expansion, Decimal("0.1") is 0.1.
        return Decimal(str(value))
    if isinstance(value, dict):
        return {str(key): to_storage(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [to_storage(item) for item in value]
    if isinstance(value, (set, frozenset)):
        # DynamoDB sets are typed and cannot be empty; a list is always legal.
        return [to_storage(item) for item in sorted(value, key=str)]
    if isinstance(value, (bytes, bytearray)):
        return bytes(value)
    raise TypeError(f"Unsupported type for storage: {type(value).__name__}")


def from_storage(value: Any) -> Any:
    """Convert what DynamoDB returns back into JSON-serializable Python."""
    if isinstance(value, Decimal):
        if value == value.to_integral_value():
            return int(value)
        return float(value)
    if isinstance(value, dict):
        return {key: from_storage(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [from_storage(item) for item in value]
    if isinstance(value, (set, frozenset)):
        return [from_storage(item) for item in sorted(value, key=str)]
    return value


def _normalize(value: Any) -> Any:
    """What a value looks like after a DynamoDB round trip.

    The in-memory store runs every write through this so local dev and unit
    tests see the same shapes production does: unsupported types fail at the
    write, integral floats come back as ints, and the stored copy never aliases
    the caller's object.
    """
    return from_storage(to_storage(value))


def _local_composite(pk: str, sk: str) -> str:
    return f"{pk}|{sk}"


def _resolve_name(token: str, names: dict[str, str]) -> str:
    token = token.strip()
    return names.get(token, token.lstrip("#"))


def _local_condition_holds(
    item: dict[str, Any],
    expression: str,
    names: dict[str, str],
    values: dict[str, Any],
) -> bool:
    """Evaluate the small Dynamo condition subset Forge actually uses."""
    clauses = re.split(r"\s+OR\s+", expression.strip(), flags=re.I)
    return any(
        _local_clause_holds(item, clause.strip(), names, values) for clause in clauses
    )


def _local_clause_holds(
    item: dict[str, Any],
    clause: str,
    names: dict[str, str],
    values: dict[str, Any],
) -> bool:
    match = _ATTR_NOT_EXISTS.fullmatch(clause)
    if match:
        return _resolve_name(match.group(1), names) not in item
    match = _ATTR_EXISTS.fullmatch(clause)
    if match:
        return _resolve_name(match.group(1), names) in item
    match = _LE.fullmatch(clause)
    if match:
        field = _resolve_name(match.group(1), names)
        bound_token = match.group(2)
        if bound_token not in values:
            raise KeyError(bound_token)
        if field not in item:
            return False
        return item[field] <= values[bound_token]
    match = _LT.fullmatch(clause)
    if match:
        field = _resolve_name(match.group(1), names)
        bound_token = match.group(2)
        if bound_token not in values:
            raise KeyError(bound_token)
        if field not in item:
            return False
        return item[field] < values[bound_token]
    raise ValueError(f"Unsupported local condition clause: {clause}")


def _is_conditional_check_failed(exc: BaseException) -> bool:
    response = getattr(exc, "response", None) or {}
    code = (response.get("Error") or {}).get("Code")
    return code == "ConditionalCheckFailedException"


def get_item(pk: str, sk: str) -> dict | None:
    if not _TABLE_NAME:
        with _local_lock:
            stored = _local_store.get(_local_composite(pk, sk))
            return from_storage(stored) if stored is not None else None
    table = _get_table()
    result = table.get_item(Key={"pk": pk, "sk": sk})
    item = result.get("Item")
    return from_storage(item) if item is not None else None


def put_item(item: dict[str, Any], *, condition_expression: str | None = None) -> None:
    if not _TABLE_NAME:
        normalized = _normalize(item)
        key = _local_composite(item["pk"], item["sk"])
        with _local_lock:
            stored = _local_store.get(key)
            current = dict(stored or {})
            if condition_expression and not _local_condition_holds(
                current, condition_expression, {}, {}
            ):
                raise ConditionalCheckFailed("The conditional request failed")
            _local_store[key] = normalized
        return
    table = _get_table()
    kwargs: dict[str, Any] = {"Item": to_storage(item)}
    if condition_expression:
        kwargs["ConditionExpression"] = condition_expression
    try:
        table.put_item(**kwargs)
    except Exception as exc:
        if _is_conditional_check_failed(exc):
            raise ConditionalCheckFailed("The conditional request failed") from exc
        raise


def update_item(
    pk: str,
    sk: str,
    patch: dict[str, Any],
    *,
    add: dict[str, Any] | None = None,
    condition_expression: str | None = None,
    expression_attribute_names: dict[str, str] | None = None,
    expression_attribute_values: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Field-level SET/ADD update, not a read-modify-write PutItem.

    A caller that reads the full item, merges a patch in memory, and writes
    the whole thing back loses data under concurrency: two callers patching
    different fields both read the same snapshot, and whichever writes
    second silently discards the first's change even though the first
    request already returned success. SET-ing only the patched fields makes
    each field's write independent of every other field's — there is no
    snapshot to go stale. ADD is atomic on Dynamo (and under the local
    store lock). Creates the item if it doesn't exist yet (DynamoDB
    UpdateItem upserts) unless a condition fails. Returns the item's full
    attributes after the write.

    ``condition_expression`` uses DynamoDB syntax. Names/values from
    ``expression_attribute_names`` / ``expression_attribute_values`` are
    merged with internally generated aliases (``#fN``/``:vN`` for SET,
    ``#aN``/``:aN`` for ADD). Reserved words such as ``count`` and ``ttl``
    must be passed through those aliases. A failed condition raises
    ``ConditionalCheckFailed``. An ADD delta may be negative (a refund).
    """
    fields = {k: v for k, v in patch.items() if k not in ("pk", "sk")}
    add_fields = dict(add or {})
    extra_names = dict(expression_attribute_names or {})
    extra_values = dict(expression_attribute_values or {})

    if not _TABLE_NAME:
        normalized_fields = _normalize(fields)
        with _local_lock:
            key = _local_composite(pk, sk)
            stored = _local_store.get(key)
            current = dict(stored or {"pk": pk, "sk": sk})
            if condition_expression and not _local_condition_holds(
                current, condition_expression, extra_names, extra_values
            ):
                raise ConditionalCheckFailed("The conditional request failed")
            if not fields and not add_fields:
                return from_storage(current)
            for field_name, delta in add_fields.items():
                current[field_name] = int(current.get(field_name) or 0) + int(delta)
            current.update(normalized_fields)
            _local_store[key] = current
            return from_storage(current)

    if not fields and not add_fields:
        return get_item(pk, sk) or {"pk": pk, "sk": sk}

    # Every attribute name goes through an ExpressionAttributeNames alias
    # rather than being inlined — DynamoDB reserves a long list of bare
    # words ("name", "date", "status", "count", "ttl", ...) that real Forge
    # field names can collide with, and an alias sidesteps that entirely
    # rather than trying to enumerate which names are currently safe.
    update_parts: list[str] = []
    attr_names: dict[str, str] = dict(extra_names)
    attr_values: dict[str, Any] = to_storage(extra_values)

    if add_fields:
        add_tokens: list[str] = []
        for index, (field_name, value) in enumerate(add_fields.items()):
            name_token = f"#a{index}"
            value_token = f":a{index}"
            add_tokens.append(f"{name_token} {value_token}")
            attr_names[name_token] = field_name
            attr_values[value_token] = to_storage(value)
        update_parts.append("ADD " + ", ".join(add_tokens))

    if fields:
        set_tokens: list[str] = []
        for index, (field_name, value) in enumerate(fields.items()):
            name_token = f"#f{index}"
            value_token = f":v{index}"
            set_tokens.append(f"{name_token} = {value_token}")
            attr_names[name_token] = field_name
            attr_values[value_token] = to_storage(value)
        update_parts.append("SET " + ", ".join(set_tokens))

    kwargs: dict[str, Any] = {
        "Key": {"pk": pk, "sk": sk},
        "UpdateExpression": " ".join(update_parts),
        "ReturnValues": "ALL_NEW",
    }
    if attr_names:
        kwargs["ExpressionAttributeNames"] = attr_names
    if attr_values:
        kwargs["ExpressionAttributeValues"] = attr_values
    if condition_expression:
        kwargs["ConditionExpression"] = condition_expression

    table = _get_table()
    try:
        with _remote_item_lock(pk, sk):
            result = table.update_item(**kwargs)
    except Exception as exc:
        if _is_conditional_check_failed(exc):
            raise ConditionalCheckFailed("The conditional request failed") from exc
        raise
    return from_storage(dict(result.get("Attributes") or {}))


def delete_item(pk: str, sk: str) -> None:
    if not _TABLE_NAME:
        with _local_lock:
            _local_store.pop(_local_composite(pk, sk), None)
        return
    table = _get_table()
    table.delete_item(Key={"pk": pk, "sk": sk})


def _key_condition(pk: str, sk_prefix: str):
    """``pk = :pk`` plus ``begins_with(sk, :prefix)`` when there is a prefix.

    DynamoDB rejects an empty string in a key condition, so the whole-partition
    query has to drop the sort-key clause rather than pass ``""``.
    """
    from boto3.dynamodb.conditions import Key  # type: ignore[import]

    condition = Key("pk").eq(pk)
    if sk_prefix:
        condition = condition & Key("sk").begins_with(sk_prefix)
    return condition


def _local_matches(pk: str, sk_prefix: str) -> list[dict]:
    """Stored items under ``pk`` whose sk starts with ``sk_prefix``. Caller holds the lock."""
    return [
        value
        for value in list(_local_store.values())
        if value.get("pk") == pk and str(value.get("sk", "")).startswith(sk_prefix)
    ]


def query_prefix(pk: str, sk_prefix: str) -> list[dict]:
    """Return all items whose sk starts with sk_prefix, sorted ascending by sk."""
    if not _TABLE_NAME:
        with _local_lock:
            results = [from_storage(v) for v in _local_matches(pk, sk_prefix)]
        results.sort(key=lambda x: x.get("sk", ""))
        return results

    table = _get_table()
    kwargs: dict[str, Any] = {
        "KeyConditionExpression": _key_condition(pk, sk_prefix),
        "ScanIndexForward": True,
    }
    items: list[dict] = []
    while True:
        result = table.query(**kwargs)
        items.extend(result.get("Items", []))
        last_key = result.get("LastEvaluatedKey")
        if not last_key:
            return from_storage(items)
        kwargs["ExclusiveStartKey"] = last_key


def query_prefix_desc(pk: str, sk_prefix: str, limit: int = 100) -> list[dict]:
    """Return items with sk_prefix sorted descending (newest first)."""
    if not _TABLE_NAME:
        with _local_lock:
            results = [from_storage(v) for v in _local_matches(pk, sk_prefix)]
        results.sort(key=lambda x: x.get("sk", ""), reverse=True)
        return results[: max(int(limit), 0)]

    table = _get_table()
    remaining = max(int(limit), 0)
    if remaining == 0:
        return []
    kwargs: dict[str, Any] = {
        "KeyConditionExpression": _key_condition(pk, sk_prefix),
        "ScanIndexForward": False,
        "Limit": remaining,
    }
    items: list[dict] = []
    while True:
        result = table.query(**kwargs)
        items.extend(result.get("Items", []))
        if len(items) >= remaining:
            return from_storage(items[:remaining])
        last_key = result.get("LastEvaluatedKey")
        if not last_key:
            return from_storage(items)
        kwargs["ExclusiveStartKey"] = last_key
        kwargs["Limit"] = remaining - len(items)


def query_page(
    pk: str,
    sk_prefix: str,
    *,
    limit: int = 50,
    descending: bool = True,
    cursor: str | None = None,
) -> tuple[list[dict], str | None]:
    """One bounded page under a prefix, plus the cursor for the next page.

    ``cursor`` is the sort key of the last item on the previous page; the next
    page starts strictly after it in the scan direction. A cursor outside
    ``sk_prefix`` raises ``ValueError`` so a client-supplied value cannot walk
    into another entity's rows. The returned cursor is ``None`` on the last page.
    """
    size = max(int(limit), 0)
    if size == 0:
        return [], None
    if cursor is not None and not str(cursor).startswith(sk_prefix):
        raise ValueError("cursor is outside the queried prefix")

    if not _TABLE_NAME:
        with _local_lock:
            matches = [from_storage(v) for v in _local_matches(pk, sk_prefix)]
        matches.sort(key=lambda x: x.get("sk", ""), reverse=descending)
        if cursor is not None:
            if descending:
                matches = [m for m in matches if m.get("sk", "") < cursor]
            else:
                matches = [m for m in matches if m.get("sk", "") > cursor]
        page = matches[:size]
        more = len(matches) > size
        return page, (page[-1]["sk"] if more and page else None)

    table = _get_table()
    kwargs: dict[str, Any] = {
        "KeyConditionExpression": _key_condition(pk, sk_prefix),
        "ScanIndexForward": not descending,
        "Limit": size,
    }
    if cursor is not None:
        kwargs["ExclusiveStartKey"] = {"pk": pk, "sk": cursor}
    items: list[dict] = []
    while True:
        result = table.query(**kwargs)
        items.extend(result.get("Items", []))
        last_key = result.get("LastEvaluatedKey")
        if len(items) >= size:
            page = from_storage(items[:size])
            # Dynamo reports a LastEvaluatedKey whenever it stopped at Limit,
            # so a full page always offers a cursor; the following page may be
            # empty, which a client reads as the end.
            more = bool(last_key) or len(items) > size
            return page, (page[-1]["sk"] if more else None)
        if not last_key:
            return from_storage(items), None
        kwargs["ExclusiveStartKey"] = last_key
        kwargs["Limit"] = size - len(items)


def delete_partition(pk: str, sk_prefix: str = "") -> int:
    """Delete every item under ``pk`` (optionally under a prefix). Returns the count.

    Reads keys only, then deletes in BatchWriteItem chunks. Safe to re-run: a
    second call on an already-empty partition deletes nothing and returns 0.
    """
    if not _TABLE_NAME:
        with _local_lock:
            doomed = [
                _local_composite(v["pk"], v["sk"]) for v in _local_matches(pk, sk_prefix)
            ]
            for key in doomed:
                _local_store.pop(key, None)
        return len(doomed)

    table = _get_table()
    kwargs: dict[str, Any] = {
        "KeyConditionExpression": _key_condition(pk, sk_prefix),
        "ProjectionExpression": "#pk, #sk",
        "ExpressionAttributeNames": {"#pk": "pk", "#sk": "sk"},
    }
    deleted = 0
    with table.batch_writer() as batch:
        while True:
            result = table.query(**kwargs)
            for item in result.get("Items", []):
                batch.delete_item(Key={"pk": item["pk"], "sk": item["sk"]})
                deleted += 1
            last_key = result.get("LastEvaluatedKey")
            if not last_key:
                break
            kwargs["ExclusiveStartKey"] = last_key
    return deleted


def clear_local_store() -> None:
    """Test helper: reset the in-memory store between test runs."""
    with _local_lock:
        _local_store.clear()
