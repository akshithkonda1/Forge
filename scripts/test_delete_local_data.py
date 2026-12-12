#!/usr/bin/env python3
""""Delete local data" erases this account's ARIA chat, ARIA's memory, the
living profile and ARIA's companion settings.

`AppStore.deleteLocalAccount()` calls `signOut()`, which re-keys the chat
storage to a fresh local id. It must clear the chat first, while the key
still names the account, and must not save the transcript on the way out:
that save is what let signing back in restore the whole conversation.

It then erases ARIA's memory (`AriaContextStore.eraseForAccountDeletion()`). That comes
after the chat clear, because erasing resets the ARIA user id the chat key
is built from. Memory-file saves run on a serial queue so the erase can
delete the file after every save already queued.

Then it erases the living profile (`QualityOfLifeLivingStore
.eraseLivingProfile()`): what "Forget who I am" clears, plus the QoL
snapshot whose coaching line quotes the persona. Last, it puts the
companion settings back to their defaults
(`AriaCompanionPreferencesStore.erase()`).

A unit test cannot call `deleteLocalAccount()` without signing the shared
test host out of its Keychain session, so the wiring is checked here.
`ChatHistoryEraseTests` and `AriaMemoryEraseTests` check that the two
erases really erase.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "ForgeSwift" / "ForgeSwift" / "AppStore+Profile.swift"
ARIA_CONTEXT = ROOT / "ForgeSwift" / "ForgeSwift" / "Services" / "AriaContextStore.swift"
COMPANION_STORE = (
    ROOT / "ForgeSwift" / "ForgeCore" / "Sources" / "ForgeCore" / "Intelligence"
    / "AriaMemoryControls.swift"
)
LIVING_STORE = (
    ROOT / "ForgeSwift" / "ForgeCore" / "Sources" / "ForgeCore" / "Intelligence"
    / "QualityOfLifeCalculator.swift"
)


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
        self.assertIn("signOut(persistChat: false)", body)
        self.assertLess(
            body.index("clearChatHistory()"),
            body.index("signOut(persistChat: false)"),
            "Clear while the storage key still names this account",
        )
        self.assertNotIn("persistChatSession()", body)

    def test_sign_out_saves_the_chat_only_when_keeping_it(self):
        body = _function_body(self.src, "func signOut(persistChat: Bool = true)")
        save = body.index("persistChatSession()")
        guard = re.search(r"if\s+persistChat\s*\{", body)
        self.assertIsNotNone(guard, "persistChatSession() must sit behind `if persistChat`")
        self.assertLess(guard.start(), save)
        self.assertEqual(body.count("persistChatSession()"), 1)


class DeleteLocalDataErasesAriaMemory(unittest.TestCase):
    def setUp(self) -> None:
        self.profile = PROFILE.read_text(encoding="utf-8")
        self.aria = ARIA_CONTEXT.read_text(encoding="utf-8")

    def test_delete_erases_aria_memory_between_chat_clear_and_sign_out(self):
        body = _function_body(self.profile, "func deleteLocalAccount()")
        erase = body.index("AriaContextStore.shared.eraseForAccountDeletion()")
        self.assertLess(
            body.index("clearChatHistory()"),
            erase,
            "Erasing resets the ARIA user id the chat storage key is built from",
        )
        self.assertLess(erase, body.index("signOut(persistChat: false)"))

    def test_erase_covers_every_saved_piece_of_aria_memory(self):
        body = _function_body(self.aria, "func eraseForAccountDeletion()")
        for piece in (
            "defaults.removeObject(forKey: storageKey)",
            "defaults.removeObject(forKey: userIdKey)",
            "defaults.removeObject(forKey: continuityKey)",
            "defaults.removeObject(forKey: AriaDreamJournal.storageKey)",
            "AriaKnowledgeLedgerStore.erase()",
            "memory = AriaContextMemory.Snapshot()",
            "lastProactiveInsight = nil",
            "lastObservedContext = nil",
            "lastDailyStory = nil",
            "lastHealthScout = nil",
        ):
            self.assertIn(piece, body)
        remove = re.search(
            r"memoryWriteQueue\.sync\s*\{[^}]*AriaContextMemoryStore\.erase\(\)",
            body,
        )
        self.assertIsNotNone(remove, "Delete the file on the write queue, after queued saves")

    def test_memory_file_saves_are_serial(self):
        body = _function_body(self.aria, "private func persistMemory()")
        self.assertIn("memoryWriteQueue.async", body)
        self.assertNotIn("DispatchQueue.global", body)
        self.assertRegex(
            self.aria,
            r"private let memoryWriteQueue = DispatchQueue\(label: \"[^\"]+\", qos: \.utility\)",
            "A labelled queue without `.concurrent` is serial",
        )


class DeleteLocalDataErasesLivingProfile(unittest.TestCase):
    def test_delete_erases_the_living_profile_before_signing_out(self):
        body = _function_body(PROFILE.read_text(encoding="utf-8"), "func deleteLocalAccount()")
        erase = body.index("QualityOfLifeLivingStore.eraseLivingProfile()")
        self.assertLess(erase, body.index("signOut(persistChat: false)"))

    def test_erase_covers_forget_who_i_am_and_the_qol_snapshot(self):
        body = _function_body(
            LIVING_STORE.read_text(encoding="utf-8"),
            "public static func eraseLivingProfile(defaults: UserDefaults = .standard)",
        )
        self.assertIn("clearPersona(defaults: defaults)", body)
        self.assertIn("defaults.removeObject(forKey: defaultsKey)", body)


class DeleteLocalDataResetsCompanionSettings(unittest.TestCase):
    def test_delete_resets_companion_settings_before_signing_out(self):
        body = _function_body(PROFILE.read_text(encoding="utf-8"), "func deleteLocalAccount()")
        erase = body.index("AriaCompanionPreferencesStore.erase()")
        self.assertLess(erase, body.index("signOut(persistChat: false)"))

    def test_erase_removes_the_saved_settings(self):
        body = _function_body(
            COMPANION_STORE.read_text(encoding="utf-8"),
            "public static func erase(defaults: UserDefaults = .standard)",
        )
        self.assertIn("defaults.removeObject(forKey: defaultsKey)", body)


if __name__ == "__main__":
    unittest.main()
