"""``GET /chat/threads/current`` reads one bounded page, newest first."""

from __future__ import annotations

import os
import time
import unittest
from unittest.mock import patch

import _bootstrap

_bootstrap.load()

from _dynamo import DynamoBackedMixin  # noqa: E402
from handler import handler  # noqa: E402
from routes import chat  # noqa: E402
from storage import dynamodb, keys  # noqa: E402
from test_backend_handler import body, event  # noqa: E402


def _seed(user_id: str, count: int) -> list[str]:
    stamps = []
    for index in range(count):
        stamp = f"2026-11-29T10:{index // 60:02d}:{index % 60:02d}.000000+00:00"
        stamps.append(stamp)
        dynamodb.put_item(
            keys.owned_item(
                keys.chat_message_key(user_id, "current", stamp),
                {"id": f"m{index}", "role": "user", "content": f"message {index}", "timestamp": stamp},
            )
        )
    return stamps


class ChatPaginationTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "prod"  # no demo fixtures in the way
        os.environ.pop("CHAT_RETENTION_DAYS", None)
        self.addCleanup(lambda: os.environ.__setitem__("ENVIRONMENT", "test"))

    def get(self, query=None, user_id="chat-user"):
        response = handler(event("GET", "/chat/threads/current", query=query, user_id=user_id), None)
        return response["statusCode"], body(response)

    def test_first_page_is_the_newest_messages_in_reading_order(self):
        _seed("chat-user", 120)
        status, payload = self.get()
        self.assertEqual(status, 200)
        ids = [m["id"] for m in payload["messages"]]
        self.assertEqual(ids, [f"m{i}" for i in range(70, 120)])
        self.assertTrue(payload["hasMore"])
        self.assertIsNotNone(payload["nextCursor"])

    def test_walking_the_cursor_reads_every_message_once(self):
        _seed("chat-user", 120)
        seen: list[str] = []
        cursor = None
        pages = 0
        while True:
            query = {"limit": "32"}
            if cursor:
                query["before"] = cursor
            status, payload = self.get(query)
            self.assertEqual(status, 200)
            seen = [m["id"] for m in payload["messages"]] + seen
            pages += 1
            cursor = payload["nextCursor"]
            if not cursor or pages > 10:
                break
        self.assertEqual(seen, [f"m{i}" for i in range(120)])
        self.assertEqual(pages, 4)

    def test_limit_is_clamped(self):
        _seed("chat-user", 250)
        self.assertEqual(len(self.get({"limit": "100000"})[1]["messages"]), chat.MAX_PAGE_SIZE)
        self.assertEqual(len(self.get({"limit": "0"})[1]["messages"]), 1)
        self.assertEqual(len(self.get({"limit": "nope"})[1]["messages"]), chat.DEFAULT_PAGE_SIZE)

    def test_short_thread_has_no_cursor(self):
        _seed("chat-user", 3)
        _, payload = self.get()
        self.assertEqual(len(payload["messages"]), 3)
        self.assertIsNone(payload["nextCursor"])
        self.assertFalse(payload["hasMore"])

    def test_cursor_cannot_reach_outside_the_thread(self):
        _seed("chat-user", 3)
        for bad in ("PROFILE", "../x", "a b", "x" * 80):
            status, _ = self.get({"before": bad})
            self.assertEqual(status, 400, bad)

    def test_messages_never_expose_storage_attributes(self):
        os.environ["CHAT_RETENTION_DAYS"] = "30"
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        handler(event("POST", "/chat/threads/current/messages", {"content": "hi"}, user_id="chat-user"), None)
        _, payload = self.get()
        for message in payload["messages"]:
            self.assertFalse({"pk", "sk", "ttl"} & set(message))

    def test_empty_thread_in_production_is_empty_not_a_fixture(self):
        _, payload = self.get()
        self.assertEqual(payload["messages"], [])


class ChatRetentionTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ.pop("CHAT_RETENTION_DAYS", None)
        self.addCleanup(lambda: os.environ.pop("CHAT_RETENTION_DAYS", None))

    def _post(self):
        handler(event("POST", "/chat/threads/current/messages", {"content": "hi"}, user_id="keep-user"), None)
        return dynamodb.query_prefix("USER#keep-user", "CHAT#current#MSG#")

    def test_messages_are_kept_indefinitely_by_default(self):
        rows = self._post()
        self.assertEqual(len(rows), 2)
        self.assertTrue(all("ttl" not in row for row in rows))

    def test_retention_days_sets_a_ttl(self):
        os.environ["CHAT_RETENTION_DAYS"] = "30"
        before = int(time.time())
        rows = self._post()
        for row in rows:
            self.assertAlmostEqual(row["ttl"], before + 30 * 86400, delta=120)

    def test_nonsense_retention_setting_keeps_messages(self):
        for value in ("-5", "soon", ""):
            os.environ["CHAT_RETENTION_DAYS"] = value
            self.assertEqual(chat.chat_retention_days(), 0, value)


class ChatPaginationOnDynamoTests(DynamoBackedMixin, ChatPaginationTests):
    """The same paging against DynamoDB's own Limit / ExclusiveStartKey."""


if __name__ == "__main__":
    unittest.main()
