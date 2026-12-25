"""POST /ai/observe — health samples are not accepted or stored.

HealthKit ingest, Health Scout completeness, BodyModel, and daily story
run on-device. This route may still carry a coaching message (voice) so
ARIA can answer without a health warehouse. ``samples`` are stripped and
never written to METRIC# or ARIA#BODY_SNAPSHOT.

Incoming ``vitals`` and Apple Watch ``cardiac_events`` are evaluated in
memory by ``services.emergency``. A confirmed emergency writes a decision
audit (``EMERGENCY#``) with provenance — values, sample count, timestamp,
source — and returns ``emergency`` / ``trigger_emergency_sos``. Raw sample
windows are not warehoused.
"""

from __future__ import annotations

from dataclasses import asdict
from typing import Any

from http_responses import RouteError, ok
from aria_core import aria_engine
from aria_core import fusion as fusion_mod
from aria_core import health_privacy
from services.aria_context import CoachContextEngine

_context = CoachContextEngine()


def _context_payload(ctx: aria_engine.ARIAContext) -> dict[str, Any]:
    payload = asdict(ctx)
    payload["missing_fields"] = ctx.missing_fields
    return payload


def handle_post_observe(body: dict[str, Any], *, user_id: str | None = None) -> dict:
    from security import (
        MAX_CHAT_MESSAGE_CHARS,
        assert_body_user_matches_auth,
        sanitize_user_text,
    )

    # Prefer JWT-bound principal; reject spoofed body user_id.
    auth_uid = (user_id or "").strip()
    if auth_uid:
        try:
            uid = assert_body_user_matches_auth(body, auth_uid)
        except PermissionError as exc:
            raise RouteError(403, str(exc)) from exc
    else:
        uid = str(body.get("user_id") or "").strip()
        if not uid:
            raise RouteError(400, "user_id is required.")

    incoming = body.get("samples")
    raw: list[Any] = list(incoming) if isinstance(incoming, list) else []
    # Cap sample batch size to bound CPU / memory on abuse.
    if len(raw) > 500:
        raise RouteError(400, "samples batch too large (max 500).")

    from services import emergency as emergency_svc

    had_emergency_input = (
        body.get("vitals") is not None
        or body.get("cardiac_events") is not None
        or body.get("cardiacEvents") is not None
    )
    assessment = emergency_svc.assess_observe_payload(body)
    intent = None
    if assessment.escalate:
        intent = emergency_svc.maybe_escalate(assessment, user_id=uid)
        if intent is not None:
            emergency_svc.persist_audit(intent)

    # Health samples are not accepted or persisted. BodyModel lives on-device.
    health_rejected = len(raw)
    if body.get("vitals") is not None:
        health_rejected += 1
    body = {
        k: v
        for k, v in body.items()
        if k not in ("samples", "vitals", "cardiac_events", "cardiacEvents", "include_stored")
    }
    body["include_stored"] = False

    message = sanitize_user_text(str(body.get("message") or ""), max_chars=MAX_CHAT_MESSAGE_CHARS)

    permissions = aria_engine.DataPermissions.from_payload(body.get("permissions"))
    fused = fusion_mod.fuse_turn(
        uid,
        body,
        permissions,
        include_stored=False,
        persist=False,
        load_learner=True,
    )
    context = fused.context

    payload: dict[str, Any] = {
        "user_id": uid,
        "classification": {
            "accepted": 0,
            "rejected": health_rejected,
            "rejects": (
                [{"reason": "health_stays_on_device"}] * health_rejected
                if health_rejected
                else []
            ),
        },
        "snapshot": {},
        "aria_context": _context_payload(
            health_privacy.without_health_for_persona(context) or context
        ),
        "restricted_domains": fused.restricted or permissions.restricted(),
        "fusion": {**fused.fusion_sidecar(), "health_persisted": False},
        "daily_story": None,
        "notice": "Health data always stays on device, never goes to a server.",
    }

    if had_emergency_input:
        payload["emergency"] = emergency_svc.emergency_response_block(assessment, intent)
        if assessment.escalate:
            payload["client_action"] = emergency_svc.CLIENT_ACTION
            payload["wants_escalation"] = True
            payload["trigger_emergency_sos"] = True

    from aria_core import contextual_learner

    persona = fused.persona
    if fused.persona_status != "load_failed" and persona is not None and message:
        try:
            # This-turn adapt may still see body numbers. Persistence strips
            # health-derived plans/stance in save(); the response never echoes
            # a health-derived supervision_plan.
            contextual_learner.observe_turn(
                persona,
                message=message,
                tags=list(context.lifestyle.tags or []),
                ctx=context,
            )
        except fusion_mod.PERSONA_IO_ERRORS as exc:
            fused.persona_error = f"observe_turn:{exc.__class__.__name__}: {exc}"
        plan = getattr(persona, "last_plan", None)
        if isinstance(plan, dict) and not health_privacy.plan_has_health_conclusions(plan):
            payload["supervision_plan"] = dict(plan)

    if message:
        # /ai/chat stamps companion memory (last_insights/current_goals/
        # constraints) onto context before generating a response
        # (routes/aria.py) so user_model_block() and _companion_callback()
        # can speak from it. This path also calls generate_response with a
        # message (voice mode in particular) and was missing the same stamp.
        from services import editable_memory

        mem_settings = editable_memory.get_settings(uid)
        if permissions.allows("lifestyle") and editable_memory.auto_ingest_allowed(mem_settings):
            living = _context.get_or_create_context(uid)
            contextual_learner.stamp_living_context(context, living)

        voice = bool(body.get("voice_mode"))
        from aria_core import prompt_guard

        response = prompt_guard.checked(
            lambda: aria_engine.generate_response(
                message,
                context,
                permissions=permissions,
                voice_mode=voice,
                persona=persona,
                baselines=fused.baselines,
            )
        )
        payload["fusion"] = {**fused.fusion_sidecar(), **(response.get("fusion") or {})}
        if fused.persona_status != "load_failed" and persona is not None:
            try:
                brief = response.get("contextualization") if isinstance(response.get("contextualization"), dict) else {}
                stance = str((response.get("fusion") or {}).get("stance") or brief.get("stance") or "")
                contextual_learner.commit_action(
                    persona,
                    str(brief.get("bucket") or ""),
                    stance,
                    brief.get("specialists") or [],
                    event_bucket_key=brief.get("event_bucket"),
                    priority=brief.get("prioritize"),
                    stance_p=float((brief.get("stance_probs") or {}).get(stance, 0.0) or 0.0),
                    sources=brief.get("sources") or (),
                )
                contextual_learner.save(uid, persona, ctx=context)
            except fusion_mod.PERSONA_IO_ERRORS as exc:
                payload["fusion"]["persona_error"] = f"commit:{exc.__class__.__name__}: {exc}"
        payload["aria_response"] = response

    return ok(payload)
