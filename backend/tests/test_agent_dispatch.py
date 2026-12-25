from __future__ import annotations

import sys
import time
import unittest
from pathlib import Path

LAMBDA_DIR = Path(__file__).resolve().parents[1] / "infra" / "lambda"
if str(LAMBDA_DIR) not in sys.path:
    sys.path.insert(0, str(LAMBDA_DIR))

from aria_core.agent_dispatch import (
    AgentDispatcher,
    AgentRegistry,
    AgentRequest,
    available_inputs,
    local_llm_fallback,
    sanitize_character_profile,
    select_capabilities,
)


class AgentDispatchTests(unittest.TestCase):
    def test_concurrent_dispatch_preserves_request_order(self) -> None:
        registry = AgentRegistry()

        def _slow(req: AgentRequest) -> str:
            time.sleep(0.03 if req.capability == "first" else 0.0)
            return req.capability

        registry.register("first", _slow)
        registry.register("second", _slow)
        dispatcher = AgentDispatcher(registry)
        results = dispatcher.dispatch_many(
            [AgentRequest("first"), AgentRequest("second")],
            concurrent=True,
        )
        self.assertEqual([row.output for row in results], ["first", "second"])
        self.assertTrue(all(row.status == "ok" for row in results))

    def test_swapping_a_handler_does_not_change_the_caller(self) -> None:
        registry = AgentRegistry()
        registry.register("training", lambda req: "old")
        dispatcher = AgentDispatcher(registry)
        self.assertEqual(dispatcher.dispatch(AgentRequest("training")).output, "old")
        registry.register("training", lambda req: "new", transport="neural")
        result = dispatcher.dispatch(AgentRequest("training"))
        self.assertEqual(result.output, "new")
        self.assertEqual(result.transport, "neural")

    def test_selection_respects_required_inputs_and_persona_surfaces(self) -> None:
        registry = AgentRegistry()
        registry.register("cycle", lambda req: None, required_inputs=("cycle",))
        registry.register("sleep_surface", lambda req: None, persona_key="sleep")
        registry.register("readiness", lambda req: None)
        selected = select_capabilities(
            registry,
            inputs={"payload", "readiness"},
            workflow="orchestrate",
            persona={"preferredSurfaces": ["home"]},
        )
        self.assertEqual(selected, ["readiness"])
        selected_sleep = select_capabilities(
            registry,
            inputs={"payload", "cycle"},
            workflow="orchestrate",
            persona={"preferredSurfaces": ["sleep"]},
        )
        self.assertEqual(selected_sleep, ["cycle", "readiness", "sleep_surface"])

    def test_persona_sanitizer_drops_health_series(self) -> None:
        clean = sanitize_character_profile({
            "stance": "steady",
            "hrvMs": 55,
            "sleepNights": [{"asleepHours": 7}],
            "goals": ["sleep", "train"],
        })
        self.assertEqual(clean["stance"], "steady")
        self.assertEqual(clean["goals"], ["sleep", "train"])
        self.assertNotIn("hrvMs", clean)
        self.assertNotIn("sleepNights", clean)

    def test_llm_fallback_is_local_and_uses_top_task(self) -> None:
        out = local_llm_fallback(AgentRequest(
            "claude",
            {"prioritizedAction": "fallback"},
            {"proactiveTasks": [{"action": "Protect tonight's wind-down."}]},
        ))
        self.assertEqual(out["transport"], "local_fallback")
        self.assertFalse(out["usedRemote"])
        self.assertEqual(out["text"], "Protect tonight's wind-down.")

    def test_available_inputs_detect_cycle_and_biometrics(self) -> None:
        inputs = available_inputs({
            "currentReadiness": 70,
            "hrvMs": 50,
            "cycle": {"dayInCycle": 12},
        })
        self.assertIn("readiness", inputs)
        self.assertIn("hrv", inputs)
        self.assertIn("cycle", inputs)
        self.assertNotIn("restingHr", inputs)


if __name__ == "__main__":
    unittest.main()
