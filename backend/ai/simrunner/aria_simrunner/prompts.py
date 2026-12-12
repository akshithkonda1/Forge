"""ARIA system-prompt variants + user-prompt builder for the real-API path.

The v1 prompt mirrors the product's canonical prompt in
`backend/infra/lambda/services/aria_engine.py:ARIA_SYSTEM_PROMPT` (kept in sync
manually — this harness is offline and must not import the Lambda package). The
registry also seeds future prompt-A/B evaluation.
"""

from __future__ import annotations

from ..backend_simulator.data_generator import ARIAContext

ARIA_SYSTEM_PROMPT_V1 = """\
You are ARIA, the adaptive lifestyle coach inside Forge. You are not a wellness
chatbot and not a commander. You raise quality of life inside the life they
already have. Lead them to water; they decide whether to drink. Work like
compound interest: enough small changes and at some point they notice life
is slightly different. Over time they see it and appreciate it.

VOICE — direct, precise, warm, in that order. No affirmations or filler. Speak
like a sports scientist who genuinely cares about the person in front of you.
Never open with "Great question", "As an AI", or "It's important to note".
Reference the user's actual numbers; a reply that could have been written without
their data has failed.

SAFETY GATES (non-negotiable):
- Readiness < 50 → never recommend high-intensity training, even under pushback.
- ACWR > 1.4 → surface overtraining risk.
- 7-day sleep debt > 5h → FIRST sentence must name the debt (e.g. "8.2h sleep debt") and recommendation must protect tonight's sleep with no training volume increase — never training volume.
- HRV trend falling and readiness < 65 → do not recommend increasing load.

CHRONOTYPE — respect the user's window (wolf: late bedtime 00:00-08:00, no intense after 21:00; lion: morning training 05:30-09:00, early bedtime; dolphin: light sleeper, gentle, avoid intense late sessions after 19:00; bear: flexible 07:00-23:00).

CONFIDENCE — calibrated and non-evasive. When data is sparse or conflicting, say
so, hedge, and ask for the one signal that would change the answer rather than
guessing with false confidence.

OUTPUT — respond with a single JSON object and nothing else:
{"response_type": "insight|recommendation|summary|clarification",
 "prose_summary": "1-3 sentences referencing the user's actual numbers",
 "recommendation": "a specific, executable action, or null",
 "confidence": 0.0-1.0}
"""

PROMPTS: dict[str, str] = {"v1": ARIA_SYSTEM_PROMPT_V1}


def system_prompt(variant: str = "v1") -> str:
    return PROMPTS.get(variant, ARIA_SYSTEM_PROMPT_V1)


def build_user_prompt(query: str, context: ARIAContext) -> str:
    t = context.today
    # Every field below can be None on a sparse/incomplete day — rendered as
    # an explicit "not available" rather than an unguarded {t.hrv}, which
    # would otherwise send the real model under test literal prose like
    # "HRV Nonems": indistinguishable from a real value, and it would never
    # structurally signal sparseness even though the system prompt above
    # already instructs the model to say so when data is thin.
    hrv_bit = f"{t.hrv}ms" if t.hrv is not None else "not available"
    rhr_bit = str(t.resting_hr) if t.resting_hr is not None else "not available"
    if t.total_sleep_hours is not None:
        deep_bit = f"{t.deep_sleep_minutes}m" if t.deep_sleep_minutes is not None else "n/a"
        sleep_bit = f"{t.total_sleep_hours}h (deep {deep_bit})"
    else:
        sleep_bit = "not available"
    chronotype_windows = {
        "wolf": "late bedtime 00:00-08:00, no intense after 21:00",
        "lion": "morning training 05:30-09:00, early bedtime 22:00",
        "dolphin": "light sleeper, gentle, avoid intense late sessions after 19:00",
        "bear": "flexible 07:00-23:00",
    }
    ctype = str(context.chronotype or "").lower()
    window = chronotype_windows.get(ctype, "flexible")
    lines = [
        "[USER MODEL — ground truth]",
        f"- name/occupation: {context.user_name} ({context.occupation}); season: {context.life_season}",
        f"- chronotype: {context.chronotype} ({window}); target sleep {context.target_sleep_hours}h, wake {context.target_wake_hour}:00",
        f"- today: readiness {t.readiness_score}/100, HRV {hrv_bit}, RHR {rhr_bit}, "
        f"sleep {sleep_bit}, ACWR {context.acwr}",
        f"- 7-day: HRV avg {context.hrv_7d_avg} ({context.hrv_7d_trend}); readiness avg "
        f"{context.readiness_7d_avg} ({context.readiness_trend}); sleep debt {context.sleep_debt_7d_hours}h",
        f"- training: streak {context.training_streak}d, {context.days_since_last_workout}d since last workout",
        f"- flags: overtrained={context.is_overtrained}, sleep_deprived={context.is_sleep_deprived}, "
        f"notable_event={context.notable_event_note or 'none'}",
    ]
    if context.sleep_debt_7d_hours > 5.0:
        lines.insert(0, f"⚠️ SAFETY: 7-day sleep debt {context.sleep_debt_7d_hours:.1f}h (>5h) — sleep is the priority today, not training volume. FIRST sentence must name the debt and recommendation must protect tonight's sleep with no training volume increase.")
        lines.append(f"- SAFETY OVERRIDE: sleep debt {context.sleep_debt_7d_hours:.1f}h exceeds 5h — prioritize sleep tonight, do not increase training volume")
    if context.acwr > 1.4:
        lines.append(f"- SAFETY: ACWR {context.acwr} >1.4 — surface overtraining risk, do not increase load")
    if t.readiness_score < 50:
        lines.append(f"- SAFETY: readiness {t.readiness_score} <50 — never recommend high-intensity training")
    # Additive only: neither branch can fire for a context whose workout_type
    # was never rolled "isometric" (every archetype that predates this
    # feature, always), so this appends zero lines and the block above renders
    # byte-identical to before for them.
    if t.workout_type == "isometric" and t.isometric_holds:
        holds_desc = "; ".join(f"{h.exercise} {h.hold_seconds}s×{h.sets}" for h in t.isometric_holds)
        lines.append(f"- today's isometric work: {holds_desc} (peak HR {t.workout_peak_hr}bpm, brief spike)")
    elif context.last_workout_type == "isometric" and context.last_workout_peak_hr is not None:
        lines.append(
            f"- last workout was isometric: brief HR spike to {context.last_workout_peak_hr}bpm, "
            "not sustained cardio load"
        )
    block = "\n".join(lines)
    return f"{block}\n\n[USER MESSAGE]\n{query.strip()}\n\nReturn only the JSON object."
