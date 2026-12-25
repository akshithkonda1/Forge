"""Uniform, transport-agnostic agent dispatch for ARIA's predictive harness.

Callers ask for a capability name. They do not need to know whether the
handler is an in-process model, a neural module, a concurrent worker, or an
LLM slot. Claude and Grok are registered as core LLM capabilities, but the
default handlers stay local and deterministic so tests and offline paths
never leave the process.

Stdlib only. Stateless. Thread-safe registry. Concurrent dispatch preserves
request order in the returned results.
"""

from __future__ import annotations

import threading
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from typing import Any, Callable


AgentHandler = Callable[["AgentRequest"], Any]

# Health-series keys that must never be copied onto a persona/character
# profile. The orchestrator may use them for the current request only.
_PERSONA_BLOCKED_KEYS = frozenset({
    "hrv", "hrvms", "sleepminutes", "sleepnights", "sleep_nights",
    "restinghr", "cycle", "samples", "metrics", "vitals", "readiness",
    "currentreadiness", "heartrate", "bodyweight",
})


@dataclass(frozen=True)
class AgentRequest:
    capability: str
    payload: dict[str, Any] = field(default_factory=dict)
    context: dict[str, Any] = field(default_factory=dict)


@dataclass
class AgentResult:
    capability: str
    status: str
    output: Any = None
    duration_ms: float = 0.0
    transport: str = "in_process"
    error: str | None = None
    selected: bool = True
    skip_reason: str | None = None

    def to_trace(self) -> dict[str, Any]:
        return {
            "capability": self.capability,
            "status": self.status,
            "transport": self.transport,
            "durationMs": round(self.duration_ms, 3),
            "selected": self.selected,
            "skipReason": self.skip_reason,
            "error": self.error,
        }


@dataclass(frozen=True)
class AgentSpec:
    capability: str
    handler: AgentHandler
    transport: str = "in_process"
    required_inputs: tuple[str, ...] = ()
    workflows: tuple[str, ...] = ()
    persona_key: str | None = None


class AgentRegistry:
    """Capability -> handler map. Swap a handler without changing callers."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._specs: dict[str, AgentSpec] = {}

    def register(
        self,
        capability: str,
        handler: AgentHandler,
        *,
        transport: str = "in_process",
        required_inputs: tuple[str, ...] = (),
        workflows: tuple[str, ...] = (),
        persona_key: str | None = None,
    ) -> None:
        name = str(capability or "").strip()
        if not name:
            raise ValueError("capability is required")
        spec = AgentSpec(
            capability=name,
            handler=handler,
            transport=transport,
            required_inputs=tuple(required_inputs),
            workflows=tuple(workflows),
            persona_key=persona_key,
        )
        with self._lock:
            self._specs[name] = spec

    def get(self, capability: str) -> AgentSpec | None:
        with self._lock:
            return self._specs.get(capability)

    def capabilities(self) -> list[str]:
        with self._lock:
            return sorted(self._specs)

    def specs(self) -> list[AgentSpec]:
        with self._lock:
            return [self._specs[name] for name in sorted(self._specs)]


class AgentDispatcher:
    """Dispatch by capability. Concurrent batches keep request order."""

    def __init__(self, registry: AgentRegistry, *, max_workers: int = 4) -> None:
        self.registry = registry
        self.max_workers = max(1, int(max_workers))

    def dispatch(self, request: AgentRequest) -> AgentResult:
        spec = self.registry.get(request.capability)
        if spec is None:
            return AgentResult(
                capability=request.capability,
                status="missing",
                transport="none",
                error=f"no handler registered for {request.capability}",
                selected=False,
                skip_reason="unregistered",
            )
        started = time.perf_counter()
        try:
            output = spec.handler(request)
            status = "ok"
            error = None
        except Exception as exc:  # noqa: BLE001 — harness must isolate agent failures
            output = None
            status = "error"
            error = type(exc).__name__
        duration_ms = (time.perf_counter() - started) * 1000.0
        return AgentResult(
            capability=request.capability,
            status=status,
            output=output,
            duration_ms=duration_ms,
            transport=spec.transport,
            error=error,
        )

    def dispatch_many(
        self,
        requests: list[AgentRequest],
        *,
        concurrent: bool = False,
    ) -> list[AgentResult]:
        if not requests:
            return []
        if not concurrent or len(requests) == 1:
            return [self.dispatch(request) for request in requests]
        workers = min(self.max_workers, len(requests))
        with ThreadPoolExecutor(max_workers=workers) as pool:
            futures = [pool.submit(self.dispatch, request) for request in requests]
            return [future.result() for future in futures]


def sanitize_character_profile(raw: Any) -> dict[str, Any]:
    """Keep coaching-style persona fields and drop raw health series."""
    if not isinstance(raw, dict):
        return {}
    clean: dict[str, Any] = {}
    allowed = {
        "stance",
        "experience",
        "experienceLevel",
        "coachingTone",
        "preferredSurfaces",
        "goals",
        "peopleEnergy",
        "quietMode",
    }
    for key, value in raw.items():
        name = str(key)
        if name.lower().replace("_", "") in _PERSONA_BLOCKED_KEYS:
            continue
        if name not in allowed:
            continue
        if isinstance(value, (str, int, float, bool)) or value is None:
            clean[name] = value
        elif isinstance(value, list) and all(isinstance(item, str) for item in value):
            clean[name] = [str(item) for item in value[:8]]
    return clean


def available_inputs(raw: dict[str, Any]) -> set[str]:
    present: set[str] = set()
    if raw:
        present.add("payload")
    if _positive(raw.get("currentReadiness") if raw.get("currentReadiness") is not None else raw.get("readiness")):
        present.add("readiness")
    if _positive(raw.get("sleepMinutes")) or (
        isinstance(raw.get("sleepNights") or raw.get("sleep_nights"), list)
        and len(raw.get("sleepNights") or raw.get("sleep_nights") or []) >= 2
    ):
        present.add("sleep")
    if _positive(raw.get("hrvMs") if raw.get("hrvMs") is not None else raw.get("hrv")):
        present.add("hrv")
    if _positive(raw.get("restingHr")):
        present.add("restingHr")
    if _positive(raw.get("todayStrain")):
        present.add("training")
    if isinstance(raw.get("cycle"), dict) and raw.get("cycle"):
        present.add("cycle")
    if isinstance(raw.get("isLutealPhase"), bool):
        present.add("lutealFlag")
    if isinstance(raw.get("learner"), dict) and raw.get("learner"):
        present.add("learner")
    if sanitize_character_profile(raw.get("characterProfile") or raw.get("persona")):
        present.add("persona")
    return present


def select_capabilities(
    registry: AgentRegistry,
    *,
    inputs: set[str],
    workflow: str,
    persona: dict[str, Any] | None = None,
) -> list[str]:
    """Pick agents whose declared inputs, workflow, and persona gates match."""
    persona = persona or {}
    preferred = persona.get("preferredSurfaces")
    preferred_set = {str(item) for item in preferred} if isinstance(preferred, list) else set()
    selected: list[str] = []
    for spec in registry.specs():
        if spec.required_inputs and not set(spec.required_inputs).issubset(inputs):
            continue
        if spec.workflows and workflow not in spec.workflows:
            continue
        if spec.persona_key and preferred_set and spec.persona_key not in preferred_set:
            continue
        selected.append(spec.capability)
    return selected


def local_llm_fallback(request: AgentRequest) -> dict[str, Any]:
    """Deterministic stand-in for Claude/Grok slots. Never leaves process."""
    tasks = request.context.get("proactiveTasks") if isinstance(request.context, dict) else None
    top = tasks[0] if isinstance(tasks, list) and tasks else {}
    action = ""
    if isinstance(top, dict):
        action = str(top.get("action") or "")
    if not action:
        action = str((request.payload or {}).get("prioritizedAction") or "")
    provider = request.capability if request.capability in {"claude", "grok", "llm_core"} else "llm_core"
    return {
        "provider": provider,
        "transport": "local_fallback",
        "usedRemote": False,
        "text": action,
    }


def _positive(value: Any) -> bool:
    try:
        return float(value) > 0
    except (TypeError, ValueError):
        return False
