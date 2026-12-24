"""The route table is the single list of what the API serves."""

from __future__ import annotations

import importlib
import os
import re
import unittest
from unittest.mock import patch
from pathlib import Path

import _bootstrap

_bootstrap.load()

import route_table  # noqa: E402
from handler import handler  # noqa: E402
from storage import dynamodb  # noqa: E402
from test_backend_handler import body, event  # noqa: E402

CONTRACTS = Path(__file__).resolve().parents[2] / "shared" / "api-contracts.ts"

_CONTRACT_ROUTE = re.compile(
    r'\{\s*method:\s*"(?P<method>[A-Z]+)",\s*path:\s*"(?P<path>[^"]+)",\s*auth:\s*"(?P<auth>\w+)"\s*\}'
)


def _contract_routes() -> set[tuple[str, str, str]]:
    text = CONTRACTS.read_text(encoding="utf-8")
    block = text[text.index("export const API_ROUTES") :]
    block = block[: block.index("];")]
    return {(m["method"], m["path"], m["auth"]) for m in _CONTRACT_ROUTE.finditer(block)}


def _server_routes() -> set[tuple[str, str, str]]:
    return {
        (route.method, path, route.auth)
        for route in route_table.ROUTES
        for path in (route.path, *route.aliases)
    }


class ContractSyncTests(unittest.TestCase):
    def test_shared_contract_lists_exactly_the_servers_routes(self):
        contract, server = _contract_routes(), _server_routes()
        self.assertTrue(contract, "API_ROUTES was not found in shared/api-contracts.ts")
        self.assertEqual(
            sorted(server - contract), [], "Served but missing from shared/api-contracts.ts API_ROUTES"
        )
        self.assertEqual(
            sorted(contract - server), [], "In API_ROUTES but not served (backend/infra/lambda/route_table.py)"
        )


INFRA = Path(__file__).resolve().parents[1] / "infra"


def _terraform_aria_route_keys() -> list[str]:
    text = (INFRA / "aria.tf").read_text(encoding="utf-8")
    block = text[text.index("aria_route_keys = [") :]
    block = block[: block.index("]")]
    return re.findall(r'"([A-Z]+ /[^"]+)"', block)


def _route_key_matches(route_key: str, method: str, path: str) -> bool:
    """API Gateway HTTP API matching for the two shapes aria.tf uses."""
    key_method, key_path = route_key.split(" ", 1)
    if key_method not in ("ANY", method):
        return False
    if key_path.endswith("/{proxy+}"):
        return path.startswith(key_path[: -len("{proxy+}")])
    return path == key_path


class AriaSplitSyncTests(unittest.TestCase):
    """split_aria_lambda sends exactly the ARIA routes to the ARIA function."""

    def test_terraform_routes_cover_every_aria_route_and_nothing_else(self):
        keys = _terraform_aria_route_keys()
        self.assertTrue(keys, "aria_route_keys was not found in backend/infra/aria.tf")
        for route in route_table.ROUTES:
            for path in (route.path, *route.aliases):
                concrete = path.replace("{provider}", "oura")
                sent_to_aria = any(_route_key_matches(key, route.method, concrete) for key in keys)
                if route.group == route_table.GROUP_ARIA:
                    self.assertTrue(sent_to_aria, f"{route.method} {path} is missing from aria_route_keys")
                else:
                    self.assertFalse(sent_to_aria, f"{route.method} {path} would move to the ARIA function")


def _terraform_backend_route_keys() -> list[tuple[str, str, bool]]:
    """``(resource name, route key, public)`` for every API Gateway route that
    targets a Forge Lambda integration with a literal or ``local.`` route key.
    ``public`` is ``authorization_type = "NONE"``."""
    text = "\n".join(path.read_text(encoding="utf-8") for path in sorted(INFRA.glob("*.tf")))
    locals_ = dict(re.findall(r'^\s*(\w+)\s*=\s*"([A-Z]+ /[^"]*)"', text, re.M))
    found = []
    for match in re.finditer(r'resource "aws_apigatewayv2_route" "(\w+)" \{(.*?)\n\}', text, re.S):
        name, block = match.group(1), match.group(2)
        target = re.search(r"target\s*=\s*(.+)", block)
        if not target or not re.search(r"aws_apigatewayv2_integration\.(backend|aria)\b", target.group(1)):
            continue
        key = re.search(r"route_key\s*=\s*(.+)", block).group(1).strip()
        auth = re.search(r'authorization_type\s*=\s*"(\w+)"', block)
        public = bool(auth and auth.group(1) == "NONE")
        if key.startswith('"'):
            found.append((name, key.strip('"'), public))
        elif key.startswith("local."):
            found.append((name, locals_[key[len("local."):]], public))
        # each.value keys (aria.tf) are checked by AriaSplitSyncTests.
    return found


class TerraformRouteTests(unittest.TestCase):
    """API Gateway never sends a path to the Lambda that the Lambda cannot serve."""

    CATCH_ALL = {"ANY /", "ANY /{proxy+}"}

    def test_every_lambda_route_in_terraform_has_a_handler(self):
        keys = _terraform_backend_route_keys()
        self.assertTrue(keys, "no aws_apigatewayv2_route blocks found in backend/infra")
        for name, key, _public in keys:
            if key in self.CATCH_ALL:
                continue
            method, path = key.split(" ", 1)
            route, _params = route_table.match(method, path)
            self.assertIsNotNone(route, f"aws_apigatewayv2_route.{name} sends {key} to the Lambda, which has no route for it")

    def test_terraform_skips_the_jwt_only_for_routes_the_lambda_treats_as_public(self):
        # A route API Gateway lets through unauthenticated must be one the
        # Lambda runs without a user, and the reverse: otherwise one side is
        # either open by mistake or unreachable.
        terraform_public = {key for _, key, public in _terraform_backend_route_keys() if public}
        lambda_public = {route.key for route in route_table.ROUTES if route.auth == route_table.AUTH_PUBLIC}
        self.assertEqual(terraform_public, lambda_public)

    def test_open_wearables_webhook_is_served_and_unauthenticated_at_the_gateway(self):
        keys = {key: public for _, key, public in _terraform_backend_route_keys()}
        self.assertIs(keys.get("POST /integrations/open-wearables/webhook"), True)
        route, _ = route_table.match("POST", "/integrations/open-wearables/webhook")
        self.assertEqual(route.module, "routes.open_wearables")


class RouteTableShapeTests(unittest.TestCase):
    def test_every_route_points_at_a_real_handler(self):
        request = route_table.Request("GET", "/", "u", {}, {}, {"provider": "oura"}, {})
        for route in route_table.ROUTES:
            module = importlib.import_module(route.module)
            names = set(route.call.__code__.co_names)
            handlers = [name for name in names if name.startswith("handle_")]
            self.assertEqual(len(handlers), 1, route.key)
            self.assertTrue(callable(getattr(module, handlers[0], None)), f"{route.key} -> {handlers[0]}")
        self.assertIsNotNone(request)

    def test_only_the_documented_routes_are_public(self):
        # The webhook has no JWT; it is signed (services/open_wearables/webhook.py).
        public = sorted(route.key for route in route_table.ROUTES if route.auth == route_table.AUTH_PUBLIC)
        self.assertEqual(
            public, ["GET /devices/catalog", "GET /health", "POST /integrations/open-wearables/webhook"]
        )

    def test_every_write_route_has_a_per_user_limit_or_a_stated_reason(self):
        # /cycle/report-upload must leave no row in the table, counters included.
        # The Open Wearables webhook has no user until the signature checks out;
        # API Gateway throttles it instead (open_wearables.tf).
        exempt = {"POST /cycle/report-upload", "POST /integrations/open-wearables/webhook"}
        unlimited = sorted(
            route.key
            for route in route_table.ROUTES
            if route.group == route_table.GROUP_WRITE and route.rate_limit is None
        )
        self.assertEqual(unlimited, sorted(exempt))

    def test_aria_routes_without_a_table_limit_enforce_one_themselves(self):
        self_limited = {
            "POST /ai/chat": "aria-chat",
            "POST /ai/chat/stream": "aria-chat",
            "POST /coach/messages": "coach",
            "POST /coach/workout-plan": "coach",
            "POST /coach/sleep-insight": "coach",
            "POST /coach/progress-review": "coach",
            "POST /intelligence/today": "intelligence-today",
            "POST /intelligence/workout-cue": "intelligence-workout-cue",
            "POST /intelligence/orchestrate": "intelligence-orchestrate",
            "POST /watch/aria/suggest": "watch-aria-suggest",
            "POST /ingest/url": "ingest-url",
        }
        # No per-route counter: either capped per day at the Bedrock gateway
        # (router, archetype) or a route that neither writes nor calls a model.
        budget_capped = {"POST /ai/router", "POST /ai/archetype", "POST /ai/observe", "GET /ai/voice"}
        for route in route_table.ROUTES:
            if route.group != route_table.GROUP_ARIA or route.rate_limit is not None:
                continue
            self.assertIn(route.key, set(self_limited) | budget_capped, route.key)
        lambda_dir = Path(route_table.__file__).parent
        source = "\n".join(p.read_text(encoding="utf-8") for p in (lambda_dir / "routes").glob("*.py"))
        for action in set(self_limited.values()):
            self.assertIn(f'action="{action}"', source)

    def test_templates_match_one_segment_only(self):
        route, params = route_table.match("POST", "/integrations/oura/sync")
        self.assertEqual(route.key, "POST /integrations/{provider}/sync")
        self.assertEqual(params, {"provider": "oura"})
        self.assertEqual(route_table.match("POST", "/integrations/a/b/sync"), (None, {}))
        self.assertEqual(route_table.match("POST", "/integrations//sync"), (None, {}))

    def test_method_is_part_of_the_match(self):
        self.assertIsNotNone(route_table.match("GET", "/me")[0])
        self.assertIsNotNone(route_table.match("DELETE", "/me")[0])
        self.assertIsNone(route_table.match("POST", "/me")[0])

    def test_alias_reaches_the_same_route(self):
        self.assertIs(route_table.match("POST", "/v1/ingest/url")[0], route_table.match("POST", "/ingest/url")[0])

    def test_unbuilt_routes_under_gated_prefixes_are_paused_by_default(self):
        self.assertTrue(route_table.is_aria_gated("POST", "/coach/something-new"))
        self.assertTrue(route_table.is_aria_gated("POST", "/ai/feedback/something-new"))
        self.assertTrue(route_table.is_aria_gated("POST", "/ai/chat/stream"))
        self.assertFalse(route_table.is_aria_gated("GET", "/me/export"))


class DispatcherTests(unittest.TestCase):
    def setUp(self):
        # Snapshot the environment: whatever this test sets is undone afterwards,
        # so it cannot change what a later test file sees.
        _environment = patch.dict(os.environ)
        _environment.start()
        self.addCleanup(_environment.stop)
        dynamodb.clear_local_store()
        os.environ["ENVIRONMENT"] = "test"
        os.environ["FORGE_ALLOW_ANON_TEST_USER"] = "true"
        os.environ.pop("FORGE_TEST_USER_ID", None)

    def call(self, method, path, payload=None, user_id="dispatch-user"):
        response = handler(event(method, path, payload, user_id=user_id), None)
        return response["statusCode"], body(response)

    def test_declared_body_fields_are_enforced_before_the_handler(self):
        cases = {
            ("POST", "/workouts/logs"): "Request body must include a 'workout' object.",
            ("POST", "/sleep/sessions"): "Request body must include a 'session' object.",
            ("PUT", "/me/profile"): "Request body must include a 'profile' object.",
            ("POST", "/health/batch"): "Request body must include a 'metrics' array.",
            ("POST", "/devices/catalog/seen"): "Request body must include a 'devices' array.",
        }
        for (method, path), message in cases.items():
            for payload in ({}, {"workout": [], "session": 1, "profile": "x", "metrics": {}, "devices": "x"}):
                status, answer = self.call(method, path, payload)
                self.assertEqual(status, 400, (method, path))
                self.assertEqual(answer["message"], message)

    def test_write_route_limit_returns_429_with_a_code(self):
        limit = route_table.match("POST", "/sleep/sessions")[0].rate_limit.limit
        payload = {"session": {"date": "2026-11-29", "score": 80}}
        for _ in range(limit):
            self.assertEqual(self.call("POST", "/sleep/sessions", payload)[0], 200)
        status, answer = self.call("POST", "/sleep/sessions", payload)
        self.assertEqual(status, 429)
        self.assertEqual(answer["code"], "rate_limited")
        # Another user is unaffected, and so is this user's other routes.
        self.assertEqual(self.call("POST", "/sleep/sessions", payload, user_id="someone-else")[0], 200)
        self.assertEqual(self.call("GET", "/sleep")[0], 200)

    def test_cycle_upload_leaves_no_counter_row(self):
        self.call("POST", "/cycle/report-upload", {"encrypted": True, "byteLength": 10})
        self.assertEqual(dynamodb.query_prefix("USER#dispatch-user", ""), [])

    def test_unknown_route_is_404_after_auth(self):
        status, answer = self.call("GET", "/nope")
        self.assertEqual(status, 404)
        self.assertEqual(answer["message"], "Route is not implemented.")
        os.environ["ENVIRONMENT"] = "prod"
        try:
            self.assertEqual(handler(event("GET", "/nope"), None)["statusCode"], 401)
        finally:
            os.environ["ENVIRONMENT"] = "test"

    def test_router_is_refused_before_its_body_is_read_while_bedrock_is_off(self):
        os.environ.pop("ARIA_BEDROCK_ENABLED", None)
        ev = event("POST", "/ai/router", user_id="dispatch-user")
        ev["body"] = "{not json"
        response = handler(ev, None)
        self.assertEqual(response["statusCode"], 503)
        self.assertEqual(body(response)["code"], "bedrock_disabled")


if __name__ == "__main__":
    unittest.main()
