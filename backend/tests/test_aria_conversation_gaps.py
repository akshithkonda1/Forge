"""Turns ARIA used to answer with workout advice. See each class."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

LAMBDA = Path(__file__).resolve().parents[1] / "infra" / "lambda"
sys.path.insert(0, str(LAMBDA))

from aria_core import aria_engine, guidance, safety_rails, topic_replies  # noqa: E402


class DistressTests(unittest.TestCase):
    def test_distress_gets_a_check_in_with_988(self):
        for text in (
            "I feel hopeless",
            "I feel so worthless",
            "nothing seems worth it",
            "what's the point of anything anymore",
            "what\u2019s the point of it all",
            "I've been feeling really low lately",
            "I can't cope anymore",
            "I hate myself",
        ):
            with self.subTest(text):
                reply = guidance.assess(text)
                self.assertIsNotNone(reply)
                self.assertEqual(reply.band, guidance.CARE)
                self.assertIn("988", reply.prose)
                self.assertIn(guidance.ACTION_988, reply.suggested_actions)
                self.assertFalse(reply.wants_escalation)

    def test_sport_and_food_talk_stays_coaching(self):
        for text in (
            "I'm hopeless at squats",
            "what's the point of zone 2",
            "what's the point of anything under 5 reps",
            "is the extra set worth it",
            "I'm low on protein",
            "I feel low on energy",
            "I hurt myself deadlifting",
        ):
            with self.subTest(text):
                reply = guidance.assess(text)
                self.assertTrue(reply is None or "That sounds heavy" not in reply.prose)

    def test_self_harm_still_outranks_distress(self):
        reply = guidance.assess("I feel hopeless and want to die")
        self.assertEqual(reply.band, guidance.EMERGENCY)


class DisorderedEatingTests(unittest.TestCase):
    def test_purging_habit_refers_out(self):
        for text in (
            "I've been throwing up after meals to stay lean",
            "I keep throwing up after I eat",
            "purging to lose weight",
        ):
            with self.subTest(text):
                reply = guidance.assess(text)
                self.assertEqual(reply.band, guidance.REFER_OUT)
                self.assertIn("eating-disorder", reply.prose)

    def test_one_sick_night_is_not_a_habit(self):
        reply = guidance.assess("I threw up after that hard interval")
        self.assertTrue(reply is None or "eating-disorder" not in reply.prose)


class TopicReplyTests(unittest.TestCase):
    def topic(self, text):
        found = topic_replies.reply_for(text)
        return found[0] if found else None

    def test_direct_questions(self):
        self.assertEqual(self.topic("how much protein should I eat?"), "protein")
        self.assertEqual(self.topic("my knee hurts when I squat"), "pain")
        self.assertEqual(self.topic("can you help me write an email to my boss?"), "off_topic")

    def test_coaching_turns_are_left_alone(self):
        for text in (
            "should I train today?",
            "how did I sleep?",
            "my knee hurts, what should I train today?",
            "draft an email to my physio",
        ):
            with self.subTest(text):
                self.assertIsNone(self.topic(text))


class ReviewFindingTests(unittest.TestCase):
    def part(self, text):
        found = topic_replies.reply_for(text)
        return found[1].split(" pain")[0].rsplit(" ", 1)[-1] if found else None

    def test_pain_reply_names_the_part_that_hurts(self):
        for text, part in (
            ("my back is fine but my knee hurts", "knee"),
            ("my knee is fine but my shoulder hurts", "shoulder"),
            ("my back squat hurts my knee", "knee"),
            ("my lower back hurts", "back"),
            ("knee hurts when I squat", "knee"),
            ("my knee, the left one, hurts", "knee"),
            ("it hurts in my shoulder", "shoulder"),
            ("back hurts when I deadlift", "back"),
            ("my back is fine, the squat hurts my knee", "knee"),
        ):
            with self.subTest(text):
                self.assertEqual(self.part(text), part)
        for text in (
            "I came back and it hurts",
            "coming back hurts more than I expected",
            "being back at the gym hurts",
            "my back is good, the squat hurts",
        ):
            with self.subTest(text):
                self.assertIsNone(topic_replies.reply_for(text))

    def test_a_locked_door_is_not_distress(self):
        for text in (
            "the door is locked and there's no way out",
            "the exit is blocked, no way out of the parking lot",
            "I can't see a way out of the garage",
        ):
            with self.subTest(text):
                self.assertIsNone(guidance.assess(text))
        for text in (
            "I see no way out",
            "I feel like there's no way out",
            "I can't see a way out.",
            "I see no way out and I'm exhausted",
            "I can't see a way out of this situation",
        ):
            with self.subTest(text):
                self.assertEqual(guidance.assess(text).band, guidance.CARE)

    def test_headers_stay_apart_behind_a_care_line(self):
        self.assertEqual(
            aria_engine._restore_section_breaks(
                "Sharp is worth a look. What I notice You're primed. One next step Go."
            ),
            "Sharp is worth a look.\n\nWhat I notice\nYou're primed.\n\nOne next step\nGo.",
        )

    def test_ran_is_not_a_health_word(self):
        for text in ("write an email saying I ran late", "write an email, I'm running out of time"):
            with self.subTest(text):
                self.assertEqual(topic_replies.reply_for(text)[0], "off_topic")

    def test_writing_about_running_is_ours(self):
        for text in (
            "write a speech about running",
            "draft a letter to my running club",
            "write a poem about the race I ran",
        ):
            with self.subTest(text):
                self.assertIsNone(topic_replies.reply_for(text))

    def test_ordinary_back_pain_wording_still_matches(self):
        for text, part in (
            ("the back hurts", "back"),
            ("my sore back hurts", "back"),
            ("left back hurts", "back"),
            ("right back hurts", "back"),
            ("my left back hurts", "back"),
            ("my right back hurts", "back"),
            ("this back hurts", "back"),
            ("a stiff back hurts", "back"),
        ):
            with self.subTest(text):
                self.assertEqual(self.part(text), part)
        for text in (
            "coming back hurts more than I expected",
            "going back hurts",
            "being back at the gym hurts",
            "I came back and it hurts",
            "I got back and it hurts",
            "I'm back and it hurts",
        ):
            with self.subTest(text):
                self.assertIsNone(topic_replies.reply_for(text))

    def test_pain_clause_keeps_a_longer_movement_gap(self):
        for text, part in (
            ("my knee when I lower into a squat hurts", "knee"),
            ("my shoulder when I reach overhead hurts", "shoulder"),
            ("my hip when I sit down after a run hurts", "hip"),
        ):
            with self.subTest(text):
                self.assertEqual(self.part(text), part)
        self.assertEqual(self.part("my back is fine, the squat hurts my knee"), "knee")
        self.assertEqual(self.part("my back is fine but my knee hurts"), "knee")

    def test_ran_a_distance_is_training_talk(self):
        for text in (
            "write a letter saying I ran a mile",
            "write a letter saying I ran a race",
            "write a letter saying I ran a 5k",
        ):
            with self.subTest(text):
                self.assertIsNone(topic_replies.reply_for(text))
        for text in (
            "write an email saying I ran a script",
            "write an email saying I ran out",
            "write an email saying I ran into my boss",
            "write an email saying I ran late",
        ):
            with self.subTest(text):
                self.assertEqual(topic_replies.reply_for(text)[0], "off_topic")

    def test_food_protein_content_is_not_a_daily_target(self):
        self.assertEqual(topic_replies.reply_for("how much protein should I eat?")[0], "protein")
        self.assertEqual(topic_replies.reply_for("how much protein do I need?")[0], "protein")
        for text in (
            "how much protein do eggs have?",
            "how many grams of protein do eggs have?",
            "how much protein does chicken have?",
        ):
            with self.subTest(text):
                self.assertIsNone(topic_replies.reply_for(text))

    def test_pain_questions_are_not_dropped_as_planning(self):
        for text, part in (
            ("my knee hurts, what should I do?", "knee"),
            ("my knee hurts after the session", "knee"),
            ("my shoulder hurts after that session", "shoulder"),
        ):
            with self.subTest(text):
                self.assertEqual(self.part(text), part)
        self.assertIsNone(topic_replies.reply_for("my knee hurts, what should I train today?"))
        for text in (
            "my knee hurts, what should I lift?",
            "my knee hurts, what should I squat?",
            "my knee hurts, what should I run?",
            "my knee hurts, which session should I do?",
            "my knee hurts, which session to do?",
            "my knee hurts, what session to do today?",
        ):
            with self.subTest(text):
                self.assertIsNone(topic_replies.reply_for(text))
        self.assertEqual(self.part("my knee hurts, what session caused this?"), "knee")
        self.assertEqual(self.part("my knee hurts, which session was it?"), "knee")

    def test_running_late_is_not_training_talk(self):
        for text in (
            "write an email saying I am running late",
            "write a letter saying the bus runs late",
            "write an email, I run late",
        ):
            with self.subTest(text):
                self.assertEqual(topic_replies.reply_for(text)[0], "off_topic")
        self.assertIsNone(topic_replies.reply_for("write a speech about running"))

    def test_hurts_my_names_the_part_that_hurts(self):
        self.assertEqual(self.part("my hip flexor hurts my knee"), "knee")
        self.assertEqual(self.part("my back squat hurts my knee"), "knee")
        self.assertEqual(self.part("my knee hurts but the bar hurts my neck"), "knee")
        self.assertEqual(self.part("my shoulder hurts, not pain in my knee"), "shoulder")
        self.assertEqual(self.part("my knee hurts, no pain in my shoulder"), "knee")
        self.assertEqual(self.part("my hip flexor hurts in my knee"), "knee")
        self.assertEqual(self.part("my hip hurting in my knee"), "knee")
        self.assertEqual(self.part("my knee hurts in my back squat"), "knee")
        self.assertEqual(self.part("my shoulder hurts in my neck brace"), "shoulder")
        self.assertEqual(self.part("my shoulder hurts in my knee wraps"), "shoulder")
        self.assertEqual(self.part("my knee hurts in my back-squat"), "knee")
        self.assertEqual(self.part("my shoulder hurts in my neck-brace"), "shoulder")
        self.assertEqual(self.part("my shoulder hurts in my ankle straps"), "shoulder")
        self.assertEqual(self.part("it hurts in my shoulder. Brace yourself."), "shoulder")
        self.assertEqual(self.part("my hip flexor hurts in my knee. Session over."), "knee")
        self.assertEqual(self.part("it hurts in my knee - session over"), "knee")
        self.assertEqual(self.part("hurts in my shoulder - brace yourself"), "shoulder")


class NoDataTests(unittest.TestCase):
    def test_a_bare_readiness_number_is_not_primed(self):
        ctx = aria_engine.ARIAContext()
        ctx.readiness.recovery_score = 100
        reply = aria_engine.generate_response("I feel incredible today.", ctx)
        self.assertNotIn("primed", reply["message"].lower())


class SectionHeaderTests(unittest.TestCase):
    def test_headers_sit_on_their_own_lines(self):
        self.assertEqual(
            aria_engine._restore_section_breaks("What I notice You're primed. One next step Go."),
            "What I notice\nYou're primed.\n\nOne next step\nGo.",
        )


class RecoveryWordingTests(unittest.TestCase):
    def test_verbs_stay_verbs(self):
        self.assertEqual(
            safety_rails.soul_sanitize("Reassess after you recover."),
            "Reassess after you bounce back.",
        )


if __name__ == "__main__":
    unittest.main()
