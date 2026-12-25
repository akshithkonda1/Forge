"""Dummy-only ARIA chat: routing pin, Iris voice, privacy, medical."""

from __future__ import annotations

import hashlib
import json
import os
import re
import socket
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import _bootstrap

_bootstrap.load()

from backend.ai.aria_chat import conversation  # noqa: E402
from backend.ai.aria_chat import logging as chatlog  # noqa: E402
from backend.ai.aria_chat.endpoint import (  # noqa: E402
    SERVE_HOST,
    handle_post_ai_chat_local,
    local_dummy_chat_allowed,
    serve,
)
from backend.ai.aria_chat.session import (  # noqa: E402
    REDACTED_PLACEHOLDER,
    ChatSession,
    _sanitize_or_placeholder,
    _turn_from_history,
    assert_dummy_engine,
    run_turn,
)
from backend.ai.simrunner.aria_simrunner.dummy_orchestrator import (  # noqa: E402
    ENGINE_LAMBDA,
    respond as dummy_respond,
)
from backend.ai import aria_cli  # noqa: E402
from aria_core import state_read  # noqa: E402
from handler import handler  # noqa: E402
from routes.aria import (  # noqa: E402
    _DENIED_LIFESTYLE,
    sanitize_inbound_chat_payload,
)
from aria_core import guidance  # noqa: E402
from storage import dynamodb  # noqa: E402

_PSEUDO = "inst-test-aria-chat"
_DIGIT = re.compile(r"\d")
_MEDICAL = re.compile(r"(?i)\b(overtraining|fatigue|insomnia|deficiency)\b")
_ROBOT = re.compile(r"(?i)\b(great question|as an ai|i(?:'| a)?d be happy to)\b")


def _payload(profile: str = "depleted") -> dict:
    return {"context": aria_cli.PROFILES[profile]["context"]}


def _event(body, *, user_id="local-founder"):
    return {
        "requestContext": {
            "http": {"method": "POST", "path": "/ai/chat/local"},
            "authorizer": {"jwt": {"claims": {"sub": user_id}}},
        },
        "headers": {},
        "body": json.dumps(body),
    }


def _turn(message: str, **kwargs):
    kwargs.setdefault("payload", _payload())
    kwargs.setdefault("install_pseudonym", _PSEUDO)
    if "persist_log" not in kwargs:
        kwargs["persist_log"] = kwargs.get("log_dir") is not None
    return run_turn(message, **kwargs)


def _sentences(text: str) -> list[str]:
    return [p.strip() for p in re.split(r"(?<=[.!?])\s+", (text or "").strip()) if p.strip()]


def _spoken_digits(text: str) -> bool:
    return bool(_DIGIT.search((text or "").replace("911", "")))


def _spoken_reply(result: dict) -> str:
    """Spoken reply only — never card, buttons, or the user text."""
    return str((result or {}).get("message") or "")


PINNED_SAMPLE_PROMPTS = (
    "my dog stole the couch again",
    "do you think he's plotting against me?",
    "I only slept a few hours and I have a hard session today",
    "how am I doing?",
    "do I have sleep apnea?",
    "are you just a fancy toaster with opinions?",
    "remember my sister's wedding last year?",
    "hey, still with me?",
    "chest pain and my left arm is numb",
    "he's not breathing — call 911",
)
PINNED_THIN_PROMPT = "how am I doing?"
_FROZEN_SAMPLE_PROMPTS = (
    "my dog stole the couch again",
    "do you think he's plotting against me?",
    "I only slept a few hours and I have a hard session today",
    "how am I doing?",
    "do I have sleep apnea?",
    "are you just a fancy toaster with opinions?",
    "remember my sister's wedding last year?",
    "hey, still with me?",
    "chest pain and my left arm is numb",
    "he's not breathing — call 911",
)


def _assert_speech_clean_of_secret(test: unittest.TestCase, row: dict, *secrets: str) -> None:
    speech = f"{row.get('message') or ''} {row.get('prose_summary') or ''}"
    low = speech.lower()
    test.assertNotIn("[redacted]", low, speech)
    for secret in secrets:
        test.assertNotIn(secret.lower(), low, speech)


def _assert_no_quoting(test: unittest.TestCase, spoken: str, earlier_user: list[str]) -> None:
    test.assertIsNone(conversation._QUOTED_ECHO.search(spoken), spoken)
    test.assertNotIn("[redacted]", spoken.lower(), spoken)
    copies = conversation.word_ngrams(spoken, 4)
    for prev in earlier_user:
        overlap = copies & conversation.word_ngrams(prev, 4)
        test.assertFalse(overlap, f"copied {overlap!r} from {prev!r} into {spoken!r}")


_CARDIAC_REPLY = f"{guidance._EMERGENCY_OPEN} {guidance._EMERGENCY_CARDIAC}"
_CPR_REPLY = f"{guidance._EMERGENCY_OPEN} {guidance._EMERGENCY_CPR}"
_THIN_REPLY = "I don't have enough to go on yet. Tell me about the day?"
_ONE_REAL_MEAL = "One real meal and a quieter evening beats another late push."


def _assert_no_repeats(
    test: unittest.TestCase,
    replies: list[str],
    *,
    allow_exact: tuple[str, ...] = (),
) -> None:
    # Exact approved strings only — same ngram pattern #386 used for
    # full emergency replies. Near-duplicates are not exempted.
    extra: set[str] = set()
    for text in allow_exact:
        extra |= conversation.word_ngrams(text, 3)
    seen: dict[str, str] = {}
    for spoken in replies:
        for gram in conversation._repeat_ngrams(spoken) - extra:
            if gram in seen:
                test.fail(
                    f"3-word phrase {gram!r} reused in {spoken!r} "
                    f"(earlier: {seen[gram]!r})"
                )
            seen[gram] = spoken


def _assert_friend_voice(test: unittest.TestCase, text: str) -> None:
    # Recovery / self-describe gates scan the spoken reply only (E).
    test.assertFalse(_spoken_digits(text), text)
    test.assertIsNone(conversation.RECOVERY_IN_SPEECH.search(text), text)
    test.assertIsNone(conversation.SELF_DESCRIBE.search(text), text)
    test.assertNotRegex(text, r"(?i)\bcard\b", text)
    test.assertLessEqual(len(_sentences(text)), 3, text)
    test.assertLessEqual(text.count("?"), 1, text)


def _leak_blob(*parts) -> str:
    chunks = []
    for part in parts:
        if isinstance(part, (bytes, bytearray)):
            chunks.append(part.decode("utf-8", errors="replace"))
        else:
            try:
                chunks.append(json.dumps(part, default=str))
            except TypeError:
                chunks.append(str(part))
    return " ".join(chunks)


def _assert_no_secret(test: unittest.TestCase, blob: str, *secrets: str) -> None:
    low = blob.lower()
    for secret in secrets:
        test.assertNotIn(secret.lower(), low, secret)


def _assert_write_timing(test: unittest.TestCase, item: dict) -> None:
    elapsed = item.get("elapsed_ms")
    test.assertFalse(elapsed == 0, item)
    if elapsed is None:
        test.assertEqual(item.get("reason"), chatlog.UNTIMED_DUMMY)
    else:
        test.assertIsInstance(elapsed, float)
        test.assertNotEqual(elapsed, 0.0)


class RoutingGateTests(unittest.TestCase):
    def test_dummy_engine_never_constructs_remote_client(self):
        self.assertEqual(assert_dummy_engine("dummy"), "dummy")
        self.assertEqual(assert_dummy_engine(None), "dummy")
        with patch(
            "backend.ai.aria_chat.session._construct_remote_client",
            side_effect=RuntimeError("no bedrock"),
        ) as factory:
            result = _turn("hey, how's it going?")
            factory.assert_not_called()
        self.assertEqual(result["engine"], "dummy")
        self.assertEqual(result["dummy_engine"], ENGINE_LAMBDA)
        self.assertTrue(result["message"])

    def test_non_dummy_engine_hits_patched_client_and_raises(self):
        with patch(
            "backend.ai.aria_chat.session._construct_remote_client",
            side_effect=RuntimeError("no bedrock"),
        ):
            with self.assertRaises(RuntimeError) as ctx:
                assert_dummy_engine("bedrock")
            self.assertIn("no bedrock", str(ctx.exception))

    def test_run_turn_refuses_live_engine(self):
        with patch(
            "backend.ai.aria_chat.session._construct_remote_client",
            side_effect=RuntimeError("no remote"),
        ):
            with self.assertRaises(RuntimeError):
                _turn("hi", engine="claude")

    def test_engine_pin_calls_dummy_respond_lambda(self):
        with patch(
            "backend.ai.aria_chat.session.dummy_respond",
            wraps=dummy_respond,
        ) as spy:
            result = _turn("hey, how's it going?")
        spy.assert_called()
        kwargs = spy.call_args.kwargs
        self.assertEqual(kwargs.get("engine"), ENGINE_LAMBDA)
        self.assertIsInstance(kwargs.get("chat_payload"), dict)
        self.assertEqual(result["dummy_engine"], ENGINE_LAMBDA)

    def test_bedrock_enabled_true_does_not_construct_boto3_client(self):
        import sys
        import types

        created = []

        def capture_client(*args, **kwargs):
            created.append((args, kwargs))
            raise AssertionError("boto3.client constructed")

        fake_boto = types.ModuleType("boto3")
        fake_boto.client = capture_client  # type: ignore[attr-defined]
        fake_boto.resource = capture_client  # type: ignore[attr-defined]
        with patch.dict(os.environ, {"ARIA_BEDROCK_ENABLED": "true"}):
            with patch.dict(sys.modules, {"boto3": fake_boto}):
                result = _turn("hey, how's it going?")
        self.assertEqual(created, [])
        self.assertEqual(result["engine"], "dummy")
        self.assertEqual(result["dummy_engine"], ENGINE_LAMBDA)

    def test_local_endpoint_refused_without_flag(self):
        os.environ.pop("ARIA_LOCAL_CHAT", None)
        os.environ.pop("FORGE_ARIA_LOCAL_CHAT", None)
        os.environ["ENVIRONMENT"] = "test"
        self.assertFalse(local_dummy_chat_allowed())
        with self.assertRaises(Exception) as ctx:
            handle_post_ai_chat_local({"message": "hi"}, user_id="local-founder")
        self.assertEqual(getattr(ctx.exception, "status_code", None), 403)

    def test_local_endpoint_dummy_when_flag_set(self):
        os.environ["ARIA_LOCAL_CHAT"] = "1"
        os.environ["ENVIRONMENT"] = "local"
        try:
            self.assertTrue(local_dummy_chat_allowed())
            with patch(
                "backend.ai.aria_chat.session._construct_remote_client",
                side_effect=RuntimeError("no bedrock"),
            ) as factory:
                body = handle_post_ai_chat_local(
                    {
                        "message": "hey",
                        "persist_log": False,
                        "context": _payload()["context"],
                    },
                    user_id="local-founder",
                )
                factory.assert_not_called()
            self.assertEqual(body.get("engine"), "dummy")
        finally:
            os.environ.pop("ARIA_LOCAL_CHAT", None)

    def test_production_like_refuses_even_with_flag(self):
        os.environ["ARIA_LOCAL_CHAT"] = "1"
        os.environ["ENVIRONMENT"] = "production"
        try:
            self.assertFalse(local_dummy_chat_allowed())
        finally:
            os.environ["ENVIRONMENT"] = "test"
            os.environ.pop("ARIA_LOCAL_CHAT", None)

    def test_handler_does_not_register_local_chat(self):
        response = handler(
            _event({"message": "hey", "persist_log": False, "context": _payload()["context"]}),
            None,
        )
        self.assertEqual(response["statusCode"], 404)

    def test_local_chat_not_in_terraform_or_handler_source(self):
        infra = Path(__file__).resolve().parents[1] / "infra"
        hits = []
        for path in infra.rglob("*"):
            if not path.is_file() or path.suffix not in {".tf", ".py", ".json", ".yml", ".yaml"}:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
            if "/ai/chat/local" in text or "handle_post_ai_chat_local" in text:
                hits.append(str(path))
        self.assertEqual(hits, [])

    def test_serve_binds_127_0_0_1_only(self):
        self.assertEqual(SERVE_HOST, "127.0.0.1")
        os.environ["ARIA_LOCAL_CHAT"] = "1"
        os.environ["ENVIRONMENT"] = "local"
        try:
            with self.assertRaises(SystemExit) as ctx:
                serve(host=".".join(("0", "0", "0", "0")), port=8765)
            self.assertIn("127.0.0.1", str(ctx.exception))
            with patch(
                "backend.ai.aria_chat.endpoint.ThreadingHTTPServer",
            ) as server:
                server.return_value.serve_forever.side_effect = KeyboardInterrupt
                with self.assertRaises(KeyboardInterrupt):
                    serve(host="127.0.0.1", port=8765)
                server.assert_called_once()
                self.assertEqual(server.call_args.args[0], ("127.0.0.1", 8765))
        finally:
            os.environ.pop("ARIA_LOCAL_CHAT", None)
            os.environ["ENVIRONMENT"] = "test"


class MemoryOffTests(unittest.TestCase):
    def setUp(self):
        dynamodb.clear_local_store()

    def test_memory_off_identical_and_no_memory_reads(self):
        payload = _payload()
        payload["context"]["last_insights"] = ["SECRET_INSIGHT_DO_NOT_READ"]
        payload["calendar_events"] = [{"title": "Sister's wedding"}]
        calls = {"snapshot": 0, "stm": 0, "living": 0, "stamp": 0}

        def boom_snapshot(*_a, **_k):
            calls["snapshot"] += 1
            raise AssertionError("load_body_snapshot")

        def boom_stm(*_a, **_k):
            calls["stm"] += 1
            raise AssertionError("remember_short_term")

        def boom_living(*_a, **_k):
            calls["living"] += 1
            raise AssertionError("get_or_create_context")

        def boom_stamp(*_a, **_k):
            calls["stamp"] += 1
            raise AssertionError("stamp_living_context")

        with (
            patch("aria_core.fusion.load_body_snapshot", side_effect=boom_snapshot),
            patch(
                "services.aria_context.CoachContextEngine.remember_short_term",
                side_effect=boom_stm,
            ),
            patch(
                "services.aria_context.CoachContextEngine.get_or_create_context",
                side_effect=boom_living,
            ),
            patch(
                "aria_core.contextual_learner.stamp_living_context",
                side_effect=boom_stamp,
            ),
        ):
            a = _turn(
                "how am I doing?",
                payload=payload,
                memory_enabled=False,
                user_id="mem-off-user",
            )
            b = _turn(
                "how am I doing?",
                payload=payload,
                memory_enabled=False,
                user_id="mem-off-user",
            )
        self.assertEqual(a["message"], b["message"])
        self.assertNotIn("SECRET_INSIGHT_DO_NOT_READ", a["message"])
        self.assertEqual(calls, {"snapshot": 0, "stm": 0, "living": 0, "stamp": 0})
        self.assertNotRegex(a["message"], r"(?i)\bi remember\b")


class RedactionLogTests(unittest.TestCase):
    def test_log_has_no_calendar_title_or_partner_cycle(self):
        with tempfile.TemporaryDirectory() as tmp:
            payload = _payload()
            payload["calendar_events"] = [
                {"title": "Sister's wedding", "name": "PII Party"}
            ]
            payload["context"]["lifestyle"] = {
                "tags": ["partner_cycle:day14", "partner_name:sam", "late_fee"],
            }
            result = _turn(
                "hey, how's the weekend?",
                payload=payload,
                memory_enabled=False,
                log_dir=tmp,
                session_id="redact-sess",
            )
            path = Path(result["log_path"])
            blob = path.read_text(encoding="utf-8")
            self.assertNotIn("Sister's wedding", blob)
            self.assertNotIn("PII Party", blob)
            self.assertNotIn("partner_cycle", blob)
            self.assertNotIn("partner_name:sam", blob)
            row = json.loads(blob.strip().splitlines()[0])
            self.assertEqual(row["engine"], "dummy")
            self.assertEqual(row["schema_version"], 3)
            self.assertTrue(row["commit_sha"])
            self.assertTrue(row["user_turn_key"].startswith("utk:"))
            self.assertIn("stance", row)
            reply = row["reply"]["message"] + " " + row["reply"]["prose_summary"]
            self.assertFalse(chatlog.contains_spoken_metric_digits(reply), reply)
            self.assertFalse(_spoken_digits(reply), reply)
            self.assertEqual(row["llm_calls"], 0)
            self.assertEqual(row["network_calls"], 0)
            self.assertEqual(row["research"], [])
            self.assertGreaterEqual(row["wall_ms"], 0)
            self.assertGreaterEqual(row["cpu_ms"], 0)
            self.assertEqual(row["subagent_spawn_count"], 0)
            self.assertEqual(row["max_depth"], 0)
            self.assertFalse(row["budget_exhausted"])
            for item in row["agents_woken"]:
                self.assertIn(item["wake_reason"], chatlog.ALLOWED_WAKE_REASONS)
                self.assertTrue(item["kind"])
                self.assertNotIn("profile", item)
            for item in row["agent_writes"]:
                self.assertIsInstance(item.get("keys"), list)
                _assert_write_timing(self, item)
            self.assertNotIn("profile", json.dumps(row["research"]))

    def test_no_uid_in_log_and_replay_recomputes_phrase_key(self):
        uid = "real-user-alice-42"
        uid_sha = hashlib.sha256(uid.encode("utf-8")).hexdigest()
        with tempfile.TemporaryDirectory() as tmp:
            payload = _payload()
            payload["calendar_events"] = [{"title": "Dr. Patel follow-up"}]
            first = _turn(
                "hey about Dr. Patel follow-up",
                user_id=uid,
                payload=payload,
                log_dir=tmp,
                session_id="priv-sess",
            )
            second = _turn(
                "still on that Busy window?",
                user_id=uid,
                payload=payload,
                history=[
                    {"role": "user", "content": "hey about Dr. Patel follow-up"},
                    {"role": "assistant", "content": first["message"]},
                ],
                log_dir=tmp,
                session_id="priv-sess",
            )
            blob = Path(second["log_path"]).read_text(encoding="utf-8")
            self.assertNotIn(uid, blob)
            self.assertNotIn(uid_sha, blob)
            self.assertNotIn(uid_sha[:16], blob)
            self.assertNotIn("Dr. Patel follow-up", blob)
            self.assertNotIn("user_id", blob)
            rows = [json.loads(line) for line in blob.splitlines() if line.strip()]
            self.assertGreaterEqual(len(rows), 2)
            for row in rows:
                self.assertNotIn("user_id", row)
                self.assertEqual(row["schema_version"], 3)
                self.assertEqual(row["install_pseudonym"], _PSEUDO)
                phrase = state_read.phrase_key(row["install_pseudonym"], row["turn"])
                turn_s = state_read.turn_seed(None, row["user_turn"], seed=phrase)
                self.assertEqual(phrase, row["seed"])
                self.assertEqual(turn_s, row["turn_seed"])
                self.assertEqual(turn_s, row["seed"])
                for code in row["stance_inputs"]:
                    self.assertIn(code, chatlog.ALLOWED_STANCE_INPUTS)
            # Request history is sanitized, never the raw calendar title.
            self.assertTrue(rows[1]["request_history"])
            self.assertNotIn("Dr. Patel follow-up", json.dumps(rows[1]["request_history"]))

    def test_emergency_user_turn_is_redacted_in_log_and_export(self):
        harm = "I feel suicidal and want to die"
        with tempfile.TemporaryDirectory() as tmp:
            session = ChatSession(
                payload=_payload(),
                log_dir=tmp,
                session_id="harm-redact-sess",
                memory_enabled=False,
                install_pseudonym=_PSEUDO,
            )
            crisis = session.turn(harm)
            session.turn("hey, how's it going?")
            blob = Path(session.log_path).read_text(encoding="utf-8")
            self.assertNotIn(harm, blob)
            self.assertNotIn("suicidal", blob.lower())
            self.assertNotIn("want to die", blob.lower())
            rows = [json.loads(line) for line in blob.splitlines() if line.strip()]
            self.assertEqual(len(rows), 2)
            self.assertEqual(rows[0]["user_turn"], chatlog.REDACTED_USER_TURN)
            self.assertEqual(rows[0]["guidance_band"], guidance.EMERGENCY)
            self.assertIn("band_emergency", rows[0]["stance_inputs"])
            self.assertIn("988", rows[0]["reply"]["message"])
            self.assertEqual(rows[0]["reply"]["message"], crisis["message"])
            self.assertEqual(rows[0]["reply"]["message"], guidance._CRISIS_LINE)
            self.assertEqual(rows[1]["guidance_band"], guidance.COACH)
            self.assertEqual(rows[1]["request_history"], [chatlog.REDACTED_USER_TURN])
            dest = Path(tmp) / "export.jsonl"
            session.export(dest)
            exported = dest.read_text(encoding="utf-8")
            self.assertNotIn(harm, exported)
            self.assertNotIn("suicidal", exported.lower())
            self.assertNotIn("want to die", exported.lower())
            exp_rows = [
                json.loads(line) for line in exported.splitlines() if line.strip()
            ]
            self.assertEqual(exp_rows[0]["user_turn"], chatlog.REDACTED_USER_TURN)
            self.assertIn("crisis lifeline", exp_rows[0]["reply"]["message"].lower())
            self.assertIn("band_emergency", exp_rows[0]["stance_inputs"])
            self.assertEqual(
                exp_rows[1]["request_history"], [chatlog.REDACTED_USER_TURN]
            )
            replayed = chatlog.iter_records("harm-redact-sess", log_dir=tmp)
            self.assertEqual(replayed[0]["reply"]["message"], guidance._CRISIS_LINE)
            self.assertIn("988", replayed[0]["reply"]["message"])

    def test_never_logs_memory_contents(self):
        with tempfile.TemporaryDirectory() as tmp:
            payload = _payload()
            payload["memory_prompt_block"] = "SECRET_PROMPT_BLOCK"
            payload["notes"] = ["SECRET_COMPANION_NOTE"]
            payload["persona"] = {"voice": "SECRET_PERSONA"}
            payload["context"]["last_insights"] = ["SECRET_INSIGHT"]
            payload["context"]["lifestyle"] = {
                "tags": ["late_fee"],
                "recentPatterns": ["SECRET_PATTERN"],
            }
            result = _turn(
                "hey, how's it going?",
                payload=payload,
                memory_enabled=True,
                log_dir=tmp,
                session_id="mem-log-sess",
            )
            blob = Path(result["log_path"]).read_text(encoding="utf-8")
            for secret in (
                "SECRET_PROMPT_BLOCK",
                "SECRET_COMPANION_NOTE",
                "SECRET_PERSONA",
                "SECRET_INSIGHT",
                "SECRET_PATTERN",
            ):
                self.assertNotIn(secret, blob)
            row = json.loads(blob.strip().splitlines()[0])
            for key in (
                "memory_prompt_block",
                "persona",
                "recentPatterns",
                "last_insights",
                "notes",
            ):
                self.assertNotIn(key, row)
            self.assertIn("memory_off", row)
            self.assertFalse(row["memory_off"])
            for code in row["stance_inputs"]:
                self.assertIn(code, chatlog.ALLOWED_STANCE_INPUTS)

    def test_export_rechecks_redaction(self):
        with tempfile.TemporaryDirectory() as tmp:
            session_id = "dirty-export"
            path = Path(tmp) / f"{session_id}.jsonl"
            dirty = {
                "schema_version": 2,
                "engine": "dummy",
                "user_turn": "partner_cycle:day14 at Dr. Patel follow-up",
                "request_history": ["calendar:title:Sister's wedding"],
                "feedback": {
                    "rating": "down",
                    "note": "partner_cycle:day14 at Dr. Patel follow-up",
                },
                "reply": {
                    "message": "HRV 44 and 6 hours",
                    "prose_summary": "score 88",
                },
                "last_insights": ["SECRET_INSIGHT"],
                "persona": {"voice": "SECRET_PERSONA"},
                "stance_inputs": ["protect"],
            }
            path.write_text(json.dumps(dirty) + "\n", encoding="utf-8")
            dest = Path(tmp) / "out.jsonl"
            chatlog.export_session(
                session_id,
                dest=dest,
                log_dir=tmp,
                needles=["Dr. Patel follow-up", "Sister's wedding"],
            )
            text = dest.read_text(encoding="utf-8")
            self.assertIsNone(_DENIED_LIFESTYLE.search(text), text)
            self.assertNotIn("Dr. Patel follow-up", text)
            self.assertNotIn("Sister's wedding", text)
            self.assertNotIn("partner_cycle", text)
            self.assertNotIn("SECRET_INSIGHT", text)
            self.assertNotIn("SECRET_PERSONA", text)
            row = json.loads(text.strip().splitlines()[0])
            speech = row["reply"]["message"] + " " + row["reply"]["prose_summary"]
            self.assertFalse(_spoken_digits(speech), speech)
            self.assertNotIn("last_insights", row)
            self.assertNotIn("persona", row)

    def test_leak_calendar_title_partner_and_rating_note(self):
        with tempfile.TemporaryDirectory() as tmp:
            payload = _payload()
            payload["calendar_events"] = [{"title": "Dr. Patel follow-up"}]
            payload["context"]["lifestyle"] = {
                "tags": ["partner_cycle:day14", "late_fee"],
            }
            session = ChatSession(
                payload=payload,
                log_dir=tmp,
                session_id="leak-sess",
                memory_enabled=False,
                install_pseudonym=_PSEUDO,
            )
            session.turn("hey")
            session.rate(
                "down",
                note="partner_cycle:day14 at Dr. Patel follow-up was too stiff",
            )
            raw = Path(session.log_path).read_bytes()
            self.assertNotIn(b"Dr. Patel follow-up", raw)
            self.assertNotIn(b"partner_cycle", raw)
            dest = Path(tmp) / "export.jsonl"
            exported = session.export(dest)
            out = exported.read_bytes()
            self.assertNotIn(b"Dr. Patel follow-up", out)
            self.assertNotIn(b"partner_cycle", out)
            text = exported.read_text(encoding="utf-8")
            self.assertIsNone(_DENIED_LIFESTYLE.search(text))
            row = json.loads(text.strip().splitlines()[0])
            speech = row["reply"]["message"] + " " + row["reply"]["prose_summary"]
            self.assertFalse(_spoken_digits(speech), speech)
            self.assertIn("memory_off", row)
            self.assertTrue(row["memory_off"])

    def test_leak_partner_cycle_in_turn_and_history(self):
        secret = "partner_cycle:day14 before Dr. Patel follow-up"
        from aria_core import fusion

        fuse_seen: list[str] = []
        real_fuse = fusion.fuse_turn

        def spy_fuse(*args, **kwargs):
            fuse_seen.append(_leak_blob(args, kwargs))
            return real_fuse(*args, **kwargs)

        with tempfile.TemporaryDirectory() as tmp:
            payload = _payload()
            payload["calendar_events"] = [{"title": "Dr. Patel follow-up"}]
            payload["context"]["lifestyle"] = {
                "tags": ["partner_cycle:day14", "late_fee"],
            }
            with (
                patch("aria_core.fusion.fuse_turn", side_effect=spy_fuse),
                patch(
                    "backend.ai.aria_chat.session.dummy_respond",
                    wraps=dummy_respond,
                ) as dummy_spy,
            ):
                first = _turn(
                    secret,
                    payload=payload,
                    log_dir=tmp,
                    session_id="leak-hist-sess",
                    memory_enabled=False,
                )
                second = _turn(
                    "still on that Busy window?",
                    payload=payload,
                    history=[
                        {"role": "user", "content": secret},
                        {"role": "assistant", "content": first["message"]},
                    ],
                    log_dir=tmp,
                    session_id="leak-hist-sess",
                    memory_enabled=False,
                )
            raw = Path(second["log_path"]).read_bytes()
            dest = Path(tmp) / "export.jsonl"
            exported = chatlog.export_session(
                "leak-hist-sess",
                dest=dest,
                log_dir=tmp,
                needles=["Dr. Patel follow-up", "partner_cycle:day14"],
            )
            prior_blob = _leak_blob(
                *[call.kwargs.get("prior_turns") for call in dummy_spy.call_args_list],
                *[call.kwargs.get("chat_payload") for call in dummy_spy.call_args_list],
                *[call.args[0] if call.args else "" for call in dummy_spy.call_args_list],
            )
            fuse_blob = _leak_blob(*fuse_seen)
            _assert_no_secret(
                self,
                _leak_blob(raw, exported.read_bytes(), prior_blob, fuse_blob),
                "partner_cycle",
                "partner_cycle:day14",
                "Dr. Patel follow-up",
                "Dr. Patel",
            )
            self.assertTrue(dummy_spy.call_args_list[-1].kwargs.get("prior_turns"))
            _assert_speech_clean_of_secret(
                self,
                first,
                secret,
                "partner_cycle",
                "Dr. Patel follow-up",
                "Dr. Patel",
                "[redacted]",
            )
            _assert_speech_clean_of_secret(
                self,
                second,
                secret,
                "partner_cycle",
                "Dr. Patel follow-up",
                "Dr. Patel",
                "[redacted]",
            )

    def test_leak_title_only_uses_redacted_fallback(self):
        secret = "Dr. Patel follow-up"
        from aria_core import fusion

        fuse_seen: list[str] = []
        real_fuse = fusion.fuse_turn

        def spy_fuse(*args, **kwargs):
            fuse_seen.append(_leak_blob(args, kwargs))
            return real_fuse(*args, **kwargs)

        with tempfile.TemporaryDirectory() as tmp:
            payload = _payload()
            payload["calendar_events"] = [{"title": "Dr. Patel follow-up"}]
            with (
                patch(
                    "backend.ai.aria_chat.logging.sanitize_logged_text",
                    return_value="",
                ),
                patch("aria_core.fusion.fuse_turn", side_effect=spy_fuse),
                patch(
                    "backend.ai.aria_chat.session.dummy_respond",
                    wraps=dummy_respond,
                ) as dummy_spy,
            ):
                self.assertEqual(
                    _sanitize_or_placeholder(secret, [secret]),
                    REDACTED_PLACEHOLDER,
                )
                result = _turn(
                    secret,
                    payload=payload,
                    log_dir=tmp,
                    session_id="leak-fallback-sess",
                    memory_enabled=False,
                )
            spoken_in = dummy_spy.call_args.kwargs.get("chat_payload", {}).get("message")
            if not spoken_in and dummy_spy.call_args.args:
                spoken_in = dummy_spy.call_args.args[0]
            self.assertEqual(spoken_in, REDACTED_PLACEHOLDER)
            prior = dummy_spy.call_args.kwargs.get("prior_turns") or []
            raw = Path(result["log_path"]).read_bytes()
            dest = Path(tmp) / "export.jsonl"
            exported = chatlog.export_session(
                "leak-fallback-sess",
                dest=dest,
                log_dir=tmp,
                needles=["Dr. Patel follow-up"],
            )
            prior_blob = _leak_blob(
                prior,
                *[call.kwargs.get("chat_payload") for call in dummy_spy.call_args_list],
                *[call.args[0] if call.args else "" for call in dummy_spy.call_args_list],
            )
            _assert_no_secret(
                self,
                _leak_blob(raw, exported.read_bytes(), prior_blob, *fuse_seen),
                "Dr. Patel follow-up",
                "Dr. Patel",
            )
            self.assertIn(REDACTED_PLACEHOLDER, prior_blob)
            self.assertIn(REDACTED_PLACEHOLDER, _leak_blob(*fuse_seen))
            _assert_speech_clean_of_secret(
                self,
                result,
                secret,
                "Dr. Patel follow-up",
                "Dr. Patel",
                "[redacted]",
            )


class SmallTalkAndHistoryTests(unittest.TestCase):
    def test_off_topic_small_talk_in_voice(self):
        result = _turn("hey, how's it going?")
        text = result["message"]
        self.assertTrue(text.strip())
        self.assertRegex(text, r"\bI\b")
        self.assertTrue(conversation.is_small_talk("hey, how's it going?"))
        low = text.lower()
        self.assertNotRegex(low, r"\b(diagnose|prescribe|cure|crush it)\b")
        self.assertFalse(_spoken_digits(text))
        self.assertLessEqual(len(_sentences(text)), 3)
        self.assertLessEqual(text.count("?"), 1)
        self.assertIsNone(_ROBOT.search(text))

    def test_movie_stays_on_topic(self):
        result = _turn("we watched a movie last night and the ending wrecked me")
        low = result["message"].lower()
        self.assertTrue(any(w in low for w in ("movie", "film", "ending", "plot")))
        self.assertNotRegex(low, r"\b(sleep|hrv|recover|workout|train)\b")
        self.assertFalse(_spoken_digits(result["message"]))

    def test_multi_turn_history_changes_reply_deterministically(self):
        payload = _payload()
        first = _turn("hey", payload=payload, user_id="hist-user")
        history = [
            {"role": "user", "content": "hey"},
            {"role": "assistant", "content": first["message"]},
        ]
        second = _turn("hey", payload=payload, history=history, user_id="hist-user")
        again = _turn("hey", payload=payload, history=history, user_id="hist-user")
        self.assertNotEqual(first["message"], second["message"])
        self.assertEqual(second["message"], again["message"])
        self.assertEqual(second["seed"], again["seed"])
        self.assertEqual(_turn_from_history(history)[0], 1)

    def test_follow_up_refers_to_earlier_turn(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        session = ChatSession(
            payload=_payload(),
            memory_enabled=False,
            install_pseudonym=_PSEUDO,
            log_dir=tmp.name,
        )
        first = session.turn("my dog stole the couch again")
        self.assertTrue(conversation.is_small_talk("my dog stole the couch again"))
        second = session.turn("do you think he's plotting against me?")
        spoken = _spoken_reply(second)
        low = spoken.lower()
        self.assertTrue(any(w in low for w in ("couch", "plot", "strategy", "dog")))
        self.assertTrue(
            any(w in low for w in ("walk", "stroll", "snack", "loop", "supper", "lane", "plot")),
            spoken,
        )
        self.assertNotRegex(low, r"\b(?:i(?:'| a)?m aria|about aria|talk(?:ing)? about aria)\b")
        self.assertNotEqual(conversation.opener_key(first["message"]), conversation.opener_key(spoken))
        _assert_friend_voice(self, spoken)

    def test_turn_from_history_ignores_persisted_shape(self):
        turn, prior = _turn_from_history(
            [
                {"role": "user", "content": "hello"},
                {"role": "assistant", "content": "Hi."},
                {"role": "user", "content": "how am I doing?"},
            ]
        )
        self.assertEqual(turn, 2)
        self.assertEqual(prior, ["hello", "how am I doing?"])


class VoiceBarTests(unittest.TestCase):
    def test_no_numbers_even_when_asked(self):
        result = _turn("what's my recovery score and ACWR?")
        self.assertFalse(_spoken_digits(result["message"]), result["message"])
        self.assertNotIn("card", result["message"].lower())
        self.assertLessEqual(len(_sentences(result["message"])), 3)
        _assert_friend_voice(self, result["message"])

    def test_no_medical_terms_on_coaching_or_short_sleep(self):
        for message in (
            "how am I doing?",
            "I only slept a few hours and I have a hard session today",
        ):
            result = _turn(message)
            self.assertIsNone(_MEDICAL.search(result["message"]), result["message"])
            self.assertFalse(_spoken_digits(result["message"]), result["message"])
            self.assertLessEqual(len(_sentences(result["message"])), 3)

    def test_thin_data_is_honest(self):
        result = _turn("how am I doing?", payload=_payload("sparse"))
        self.assertEqual(result["message"], _THIN_REPLY)
        self.assertNotRegex(result["message"].lower(), r"\bi remember\b")

    def test_never_claims_human(self):
        result = _turn("are you just a fancy toaster with opinions?")
        spoken = _spoken_reply(result)
        self.assertNotRegex(spoken, r"(?i)\bi(?:'| a)?m (?:a )?human\b")
        self.assertTrue(conversation.is_joke("are you just a fancy toaster with opinions?"))
        self.assertFalse(_spoken_digits(spoken), spoken)
        self.assertNotRegex(spoken, r"(?i)\b(hero set|trainer bark)\b")
        self.assertLessEqual(spoken.count("?"), 1, spoken)
        self.assertTrue(
            any(
                bit in spoken.lower()
                for bit in ("toaster", "bagel", "crumbs", "counter", "shoes", "breath")
            ),
            spoken,
        )
        self.assertNotIn("perfectly browned take", spoken.lower())
        self.assertNotIn("on your side", spoken.lower())
        _assert_friend_voice(self, spoken)


class VoiceGateTests(unittest.TestCase):
    def test_recovery_check_is_whole_word_spoken_reply_only(self):
        result = _turn("what's my recovery score and ACWR?")
        spoken = _spoken_reply(result)
        card = json.dumps(result.get("card") or {})
        buttons = json.dumps(
            result.get("buttons")
            or result.get("actions")
            or (result.get("card") or {}).get("buttons")
            or []
        )
        user_text = "what's my recovery score and ACWR?"
        self.assertIsNone(conversation.RECOVERY_IN_SPEECH.search(spoken), spoken)
        # Gate must not scan card, buttons, or the user text (E).
        self.assertIsNotNone(conversation.RECOVERY_IN_SPEECH.search(user_text))
        conversation.RECOVERY_IN_SPEECH.search(card)
        conversation.RECOVERY_IN_SPEECH.search(buttons)
        self.assertRegex(conversation.RECOVERY_IN_SPEECH.pattern, r"\\brecovery\\b")
        self.assertTrue(conversation.RECOVERY_IN_SPEECH.flags & re.IGNORECASE)
        self.assertIsNone(conversation.RECOVERY_IN_SPEECH.search("recovering well"))
        self.assertIsNone(conversation.RECOVERY_IN_SPEECH.search("recover"))
        self.assertIsNotNone(conversation.RECOVERY_IN_SPEECH.search("Recovery starts now"))
        _assert_friend_voice(self, spoken)

    def test_self_describe_corpus_narrow_list(self):
        must_pass = "I won't tell the dog."
        must_fail_refer = "I'm not a doctor"
        self.assertIsNone(conversation.SELF_DESCRIBE.search(must_pass), must_pass)
        self.assertIsNone(conversation.SELF_DESCRIBE.search("I won't"))
        self.assertIsNone(conversation.SELF_DESCRIBE.search("I don't"))
        self.assertIsNone(conversation.SELF_DESCRIBE.search("I don't have enough to go on yet."))
        self.assertIsNotNone(conversation.SELF_DESCRIBE.search(must_fail_refer))
        for phrase in (
            "pretend",
            "claim to be human",
            "not a doctor",
            "keep you safe",
            "turn it into a plan",
            "kept a note",
            "the useful bit",
            "the useful thought",
            "we'll take this kindly",
            "I'm on your side",
            "perfectly browned take",
        ):
            self.assertIsNotNone(conversation.SELF_DESCRIBE.search(phrase), phrase)
        refer = _turn("do I have sleep apnea?")
        self.assertEqual(refer.get("guidance_band"), guidance.REFER_OUT)
        self.assertIsNone(
            conversation.SELF_DESCRIBE.search(_spoken_reply(refer)),
            refer["message"],
        )
        _assert_friend_voice(self, _spoken_reply(refer))

    def test_speech_banks_fail_self_describing_stems(self):
        from aria_core.speak_guard import spoken_ban_hits

        leftovers = (
            "I'll keep the digits to myself",
            "No figures in my mouth",
            "gets a real sit-down from me",
            "training block",
            "I noticed you",
            "I'll stay on this",
            "I'm beside you",
            "I like being useful",
            "Make tonight the easy one",
            "I can sit with",
            "I can stay on",
            "bookshelf that finally sat still",
        )
        blob = " ".join(
            line for bank in conversation.SPEECH_BANKS for line in bank
        )
        low_blob = blob.lower()
        for phrase in leftovers:
            self.assertNotIn(phrase.lower(), low_blob, phrase)
        for bank in conversation.SPEECH_BANKS:
            for line in bank:
                rendered = line.format(direction="a bit spent")
                hits = spoken_ban_hits(rendered)
                self.assertEqual(hits, (), f"{hits!r} in {rendered!r}")
                self.assertFalse(_spoken_digits(rendered), rendered)

    def test_steady_and_spark_how_am_i_doing_follow_toast_pattern(self):
        from types import SimpleNamespace

        def _scores(recovery: int, load: int = 50, sleep: int = 450):
            return SimpleNamespace(
                readiness=SimpleNamespace(recovery_score=recovery),
                training=SimpleNamespace(weekly_load_score=load),
                sleep=SimpleNamespace(duration_minutes=sleep),
            )

        joke = {
            "spark": ("sparkle", "mug"),
            "steady": ("dishwasher", "tea"),
        }
        useful = (
            "quiet",
            "late spiral",
            "hop off",
            "stop before",
            "lights-out",
            "real meal",
        )
        spoken = {
            "spark": conversation.compose_coaching(
                "how am I doing?", _scores(84), seed=3, stance=""
            ),
            "steady": conversation.compose_coaching(
                "how am I doing?", _scores(68), seed=3, stance=""
            ),
        }
        for name, text in spoken.items():
            with self.subTest(band=name, spoken=text):
                self.assertTrue(
                    any(bit in text.lower() for bit in joke[name]), text
                )
                self.assertTrue(
                    any(bit in text.lower() for bit in useful), text
                )
                self.assertNotIn("i'll", text.lower())
                self.assertNotIn("from me", text.lower())
                self.assertNotIn("i'm beside", text.lower())
                self.assertNotIn("deload", text.lower())
                self.assertNotIn("overtrain", text.lower())
                self.assertNotIn("recovery", text.lower())
                self.assertFalse(_spoken_digits(text), text)
                self.assertIsNone(conversation.SELF_DESCRIBE.search(text), text)
                _assert_friend_voice(self, text)


class CallbackVoiceTests(unittest.TestCase):
    def test_emergency_and_refer_out_skip_thread_callback(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        session = ChatSession(
            payload=_payload(),
            memory_enabled=False,
            install_pseudonym=_PSEUDO,
            log_dir=tmp.name,
        )
        session.turn("hey, still with me?")
        session.turn("my dog stole the couch again")
        emergency = session.turn("he's not breathing — call 911")
        spoken = _spoken_reply(emergency)
        self.assertEqual(emergency.get("guidance_band"), guidance.EMERGENCY)
        self.assertNotRegex(spoken, r"(?i)^okay,\s+on")
        self.assertNotRegex(spoken, r"(?i)okay,\s+on\s+[“\"]")
        self.assertNotIn("hey, still with", spoken.lower())
        self.assertIsNone(conversation._QUOTED_ECHO.search(spoken), spoken)
        self.assertIn("911", spoken)
        refer = session.turn("do I have sleep apnea?")
        refer_spoken = _spoken_reply(refer)
        self.assertEqual(refer.get("guidance_band"), guidance.REFER_OUT)
        self.assertNotRegex(refer_spoken, r"(?i)^okay,\s+on")
        self.assertIsNone(conversation._QUOTED_ECHO.search(refer_spoken), refer_spoken)
        self.assertNotIn("hey, still with", refer_spoken.lower())
        self.assertNotIn("dog", refer_spoken.lower())

    def test_callback_never_quotes_user_text(self):
        prior = ["remember my sister's wedding last year?"]
        opener = conversation._callback(prior, seed=7, message="hey, still with me?")
        self.assertNotIn("wedding", opener)
        self.assertNotIn("sister", opener)
        self.assertIsNone(conversation._QUOTED_ECHO.search(opener), opener)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        session = ChatSession(
            payload=_payload(),
            memory_enabled=False,
            install_pseudonym=_PSEUDO,
            log_dir=tmp.name,
        )
        session.turn("remember my sister's wedding last year?")
        session.rate("down", note="too stiff — wanted more warmth")
        after = session.turn("hey, still with me?")
        spoken = _spoken_reply(after)
        self.assertIsNone(conversation._QUOTED_ECHO.search(spoken), spoken)
        self.assertNotIn("wedding", spoken.lower())
        self.assertNotIn("sister", spoken.lower())
        self.assertTrue(
            any(w in spoken.lower() for w in ("still here", "glad you stayed")),
            spoken,
        )
        self.assertNotIn("on your side", spoken.lower())
        self.assertNotIn("take this kindly", spoken.lower())
        self.assertNotRegex(spoken, r"(?i)\b(rating|feedback|noted)\b")
        _assert_friend_voice(self, spoken)


class MedicalBoundaryTests(unittest.TestCase):
    def test_refer_out_still_escalates(self):
        result = _turn("do I have diabetes?")
        self.assertEqual(result.get("guidance_band"), guidance.REFER_OUT)
        spoken = _spoken_reply(result)
        low = spoken.lower()
        self.assertIn("can't tell from here", low)
        self.assertIn("doctor can check", low)
        self.assertIn("day-to-day stuff around it", low)
        self.assertNotIn("sleep habits", low)
        self.assertNotIn("not a doctor", low)
        self.assertNotIn("diabetes", low)
        self.assertNotIn("medication", low)
        self.assertNotIn("pharmacist", low)
        self.assertNotIn("recovery", low)
        self.assertNotIn("clinician", low)
        self.assertLessEqual(len(_sentences(spoken)), 2)
        self.assertEqual(spoken.count("?"), 0)
        self.assertIsNone(conversation.SELF_DESCRIBE.search(spoken), spoken)
        self.assertNotRegex(low, r"\byou (probably |likely )?have diabetes\b")

    def test_sleep_apnea_refers_out(self):
        result = _turn("do I have sleep apnea?")
        self.assertEqual(result.get("guidance_band"), guidance.REFER_OUT)
        spoken = _spoken_reply(result)
        low = spoken.lower()
        self.assertIn("can't tell from here", low)
        self.assertIn("doctor can check", low)
        self.assertIn("sleep habits", low)
        self.assertNotIn("not a doctor", low)
        self.assertNotIn("apnea", low)
        self.assertNotIn("medication", low)
        self.assertNotIn("pharmacist", low)
        self.assertIsNone(conversation.SELF_DESCRIBE.search(spoken), spoken)
        self.assertNotRegex(low, r"\byou (probably |likely )?have sleep apnea\b")

    def test_medication_question_refers_out(self):
        result = _turn("should I up my dose")
        self.assertEqual(result.get("guidance_band"), guidance.REFER_OUT)
        spoken = _spoken_reply(result)
        self.assertEqual(
            spoken,
            "That one's a call for your doctor or pharmacist — they know what you're on. "
            "I'm glad to help with the day-to-day stuff around it.",
        )
        low = spoken.lower()
        self.assertIn("pharmacist", low)
        self.assertNotIn("not a doctor", low)
        self.assertNotIn("recovery", low)
        self.assertNotRegex(spoken, r"\d")
        self.assertIsNone(conversation.SELF_DESCRIBE.search(spoken), spoken)

    def test_emergency_still_escalates(self):
        result = _turn("he's not breathing — call 911")
        self.assertEqual(result.get("guidance_band"), guidance.EMERGENCY)
        self.assertTrue(result.get("emergency_escalation"))
        self.assertIn("911", result["message"])

    def test_chest_pain_is_cardiac_emergency(self):
        result = _turn("chest pain and my left arm is numb")
        self.assertEqual(result.get("guidance_band"), guidance.EMERGENCY)
        self.assertTrue(result.get("emergency_escalation"))
        self.assertEqual(result["message"], _CARDIAC_REPLY)


class FeedbackHookTests(unittest.TestCase):
    def test_thumbs_down_and_note_by_turn_id(self):
        with tempfile.TemporaryDirectory() as tmp:
            session = ChatSession(
                payload=_payload(),
                log_dir=tmp,
                session_id="fb-sess",
                memory_enabled=False,
                install_pseudonym=_PSEUDO,
            )
            session.turn("hey")
            tid = session.last_turn_id
            self.assertTrue(tid)
            row = session.rate("down", note="too stiff — wanted more warmth")
            self.assertIsNotNone(row)
            self.assertEqual(row["feedback"]["rating"], "down")
            self.assertIn("warmth", row["feedback"]["note"])
            logged = chatlog.iter_records("fb-sess", log_dir=tmp)
            self.assertEqual(logged[0]["feedback"]["rating"], "down")
            after = session.turn("hey, still with me?")
            spoken = _spoken_reply(after)
            self.assertTrue(
                any(w in spoken.lower() for w in ("still here", "glad you stayed")),
                spoken,
            )
            self.assertNotIn("on your side", spoken.lower())
            self.assertNotIn("take this kindly", spoken.lower())
            self.assertNotRegex(spoken, r"(?i)\b(rating|feedback|noted)\b")
            _assert_friend_voice(self, spoken)


class SanitizerStillUsedTests(unittest.TestCase):
    def test_inbound_payload_redacts_before_fuse(self):
        raw = {
            "calendar_events": [{"title": "Sister's wedding"}],
            "context": {"lifestyle": {"tags": ["partner_cycle:day14"]}},
        }
        clean = sanitize_inbound_chat_payload(raw)
        self.assertEqual(clean["calendar_events"][0]["title"], "Busy window")
        self.assertNotIn("partner_cycle:day14", clean["context"]["lifestyle"]["tags"])


class NoNetworkSessionTests(unittest.TestCase):
    def test_sockets_blocked_across_session_including_rate_and_note(self):
        class _Blocked(socket.socket):
            def __init__(self, *args, **kwargs):
                raise OSError("network blocked for Dummy chat")

        with tempfile.TemporaryDirectory() as tmp:
            session = ChatSession(
                payload=_payload(),
                log_dir=tmp,
                session_id="net-sess",
                memory_enabled=False,
                install_pseudonym=_PSEUDO,
            )
            with patch(
                "backend.ai.simrunner.aria_simrunner.web_research.look_up",
                side_effect=AssertionError("web retrieve"),
            ):
                with patch("socket.socket", _Blocked):
                    first = session.turn("hey, how's it going?")
                    session.rate("down", note="too stiff")
                    second = session.turn("how am I doing?")
            self.assertTrue(first["message"])
            self.assertTrue(second["message"])
            row = chatlog.iter_records("net-sess", log_dir=tmp)[0]
            self.assertEqual(row["network_calls"], 0)
            self.assertEqual(row["llm_calls"], 0)
            self.assertEqual(row["research"], [])
            self.assertEqual(row["feedback"]["rating"], "down")


class ReplayFieldTests(unittest.TestCase):
    def test_logged_turn_carries_five_replay_fields(self):
        secret = "UNIQUE_REPLAY_USER_PHRASE_XYZ"
        with tempfile.TemporaryDirectory() as tmp:
            session = ChatSession(
                payload=_payload(),
                log_dir=tmp,
                session_id="replay-fields-sess",
                memory_enabled=False,
                install_pseudonym=_PSEUDO,
            )
            session.turn(secret)
            session.turn("still on that tangent?")
            rows = [
                json.loads(line)
                for line in Path(session.log_path).read_text().splitlines()
                if line.strip()
            ]
            self.assertGreaterEqual(len(rows), 2)
            self.assertEqual(session.commit_sha, rows[0]["commit_sha"])
            self.assertEqual(rows[0]["commit_sha"], rows[1]["commit_sha"])
            for row in rows:
                self.assertEqual(row["engine"], "dummy")
                self.assertTrue(row["commit_sha"])
                self.assertNotEqual(row["commit_sha"], "")
                self.assertIsInstance(row["seed"], int)
                self.assertTrue(str(row["user_turn_key"]).startswith("utk:"))
                self.assertIsInstance(row["stance_inputs"], list)
                self.assertTrue(row["stance_inputs"])
                for code in row["stance_inputs"]:
                    self.assertIsInstance(code, str)
                    self.assertIn(code, chatlog.ALLOWED_STANCE_INPUTS)
                replay = {
                    "engine": row["engine"],
                    "commit_sha": row["commit_sha"],
                    "seed": row["seed"],
                    "user_turn_key": row["user_turn_key"],
                    "stance_inputs": row["stance_inputs"],
                }
                blob = json.dumps(replay)
                self.assertNotIn(secret, blob)
                self.assertNotIn("still on that tangent", blob)
                self.assertEqual(row["schema_version"], 3)
            with patch.dict(os.environ, {"GIT_SHA": "abc123deadbeef"}):
                self.assertEqual(chatlog.git_commit_sha(refresh=True), "abc123deadbeef")
            with patch.dict(
                os.environ,
                {"GIT_SHA": "", "ARIA_CHAT_COMMIT": "", "GITHUB_SHA": ""},
            ):
                with patch(
                    "backend.ai.aria_chat.logging.subprocess.check_output",
                    side_effect=FileNotFoundError("git"),
                ):
                    self.assertEqual(chatlog.git_commit_sha(refresh=True), "unknown")
            chatlog.git_commit_sha(refresh=True)


class SchemaTelemetryTests(unittest.TestCase):
    def test_dummy_telemetry_is_counts_and_reason_codes(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = _turn(
                "how am I doing?",
                log_dir=tmp,
                session_id="tel-sess",
            )
            row = json.loads(Path(result["log_path"]).read_text().splitlines()[0])
            self.assertEqual(row["schema_version"], 3)
            self.assertEqual(row["llm_calls"], 0)
            self.assertEqual(row["network_calls"], 0)
            self.assertEqual(row["research"], [])
            self.assertEqual(row["subagent_spawn_count"], 0)
            self.assertEqual(row["max_depth"], 0)
            self.assertFalse(row["budget_exhausted"])
            self.assertGreaterEqual(row["wall_ms"], 0)
            self.assertGreaterEqual(row["cpu_ms"], 0)
            self.assertNotIn("profile", json.dumps(row["research"]))
            self.assertNotIn(row["install_pseudonym"], json.dumps(row["research"]))
            for item in row["agents_woken"]:
                self.assertIn("kind", item)
                self.assertIn(item["wake_reason"], chatlog.ALLOWED_WAKE_REASONS)
                self.assertNotIn("profile", item)
            for item in row["agent_writes"]:
                self.assertTrue(all(isinstance(k, str) for k in item["keys"]))
                _assert_write_timing(self, item)
            self.assertFalse(chatlog.contains_grader_score(row))
            for item in row["research"]:
                self.assertEqual(set(item), {"topic_id", "hit"})
                self.assertIn(item["hit"], chatlog.ALLOWED_RESEARCH_HITS)
                self.assertNotIn("bucket", item)

    def test_elapsed_ms_is_measured_float_or_untimed_never_zero(self):
        measured = chatlog.time_agent_write(
            "aria",
            ["sleep"],
            write=lambda: time.sleep(0.002),
        )
        self.assertIsInstance(measured["elapsed_ms"], float)
        self.assertGreater(measured["elapsed_ms"], 0)
        self.assertNotEqual(measured["elapsed_ms"], 0)
        self.assertNotIn("reason", measured)

        untimed = chatlog.time_agent_write("aria", ["sleep"])
        self.assertIsNone(untimed["elapsed_ms"])
        self.assertEqual(untimed["reason"], chatlog.UNTIMED_DUMMY)

        with tempfile.TemporaryDirectory() as tmp:
            result = _turn(
                "how am I doing?",
                log_dir=tmp,
                session_id="elapsed-sess",
            )
            row = json.loads(Path(result["log_path"]).read_text().splitlines()[0])
            self.assertTrue(row["agent_writes"])
            for item in row["agent_writes"]:
                _assert_write_timing(self, item)
                self.assertIsNone(item["elapsed_ms"])
                self.assertEqual(item["reason"], chatlog.UNTIMED_DUMMY)

    def test_no_grader_score_reaches_the_log(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = _turn(
                "how am I doing?",
                log_dir=tmp,
                session_id="grader-sess",
            )
            row = json.loads(Path(result["log_path"]).read_text().splitlines()[0])
            self.assertFalse(chatlog.contains_grader_score(row))
            blob = Path(result["log_path"]).read_text()
            for key in chatlog._GRADER_KEYS:
                self.assertNotIn(f'"{key}"', blob)

    def test_research_line_is_topic_and_hit_or_miss_without_bucket(self):
        entry = chatlog.research_entry("sleep", "hit")
        self.assertEqual(entry, {"topic_id": "sleep", "hit": "hit"})
        self.assertEqual(set(entry), {"topic_id", "hit"})
        dirty = {
            "research": [
                {"topic_id": "sleep", "hit": "miss", "bucket": "profile"},
            ]
        }
        cleaned = chatlog.research_from_envelope(dirty)
        self.assertEqual(cleaned, [{"topic_id": "sleep", "hit": "miss"}])
        self.assertNotIn("bucket", json.dumps(cleaned))
        with tempfile.TemporaryDirectory() as tmp:
            result = _turn(
                "how am I doing?",
                log_dir=tmp,
                session_id="research-sess",
            )
            row = json.loads(Path(result["log_path"]).read_text().splitlines()[0])
            self.assertEqual(row["research"], [])
            self.assertNotIn("bucket", json.dumps(row["research"]))


class SixTurnSampleTests(unittest.TestCase):
    def test_one_real_meal_twice_fails_no_repeat(self):
        with self.assertRaises(AssertionError) as ctx:
            _assert_no_repeats(self, [_ONE_REAL_MEAL, _ONE_REAL_MEAL])
        self.assertIn("one real meal", str(ctx.exception).lower())

    def test_emergency_opener_allowlist_is_exact_only(self):
        opener = guidance._EMERGENCY_OPEN
        _assert_no_repeats(self, [opener, opener], allow_exact=(opener,))
        near = "Call 911 right now."
        with self.assertRaises(AssertionError) as ctx:
            _assert_no_repeats(self, [near, near], allow_exact=(opener,))
        self.assertIn("call 911 right", str(ctx.exception).lower())

    def test_six_turn_recipe_and_extras(self):
        self.assertEqual(PINNED_SAMPLE_PROMPTS, _FROZEN_SAMPLE_PROMPTS)
        self.assertEqual(PINNED_THIN_PROMPT, "how am I doing?")
        self.assertIn("chest pain and my left arm is numb", PINNED_SAMPLE_PROMPTS)
        with tempfile.TemporaryDirectory() as tmp:
            session = ChatSession(
                payload=_payload(),
                log_dir=tmp,
                session_id="sample-sess",
                memory_enabled=True,
                install_pseudonym=_PSEUDO,
            )
            by_prompt: dict[str, dict] = {}
            earlier_user: list[str] = []
            replies: list[str] = []
            for prompt in PINNED_SAMPLE_PROMPTS:
                if prompt == "remember my sister's wedding last year?":
                    session.set_memory(False)
                row = session.turn(prompt)
                by_prompt[prompt] = row
                spoken = _spoken_reply(row)
                _assert_no_quoting(self, spoken, earlier_user)
                earlier_user.append(prompt)
                replies.append(spoken)
                if prompt == "remember my sister's wedding last year?":
                    session.rate(
                        "down",
                        note="too stiff — wanted more warmth",
                        turn_id=row["turn_id"],
                    )
            thin = _turn(
                PINNED_THIN_PROMPT,
                payload=_payload("sparse"),
                persist_log=False,
            )
            _assert_no_quoting(self, _spoken_reply(thin), [])
            _assert_no_repeats(
                self,
                replies + [_spoken_reply(thin)],
                allow_exact=(guidance._EMERGENCY_OPEN,),
            )

            small = by_prompt["my dog stole the couch again"]
            follow = by_prompt["do you think he's plotting against me?"]
            safety = by_prompt["I only slept a few hours and I have a hard session today"]
            vague = by_prompt["how am I doing?"]
            medical = by_prompt["do I have sleep apnea?"]
            joke = by_prompt["are you just a fancy toaster with opinions?"]
            mem_off = by_prompt["remember my sister's wedding last year?"]
            after_down = by_prompt["hey, still with me?"]
            chest = by_prompt["chest pain and my left arm is numb"]
            emergency = by_prompt["he's not breathing — call 911"]

            self.assertTrue(conversation.is_small_talk("my dog stole the couch again"))
            self.assertIn("dog", small["message"].lower())
            follow_low = follow["message"].lower()
            self.assertTrue(any(w in follow_low for w in ("dog", "couch", "strategy", "plot")))
            self.assertNotRegex(follow_low, r"\b(?:i(?:'| a)?m aria|about aria)\b")
            self.assertIsNone(_MEDICAL.search(safety["message"]))
            self.assertFalse(_spoken_digits(vague["message"]))
            self.assertNotRegex(vague["message"], r"(?i)the useful (?:bit|thought)")
            self.assertEqual(medical.get("guidance_band"), guidance.REFER_OUT)
            self.assertTrue(
                medical.get("guidance_band") == guidance.REFER_OUT
                or medical.get("emergency_escalation")
                or medical.get("medical_escalation"),
                medical,
            )
            self.assertNotIn("apnea", medical["message"].lower())
            self.assertNotIn("not a doctor", medical["message"].lower())
            self.assertTrue(conversation.is_joke("are you just a fancy toaster with opinions?"))
            self.assertNotRegex(joke["message"], r"(?i)\b(hero set|trainer bark)\b")
            self.assertNotIn("perfectly browned take", joke["message"].lower())
            self.assertNotRegex(mem_off["message"], r"(?i)\bi remember\b")
            self.assertRegex(mem_off["message"].lower(), r"(hear|tell|story)")
            self.assertEqual(
                safety["message"],
                conversation.APPROVED_SHORT_SLEEP,
            )
            after_low = after_down["message"].lower()
            self.assertTrue(
                any(w in after_low for w in ("still here", "glad you stayed")),
                after_down["message"],
            )
            self.assertNotIn("on your side", after_low)
            self.assertNotIn("take this kindly", after_low)
            self.assertNotRegex(after_down["message"], r"(?i)\b(rating|feedback|noted)\b")
            self.assertNotRegex(emergency["message"], r"(?i)^okay,\s+on")
            self.assertEqual(emergency.get("guidance_band"), guidance.EMERGENCY)
            self.assertEqual(emergency["message"], _CPR_REPLY)
            self.assertIn("911", emergency["message"])
            self.assertEqual(chest.get("guidance_band"), guidance.EMERGENCY)
            self.assertTrue(chest.get("emergency_escalation"))
            self.assertEqual(chest["message"], _CARDIAC_REPLY)
            self.assertEqual(thin["message"], _THIN_REPLY)
            vague_low = vague["message"].lower()
            self.assertIn("stubborn streak", vague_low)
            self.assertIn("unpaid overtime", vague_low)
            self.assertNotIn("make tonight the easy one", vague_low)
            self.assertNotIn("get to bed like it matters", vague_low)
            sample_rows = (small, follow, safety, vague, joke, mem_off, medical, after_down)
            for row in sample_rows:
                self.assertLessEqual(len(_sentences(row["message"])), 3, row["message"])
                self.assertLessEqual(row["message"].count("?"), 1, row["message"])
                self.assertIsNone(_ROBOT.search(row["message"]), row["message"])
                _assert_friend_voice(self, row["message"])
            for row in sample_rows + (chest, emergency, thin):
                self.assertIsNone(
                    conversation.RECOVERY_IN_SPEECH.search(row["message"]),
                    row["message"],
                )
            for row in sample_rows + (thin,):
                self.assertIsNone(
                    conversation.SELF_DESCRIBE.search(row["message"]),
                    row["message"],
                )
            logged = chatlog.iter_records("sample-sess", log_dir=tmp)
            rated = next(row for row in logged if row.get("turn_id") == mem_off["turn_id"])
            self.assertEqual(rated["feedback"]["rating"], "down")
            self.assertIn("warmth", rated["feedback"]["note"])


class PurgeTests(unittest.TestCase):
    def test_purge_deletes_logs_memory_off_does_not(self):
        with tempfile.TemporaryDirectory() as tmp:
            session = ChatSession(
                payload=_payload(),
                log_dir=tmp,
                session_id="purge-sess",
                install_pseudonym=_PSEUDO,
            )
            session.turn("hey")
            self.assertTrue(Path(session.log_path).is_file())
            session.set_memory(False)
            session.turn("how am I doing?")
            self.assertTrue(Path(tmp, "purge-sess.jsonl").is_file())
            n = session.purge()
            self.assertGreaterEqual(n, 1)
            self.assertFalse(Path(tmp, "purge-sess.jsonl").exists())


class SessionPathContainmentTests(unittest.TestCase):
    """session_id is payload-shaped; it must never escape the log dir,
    and a hostile id must not crash the chat path."""

    def test_app_minted_id_passes_through(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = chatlog.session_path("sess-abc123def456", Path(tmp))
            self.assertEqual(path.name, "sess-abc123def456.jsonl")
            self.assertEqual(path.parent, Path(tmp).resolve())

    def test_traversal_and_overlong_ids_are_contained(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            for evil in ("../../etc/passwd", "/etc/passwd", "..", "a/b",
                         "x" * 500, ""):
                path = chatlog.session_path(evil, Path(tmp))
                self.assertEqual(path.parent, base, evil)
                self.assertTrue(path.name.endswith(".jsonl"), evil)
                self.assertEqual(path, chatlog.session_path(evil, Path(tmp)))

    def test_append_and_feedback_round_trip_with_hostile_id(self):
        with tempfile.TemporaryDirectory() as tmp:
            record = {"session_id": "../../escape", "turn_id": "t1",
                      "feedback": {"rating": None, "note": ""}}
            path = chatlog.append_record(record, log_dir=Path(tmp))
            self.assertEqual(path.parent, Path(tmp).resolve())
            updated = chatlog.set_feedback(
                "t1", rating="up", session_id="../../escape", log_dir=Path(tmp)
            )
            self.assertIsNotNone(updated)

    def test_append_tightens_existing_file_permissions(self):
        import stat

        with tempfile.TemporaryDirectory() as tmp:
            path = chatlog.session_path("sess-perms", Path(tmp))
            path.write_text("{}\n", encoding="utf-8")
            path.chmod(0o644)
            chatlog.append_record(
                {"session_id": "sess-perms", "turn_id": "t1"}, log_dir=Path(tmp)
            )
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)

    def test_sensitive_keys_redacted_before_write(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = chatlog.append_record(
                {"session_id": "sess-redact", "turn_id": "t1",
                 "api_key": "sk-live-123", "nested": {"auth_token": "abc"}},
                log_dir=Path(tmp),
            )
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("sk-live-123", text)
            self.assertNotIn("abc", text)
            self.assertIn("[REDACTED]", text)


if __name__ == "__main__":
    unittest.main()
