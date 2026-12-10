#!/usr/bin/env python3
""""Delete local data" erases this account's ARIA chat transcript.

`AppStore.deleteLocalAccount()` calls `signOut()`, which re-keys the chat
storage to a fresh local id. It must clear the chat first, while the key
still names the account, and must not save the transcript on the way out:
that save is what let signing back in restore the whole conversation.

A unit test cannot call `deleteLocalAccount()` without signing the shared
test host out of its Keychain session, so the wiring is checked here and
`ChatHistoryEraseTests` checks that `clearChatHistory()` really erases.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "ForgeSwift" / "ForgeSwift" / "AppStore+Profile.swift"


def _function_body(src: str, signature: str) -> str:
    start = src.index(signature)
    open_brace = src.index("{", start)
    depth, i = 0, open_brace
    while True:
        if src[i] == "{":
            depth += 1
        elif src[i] == "}":
            depth -= 1
            if depth == 0:
                return src[open_brace + 1 : i]
        i += 1


class DeleteLocalDataErasesChat(unittest.TestCase):
    def setUp(self) -> None:
        self.src = PROFILE.read_text(encoding="utf-8")

    def test_delete_clears_chat_before_signing_out_without_saving(self):
        body = _function_body(self.src, "func deleteLocalAccount()")
        self.assertIn("clearChatHistory()", body)
        self.assertIn("signOut(keepingChat: false)", body)
        self.assertLess(
            body.index("clearChatHistory()"),
            body.index("signOut(keepingChat: false)"),
            "Clear while the storage key still names this account",
        )
        self.assertNotIn("persistChatSession()", body)

    def test_sign_out_saves_the_chat_only_when_keeping_it(self):
        body = _function_body(self.src, "func signOut(keepingChat: Bool = true)")
        save = body.index("persistChatSession()")
        guard = re.search(r"if\s+keepingChat\s*\{", body)
        self.assertIsNotNone(guard, "persistChatSession() must sit behind `if keepingChat`")
        self.assertLess(guard.start(), save)
        self.assertEqual(body.count("persistChatSession()"), 1)


if __name__ == "__main__":
    unittest.main()
