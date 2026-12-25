"""Per-user daily Bedrock request/token caps and safe Converse caching."""

from __future__ import annotations

import os
import unittest
from unittest.mock import MagicMock, patch

import _bootstrap

_bootstrap.load()

import aria_pause  # noqa: E402
from ai_router import (  # noqa: E402
    HARD_MAX_TOKENS,
    BedrockGateway,
    RouteSettings,
    RoutingError,
    reset_response_cache,
)
from storage import dynamodb as dynamodb_store  # noqa: E402
from token_budget import finish_turn, is_unbilled_error, reserve, set_user, settle  # noqa: E402
from security import _rate_window  # noqa: E402
from storage.keys import rate_limit_key  # noqa: E402
from http_responses import RouteError  # noqa: E402


def _counter(user_id: str, action: str) -> int:
    window_id, _ttl = _rate_window(hours=24)
    key = rate_limit_key(user_id, f"{action}:{window_id}")
    return int((dynamodb_store.get_item(key["pk"], key["sk"]) or {}).get("count", 0))


class TokenBudgetTests(unittest.TestCase):
    def setUp(self):
        dynamodb_store.clear_local_store()
        set_user("budget-user")
        os.environ["ARIA_DAILY_REQUEST_CAP"] = "2"
        os.environ["ARIA_DAILY_TOKEN_CAP"] = "600"

    def tearDown(self):
        set_user(None)
        os.environ.pop("ARIA_DAILY_REQUEST_CAP", None)
        os.environ.pop("ARIA_DAILY_TOKEN_CAP", None)
        dynamodb_store.clear_local_store()

    def test_second_request_is_allowed_and_third_is_429(self):
        # One request is charged per user turn; set_user starts a turn.
        reserve(tokens=100)
        set_user("budget-user")
        reserve(tokens=100)
        set_user("budget-user")
        with self.assertRaises(RouteError) as ctx:
            reserve(tokens=100)
        self.assertEqual(ctx.exception.status_code, 429)
        self.assertEqual(ctx.exception.code, "aria_daily_request_cap")

    def test_several_model_calls_in_one_turn_charge_one_request(self):
        # The ensemble tier is three models and a critic for one question.
        for _ in range(4):
            reserve(tokens=100)
        self.assertEqual(_counter("budget-user", "aria-daily-requests"), 1)
        self.assertEqual(_counter("budget-user", "aria-daily-tokens"), 400)

    def test_unused_reservation_is_refunded_against_reported_usage(self):
        reservation = reserve(tokens=500)
        settle(reservation, succeeded=True, output_tokens=120, input_tokens=900)
        self.assertEqual(_counter("budget-user", "aria-daily-tokens"), 120)
        usage = finish_turn()
        self.assertEqual(usage, {"calls": 1, "input": 900, "output": 120})
        # The turn produced an answer, so its request stays charged.
        self.assertEqual(_counter("budget-user", "aria-daily-requests"), 1)

    def test_success_without_usage_keeps_the_whole_reservation(self):
        reservation = reserve(tokens=500)
        settle(reservation, succeeded=True, output_tokens=None)
        self.assertEqual(_counter("budget-user", "aria-daily-tokens"), 500)

    def test_rejected_call_is_refunded_in_full(self):
        reservation = reserve(tokens=500)
        settle(reservation, succeeded=False, billed=False)
        finish_turn()
        self.assertEqual(_counter("budget-user", "aria-daily-tokens"), 0)
        self.assertEqual(_counter("budget-user", "aria-daily-requests"), 0)

    def test_timed_out_call_is_not_refunded(self):
        # The client picks the timeout and the model may have billed anyway:
        # refunding here would be a way to spend without being charged.
        reservation = reserve(tokens=500)
        settle(reservation, succeeded=False, billed=True)
        finish_turn()
        self.assertEqual(_counter("budget-user", "aria-daily-tokens"), 500)
        self.assertEqual(_counter("budget-user", "aria-daily-requests"), 1)

    def test_only_service_rejections_count_as_unbilled(self):
        class Rejected(Exception):
            response = {"Error": {"Code": "ThrottlingException"}}

        self.assertTrue(is_unbilled_error(Rejected()))
        self.assertFalse(is_unbilled_error(TimeoutError("read timed out")))

    def test_token_cap_blocks_before_converse(self):
        reserve(tokens=400)
        with self.assertRaises(RouteError) as ctx:
            reserve(tokens=300)
        self.assertEqual(ctx.exception.status_code, 429)
        self.assertEqual(ctx.exception.code, "aria_daily_token_cap")

    def test_zero_caps_disable_enforcement(self):
        os.environ["ARIA_DAILY_REQUEST_CAP"] = "0"
        os.environ["ARIA_DAILY_TOKEN_CAP"] = "0"
        for _ in range(5):
            reserve(tokens=10_000)

    def test_client_max_tokens_are_hard_capped(self):
        settings = RouteSettings.from_payload({"maxTokens": 50_000})
        self.assertEqual(settings.max_tokens, HARD_MAX_TOKENS)


class ResponseCacheTests(unittest.TestCase):
    def setUp(self):
        dynamodb_store.clear_local_store()
        reset_response_cache()
        aria_pause.reset_cache()
        set_user("cache-user")
        os.environ["ARIA_BEDROCK_ENABLED"] = "true"
        os.environ.pop("ARIA_PAUSED_PARAMETER_NAME", None)
        os.environ["ARIA_DAILY_REQUEST_CAP"] = "0"
        os.environ["ARIA_DAILY_TOKEN_CAP"] = "0"
        self.bedrock = MagicMock()
        self.bedrock.converse.return_value = {
            "output": {"message": {"content": [{"text": "cached-answer"}]}},
            "usage": {"inputTokens": 3, "outputTokens": 4},
            "stopReason": "end_turn",
        }
        self._client_patch = patch("ai_router.BedrockGateway._get_bedrock_client", return_value=self.bedrock)
        self._client_patch.start()

    def tearDown(self):
        self._client_patch.stop()
        reset_response_cache()
        aria_pause.reset_cache()
        set_user(None)
        os.environ.pop("ARIA_BEDROCK_ENABLED", None)
        os.environ.pop("ARIA_PAUSED_PARAMETER_NAME", None)
        os.environ.pop("ARIA_DAILY_REQUEST_CAP", None)
        os.environ.pop("ARIA_DAILY_TOKEN_CAP", None)

    def test_identical_converse_hits_cache_not_bedrock(self):
        gateway = BedrockGateway(region_name="us-east-1")
        first = gateway.converse(
            model_id="global.anthropic.claude-sonnet-5-5",
            system_prompt="s",
            user_prompt="same",
            max_tokens=128,
            temperature=0.2,
        )
        second = gateway.converse(
            model_id="global.anthropic.claude-sonnet-5-5",
            system_prompt="s",
            user_prompt="same",
            max_tokens=128,
            temperature=0.2,
        )
        self.assertEqual(first["answer"], "cached-answer")
        self.assertEqual(second["answer"], "cached-answer")
        self.assertEqual(self.bedrock.converse.call_count, 1)

    def test_cache_hit_spends_no_budget(self):
        os.environ["ARIA_DAILY_REQUEST_CAP"] = "5"
        os.environ["ARIA_DAILY_TOKEN_CAP"] = "1000"
        gateway = BedrockGateway(region_name="us-east-1")
        for _ in range(3):
            set_user("cache-user")
            gateway.converse(
                model_id="global.anthropic.claude-sonnet-5-5",
                system_prompt="s",
                user_prompt="same",
                max_tokens=128,
                temperature=0.2,
            )
            finish_turn()
        self.assertEqual(self.bedrock.converse.call_count, 1)
        # One real call: one request, and the four output tokens it reported.
        self.assertEqual(_counter("cache-user", "aria-daily-requests"), 1)
        self.assertEqual(_counter("cache-user", "aria-daily-tokens"), 4)

    def test_paused_skips_cache_and_bedrock(self):
        os.environ["ARIA_PAUSED_PARAMETER_NAME"] = "/forge-test/ai/ARIA_PAUSED"
        ssm = MagicMock()
        ssm.get_parameter.return_value = {"Parameter": {"Value": "true"}}
        with patch("aria_pause._ssm_client", return_value=ssm):
            aria_pause.reset_cache()
            gateway = BedrockGateway(region_name="us-east-1")
            with self.assertRaises(RoutingError):
                gateway.converse(
                    model_id="global.anthropic.claude-sonnet-5-5",
                    system_prompt="s",
                    user_prompt="same",
                    max_tokens=128,
                    temperature=0.2,
                )
        self.bedrock.converse.assert_not_called()
        os.environ.pop("ARIA_PAUSED_PARAMETER_NAME", None)
