"""A mocked DynamoDB table for route tests.

Unit tests ran only against ``storage.dynamodb``'s in-memory dict, which
accepts anything and returns it unchanged. Real DynamoDB refuses floats and
returns Decimals, so a whole class of failure was invisible until deploy.
``DynamoBackedMixin`` runs a test class against a moto table shaped like the
one in ``backend/infra/main.tf`` instead.

moto is a test-only dependency (``backend/requirements-dev.txt``). Without it
these tests skip rather than fail.
"""

from __future__ import annotations

import os
import unittest
from unittest.mock import patch

import _bootstrap

_bootstrap.load()

try:
    import boto3
    from moto import mock_aws
except ImportError:  # pragma: no cover - CI installs requirements-dev.txt
    boto3 = None
    mock_aws = None

from storage import dynamodb  # noqa: E402

TABLE_NAME = "forge-test-app-data"

_AWS_ENV = {
    "AWS_ACCESS_KEY_ID": "testing",
    "AWS_SECRET_ACCESS_KEY": "testing",
    "AWS_SECURITY_TOKEN": "testing",
    "AWS_SESSION_TOKEN": "testing",
    "AWS_DEFAULT_REGION": "us-east-1",
    "AWS_REGION": "us-east-1",
    "AWS_EC2_METADATA_DISABLED": "true",
}


def create_app_table(name: str = TABLE_NAME) -> None:
    """Same key schema, billing mode and TTL attribute as main.tf's app_data."""
    client = boto3.client("dynamodb", region_name="us-east-1")
    client.create_table(
        TableName=name,
        BillingMode="PAY_PER_REQUEST",
        KeySchema=[
            {"AttributeName": "pk", "KeyType": "HASH"},
            {"AttributeName": "sk", "KeyType": "RANGE"},
        ],
        AttributeDefinitions=[
            {"AttributeName": "pk", "AttributeType": "S"},
            {"AttributeName": "sk", "AttributeType": "S"},
        ],
    )


class DynamoBackedMixin:
    """Mix in *before* a ``unittest.TestCase`` to run it on mocked DynamoDB.

    The mock and the table are created once per class and emptied before each
    test: building a boto3 client is the slow part, and doing it per test made
    this suite several times slower than the code under test.
    """

    @classmethod
    def setUpClass(cls):
        if mock_aws is None:
            raise unittest.SkipTest("moto is not installed (pip install -r backend/requirements-dev.txt)")
        cls._env = patch.dict(os.environ, _AWS_ENV)
        cls._env.start()
        cls._mock = mock_aws()
        cls._mock.start()
        dynamodb.reset_table_cache()
        create_app_table()
        cls._table_patch = patch.object(dynamodb, "_TABLE_NAME", TABLE_NAME)
        cls._table_patch.start()
        cls._raw_table = boto3.resource("dynamodb", region_name="us-east-1").Table(TABLE_NAME)
        super().setUpClass()

    @classmethod
    def tearDownClass(cls):
        super().tearDownClass()
        cls._table_patch.stop()
        dynamodb.reset_table_cache()
        cls._mock.stop()
        cls._env.stop()

    def setUp(self):
        self._empty_table()
        super().setUp()

    def _empty_table(self) -> None:
        table = type(self)._raw_table
        kwargs: dict = {"ProjectionExpression": "#pk, #sk", "ExpressionAttributeNames": {"#pk": "pk", "#sk": "sk"}}
        with table.batch_writer() as batch:
            while True:
                page = table.scan(**kwargs)
                for item in page.get("Items", []):
                    batch.delete_item(Key={"pk": item["pk"], "sk": item["sk"]})
                if not page.get("LastEvaluatedKey"):
                    break
                kwargs["ExclusiveStartKey"] = page["LastEvaluatedKey"]

    def raw_item(self, pk: str, sk: str):
        """The item exactly as DynamoDB holds it, bypassing the storage module."""
        return type(self)._raw_table.get_item(Key={"pk": pk, "sk": sk}).get("Item")

    def all_keys(self) -> list[tuple[str, str]]:
        return sorted((i["pk"], i["sk"]) for i in type(self)._raw_table.scan().get("Items", []))
