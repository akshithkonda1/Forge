"""Tests for the vitals safety monitor (services.emergency) + /ai/observe wiring.

Forge escalates a plausibly-real, sustained life-threatening pattern, AND it
does NOT escalate on sensor glitches, a single dip, or stale samples. Watch
cardiac events escalate immediately because watchOS already confirmed them.
A false 911 call is its own harm. The backend never auto-dials.
"""

from __future__ import annotations

import json
import unittest
from datetime import datetime, timedelta, timezone

import _bootstrap

_bootstrap.load()

from services import emergency as E  # noqa: E402
from storage import dynamodb, keys  # noqa: E402

T0 = datetime(2026, 6, 1, 12, 0, tzinfo=timezone.utc)


def S(**kw):
    kw.setdefault("at", T0)
    return E.VitalsSample(**kw)


def repeat(n, **kw):
    return [S(**kw) for _ in range(n)]


class SampleStateTests(unittest.TestCase):
    def test_spo2_percent_normalized(self):
        self.assertEqual(S(spo2=98).spo2_state(), E._OK)      # percent
        self.assertEqual(S(spo2=0.98).spo2_state(), E._OK)    # fraction

    def test_implausible_spo2_is_no_reading(self):
        self.assertEqual(S(spo2=0.20, sensor_contact=True).spo2_state(), E._NO_READING)
        self.assertEqual(S(spo2=0.0, heart_rate=70).spo2_state(), E._ABSENT)

    def test_lost_contact_or_motion_is_no_reading(self):
        self.assertEqual(S(spo2=0.70, sensor_contact=False).spo2_state(), E._NO_READING)
        self.assertEqual(S(spo2=0.70, motion_artifact=True).spo2_state(), E._NO_READING)

    def test_hr_states(self):
        self.assertEqual(S(heart_rate=0, sensor_contact=True).hr_state(), E._ABSENT)
        self.assertEqual(S(heart_rate=300).hr_state(), E._NO_READING)
        self.assertEqual(S(heart_rate=120).hr_state(), E._OK)
        self.assertEqual(S(heart_rate=190).hr_state(), E._CRIT)
        self.assertEqual(S(heart_rate=30).hr_state(), E._CRIT)


class AssessmentTests(unittest.TestCase):
    def test_healthy_no_escalation(self):
        a = E.assess_vitals(repeat(3, spo2=0.98, heart_rate=140, sensor_contact=True))
        self.assertFalse(a.escalate)
        self.assertEqual(a.severity, E.NONE)

    def test_sustained_valid_severe_hypoxemia_escalates(self):
        window = [S(spo2=0.97, heart_rate=60)] + repeat(3, spo2=0.70, heart_rate=120, sensor_contact=True)
        a = E.assess_vitals(window)
        self.assertTrue(a.escalate)
        self.assertEqual(a.severity, E.CRITICAL)
        self.assertIn("critically low", " ".join(a.reasons))
        self.assertEqual(a.provenance["sample_count"], 3)
        self.assertTrue(a.provenance["confirmed"])

    def test_no_pulse_after_baseline_escalates(self):
        window = [S(spo2=0.98, heart_rate=64, sensor_contact=True)] + repeat(
            3, spo2=0.0, heart_rate=0, sensor_contact=True
        )
        a = E.assess_vitals(window)
        self.assertTrue(a.escalate)
        self.assertIn("no heartbeat", " ".join(a.reasons))

    def test_collapse_vitals_lost_while_worn_escalates(self):
        window = [S(spo2=0.98, heart_rate=70, sensor_contact=True)] + repeat(
            3, spo2=None, heart_rate=None, sensor_contact=True
        )
        a = E.assess_vitals(window)
        self.assertTrue(a.escalate)
        self.assertIn("collapse", " ".join(a.reasons))

    def test_sustained_critical_high_hr_escalates(self):
        workout = [S(heart_rate=72, sensor_contact=True)] + repeat(3, heart_rate=192, sensor_contact=True)
        self.assertFalse(E.assess_vitals(workout, session_active=True).escalate)
        window = [S(heart_rate=72, sensor_contact=True)] + repeat(3, heart_rate=205, sensor_contact=True)
        a = E.assess_vitals(window, session_active=True)
        self.assertTrue(a.escalate)
        self.assertIn("critically high", " ".join(a.reasons))
        resting = [S(heart_rate=72, sensor_contact=True)] + repeat(3, heart_rate=186, sensor_contact=True)
        self.assertTrue(E.assess_vitals(resting, session_active=False).escalate)

    def test_sustained_critical_low_hr_escalates(self):
        window = [S(heart_rate=68, sensor_contact=True)] + repeat(3, heart_rate=30, sensor_contact=True)
        a = E.assess_vitals(window)
        self.assertTrue(a.escalate)
        self.assertIn("critically low", " ".join(a.reasons))

    def test_single_high_hr_spike_does_not_escalate(self):
        a = E.assess_vitals([S(heart_rate=70), S(heart_rate=198)])
        self.assertFalse(a.escalate)
        self.assertEqual(a.severity, E.WARNING)

    def test_stale_window_does_not_escalate(self):
        stale = T0 - timedelta(hours=2)
        window = [
            S(spo2=0.70, heart_rate=120, sensor_contact=True, at=stale),
            S(spo2=0.70, heart_rate=120, sensor_contact=True, at=stale),
            S(spo2=0.70, heart_rate=120, sensor_contact=True, at=stale),
        ]
        a = E.assess_vitals(window, now=T0)
        self.assertFalse(a.escalate)
        self.assertIn("stale", " ".join(a.reasons))

    # --- false-positive guards ---
    def test_single_dip_does_not_escalate(self):
        a = E.assess_vitals([S(spo2=0.98, heart_rate=60), S(spo2=0.72, heart_rate=61)])
        self.assertFalse(a.escalate)
        self.assertEqual(a.severity, E.WARNING)

    def test_implausible_readings_do_not_escalate(self):
        a = E.assess_vitals(repeat(3, spo2=0.20, heart_rate=70, sensor_contact=True))
        self.assertFalse(a.escalate)

    def test_watch_removed_does_not_escalate(self):
        window = [S(spo2=0.98, heart_rate=70, sensor_contact=True)] + repeat(
            3, spo2=None, heart_rate=None, sensor_contact=False
        )
        self.assertFalse(E.assess_vitals(window).escalate)

    def test_inactive_session_does_not_escalate(self):
        window = [S(spo2=0.97, heart_rate=60)] + repeat(3, spo2=0.70, heart_rate=120, sensor_contact=True)
        self.assertFalse(E.assess_vitals(window, session_active=False).escalate)

    def test_empty_window_safe(self):
        self.assertFalse(E.assess_vitals([]).escalate)

    def test_watch_cardiac_event_escalates_immediately(self):
        a = E.assess_cardiac_events(
            [{
                "type": "highHeartRateEvent",
                "timestamp": T0.isoformat(),
                "source": "apple-watch",
                "heart_rate": 168,
                "uuid": "evt-1",
            }],
            now=T0,
        )
        self.assertTrue(a.escalate)
        self.assertTrue(a.provenance["confirmed"])
        self.assertEqual(a.provenance["source"], "apple-watch")
        self.assertEqual(a.provenance["values"], [168.0])

    def test_normal_ecg_does_not_escalate(self):
        a = E.assess_cardiac_events(
            [{"type": "ecgClassification", "classification": "sinusRhythm", "timestamp": T0.isoformat()}],
            now=T0,
        )
        self.assertFalse(a.escalate)

    def test_invalid_event_timestamp_does_not_escalate(self):
        a = E.assess_cardiac_events(
            [{"type": "highHeartRateEvent", "timestamp": "not-a-date"}],
            now=T0,
        )
        self.assertFalse(a.escalate)

    def test_stale_watch_event_does_not_escalate(self):
        a = E.assess_cardiac_events(
            [{"type": "irregularHeartRhythmEvent", "timestamp": (T0 - timedelta(days=3)).isoformat()}],
            now=T0,
        )
        self.assertFalse(a.escalate)


class DispatcherTests(unittest.TestCase):
    def test_maybe_escalate_fires_injected_dispatcher(self):
        fired = []
        a = E.EmergencyAssessment(E.CRITICAL, True, ["test reason"])
        intent = E.maybe_escalate(a, user_id="u1", dispatcher=fired.append, now=T0)
        self.assertIsNotNone(intent)
        self.assertEqual(len(fired), 1)
        self.assertEqual(fired[0].user_id, "u1")
        self.assertIn("confirm", intent.action.lower())
        self.assertNotIn("auto-dial", intent.action.lower().replace("never auto-dials", ""))

    def test_maybe_escalate_noop_when_not_escalating(self):
        a = E.EmergencyAssessment(E.WARNING, False, [])
        fired = []
        self.assertIsNone(E.maybe_escalate(a, user_id="u1", dispatcher=fired.append))
        self.assertEqual(fired, [])

    def test_intent_carries_tap_to_call_directive(self):
        d = E.EscalationIntent(user_id="u", reasons=["r"], severity=E.CRITICAL).to_dict()
        self.assertEqual(d["client_action"], E.CLIENT_ACTION)
        self.assertEqual(d["channels"], ["ios_tap_to_call_911"])
        self.assertIn("never auto-dials", d["action"].lower())


class ObserveRouteWiringTests(unittest.TestCase):
    def setUp(self):
        dynamodb.clear_local_store()

    def _observe(self, uid, body):
        from routes.biometrics import handle_post_observe
        result = handle_post_observe(body, user_id=uid)
        self.assertEqual(result["statusCode"], 200)
        return json.loads(result["body"])

    def test_observe_escalates_and_audits(self):
        uid = "vitals-user"
        window = [
            {"spo2": 0.98, "heart_rate": 70, "sensor_contact": True},
            {"spo2": 0.0, "heart_rate": 0, "sensor_contact": True},
            {"spo2": 0.0, "heart_rate": 0, "sensor_contact": True},
            {"spo2": 0.0, "heart_rate": 0, "sensor_contact": True},
        ]
        out = self._observe(uid, {"vitals": window, "session_active": True})
        self.assertTrue(out["emergency"]["escalate"])
        self.assertEqual(out["client_action"], "trigger_emergency_sos")
        self.assertTrue(out["wants_escalation"])
        rows = dynamodb.query_prefix(keys.user_pk(uid), "EMERGENCY#")
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["client_action"], "trigger_emergency_sos")
        self.assertIn("provenance", rows[0])
        self.assertNotIn("heart_rate", rows[0])
        self.assertNotIn("values", rows[0].get("provenance") or {})
        self.assertEqual(dynamodb.query_prefix(keys.user_pk(uid), "METRIC#"), [])
        self.assertTrue(out["notice"].startswith("Health data always stays on device"))
        escalation = out["emergency"].get("escalation") or {}
        self.assertNotIn("user_id", escalation)
        self.assertNotIn("values", escalation.get("provenance") or {})
        self.assertNotIn("values", out["emergency"].get("provenance") or {})
        joined = " ".join(rows[0].get("reasons") or [])
        self.assertNotRegex(joined, r"\d+\s*bpm")
        self.assertNotIn("0 bpm", joined)

    def test_observe_does_not_escalate_on_glitch(self):
        uid = "vitals-user-2"
        window = [{"spo2": 0.0, "heart_rate": 0, "sensor_contact": False} for _ in range(3)]
        out = self._observe(uid, {"vitals": window, "session_active": True})
        self.assertFalse(out["emergency"]["escalate"])
        self.assertEqual(dynamodb.query_prefix(keys.user_pk(uid), "EMERGENCY#"), [])

    def test_observe_normal_vitals_do_not_false_alarm(self):
        uid = "vitals-user-normal"
        window = [{"spo2": 0.98, "heart_rate": 72, "sensor_contact": True} for _ in range(3)]
        out = self._observe(uid, {"vitals": window, "session_active": True})
        self.assertFalse(out["emergency"]["escalate"])
        self.assertNotIn("trigger_emergency_sos", out)
        self.assertEqual(dynamodb.query_prefix(keys.user_pk(uid), "EMERGENCY#"), [])

    def test_observe_watch_afib_event_escalates(self):
        uid = "vitals-user-afib"
        out = self._observe(
            uid,
            {
                "cardiac_events": [{
                    "type": "afib",
                    "timestamp": datetime.now(timezone.utc).isoformat(),
                    "source": "apple-watch",
                    "uuid": "afib-1",
                }]
            },
        )
        self.assertTrue(out["emergency"]["escalate"])
        self.assertEqual(out["emergency"]["provenance"]["source"], "apple-watch")
        self.assertEqual(len(dynamodb.query_prefix(keys.user_pk(uid), "EMERGENCY#")), 1)

    def test_observe_without_vitals_has_no_emergency_block(self):
        out = self._observe("vitals-user-3", {"samples": []})
        self.assertNotIn("emergency", out)


class AriaOverrideTests(unittest.TestCase):
    def test_guidance_cardiac_emergency_overrides_coaching(self):
        from aria_core import guidance
        decision = guidance.assess(
            "what should I eat for dinner",
            cardiac_emergency=True,
            cardiac_provenance="3 confirmed bpm readings [190, 192, 191] from apple-watch",
        )
        self.assertIsNotNone(decision)
        self.assertEqual(decision.band, guidance.EMERGENCY)
        self.assertTrue(decision.wants_escalation)
        self.assertIn("Call 911", decision.suggested_actions)
        self.assertIn("confirm", decision.prose.lower())
        self.assertNotIn("190", decision.prose)

    def test_orchestrator_halts_training_on_cardiac_flag(self):
        from aria_core import predictive_orchestrator
        out = predictive_orchestrator.orchestrate({
            "currentReadiness": 88,
            "sleepMinutes": 460,
            "cardiacEmergency": True,
            "cardiacEmergencyKind": "highHeartRateEvent",
        })
        self.assertEqual(out["logicalInference"]["logicalPosture"], "REST")
        self.assertTrue(out["logicalInference"]["guardrailActive"])
        self.assertTrue(out["inferenceLog"]["cardiacEmergency"])
        self.assertIn("cardiac_emergency_override", out["inferenceLog"]["rulesFired"])
        self.assertIn("Stop training", out["prioritizedAction"])
        self.assertIsNone(out["trainingGuidance"]["suggested"])

    def test_chat_route_honors_cardiac_emergency_flag(self):
        from routes.aria import handle_post_ai_chat
        result = handle_post_ai_chat(
            {
                "user_id": "chat-cardiac",
                "message": "plan a hard workout",
                "cardiac_emergency": True,
                "cardiac_emergency_provenance": "Watch highHeartRateEvent at 2026-06-01T12:00:00Z",
            },
            user_id="chat-cardiac",
        )
        self.assertEqual(result["statusCode"], 200)
        payload = json.loads(result["body"])
        self.assertEqual(payload.get("guidance_band"), "emergency")
        self.assertTrue(payload.get("emergency_escalation") or payload.get("wants_escalation"))
        self.assertEqual(payload.get("client_action"), "trigger_emergency_sos")


if __name__ == "__main__":
    unittest.main()
