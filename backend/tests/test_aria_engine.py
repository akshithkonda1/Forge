import json
import os
import sys
import unittest
from pathlib import Path

import _bootstrap  # noqa: F401

from aria_core import aria_engine  # noqa: E402
from aria_core.aria_engine import (  # noqa: E402
    ARIAContext,
    ActivityContext,
    ChronotypeContext,
    ReadinessContext,
    SleepContext,
    TrainingContext,
)


CANONICAL_KEYS = {
    "schema_version",
    "response_type",
    "confidence",
    "confidence_reason",
    "prose_summary",
    "card",
    "restricted_domains",
}


def full_context(**overrides) -> ARIAContext:
    """A fully-populated, coherent (all-negative) context."""
    ctx = ARIAContext(
        sleep=SleepContext(
            duration_minutes=440,
            efficiency=0.9,
            rem_minutes=95,
            deep_minutes=70,  # 15.9% -> low deep
            hrv=58,
            resting_hr=52,
            nights_available=14,
        ),
        readiness=ReadinessContext(
            hrv_7day_trend=-12,
            hrv_30day_baseline=62,
            recovery_score=58,
            hrv_days_available=7,
        ),
        training=TrainingContext(
            last_workout_type="strength",
            last_workout_duration_minutes=60,
            hours_since_last_workout=14,
            weekly_load_score=70,
        ),
        activity=ActivityContext(steps_3day_avg=8200, active_calories_3day_avg=540),
        chronotype=ChronotypeContext(
            typical_sleep_onset="23:30", typical_wake_time="07:00", consistency_score=0.82
        ),
    )
    for key, value in overrides.items():
        setattr(ctx, key, value)
    return ctx


def has_digit(text: str) -> bool:
    return any(ch.isdigit() for ch in text)


class EnvelopeContractTests(unittest.TestCase):
    def test_every_response_carries_the_versioned_envelope(self):
        for message in ("how did I sleep?", "should I train today?", "hey"):
            resp = aria_engine.generate_response(message, full_context())
            self.assertTrue(CANONICAL_KEYS.issubset(resp.keys()), msg=message)
            self.assertEqual(resp["schema_version"], aria_engine.SCHEMA_VERSION, msg=message)

    def test_prose_summary_is_mandatory_and_non_empty(self):
        for ctx in (full_context(), ARIAContext()):
            resp = aria_engine.generate_response("what should I do today?", ctx)
            self.assertIn("prose_summary", resp)
            self.assertTrue(resp["prose_summary"].strip())

    def test_low_confidence_always_has_a_reason(self):
        # Spec rule: confidence below 0.5 must carry a non-empty confidence_reason.
        resp = aria_engine.generate_response("how did I sleep?", ARIAContext(
            sleep=SleepContext(duration_minutes=400, deep_minutes=60, rem_minutes=80,
                               efficiency=0.88, nights_available=2),
            readiness=ReadinessContext(recovery_score=70),
        ))
        self.assertLess(resp["confidence"], 0.5)
        self.assertTrue(resp["confidence_reason"].strip())


class QualityBarTests(unittest.TestCase):
    def test_response_references_a_concrete_metric(self):
        # "If ARIA's response could have been generated without reading the
        # user's data, it failed."
        resp = aria_engine.generate_response("how did I sleep?", full_context())
        self.assertTrue(has_digit(resp["prose_summary"]))
        self.assertTrue(has_digit(resp["message"]))

    def test_confidence_is_calibrated_not_constant(self):
        coherent = aria_engine.generate_response("should I train?", full_context())
        # Good sleep but a sharp HRV drop -> signals conflict -> lower confidence.
        conflicted_ctx = full_context(
            sleep=SleepContext(duration_minutes=470, deep_minutes=100, rem_minutes=110,
                               efficiency=0.92, hrv=70, resting_hr=50, nights_available=14),
            readiness=ReadinessContext(hrv_7day_trend=-15, hrv_30day_baseline=62,
                                       recovery_score=70, hrv_days_available=7),
        )
        conflicted = aria_engine.generate_response("should I train?", conflicted_ctx)
        self.assertNotEqual(coherent["confidence"], 0.9)
        self.assertLess(conflicted["confidence"], coherent["confidence"])
        self.assertIn("diverge", conflicted["confidence_reason"])
        for resp in (coherent, conflicted):
            self.assertGreaterEqual(resp["confidence"], 0.1)
            self.assertLessEqual(resp["confidence"], 0.92)


class DegradedDataTests(unittest.TestCase):
    def test_under_three_nights_caps_confidence_at_point_four(self):
        ctx = ARIAContext(
            sleep=SleepContext(duration_minutes=410, deep_minutes=70, rem_minutes=85,
                               efficiency=0.9, nights_available=2),
            readiness=ReadinessContext(recovery_score=72),
        )
        resp = aria_engine.generate_response("how did I sleep?", ctx)
        self.assertLessEqual(resp["confidence"], 0.4)
        self.assertTrue(resp["confidence_reason"].strip())

    def test_no_hrv_disables_readiness_and_says_so(self):
        ctx = full_context(
            sleep=SleepContext(duration_minutes=450, deep_minutes=95, rem_minutes=100,
                               efficiency=0.9, nights_available=12),
            readiness=ReadinessContext(recovery_score=72),  # no HRV trend, no sleep hrv
        )
        ctx.sleep.hrv = None
        resp = aria_engine.generate_response("how's my readiness?", ctx)
        self.assertLessEqual(resp["confidence"], 0.65)
        self.assertIn("hrv", resp["confidence_reason"].lower())
        self.assertIn("readiness", resp["confidence_reason"].lower())

    def test_no_workout_history_asks_one_calibrating_question(self):
        ctx = full_context(training=TrainingContext())  # all None
        resp = aria_engine.generate_response("should I train hard today?", ctx)
        self.assertEqual(resp["response_type"], "recommendation")
        self.assertLessEqual(resp["confidence"], 0.7)
        self.assertTrue(any("Tell ARIA" in a for a in resp["suggested_actions"]))
        self.assertIn("last", resp["message"].lower())

    def test_no_usable_data_returns_clarification(self):
        resp = aria_engine.generate_response("hey", ARIAContext())
        self.assertEqual(resp["response_type"], "clarification")
        self.assertTrue(resp["suggested_actions"])
        self.assertTrue(resp["prose_summary"].strip())
        self.assertLess(resp["confidence"], 0.5)


class ClassificationTests(unittest.TestCase):
    def test_single_metric_lookup_is_an_insight(self):
        resp = aria_engine.generate_response("how was my sleep last night?", full_context())
        self.assertEqual(resp["response_type"], "insight")
        self.assertIn("metric", resp["card"])

    def test_advice_request_is_a_recommendation(self):
        resp = aria_engine.generate_response("what should I do today?", full_context())
        self.assertEqual(resp["response_type"], "recommendation")
        self.assertIn("action", resp["card"])

    def test_low_recovery_coaches_even_without_an_advice_verb(self):
        ctx = full_context(readiness=ReadinessContext(recovery_score=42, hrv_7day_trend=-3,
                                                       hrv_30day_baseline=60, hrv_days_available=7))
        resp = aria_engine.generate_response("morning", ctx)
        self.assertEqual(resp["response_type"], "recommendation")

    def test_unrelated_word_containing_a_keyword_does_not_force_a_recommendation(self):
        # "rest" used to fire on plain substring containment inside
        # "restaurant" and short-circuit straight to "recommendation" before
        # the message was ever read as the sleep question it actually is.
        resp = aria_engine.generate_response(
            "how was my sleep? we went to a restaurant late last night", full_context()
        )
        self.assertEqual(resp["response_type"], "insight")

    def test_typo_in_advice_language_reads_the_same_as_the_correct_spelling(self):
        ctx = full_context()
        correct = aria_engine.generate_response("im so tired today", ctx)
        typo = aria_engine.generate_response("im so tird today", ctx)
        self.assertEqual(correct["response_type"], "recommendation")
        self.assertEqual(
            typo["response_type"], correct["response_type"],
            "a one-letter typo should not change how the message reads",
        )


class VoiceModeTests(unittest.TestCase):
    def test_voice_mode_suppresses_card_and_uses_prose(self):
        resp = aria_engine.generate_response("should I train?", full_context(), voice_mode=True)
        self.assertIsNone(resp["card"])
        self.assertEqual(resp["message"], resp["prose_summary"])
        self.assertEqual(resp["model"], aria_engine.MODEL_FAST)

    def test_voice_prose_stays_within_token_cap(self):
        resp = aria_engine.generate_response("how did I sleep?", full_context(), voice_mode=True)
        self.assertLessEqual(
            aria_engine.estimate_tokens(resp["prose_summary"]), aria_engine.VOICE_TOKEN_CAP
        )


class ModelRoutingTests(unittest.TestCase):
    def test_routing_table(self):
        self.assertEqual(aria_engine.select_model("recommendation"), aria_engine.MODEL_FAST)
        self.assertEqual(aria_engine.select_model("plan"), aria_engine.MODEL_PRIMARY)
        self.assertEqual(aria_engine.select_model("summary"), aria_engine.MODEL_FAST)
        self.assertEqual(aria_engine.select_model("insight"), aria_engine.MODEL_FAST)
        self.assertEqual(aria_engine.select_model("clarification"), aria_engine.MODEL_FAST)

    def test_voice_mode_always_uses_the_fast_model(self):
        self.assertEqual(
            aria_engine.select_model("recommendation", voice_mode=True), aria_engine.MODEL_FAST
        )

    def test_no_deprecated_model_ids(self):
        for retired in ("claude-opus-4-20250514", "claude-sonnet-4-20250514"):
            self.assertNotIn(retired, (aria_engine.MODEL_PRIMARY, aria_engine.MODEL_FAST, aria_engine.MODEL_GROK))

    def test_complexity_ladder_picks_grok_then_opus(self):
        self.assertEqual(
            aria_engine.select_model(
                "recommendation",
                message="How should I fit training around travel and a short night?",
            ),
            aria_engine.MODEL_GROK,
        )
        self.assertEqual(
            aria_engine.select_model(
                "plan",
                message="Build a 4-week training plan around my sleep debt, work travel, and protein targets",
            ),
            aria_engine.MODEL_PRIMARY,
        )


class ContextParsingTests(unittest.TestCase):
    def test_missing_fields_lists_every_null_leaf(self):
        ctx = ARIAContext(sleep=SleepContext(duration_minutes=420))
        missing = ctx.missing_fields
        self.assertNotIn("sleep.duration_minutes", missing)
        self.assertIn("sleep.efficiency", missing)
        self.assertIn("readiness.recovery_score", missing)
        self.assertIn("chronotype.consistency_score", missing)

    def test_legacy_metrics_map_onto_structured_context(self):
        ctx = ARIAContext.from_payload({"recent_metrics": {"readiness": 48, "sleep_score": 72}})
        self.assertEqual(ctx.readiness.recovery_score, 48)
        self.assertFalse(ctx.has_sleep)  # a sleep *score* is not a duration

    def test_rich_context_payload_is_parsed(self):
        ctx = ARIAContext.from_payload({
            "context": {
                "sleep": {"durationMinutes": 430, "deepMinutes": 80, "hrv": 55},
                "readiness": {"hrv7DayTrend": -10, "recoveryScore": 60},
            }
        })
        self.assertEqual(ctx.sleep.duration_minutes, 430)
        self.assertEqual(ctx.readiness.hrv_7day_trend, -10)
        self.assertTrue(ctx.has_hrv)

    def test_medication_layer_is_parsed_into_user_model(self):
        ctx = ARIAContext.from_payload({
            "context": {
                "medicationLayer": {
                    "onFile": [{
                        "id": "health:lipitor",
                        "name": "Lipitor",
                        "generic": "atorvastatin",
                        "brand": "Lipitor",
                        "archetype": "Cardiovascular",
                        "disease": "High cholesterol",
                        "source": "health",
                    }],
                    "mentioned": [{
                        "id": "mentioned:xcopri",
                        "name": "Xcopri",
                        "generic": "cenobamate",
                        "brand": "Xcopri",
                        "archetype": "Neurology",
                        "disease": "Epilepsy",
                        "source": "mentioned",
                    }],
                    "archetypes": ["Cardiovascular", "Neurology"],
                    "diseases": ["Epilepsy", "High cholesterol"],
                }
            }
        })
        self.assertEqual(ctx.medication_layer.on_file[0].generic, "atorvastatin")
        self.assertEqual(ctx.medication_layer.mentioned[0].disease, "Epilepsy")
        block = ctx.user_model_block()
        self.assertIn("Lipitor / atorvastatin · Cardiovascular · High cholesterol", block)
        self.assertIn("Xcopri / cenobamate · Neurology · Epilepsy", block)
        self.assertIn("never prescribe", block)
        self.assertIn("never name a dose", block)
        self.assertIn("for_you", block)
        self.assertNotIn(" mg", block)
        self.assertNotIn("take 10", block)

        perms = aria_engine.DataPermissions.from_payload({"clinical_data": False})
        sanitized, restricted = aria_engine.apply_permissions(ctx, perms)
        self.assertIn("clinical_data", restricted)
        self.assertEqual(sanitized.medication_layer.on_file, [])
        self.assertEqual(sanitized.medication_layer.mentioned[0].generic, "cenobamate")
        redacted = sanitized.user_model_block(restricted)
        self.assertNotIn("atorvastatin", redacted)
        self.assertIn("cenobamate", redacted)


class SystemPromptTests(unittest.TestCase):
    def test_prompt_encodes_the_four_required_behaviors(self):
        prompt = aria_engine.ARIA_SYSTEM_PROMPT.lower()
        self.assertIn("aria", prompt)            # identity / voice
        self.assertIn("confidence", prompt)      # confidence behavior
        self.assertIn("missing", prompt)         # missing-data declaration
        self.assertIn("prose_summary", prompt)   # output contract
        self.assertIn(aria_engine.SCHEMA_VERSION, aria_engine.ARIA_SYSTEM_PROMPT)

    def test_prompt_leads_with_answers_not_questions(self):
        prompt = aria_engine.ARIA_SYSTEM_PROMPT.lower()
        self.assertIn("lead every reply with the best answer", prompt)
        self.assertIn("more questions than answers has failed", prompt)

    def test_user_prompt_injects_the_ground_truth_block(self):
        prompt = aria_engine.build_user_prompt("should I train?", full_context())
        self.assertIn("USER MODEL", prompt)
        self.assertIn("should I train?", prompt)


class DataPermissionParsingTests(unittest.TestCase):
    def test_per_domain_bool_map(self):
        perms = aria_engine.DataPermissions.from_payload({"sleep": False, "training": True})
        self.assertFalse(perms.allows("sleep"))
        self.assertTrue(perms.allows("training"))
        self.assertIn("sleep", perms.restricted())
        self.assertIn("clinical_data", perms.restricted())

    def test_allow_list_denies_everything_else(self):
        perms = aria_engine.DataPermissions.from_payload(["sleep", "readiness"])
        self.assertTrue(perms.allows("sleep"))
        self.assertTrue(perms.allows("readiness"))
        self.assertFalse(perms.allows("nutrition"))

    def test_explicit_allow_deny_object(self):
        perms = aria_engine.DataPermissions.from_payload({"deny": ["training"]})
        self.assertFalse(perms.allows("training"))
        self.assertTrue(perms.allows("sleep"))  # default allow for the rest

    def test_aliases_map_to_canonical_domains(self):
        perms = aria_engine.DataPermissions.from_payload({"workouts": False, "recovery": False})
        self.assertFalse(perms.allows("training"))
        self.assertFalse(perms.allows("readiness"))
        self.assertIsNone(aria_engine.normalize_domain("not-a-domain"))
        self.assertEqual(aria_engine.normalize_domain("weight"), "body")

    def test_default_is_allow_all_when_unspecified(self):
        perms = aria_engine.DataPermissions.from_payload(None)
        self.assertEqual(perms.restricted(), ["clinical_data"])
        self.assertFalse(perms.allows("clinical_data"))
        self.assertTrue(perms.allows("sleep"))


class PermissionEnforcementTests(unittest.TestCase):
    def test_denied_domain_is_redacted_before_reasoning(self):
        ctx = full_context()
        perms = aria_engine.DataPermissions.from_payload({"training": False})
        sanitized, restricted = aria_engine.apply_permissions(ctx, perms)
        self.assertIn("training", restricted)
        self.assertIn("clinical_data", restricted)
        self.assertIsNone(sanitized.training.weekly_load_score)
        self.assertIsNone(sanitized.training.last_workout_type)
        # original context is untouched
        self.assertEqual(ctx.training.weekly_load_score, 70)

    def test_restricted_domain_values_never_leak_into_response(self):
        resp = aria_engine.generate_response(
            "should I train today?", full_context(),
            permissions=aria_engine.DataPermissions.from_payload({"training": False}),
        )
        blob = json.dumps(resp).lower()
        self.assertNotIn("strength", blob)      # last_workout_type
        self.assertNotIn("weekly load", blob)   # load score phrasing
        self.assertNotIn("since strength", blob)
        self.assertEqual(set(resp["restricted_domains"]), {"training", "clinical_data"})

    def test_confidence_reason_distinguishes_restricted_from_missing(self):
        resp = aria_engine.generate_response(
            "should I train today?", full_context(),
            permissions=aria_engine.DataPermissions.from_payload({"training": False}),
        )
        self.assertIn("training is off (permission)", resp["confidence_reason"])

    def test_restricted_domains_reported_in_envelope(self):
        resp = aria_engine.generate_response(
            "how am I today?", full_context(),
            permissions=aria_engine.DataPermissions.from_payload({"body": False, "nutrition": False}),
        )
        self.assertEqual(set(resp["restricted_domains"]), {"body", "nutrition", "clinical_data"})

    def test_asking_about_a_restricted_domain_is_declined_clearly(self):
        # Sentinel must not collide with clock-derived numbers in the reply
        # (circadian.hourOfDay is a decimal hour, e.g. 1.2 at 01:12 UTC).
        ctx = full_context(body=aria_engine.BodyContext(weight_trend_kg=-31.7))
        resp = aria_engine.generate_response(
            "how's my weight trend?", ctx,
            permissions=aria_engine.DataPermissions.from_payload({"body": False}),
        )
        self.assertEqual(resp["response_type"], "clarification")
        self.assertIn("off", resp["prose_summary"].lower())
        self.assertNotIn("31.7", json.dumps(resp))

    def test_no_permissions_means_nothing_restricted(self):
        resp = aria_engine.generate_response("how did I sleep?", full_context())
        self.assertEqual(resp["restricted_domains"], [])


class AllDomainParsingTests(unittest.TestCase):
    def test_rich_payload_parses_every_domain(self):
        ctx = aria_engine.ARIAContext.from_payload({"context": {
            "body": {"weightKg": 80, "weightTrendKg": -1.4, "vo2Max": 48},
            "nutrition": {"proteinG3DayAvg": 150, "calorieTarget": 2200},
            "profile": {"primaryGoal": "lose-fat", "experienceLevel": "intermediate",
                        "coachingStyle": "data-driven", "constraints": ["left knee"],
                        "adaptiveTrainingModel": "intense physical, intense mental, intense psychological training"},
            "progress": {"workoutsCompleted30d": 18, "newPersonalRecords": 2, "trainingLoadTrend": "rising"},
            "lifestyle": {"recentPatterns": ["late_caffeine"], "tags": ["founder"]},
        }})
        self.assertEqual(ctx.body.weight_trend_kg, -1.4)
        self.assertEqual(ctx.nutrition.protein_g_3day_avg, 150)
        self.assertEqual(ctx.profile.primary_goal, "lose-fat")
        self.assertEqual(ctx.profile.constraints, ["left knee"])
        self.assertEqual(
            ctx.profile.adaptive_training_model,
            "intense physical, intense mental, intense psychological training",
        )
        block = ctx.user_model_block()
        self.assertIn("intense mental", block)
        self.assertIn("mindset and method only", block)
        self.assertIn("never exercise form", block)
        self.assertEqual(ctx.progress.workouts_completed_30d, 18)
        self.assertEqual(ctx.lifestyle.recent_patterns, ["late_caffeine"])
        self.assertIn("body.body_fat_pct", ctx.missing_fields)


class AgingDomainTests(unittest.TestCase):
    def test_rich_payload_parses_aging(self):
        ctx = aria_engine.ARIAContext.from_payload({"context": {
            "aging": {
                "chronologicalAgeYears": 34,
                "biologicalAgeYears": 31,
                "fitnessAgeYears": 30,
                "deltaYears": -3,
                "state": "younger",
                "sources": ["garmin:fitness_age", "vo2"],
            }
        }})
        self.assertEqual(ctx.aging.chronological_age_years, 34)
        self.assertEqual(ctx.aging.biological_age_years, 31)
        self.assertEqual(ctx.aging.delta_years, -3)
        self.assertEqual(ctx.aging.state, "younger")

    def test_training_age_question_answers_with_aging_not_sleep(self):
        ctx = full_context(
            aging=aria_engine.AgingContext(
                chronological_age_years=40,
                biological_age_years=34,
                fitness_age_years=33,
                delta_years=-6,
                state="younger",
                sources=["vo2", "hrv"],
            ),
            body=aria_engine.BodyContext(vo2_max=52),
        )
        resp = aria_engine.generate_response("what's my training age?", ctx)
        self.assertEqual(resp["response_type"], "insight")
        self.assertEqual(resp["card"]["metric"], "Training age")
        self.assertIn("34", resp["card"]["current_value"])
        blob = (resp["prose_summary"] + resp["card"]["interpretation"]).lower()
        self.assertIn("cardiovascular age is below your actual age", blob)
        self.assertNotIn("diagnos", blob)
        self.assertNotIn("disease", blob)

    def test_restricted_aging_does_not_leak_into_user_model(self):
        ctx = full_context(
            aging=aria_engine.AgingContext(
                chronological_age_years=41, biological_age_years=48, delta_years=7, state="older"
            )
        )
        block = ctx.user_model_block(restricted=["aging"])
        self.assertNotIn("aging.biological_age: 48", block)
        self.assertNotIn("aging.chronological_age: 41", block)
        self.assertIn("aging.biological_age: null", block)

    def test_companion_memory_changes_the_next_reply(self):
        ctx = full_context()
        ctx.last_insights = ["prioritize sleep before volume"]
        ctx.current_goals = ["first 10k"]
        block = ctx.user_model_block()
        self.assertIn("prioritize sleep before volume", block)
        self.assertIn("first 10k", block)
        resp = aria_engine.generate_response("what should I train today?", ctx)
        self.assertTrue((resp.get("fusion") or {}).get("companion_callback"))
        self.assertIn("Last time we landed on prioritize sleep before volume", resp["message"])


class InsightAlwaysHasANextStepTests(unittest.TestCase):
    """_insight_response used to hand back a deflection ("Ask me what to do
    about it and I'll turn it into today's plan") instead of an actual next
    step -- the one thing keeping an otherwise-correct answer from reading as
    useful guidance. It already computed the evidence-graph pattern for
    confidence calibration; it just wasn't using pattern.next_step, the same
    field _recommendation_response builds its whole reply around."""

    def test_insight_message_never_deflects_to_asking_again(self):
        ctx = full_context()
        resp = aria_engine.generate_response("how did I sleep?", ctx)
        self.assertEqual(resp["response_type"], "insight")
        self.assertNotIn("ask me what to do about it", resp["message"].lower())
        self.assertIn("One next step", resp["message"])

    def test_insight_card_carries_a_real_action(self):
        ctx = full_context()
        resp = aria_engine.generate_response("how did I sleep?", ctx)
        action = resp["card"]["action"]
        self.assertIsInstance(action, str)
        self.assertTrue(action.strip())
        self.assertNotIn("ask me", action.lower())

    def test_focused_domain_insight_also_gets_a_real_next_step(self):
        # A specific ask (weight, not just whatever's top-priority) still
        # gets real guidance, not just the interpretation it already had.
        ctx = full_context(
            profile=aria_engine.ProfileContext(primary_goal="lose-fat"),
            body=aria_engine.BodyContext(weight_trend_kg=-1.5, vo2_max=46),
        )
        resp = aria_engine.generate_response("how's my weight trend?", ctx)
        self.assertEqual(resp["response_type"], "insight")
        self.assertIsInstance(resp["card"]["action"], str)
        self.assertTrue(resp["card"]["action"].strip())
        self.assertNotIn("ask me what to do about it", resp["message"].lower())


class NewDomainReasoningTests(unittest.TestCase):
    def test_weight_question_answers_with_body_not_highest_priority_signal(self):
        # Low deep sleep is higher priority, but the question is about weight.
        ctx = full_context(
            profile=aria_engine.ProfileContext(primary_goal="lose-fat"),
            body=aria_engine.BodyContext(weight_trend_kg=-1.5, vo2_max=46),
        )
        resp = aria_engine.generate_response("how's my weight trend?", ctx)
        self.assertEqual(resp["response_type"], "insight")
        self.assertEqual(resp["card"]["metric"], "Body")
        self.assertIn("1.5", resp["card"]["current_value"])
        self.assertIn("fat-loss", resp["card"]["interpretation"].lower())

    def test_domain_question_with_generic_word_stays_an_insight(self):
        # "weight trend" must answer about body, not get hijacked into a progress
        # summary just because it contains the word "trend".
        ctx = full_context(
            body=aria_engine.BodyContext(weight_trend_kg=-1.3),
            progress=aria_engine.ProgressContext(workouts_completed_30d=18, training_load_trend="rising"),
        )
        resp = aria_engine.generate_response("how's my weight trend?", ctx)
        self.assertEqual(resp["response_type"], "insight")
        self.assertEqual(resp["card"]["metric"], "Body")

    def test_progress_question_produces_a_summary(self):
        ctx = full_context(progress=aria_engine.ProgressContext(
            workouts_completed_30d=18, new_personal_records=2, training_load_trend="rising"))
        resp = aria_engine.generate_response("how's my progress this month?", ctx)
        self.assertEqual(resp["response_type"], "summary")
        self.assertEqual(resp["model"], aria_engine.MODEL_FAST)
        self.assertIn("18", resp["message"])
        self.assertIn("period_days", resp["card"])

    def test_nutrition_low_protein_flags_a_shortfall(self):
        signal = aria_engine._interpret_nutrition(aria_engine.ARIAContext(
            body=aria_engine.BodyContext(weight_kg=80),
            nutrition=aria_engine.NutritionContext(protein_g_3day_avg=90),
        ))
        self.assertIsNotNone(signal)
        self.assertEqual(signal.direction, "negative")
        self.assertIn("under", signal.interpretation)

    def test_recommendation_is_shaped_by_profile(self):
        ctx = full_context(profile=aria_engine.ProfileContext(
            primary_goal="lose-fat", experience_level="beginner", constraints=["left knee"]))
        resp = aria_engine.generate_response("should I train today?", ctx)
        self.assertEqual(resp["response_type"], "recommendation")
        self.assertIn("fat-loss work", resp["card"]["expected_effect"])
        self.assertIn("knee", resp["message"].lower())
        self.assertIn("consistency", resp["message"].lower())


class LiveBedrockTests(unittest.TestCase):
    """The opt-in Bedrock path: overlay real reasoning, always degrade safely."""

    def _good_envelope(self) -> str:
        return json.dumps({
            "schema_version": aria_engine.SCHEMA_VERSION,
            "response_type": "recommendation",
            "confidence": 0.71,
            "confidence_reason": "full sleep + HRV-trend data, signals coherent",
            "prose_summary": "HRV is 12% under baseline at recovery 58 — keep today easy.",
            "recommendation": "Zone 2 only; reassess tomorrow.",
            "card": {"action": "Zone 2 only", "model_note": "from the live model"},
            "restricted_domains": [],
        })

    def test_live_overlays_model_reasoning_onto_the_envelope(self):
        captured = {}

        def fake_converse(model_id, system_prompt, user_prompt):
            captured.update(model_id=model_id, system=system_prompt, user=user_prompt)
            return "```json\n" + self._good_envelope() + "\n```"

        resp = aria_engine.generate_response_live(
            "should I train today?", full_context(), converse=fake_converse)

        self.assertEqual(resp["reasoning_source"], "bedrock")
        self.assertTrue(CANONICAL_KEYS.issubset(resp.keys()))
        self.assertIn("58", resp["prose_summary"])
        self.assertEqual(resp["message"], resp["prose_summary"])
        self.assertEqual(resp["confidence"], 0.71)
        self.assertEqual(resp["confidence_reason"], "full sleep + HRV-trend data, signals coherent")
        # Short "should I train" stays on Tier 1 Sonnet (default of the ladder).
        self.assertEqual(resp["model"], "global.anthropic.claude-sonnet-5-5")
        self.assertIn(aria_engine.ARIA_SYSTEM_PROMPT.split("\n", 1)[0], captured["system"])
        self.assertIn("SECURITY LAW (mandatory)", captured["system"])
        self.assertIn("Tier 1", captured["system"])


class HallucinationGuardTests(unittest.TestCase):
    """_validate_model_numbers used to be a hardcoded `return True` — every
    number in every live model response passed no matter what it said. These
    prove the real, ground-truth-checking version actually rejects a
    fabricated number end to end, not just that it leaves the existing
    (all-grounded) fixtures alone."""

    def test_live_falls_back_when_model_cites_a_fabricated_number(self):
        # 231 doesn't resemble any of full_context()'s real values (hrv 58,
        # recovery 58, resting_hr 52, weekly_load 70, steps 8200, ...).
        payload = json.dumps({
            "prose_summary": "Your resting heart rate is 231 bpm — that's dangerously high.",
            "response_type": "insight",
        })
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        self.assertEqual(resp["reasoning_source"], "deterministic")
        self.assertIn("hallucination guard", resp["reasoning_error"])

    def test_direct_validator_rejects_an_ungrounded_number(self):
        ctx = full_context()
        base = aria_engine.generate_response("how did I sleep?", ctx)
        self.assertFalse(
            aria_engine._validate_model_numbers("Your VO2 max is 231.", base, ctx)
        )

    def test_direct_validator_accepts_exact_ground_truth(self):
        ctx = full_context()
        base = aria_engine.generate_response("how did I sleep?", ctx)
        self.assertTrue(
            aria_engine._validate_model_numbers(
                "Recovery is 58 with HRV 12% below baseline.", base, ctx
            )
        )

    def test_direct_validator_tolerates_minor_rounding(self):
        ctx = full_context()
        base = aria_engine.generate_response("how did I sleep?", ctx)
        # 58.2 instead of 58, -11.8 (as "11.8") instead of -12 -- the kind of
        # rewording a model naturally does, not a different fact.
        self.assertTrue(
            aria_engine._validate_model_numbers(
                "Recovery is 58.2 with HRV 11.8% below baseline.", base, ctx
            )
        )

    def test_direct_validator_converts_sleep_minutes_to_hours(self):
        ctx = full_context()  # sleep.duration_minutes = 440 -> 7.3h
        base = aria_engine.generate_response("how did I sleep?", ctx)
        self.assertTrue(
            aria_engine._validate_model_numbers("You slept about 7.3 hours.", base, ctx)
        )

    def test_direct_validator_exempts_prescriptive_dosing_language(self):
        # This is guidance.contains_prescriptive_medical_language's job, via
        # _merge_live_envelope's soften-and-disclaim path -- not this guard's.
        # 400 and 6 don't exist anywhere in full_context()'s ground truth.
        ctx = full_context()
        base = aria_engine.generate_response("how did I sleep?", ctx)
        self.assertTrue(
            aria_engine._validate_model_numbers(
                "You should take 400 mg of ibuprofen every 6 hours.", base, ctx
            )
        )

    def test_direct_validator_passes_prose_with_no_numbers(self):
        ctx = full_context()
        base = aria_engine.generate_response("how did I sleep?", ctx)
        self.assertTrue(aria_engine._validate_model_numbers("Keep today easy.", base, ctx))


class CoachAgentTests(unittest.TestCase):
    def test_unknown_agent_falls_back_to_aria(self):
        self.assertEqual(aria_engine.normalize_coach_agents(None), ["aria"])
        self.assertEqual(aria_engine.normalize_coach_agents("wizard"), ["aria"])
        self.assertEqual(aria_engine.normalize_coach_agents("Workout"), ["workout"])

    def test_agents_list_is_unbounded_and_deduped(self):
        roster = aria_engine.normalize_coach_agents(
            ["workout", "recovery", "workout", "sleep", "lifestyle", "cycle", "ghost"],
            "workout",
        )
        self.assertEqual(roster, ["workout", "recovery", "sleep", "lifestyle", "cycle"])
        self.assertEqual(aria_engine.normalize_coach_agents(None), ["aria"])

    def test_cycle_agent_prompt_forbids_fertility_and_diagnosis(self):
        prompt = aria_engine.live_system_prompt("cycle")
        self.assertIn("AGENT — Cycle", prompt)
        self.assertIn("fertility", prompt.lower())
        self.assertIn("not medical care", prompt.lower())
        self.assertIn("SECURITY LAW (mandatory)", prompt)

    def test_live_path_sends_the_pinned_agent_into_the_system_prompt(self):
        captured = {}

        def fake_converse(model_id, system_prompt, user_prompt):
            captured["system"] = system_prompt
            return json.dumps({
                "schema_version": aria_engine.SCHEMA_VERSION,
                "response_type": "recommendation",
                "confidence": 0.7,
                "confidence_reason": "ok",
                "prose_summary": "Keep today easy.",
                "card": {},
                "restricted_domains": [],
            })

        resp = aria_engine.generate_response_live(
            "should I train today?",
            full_context(),
            converse=fake_converse,
            agent="recovery",
        )
        self.assertEqual(resp["agent"], "recovery")
        self.assertEqual(resp["agents"], ["recovery"])
        self.assertIn("AGENT — Recovery", captured["system"])
        self.assertNotIn("AGENT — Workout", captured["system"])

    def test_multi_agent_turn_is_still_one_system_prompt(self):
        captured = {}

        def fake_converse(model_id, system_prompt, user_prompt):
            captured["system"] = system_prompt
            return json.dumps({
                "schema_version": aria_engine.SCHEMA_VERSION,
                "response_type": "recommendation",
                "confidence": 0.7,
                "confidence_reason": "ok",
                "prose_summary": "Easy session, then eat.",
                "card": {},
                "restricted_domains": [],
            })

        resp = aria_engine.generate_response_live(
            "I slept badly — what should I train and eat?",
            full_context(),
            converse=fake_converse,
            agents=["sleep", "workout", "lifestyle"],
        )
        self.assertEqual(resp["agents"], ["sleep", "workout", "lifestyle"])
        self.assertIn("AGENT — Sleep", captured["system"])
        self.assertIn("AGENT — Workout", captured["system"])
        self.assertIn("AGENT — Lifestyle", captured["system"])
        self.assertIn("several specialists in the room", captured["system"])
        self.assertIn("Do not call further models", captured["system"])


class LiveBedrockDegradeTests(unittest.TestCase):
    def test_live_falls_back_to_deterministic_on_error(self):
        def boom(*_args):
            raise RuntimeError("bedrock unavailable")

        # Pin the timestamp: turn_seed() hashes ctx.timestamp, and ARIAContext
        # stamps "now" with microsecond precision — two full_context() calls
        # would otherwise seed different phrase picks and flake.
        ctx_live = full_context()
        ctx_det = full_context()
        ctx_det.timestamp = ctx_live.timestamp
        resp = aria_engine.generate_response_live(
            "should I train today?", ctx_live, converse=boom)
        deterministic = aria_engine.generate_response("should I train today?", ctx_det)

        self.assertEqual(resp["reasoning_source"], "deterministic")
        self.assertIn("bedrock unavailable", resp["reasoning_error"])
        self.assertEqual(resp["prose_summary"], deterministic["prose_summary"])
        self.assertEqual(resp["card"], deterministic["card"])
        self.assertEqual(resp["confidence"], deterministic["confidence"])

    def test_live_falls_back_on_unparseable_response(self):
        resp = aria_engine.generate_response_live(
            "should I train today?", full_context(), converse=lambda *a: "not json at all")
        self.assertEqual(resp["reasoning_source"], "deterministic")

    def test_live_parses_json_with_brace_in_prose(self):
        # A closing brace inside a prose string used to truncate the naive
        # first-{/last-} extraction; raw_decode handles it correctly.
        payload = json.dumps(
            {"prose_summary": "Your load is fine (see the {load} note).",
             "response_type": "insight"}
        )
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        self.assertEqual(resp["reasoning_source"], "bedrock")
        self.assertIn("{load}", resp["message"])

    def test_live_parses_json_with_trailing_prose(self):
        payload = (
            '{"prose_summary": "All good."}\n\nHope that helps!'
        )
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        self.assertEqual(resp["reasoning_source"], "bedrock")
        # The JSON object is used and the trailing chatter is dropped. The
        # engine may still close a step-less reply with its sized step.
        self.assertTrue(resp["prose_summary"].startswith("All good."), resp["prose_summary"])
        self.assertNotIn("Hope that helps", resp["prose_summary"])

    def test_live_falls_back_when_prose_is_missing(self):
        payload = json.dumps({"response_type": "insight", "confidence": 0.5})
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        self.assertEqual(resp["reasoning_source"], "deterministic")

    def test_live_keeps_base_confidence_when_model_value_is_invalid(self):
        base = aria_engine.generate_response("how did I sleep?", full_context())
        payload = json.dumps({"prose_summary": "Sleep looks solid.", "confidence": "high"})
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        self.assertEqual(resp["confidence"], base["confidence"])

    def test_live_clamps_out_of_range_confidence(self):
        base = aria_engine.generate_response("how did I sleep?", full_context())
        payload = json.dumps({"prose_summary": "Sleep looks solid.", "confidence": 1.9})
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        # Out of range AND above the data-supported ceiling: coerced into [0,1]
        # and then capped to the deterministic confidence — never inflated past
        # what the ground truth supports.
        self.assertLessEqual(resp["confidence"], 1.0)
        self.assertEqual(resp["confidence"], base["confidence"])

    def test_live_confidence_cannot_exceed_deterministic_ceiling(self):
        # The deterministic calibration caps confidence when data is thin; the
        # model must not be able to claim more certainty than that.
        base = aria_engine.generate_response("how did I sleep?", full_context())
        payload = json.dumps(
            {"prose_summary": "Sleep looks solid.", "confidence": base["confidence"] + 0.2}
        )
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        self.assertEqual(resp["confidence"], base["confidence"])
        self.assertIn("data", resp["confidence_reason"].lower())

    def test_live_confidence_may_be_lowered_by_model(self):
        base = aria_engine.generate_response("how did I sleep?", full_context())
        lower = round(base["confidence"] - 0.3, 2)
        payload = json.dumps({"prose_summary": "Sleep looks solid.", "confidence": lower})
        resp = aria_engine.generate_response_live(
            "how did I sleep?", full_context(), converse=lambda *a: payload)
        self.assertEqual(resp["confidence"], lower)

    def test_live_voice_mode_suppresses_card_and_routes_to_fast_model(self):
        payload = json.dumps({"prose_summary": "Keep it easy today.", "card": {"x": 1}})
        resp = aria_engine.generate_response_live(
            "should I train?", full_context(), voice_mode=True, converse=lambda *a: payload)
        self.assertIsNone(resp["card"])
        self.assertEqual(resp["message"], resp["prose_summary"])
        self.assertEqual(resp["model"], "global.anthropic.claude-sonnet-5-5")

    def test_live_respects_permissions_in_the_prompt_and_envelope(self):
        captured = {}

        def fake_converse(model_id, system_prompt, user_prompt):
            captured["user"] = user_prompt
            return json.dumps({"prose_summary": "Holding off on training reads.",
                               "response_type": "clarification"})

        resp = aria_engine.generate_response_live(
            "should I train today?", full_context(),
            permissions=aria_engine.DataPermissions.from_payload({"training": False}),
            converse=fake_converse)

        self.assertEqual(set(resp["restricted_domains"]), {"training", "clinical_data"})
        # the restricted domain is declared and its values are redacted from the prompt.
        self.assertIn("restricted_domains: training", captured["user"])
        self.assertIn("clinical_data", captured["user"])
        self.assertIn("training.weekly_load_score: null", captured["user"])

    def test_live_ensemble_calls_all_three_then_synthesizes(self):
        calls: list[tuple[str, str]] = []

        def fake_converse(model_id: str, system: str, user: str) -> str:
            calls.append((model_id, system))
            if "consensus finalizer" in system:
                return json.dumps({"prose_summary": "Keep the next block easy and honest."})
            return json.dumps({"prose_summary": "Keep the next block easy and honest."})

        question = (
            "From every angle, reconcile my conflicting HRV, sleep, and load data "
            "into a periodized 8-week training plan with tradeoffs"
        )
        resp = aria_engine.generate_response_live(
            question, full_context(), converse=fake_converse
        )
        self.assertEqual(len(calls), 4)
        ids = {item[0] for item in calls[:3]}
        self.assertEqual(
            ids,
            {
                "global.anthropic.claude-sonnet-5-5",
                "global.xai.grok-4.7",
                "global.anthropic.claude-opus-5-5",
            },
        )
        self.assertIn("consensus finalizer", calls[-1][1])
        self.assertEqual(calls[-1][0], "global.anthropic.claude-sonnet-5-5")
        self.assertEqual(resp["suite"]["tier"], 4)
        self.assertIn("easy", (resp.get("prose_summary") or "").lower())

    def test_bedrock_enabled_reads_env(self):
        original = os.environ.get("ARIA_BEDROCK_ENABLED")
        try:
            os.environ["ARIA_BEDROCK_ENABLED"] = "true"
            self.assertTrue(aria_engine.bedrock_enabled())
            os.environ["ARIA_BEDROCK_ENABLED"] = "0"
            self.assertFalse(aria_engine.bedrock_enabled())
            os.environ.pop("ARIA_BEDROCK_ENABLED", None)
            self.assertFalse(aria_engine.bedrock_enabled())
        finally:
            if original is None:
                os.environ.pop("ARIA_BEDROCK_ENABLED", None)
            else:
                os.environ["ARIA_BEDROCK_ENABLED"] = original


class SecurityDirectiveTests(unittest.TestCase):
    """The security law has to actually reach the model.

    It was defined in security.py under a comment calling it "security rules
    appended to AI system prompts (Bedrock + local)" and was imported by nothing,
    so no live call ever carried it. These tests fail if that regresses.
    """

    def test_live_system_prompt_carries_every_clause(self):
        from security import AI_SECURITY_DIRECTIVE

        prompt = aria_engine.live_system_prompt()
        self.assertIn(AI_SECURITY_DIRECTIVE, prompt)
        for clause in range(1, 10):
            self.assertIn(f"{clause}.", prompt, f"clause {clause} missing")

    def test_live_system_prompt_keeps_the_persona_first(self):
        prompt = aria_engine.live_system_prompt()
        self.assertTrue(prompt.startswith(aria_engine.ARIA_SYSTEM_PROMPT))
        self.assertLess(
            prompt.index("You are ARIA"),
            prompt.index("SECURITY LAW"),
            "persona must precede the law so the law is the final word",
        )

    def test_the_live_path_uses_it_rather_than_the_bare_persona(self):
        captured: dict[str, str] = {}

        def fake_converse(model_id: str, system: str, user: str) -> str:
            captured["system"] = system
            return json.dumps({"schema_version": aria_engine.SCHEMA_VERSION,
                               "response_type": "insight",
                               "prose_summary": "ok"})

        aria_engine.generate_response_live(
            "how did I sleep?",
            aria_engine.ARIAContext.from_payload({"user_id": "u1"}),
            converse=fake_converse,
        )
        self.assertIn("SECURITY LAW (mandatory)", captured.get("system", ""))



class StripSleepStagePctRedosTests(unittest.TestCase):
    def test_behavior(self):
        strip = aria_engine._strip_sleep_stage_pct
        self.assertEqual(
            strip("Deep sleep at 20% is in a healthy band, keep going."),
            "keep going.",
        )
        self.assertEqual(strip("steady , calm ."), "steady, calm.")

    def test_adversarial_whitespace_is_fast(self):
        import time

        strip = aria_engine._strip_sleep_stage_pct
        for payload in (" " * 40000 + "is in a healthy ban", " " * 40000 + "x"):
            start = time.perf_counter()
            strip(payload)
            self.assertLess(time.perf_counter() - start, 2.0)


if __name__ == "__main__":
    unittest.main()
