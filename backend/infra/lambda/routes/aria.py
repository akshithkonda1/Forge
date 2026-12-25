from __future__ import annotations

import copy
import re
from typing import Any

from http_responses import RouteError, ok
from security import (
    MAX_ARCHETYPE_DESCRIPTION_CHARS,
    MAX_CHAT_MESSAGE_CHARS,
    assert_body_user_matches_auth,
    enforce_user_rate_limit,
    sanitize_user_text,
)
from aria_core import aria_engine
from services.aria_context import CoachContextEngine
from services.feedback import FeedbackEngine
from services import weekly_review

_context = CoachContextEngine()
_feedback = FeedbackEngine(_context)

# Partner / cycle prefixes must never enter the personal model, recentPatterns,
# persona persist, or short-term memory. Match iOS FakeCalendarPack deny list.
_DENIED_LIFESTYLE = re.compile(
    r"(?i)^(?:"
    r"partner_"
    r"|support_cycle:"
    r"|partner_name:"
    r"|partner_phase:"
    r"|partner_day:"
    r"|partner_cycle:"
    r"|cycle:fertile"
    r"|cycle:tww"
    r"|cycle:goal:trying"
    r"|cycle:bleeding"
    r"|cycle:condition"
    r")"
)
_BUSY_WINDOW_LABEL = "Busy window"


def _history_text(item: Any) -> str:
    if isinstance(item, str):
        return item.strip()
    if not isinstance(item, dict):
        return ""
    return str(
        item.get("content")
        or item.get("message")
        or item.get("text")
        or ""
    ).strip()


def _history_role(item: Any) -> str:
    if isinstance(item, str):
        return "user"
    if not isinstance(item, dict):
        return ""
    return str(item.get("role") or item.get("speaker") or "user").strip().lower()


def _denied_lifestyle_token(token: str) -> bool:
    return bool(_DENIED_LIFESTYLE.search(str(token or "").strip()))


_RISK_MEMORY = re.compile(
    r"(?i)\b(?:overtrain\w*|overreach\w*|fatigue|deload|acwr|debt)\b"
    r"|workload is running hot"
    r"|\d+(?:\.\d+)?\s*h short"
)
_STUCK_UNIT = re.compile(r"\d+(?:\.\d+)?[A-Za-z]")


def _insight_takeaway(prose: str) -> str:
    """First real sentence of ``prose_summary``. Skip any takeaway with a digit.

    ``str.split(".")`` used to cut ``6.5 h`` down to ``...at 6``.
    Blocking-pattern ``card['risk']`` wording and state-read clauses are never
    stored in last_insights.
    """
    text = str(prose or "").strip()
    if not text:
        return ""
    first = re.split(r"(?<=[.!?])\s+", text, maxsplit=1)[0].strip()
    if not first or re.search(r"\d", first) or _STUCK_UNIT.search(first):
        return ""
    # A question is not something we landed on: "Last time we landed on Quick
    # one first: What did last night's sleep look like…?"
    if first.endswith("?"):
        return ""
    if _RISK_MEMORY.search(first):
        return ""
    try:
        from aria_core import state_read
    except ImportError:
        return first
    if state_read._already_has_read(first):
        return ""
    return first


def sanitize_user_memory_text(raw: str) -> str:
    """Refuse/strip partner/cycle tokens from a user-authored vault note.

    Mirrors iOS ``AriaFactPrivacy.sanitizeSummary`` denied-lifestyle prefixes
    (``_DENIED_LIFESTYLE``). Empty string means refused — never store, never
    coach. Does not invent QoL. Calendar title/attendee/place tokens drop too;
    event-dict title redaction stays on ``_redact_calendar_event_titles``.
    """
    text = str(raw or "").strip()
    if not text:
        return ""
    kept: list[str] = []
    for token in text.split():
        lower = token.lower()
        if "@" in token:
            continue
        if lower.startswith(
            (
                "calendar:title:",
                "calendar:attendee:",
                "calendar:place:",
                "calendar:location:",
            )
        ):
            continue
        if _denied_lifestyle_token(token):
            continue
        kept.append(token)
    cleaned = " ".join(kept).strip()
    if any(_denied_lifestyle_token(part) for part in cleaned.split()):
        return ""
    return cleaned


def _filter_lifestyle_tokens(values: Any) -> list[str]:
    if not isinstance(values, list):
        return []
    try:
        from aria_core import hobby_fit as hf
    except ImportError:
        hf = None
    kept: list[str] = []
    for item in values:
        text = str(item).strip()
        if not text or _denied_lifestyle_token(text):
            continue
        if hf is not None and hf.blocked_memory_token(text):
            continue
        try:
            from services import coach_context as _cc
        except ImportError:
            _cc = None
        if _cc is not None and _cc.people_tag_is_dirty(text):
            continue
        kept.append(text)
    return kept


def _sanitize_hobby_rows(values: Any) -> list[dict[str, Any]]:
    """Hobby labels only. Rows never flatten into recentPatterns."""
    try:
        from aria_core import hobby_fit as hf
    except ImportError:
        return []
    return hf.normalize_hobbies(values)


def _sanitize_hobby_fields(container: dict[str, Any]) -> None:
    if "hobbies" in container:
        container["hobbies"] = _sanitize_hobby_rows(container.get("hobbies"))


def _sanitize_lifestyle_dict(lifestyle: dict[str, Any]) -> None:
    """Strip partner/cycle PII. Never invent a QoL score."""
    lifestyle["tags"] = _filter_lifestyle_tokens(lifestyle.get("tags"))
    if "recentPatterns" in lifestyle or "recent_patterns" in lifestyle:
        lifestyle["recentPatterns"] = _filter_lifestyle_tokens(
            lifestyle.get("recentPatterns") or lifestyle.get("recent_patterns")
        )
        if "recent_patterns" in lifestyle:
            lifestyle["recent_patterns"] = list(lifestyle["recentPatterns"])


def _redact_calendar_event_titles(events: Any) -> list[dict[str, Any]]:
    """Busy-window / time only — drop title, summary, and name."""
    if not isinstance(events, list):
        return []
    redacted: list[dict[str, Any]] = []
    for event in events:
        if not isinstance(event, dict):
            continue
        item = dict(event)
        item.pop("summary", None)
        item.pop("name", None)
        item["title"] = _BUSY_WINDOW_LABEL
        redacted.append(item)
    return redacted


# Same phrases as AriaOnDeviceHealthPolicy.isLifeStageStatus. The owner's own
# words ("I'm pregnant") do not match. System tracking copy does.
_LIFE_STAGE_PHRASES = (
    "pregnancy tracking",
    "postpartum tracking",
    "menopause tracking",
    "tracking a pregnancy",
    "tracking postpartum",
    "tracking menopause",
    "not prenatal",
)


def _is_life_stage_status(text: str) -> bool:
    value = text.lower()
    if any(phrase in value for phrase in _LIFE_STAGE_PHRASES):
        return True
    return "cycle:" in value and any(
        needle in value for needle in ("pregnan", "postpartum", "menopause")
    )


def _without_life_stage_status(text: str) -> str:
    """Drop tracking-status segments. Leaves an unrelated sentence in place."""
    lines: list[str] = []
    for line in str(text or "").split("\n"):
        kept = [part for part in line.split(" | ") if not _is_life_stage_status(part)]
        joined = " | ".join(kept).strip()
        if joined:
            lines.append(joined)
    return "\n".join(lines)


def _strip_conversation_block(conv: dict[str, Any]) -> None:
    summary = conv.get("summary")
    if isinstance(summary, str):
        stripped = _without_life_stage_status(summary)
        conv["summary"] = stripped or None
    for key in ("recentTurns", "recent_turns"):
        turns = conv.get(key)
        if not isinstance(turns, list):
            continue
        cleaned: list[Any] = []
        for turn in turns:
            if isinstance(turn, str):
                cleaned.append(_without_life_stage_status(turn))
                continue
            if isinstance(turn, dict):
                item = dict(turn)
                for content_key in ("content", "message", "text"):
                    if isinstance(item.get(content_key), str):
                        item[content_key] = _without_life_stage_status(item[content_key])
                cleaned.append(item)
                continue
            cleaned.append(turn)
        conv[key] = cleaned


def _strip_remote_cycle_status(container: dict[str, Any]) -> None:
    """Cycle phase law and life-stage tracking copy stay off the cloud request."""
    lifestyle = container.get("lifestyle")
    if isinstance(lifestyle, dict):
        lifestyle.pop("cyclePhaseDirective", None)
        lifestyle.pop("cycle_phase_directive", None)
    conversation = container.get("conversation")
    if isinstance(conversation, dict):
        _strip_conversation_block(conversation)


def sanitize_inbound_chat_payload(payload: dict[str, Any]) -> dict[str, Any]:
    """Strip partner/cycle tags and calendar titles before fuse/ingest.

    Does not add ``qualityOfLifeScore`` / ``qol:<n>`` — ARIA never invents QoL.
    """
    clean = copy.deepcopy(payload) if isinstance(payload, dict) else {}
    context = clean.get("context")
    if isinstance(context, dict):
        lifestyle = context.get("lifestyle")
        if isinstance(lifestyle, dict):
            _sanitize_lifestyle_dict(lifestyle)
        if "lifestyle_tags" in context:
            context["lifestyle_tags"] = _filter_lifestyle_tokens(context.get("lifestyle_tags"))
        if "tags" in context:
            context["tags"] = _filter_lifestyle_tokens(context.get("tags"))
    lifestyle = clean.get("lifestyle")
    if isinstance(lifestyle, dict):
        _sanitize_lifestyle_dict(lifestyle)
    for key in ("tags", "lifestyle_tags"):
        if key in clean:
            clean[key] = _filter_lifestyle_tokens(clean.get(key))
    for key in ("recentPatterns", "recent_patterns"):
        if key in clean:
            clean[key] = _filter_lifestyle_tokens(clean.get(key))
    _sanitize_hobby_fields(clean)
    if isinstance(context, dict):
        _sanitize_hobby_fields(context)
        lifestyle = context.get("lifestyle")
        if isinstance(lifestyle, dict):
            _sanitize_hobby_fields(lifestyle)
    lifestyle = clean.get("lifestyle")
    if isinstance(lifestyle, dict):
        _sanitize_hobby_fields(lifestyle)
    if "calendar_events" in clean:
        clean["calendar_events"] = _redact_calendar_event_titles(clean.get("calendar_events"))
    _strip_remote_cycle_status(clean)
    if isinstance(context, dict):
        _strip_remote_cycle_status(context)
    return clean


def _voice_mode(body: dict[str, Any]) -> bool:
    if bool(body.get("voice_mode")):
        return True
    return str(body.get("mode") or "").strip().lower() == "voice"


def _bind_user(body: dict[str, Any], user_id: str) -> str:
    """Authoritative principal wins; reject spoofed body user_id."""
    try:
        return assert_body_user_matches_auth(body, user_id)
    except PermissionError as exc:
        raise RouteError(403, str(exc)) from exc


def _lifestyle_tags(context: Any, living: Any, permissions: Any) -> list[str]:
    tags: list[str] = []
    if not permissions.allows("lifestyle"):
        return tags
    tags = list(context.lifestyle.tags or [])
    for tag in getattr(living, "lifestyle_tags", None) or []:
        if tag not in tags:
            tags.append(tag)
    return _filter_lifestyle_tokens(tags)


def _merge_fusion(response: dict[str, Any], fused: Any) -> None:
    sidecar = fused.fusion_sidecar()
    existing = response.get("fusion") if isinstance(response.get("fusion"), dict) else {}
    response["fusion"] = {**sidecar, **existing}


def _conversation_block(body: dict[str, Any]) -> dict[str, Any]:
    """Conversation history from this request body only — never persisted memory."""
    conv = body.get("conversation")
    if isinstance(conv, dict):
        return conv
    ctx = body.get("context")
    if isinstance(ctx, dict) and isinstance(ctx.get("conversation"), dict):
        return ctx["conversation"]
    return {}


def _turn_from_history(body: dict[str, Any]) -> int:
    """Count prior turns from the inbound conversation payload."""
    conv = _conversation_block(body)
    for key in ("totalTurns", "total_turns"):
        raw = conv.get(key)
        if raw is None:
            continue
        try:
            return max(0, int(raw))
        except (TypeError, ValueError):
            pass
    for key in ("recentTurns", "recent_turns"):
        recent = conv.get(key)
        if isinstance(recent, list):
            return len(recent)
    for key in ("history", "prior_turns", "messages"):
        rows = body.get(key)
        if isinstance(rows, list):
            return len(rows)
    return 0


def _request_turn(body: dict[str, Any]) -> int:
    """Turn counter from the request/session, else inbound conversation history.

    Never reads remember_short_term, last_insights, notes, or persisted fusion.
    """
    raw = body.get("turn")
    session = body.get("session")
    if raw is None and isinstance(session, dict):
        raw = session.get("turn")
    if raw is not None:
        try:
            return max(0, int(raw))
        except (TypeError, ValueError):
            pass
    return _turn_from_history(body)


def _checked_speak(fn, *args, **kwargs):
    """Small SimRunner check. Weak evidence becomes an estimate, not an error."""
    from aria_core import prompt_guard

    return prompt_guard.checked(lambda: fn(*args, **kwargs))


def handle_post_ai_chat(body: dict[str, Any], *, user_id: str) -> dict:
    """Layer 4 — structured ARIA chat response.

    Reasoning lives in ``aria_core.aria_engine`` (deterministic core + optional
    Bedrock). This route owns auth binding, sanitization, and relationship state.
    Body truth comes from the same ``fusion.fuse_turn`` path ``/ai/observe`` uses.
    """
    uid = _bind_user(body, user_id)
    try:
        enforce_user_rate_limit(uid, action="aria-chat", limit=60, window_hours=1)
    except PermissionError as exc:
        raise RouteError(429, str(exc) or "Too many requests.") from exc
    message = sanitize_user_text(
        str(body.get("message") or ""),
        max_chars=MAX_CHAT_MESSAGE_CHARS,
    )
    if not message:
        raise RouteError(400, "message is required.")

    voice_mode = _voice_mode(body)
    insight_mode = str(body.get("mode") or "").strip().lower() == "insight"
    # Never trust body.user_id for context — stamp auth principal into payload.
    # Strip partner/cycle PII and calendar titles before fuse + ingest persist.
    payload = sanitize_inbound_chat_payload(body)
    payload["user_id"] = uid
    permissions = aria_engine.DataPermissions.from_payload(body.get("permissions"))

    from aria_core import contextual_learner
    from aria_core import fusion as fusion_mod
    from aria_core import guidance
    from aria_core import health_privacy

    # Voice-first triage: the client echoes the previous turn's
    # ``safety.reply_topic`` so this answer resolves case by case. Unknown or
    # forged tokens are dropped by the whitelist parse.
    pending_triage = guidance.parse_triage_topic(body.get("triage_topic"))
    triage_token = (
        guidance.triage_reply_topic(*pending_triage) if pending_triage else None
    )
    cardiac_emergency = bool(body.get("cardiac_emergency") or body.get("cardiacEmergency"))
    cardiac_provenance = body.get("cardiac_emergency_provenance") or body.get("cardiacEmergencyProvenance")
    if isinstance(cardiac_provenance, dict):
        cardiac_provenance = cardiac_provenance.get("summary") or str(cardiac_provenance)
    guardrail = guidance.assess(
        message,
        triage_topic=triage_token,
        cardiac_emergency=cardiac_emergency,
        cardiac_provenance=str(cardiac_provenance) if cardiac_provenance else None,
    )
    safety_band = guardrail.band if guardrail else guidance.COACH
    safety_lock = safety_band in guidance.SAFETY_LOCK_BANDS
    feed_sent = "ariaFeed" in body
    shared_page = None
    if feed_sent and not safety_lock:
        from services import web_ingest

        shared_page = web_ingest.accept_shared_page(
            body.get("ariaFeed"),
            domain_allowed=permissions.allows,
        )
    # The page is a sidecar. It must not ride into fuse as account context.
    payload.pop("ariaFeed", None)

    fused = fusion_mod.fuse_turn(
        uid,
        payload,
        permissions,
        include_stored=False,
        persist=False,
        load_learner=True,
    )
    context = fused.context
    persona = fused.persona
    turn = _request_turn(body)
    from services import editable_memory

    mem_settings = editable_memory.get_settings(uid)
    allow_ingest = editable_memory.auto_ingest_allowed(mem_settings)
    living = _context.get_or_create_context(uid)
    raw_tags = list(getattr(living, "lifestyle_tags", None) or [])
    raw_patterns = list(getattr(living, "recent_patterns", None) or [])
    living.lifestyle_tags = _filter_lifestyle_tokens(raw_tags)
    living.recent_patterns = health_privacy.filter_health_pattern_tokens(
        _filter_lifestyle_tokens(raw_patterns)
    )
    if (
        not safety_lock
        and (
            living.lifestyle_tags != raw_tags
            or living.recent_patterns != raw_patterns
        )
    ):
        _context.update_context(
            uid,
            {
                "lifestyle_tags": living.lifestyle_tags,
                "recent_patterns": living.recent_patterns,
            },
        )
    elif safety_lock:
        living.lifestyle_tags = raw_tags
        living.recent_patterns = raw_patterns
    tags = _lifestyle_tags(context, living, permissions)
    if permissions.allows("lifestyle") and allow_ingest and not safety_lock:
        contextual_learner.stamp_living_context(context, living)
        from services import coach_context as _coach_context

        _coach_context.file_people_tags(
            uid,
            payload,
            allow_ingest=True,
            safety_lock=False,
            engine=_context,
        )

    # Slice 3: typed open loops — one path vault Events ↔ STM. SAFETY_LOCK
    # and remember-me off write neither store. Speak stays coach words.
    open_loop = None
    if permissions.allows("lifestyle") and not insight_mode:
        from services import open_loops as open_loops_mod

        open_loop = open_loops_mod.file_open_loop(
            _context,
            uid,
            message,
            settings=mem_settings,
            safety_lock=safety_lock,
        )
        if open_loop is not None:
            tag = open_loop.horizon_tag
            if tag not in context.lifestyle.tags:
                context.lifestyle.tags.append(tag)
            if tag not in context.lifestyle.recent_patterns:
                context.lifestyle.recent_patterns.append(tag)

    # Lifestyle cards: deterministic only. No Bedrock, no Dynamo relationship
    # bump, no weekly briefing, no learner write-back. Opening a tab must not
    # cost a chat turn — but it still consumes the fused snapshot + current
    # stance so the card is not a second picture of the body.
    if insight_mode:
        response = _checked_speak(
            aria_engine.generate_response,
            message,
            context,
            permissions=permissions,
            voice_mode=voice_mode,
            persona=persona,
            baselines=fused.baselines,
            user_id=uid,
            turn=turn,
            guidance_band=safety_band,
            triage_topic=triage_token,
            relationship_level=living.relationship_level,
            shared_page=shared_page,
            cardiac_emergency=cardiac_emergency,
            cardiac_provenance=str(cardiac_provenance) if cardiac_provenance else None,
        )
        _merge_fusion(response, fused)
        response.update(
            {
                "rich_card": None,
                "context_updates": {},
                "memory_reference": None,
                "missing_fields": aria_engine.apply_permissions(context, permissions)[0].missing_fields,
                "reasoning_source": "deterministic",
            }
        )
        if feed_sent:
            response["sharedPage"] = shared_page if shared_page is not None and not safety_lock else None
        return ok(response)

    if fused.persona_status != "load_failed" and persona is not None and not safety_lock:
        try:
            contextual_learner.observe_turn(
                persona,
                message=message,
                tags=tags,
                relationship_level=living.relationship_level,
                ctx=context,
            )
        except fusion_mod.PERSONA_IO_ERRORS as exc:
            fused.persona_error = f"observe_turn:{exc.__class__.__name__}: {exc}"

    weekly_note = weekly_review.briefing_for_chat(uid)
    if weekly_note and not safety_lock:
        message = f"{weekly_note}\n\n{message}"
    roster = aria_engine.normalize_coach_agents(body.get("agents"), body.get("agent"))
    if aria_engine.bedrock_enabled():
        # One model call. Honesty still applies; a second call would bill
        # Bedrock to replay wording that is not supposed to be deterministic.
        from aria_core import prompt_guard

        response = prompt_guard.gate_once(
            aria_engine.generate_response_live(
                message,
                context,
                permissions=permissions,
                voice_mode=voice_mode,
                agents=roster,
                persona=persona,
                baselines=fused.baselines,
                user_id=uid,
                turn=turn,
                guidance_band=safety_band,
                triage_topic=triage_token,
                relationship_level=living.relationship_level,
                shared_page=shared_page,
                cardiac_emergency=cardiac_emergency,
                cardiac_provenance=str(cardiac_provenance) if cardiac_provenance else None,
            )
        )
    else:
        response = _checked_speak(
            aria_engine.generate_response,
            message,
            context,
            permissions=permissions,
            voice_mode=voice_mode,
            persona=persona,
            baselines=fused.baselines,
            user_id=uid,
            turn=turn,
            guidance_band=safety_band,
            triage_topic=triage_token,
            relationship_level=living.relationship_level,
            shared_page=shared_page,
            cardiac_emergency=cardiac_emergency,
            cardiac_provenance=str(cardiac_provenance) if cardiac_provenance else None,
        )
        response["agent"] = roster[0]
        response["agents"] = roster
    _merge_fusion(response, fused)

    # Background Swarm: Grok-agentic read/evaluate/write over the wearable
    # dataset. Deterministic here — no Bedrock — so dummy/test-ready ARIA
    # exercises the same contract without plugging in a model.
    if not insight_mode and not safety_lock:
        from services import aria_swarm as swarm_mod

        snapshot = fused.snapshot if isinstance(fused.snapshot, dict) else {}
        response["swarm"] = swarm_mod.run_swarm(
            context=context,
            samples=None,
            connected=snapshot.get("sources") or [],
            persist_to=None,
            user_id=uid,
        )

    # Companion memory (lifestyle-gated): ingest calendar, run ARIA's daily
    # self-evaluation once per day, and offer a daily check-in. All deterministic
    # and side-effect-scoped to the user's own memory.
    # memory_enabled false: auto-ingest / evaluate / check-in / prompt inject
    # stop (off ≠ delete). See editable_memory.auto_ingest_allowed.
    memory_block = ""
    checkin_payload: dict[str, Any] | None = None
    calendar_ingested: list[dict[str, Any]] = []
    memory: str | None = None
    from aria_core import health_privacy

    if permissions.allows("lifestyle") and allow_ingest and not safety_lock:
        events = payload.get("calendar_events")
        if isinstance(events, list):
            calendar_ingested = [m.to_dict() for m in _context.ingest_calendar_events(uid, events)]
        if _context.needs_daily_evaluation(uid):
            _context.evaluate_memory(uid)
        checkin = _context.daily_checkin(uid)
        checkin_payload = checkin.to_dict() if checkin else None
        memory_block = health_privacy.filter_memory_text(
            _context.memory_prompt_block(uid), payload
        )
    if permissions.allows("lifestyle") and not safety_lock:
        memory = health_privacy.filter_memory_text(
            _context.memory_reference(uid, message) or "", payload
        ) or None
    # Phase 1: relationship only grows on non-clarification + >24h since last promotion
    # (prevents chat spam inflating trust). Uses dedicated last_promoted_at, not last_updated.
    response_type = str(response.get("response_type") or "")
    should_promote = response_type != "clarification"
    if should_promote:
        ctx_before = _context.get_or_create_context(uid)
        last_promoted = ctx_before.last_promoted_at
        if last_promoted is not None:
            from datetime import timezone
            import datetime as _dt
            now = _dt.datetime.now(timezone.utc)
            hours_since = (now - last_promoted).total_seconds() / 3600
            if hours_since < 24:
                should_promote = False
    rich = _context.build_rich_context(uid, {})
    if should_promote:
        updated_level = min(10, int(rich.get("relationship_level", 1)) + 1)
        from datetime import timezone
        import datetime as _dt
        now = _dt.datetime.now(timezone.utc)
        _context.update_context(uid, {"relationship_level": updated_level, "last_promoted_at": now})
    else:
        updated_level = int(rich.get("relationship_level", 1))

    brief = response.get("contextualization") if isinstance(response.get("contextualization"), dict) else {}
    shipped_stance = str((response.get("fusion") or {}).get("stance") or brief.get("stance") or "")
    if persona is not None and fused.persona_status != "load_failed" and not safety_lock:
        try:
            probs = brief.get("stance_probs") or {}
            stance = shipped_stance or str(brief.get("stance") or "")
            stance_p = 0.0
            if isinstance(probs, dict) and stance:
                try:
                    stance_p = float(probs.get(stance, 0.0) or 0.0)
                except (TypeError, ValueError):
                    stance_p = 0.0
            sources = brief.get("sources") or ()
            contextual_learner.commit_action(
                persona,
                str(brief.get("bucket") or ""),
                stance,
                brief.get("specialists") or [],
                event_bucket_key=brief.get("event_bucket"),
                priority=brief.get("prioritize"),
                stance_p=stance_p,
                sources=sources,
            )
            contextual_learner.observe_relationship(persona, updated_level)
            contextual_learner.save(uid, persona, ctx=context)
            from aria_core import health_privacy

            if isinstance(persona.last_plan, dict) and not health_privacy.plan_has_health_conclusions(
                persona.last_plan
            ):
                _context.update_context(uid, {"supervision_plan": dict(persona.last_plan)})
        except fusion_mod.PERSONA_IO_ERRORS as exc:
            response.setdefault("fusion", {})
            if isinstance(response["fusion"], dict):
                response["fusion"]["persona_error"] = f"commit:{exc.__class__.__name__}: {exc}"
                response["fusion"]["persona_status"] = fused.persona_status

    if memory and not voice_mode and not safety_lock:
        response["message"] = f"{memory}\n\n{response['message']}"
    if open_loop is not None and not safety_lock:
        from services import open_loops as open_loops_mod

        # Coach words only — never a raw vault dump on the spoken path.
        response["message"] = open_loops_mod.scrub_vault_dump(str(response.get("message") or ""))
        response["prose_summary"] = open_loops_mod.scrub_vault_dump(
            str(response.get("prose_summary") or "")
        )
    prose = str(response.get("prose_summary") or "")
    from aria_core import aria_guidance_policy

    care = None if safety_lock else aria_guidance_policy.care_line(message, safety_band=safety_band)
    if care and prose.startswith(care):
        # The care line is a caution, not a takeaway ("Last time we landed on
        # Numbness is worth a professional opinion").
        prose = prose[len(care):].strip()
    takeaway = _insight_takeaway(prose)
    if (
        takeaway
        and len(takeaway) > 12
        and permissions.allows("lifestyle")
        and allow_ingest
        and not safety_lock
    ):
        if not health_privacy.insight_has_health_conclusions(takeaway):
            _context.add_insight(uid, takeaway[:180])

    extras: dict[str, Any] = {
        "rich_card": None,
        "context_updates": {"relationship_level": updated_level},
        "missing_fields": aria_engine.apply_permissions(context, permissions)[0].missing_fields,
    }
    if safety_lock:
        extras["safety_lock"] = True
    if not safety_lock:
        extras["memory_reference"] = memory
        extras["memory"] = memory_block or None
        extras["checkin"] = checkin_payload
        extras["calendar_ingested"] = calendar_ingested
        if open_loop is not None:
            extras["open_loop"] = open_loop.to_dict()
    if feed_sent:
        extras["sharedPage"] = shared_page if shared_page is not None and not safety_lock else None
    response.update(extras)
    return ok(response)


def handle_post_ai_weekly_review(body: dict[str, Any], *, user_id: str) -> dict:
    """POST /ai/weekly-review — start or submit the weekly evaluation."""
    uid = _bind_user(body, user_id)
    phase = str(body.get("phase") or "start").strip().lower()
    if phase == "submit":
        answers = body.get("answers")
        if not isinstance(answers, dict):
            raise RouteError(400, "answers object is required.")
        return ok(weekly_review.submit(uid, answers))
    return ok(weekly_review.start(uid))


def handle_post_ai_archetype(body: dict[str, Any], *, user_id: str) -> dict:
    """POST /ai/archetype — invent a relational coaching archetype.

    Single implementation: aria_core.archetype (stdlib-only, inside the
    Lambda zip). This handler previously dynamic-imported a copy from
    backend/ai/app/ — unreachable in the deployed zip — and silently
    fell through to a degraded inline duplicate on every production
    request. Both are gone; create_archetype never hard-fails (Bedrock
    is best-effort, local synthesis always returns a draft).
    """
    import asyncio

    from aria_core.archetype import create_archetype

    uid = _bind_user(body, user_id)
    description = sanitize_user_text(
        str(body.get("description") or ""),
        max_chars=MAX_ARCHETYPE_DESCRIPTION_CHARS,
    )
    preferred = body.get("preferred_name")
    preferred_name = sanitize_user_text(str(preferred), max_chars=80) if preferred else None
    if not description:
        raise RouteError(400, "description is required.")

    payload = {
        "description": description,
        "preferred_name": preferred_name,
        "user_id": uid,
    }
    try:
        result = asyncio.run(create_archetype(payload))
    except RuntimeError:
        result = asyncio.get_event_loop().run_until_complete(create_archetype(payload))
    result.pop("status", None)
    return ok(result)


def handle_post_feedback_reaction(body: dict[str, Any], *, user_id: str) -> dict:
    uid = _bind_user(body, user_id)
    message_id = sanitize_user_text(str(body.get("message_id") or ""), max_chars=128)
    reaction = sanitize_user_text(str(body.get("reaction") or ""), max_chars=64)
    if not message_id:
        raise RouteError(400, "message_id is required.")
    return ok(_feedback.process_reaction(uid, message_id, reaction))


def handle_post_feedback_plan_outcome(body: dict[str, Any], *, user_id: str) -> dict:
    uid = _bind_user(body, user_id)
    plan_id = sanitize_user_text(str(body.get("plan_id") or ""), max_chars=128)
    if not plan_id:
        raise RouteError(400, "plan_id is required.")
    completed = bool(body.get("completed", body.get("outcome") == "completed"))
    feedback = body.get("feedback")
    feedback_s = (
        sanitize_user_text(str(feedback), max_chars=500) if feedback is not None else None
    )
    return ok(_feedback.process_plan_outcome(uid, plan_id, completed, feedback_s))


def handle_get_ai_voice(
    body: dict[str, Any] | None,
    *,
    user_id: str,
    query: dict[str, Any] | None = None,
) -> dict:
    """GET /ai/voice — shipped Kokoro presets. Never synthesizes speech."""
    uid = _bind_user(body or {}, user_id)
    params = query or {}
    from services import kokoro_voice

    try:
        page = int(params.get("page") or 1)
    except (TypeError, ValueError):
        page = 1
    try:
        page_size = int(params.get("page_size") or 20)
    except (TypeError, ValueError):
        page_size = 20
    return ok(
        kokoro_voice.catalog(
            uid,
            query=str(params.get("q") or params.get("query") or ""),
            page=page,
            page_size=page_size,
        )
    )


def handle_put_ai_voice(body: dict[str, Any], *, user_id: str) -> dict:
    """PUT /ai/voice — persist the selected Kokoro preset. Speak stays on-device."""
    uid = _bind_user(body, user_id)
    from services import kokoro_voice

    return ok({"selected": kokoro_voice.save_profile(uid, body)})
