"""Numbers cross the storage boundary as numbers, in both directions."""

from __future__ import annotations

import json
import unittest
from decimal import Decimal

import _bootstrap

_bootstrap.load()

from storage import dynamodb  # noqa: E402


class ConversionTests(unittest.TestCase):
    def test_floats_become_exact_decimals(self):
        self.assertEqual(dynamodb.to_storage(0.1), Decimal("0.1"))
        self.assertEqual(dynamodb.to_storage({"a": [1.5, {"b": 2.25}]}), {"a": [Decimal("1.5"), {"b": Decimal("2.25")}]})

    def test_bools_ints_strings_and_none_pass_through(self):
        for value in (True, False, 0, 7, "x", None):
            self.assertIs(dynamodb.to_storage(value), value)

    def test_non_finite_numbers_are_refused(self):
        for value in (float("nan"), float("inf"), float("-inf")):
            with self.assertRaises(ValueError):
                dynamodb.to_storage({"score": value})

    def test_unsupported_types_fail_at_the_write_not_at_a_later_read(self):
        import datetime

        with self.assertRaises(TypeError):
            dynamodb.to_storage({"when": datetime.datetime(2026, 11, 29)})

    def test_sets_and_tuples_become_lists(self):
        self.assertEqual(dynamodb.to_storage({"tags": {"b", "a"}}), {"tags": ["a", "b"]})
        self.assertEqual(dynamodb.to_storage((1, 2)), [1, 2])

    def test_decimals_come_back_as_int_or_float(self):
        restored = dynamodb.from_storage(
            {"score": Decimal("82"), "hours": Decimal("7.1"), "nested": [Decimal("1"), {"x": Decimal("0.5")}]}
        )
        self.assertEqual(restored, {"score": 82, "hours": 7.1, "nested": [1, {"x": 0.5}]})
        self.assertIsInstance(restored["score"], int)
        self.assertIsInstance(restored["hours"], float)
        json.dumps(restored)

    def test_round_trip_is_stable(self):
        value = {"a": 1, "b": 2.5, "c": [0.1, 3], "d": {"e": None, "f": True, "g": "s"}}
        self.assertEqual(dynamodb.from_storage(dynamodb.to_storage(value)), value)


class LocalStoreParityTests(unittest.TestCase):
    """The in-memory store behaves like the real table, so tests can trust it."""

    def setUp(self):
        dynamodb.clear_local_store()

    def test_local_store_rejects_what_dynamo_would_reject(self):
        with self.assertRaises(ValueError):
            dynamodb.put_item({"pk": "P", "sk": "S", "score": float("nan")})
        with self.assertRaises(TypeError):
            dynamodb.put_item({"pk": "P", "sk": "S", "obj": object()})
        with self.assertRaises(ValueError):
            dynamodb.update_item("P", "S", {"score": float("inf")})
        self.assertIsNone(dynamodb.get_item("P", "S"))

    def test_stored_copy_does_not_alias_the_callers_object(self):
        payload = {"pk": "P", "sk": "S", "tags": ["a"]}
        dynamodb.put_item(payload)
        payload["tags"].append("mutated-after-write")
        self.assertEqual(dynamodb.get_item("P", "S")["tags"], ["a"])

        read = dynamodb.get_item("P", "S")
        read["tags"].append("mutated-after-read")
        self.assertEqual(dynamodb.get_item("P", "S")["tags"], ["a"])

    def test_query_page_and_delete_partition(self):
        for index in range(7):
            dynamodb.put_item({"pk": "P", "sk": f"ROW#{index}", "n": index})
        dynamodb.put_item({"pk": "P", "sk": "OTHER#1"})
        dynamodb.put_item({"pk": "Q", "sk": "ROW#1"})

        page, cursor = dynamodb.query_page("P", "ROW#", limit=3, descending=True)
        self.assertEqual([r["n"] for r in page], [6, 5, 4])
        page, cursor = dynamodb.query_page("P", "ROW#", limit=3, descending=True, cursor=cursor)
        self.assertEqual([r["n"] for r in page], [3, 2, 1])
        page, cursor = dynamodb.query_page("P", "ROW#", limit=3, descending=True, cursor=cursor)
        self.assertEqual(([r["n"] for r in page], cursor), ([0], None))

        with self.assertRaises(ValueError):
            dynamodb.query_page("P", "ROW#", cursor="OTHER#1")

        self.assertEqual(dynamodb.delete_partition("P", "ROW#"), 7)
        self.assertEqual([r["sk"] for r in dynamodb.query_prefix("P", "")], ["OTHER#1"])
        self.assertEqual(dynamodb.delete_partition("P"), 1)
        self.assertEqual(len(dynamodb.query_prefix("Q", "")), 1)

    def test_prefix_match_does_not_cross_partitions(self):
        # "USER#a" must not match rows of "USER#ab".
        dynamodb.put_item({"pk": "USER#ab", "sk": "PROFILE"})
        self.assertEqual(dynamodb.query_prefix("USER#a", ""), [])
        self.assertEqual(dynamodb.delete_partition("USER#a"), 0)

    def test_lock_pool_is_bounded(self):
        locks = {id(dynamodb.striped_lock(f"user-{i}|RATELIMIT#{i}")) for i in range(10_000)}
        self.assertLessEqual(len(locks), 64)


if __name__ == "__main__":
    unittest.main()
