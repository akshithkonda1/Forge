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
APP = ROOT / "ForgeSwift" / "ForgeSwift" / "ForgeSwiftApp.swift"
ACCOUNT_DATA = ROOT / "ForgeSwift" / "ForgeSwift" / "AccountDataView.swift"
LOCAL_DATA = ROOT / "ForgeSwift" / "ForgeSwift" / "Services" / "ForgeLocalData.swift"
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


class DeleteLocalDataErasesEverything(unittest.TestCase):
    """The full erase: every setting, Keychain item and file, finished again
    by the next launch before any store loads."""

    def test_delete_erases_everything_after_sign_out_then_waits_for_restart(self):
        body = _function_body(PROFILE.read_text(encoding="utf-8"), "func deleteLocalAccount()")
        sign_out = body.index("signOut(persistChat: false)")
        erase = body.index("ForgeLocalData.eraseEverything()")
        notice = body.index("self.session.restartNotice = .erased")
        self.assertLess(sign_out, erase, "Sign-out writes a little state; the sweep comes after it")
        self.assertLess(erase, notice)

    def test_launch_finishes_pending_work_before_anything_else(self):
        body = _function_body(APP.read_text(encoding="utf-8"), "init() {")
        finish = body.index("ForgeLocalData.finishPendingAtLaunch()")
        self.assertLess(finish, body.index("SecureStoreMigration.run"))
        self.assertLess(finish, body.index("AriaForgePrep.markProcessStart()"))

    def test_departure_export_carries_summary_and_restore_copy(self):
        src = ACCOUNT_DATA.read_text(encoding="utf-8")
        body = _function_body(src, "static func make(")
        seal = body.index("AccountExportCrypto.seal(archive")
        self.assertLess(body.index("archive.summary = AccountExportSummary.make(archive)"), seal)
        self.assertLess(body.index("archive.restore = ForgeLocalData.restoreCopy(for: archive)"), seal)

    def test_departure_keeps_the_sealed_copy_before_erasing(self):
        src = ACCOUNT_DATA.read_text(encoding="utf-8")
        # The only way into the erase is through the keep step.
        confirm = _function_body(src, "private func confirmSaved() async")
        self.assertIn("keepCopyThenErase(sealed, eraseWithoutCopy: false)", confirm)
        self.assertNotIn("store.deleteLocalAccount()", confirm)
        body = _function_body(src, "private func keepCopyThenErase(")
        keep = body.index("AccountKeptCopy.keep(restorable: sealed.restorable")
        erase = body.index("store.deleteLocalAccount()")
        self.assertLess(keep, erase, "The erase must not take the copy with it")
        self.assertIn(
            "keepCopyFailed = true",
            body[keep:erase],
            "A copy that cannot be kept stops the erase until the person says so",
        )
        # Keep only a file that can restore, into the 30-day store.
        helper = _function_body(src, "static func keep(")
        self.assertLess(helper.index("guard restorable"), helper.index("kept.save("), "Keep only a file that can restore")
        self.assertIn("ForgeLocalData.kept", src[src.index("enum AccountKeptCopy") :])

    def test_the_only_way_into_the_erase_is_the_last_question(self):
        src = ACCOUNT_DATA.read_text(encoding="utf-8")
        # Both ways of leaving go through one confirmation, once.
        self.assertEqual(src.count("await deleteConfirmed()"), 1)
        self.assertEqual(src.count("await confirmSaved()"), 1)
        dialog = src.index(".confirmationDialog(")
        self.assertLess(dialog, src.index("await deleteConfirmed()"))
        self.assertLess(src.index("await deleteConfirmed()"), src.index(".alert(AccountDepartureCopy.noCopyTitle"))
        # The delete buttons only ask. They never erase directly.
        self.assertEqual(src.count("showFinalConfirm = true"), 2)

    def test_leaving_without_a_file_is_a_choice_that_still_asks_first(self):
        src = ACCOUNT_DATA.read_text(encoding="utf-8")
        body = _function_body(src, "private func deleteWithoutFile() async")
        self.assertIn("AccountExportDelivery.shouldErase(way: .noFile", body)
        self.assertLess(body.index("shouldErase(way: .noFile"), body.index("store.deleteLocalAccount()"))
        choose = _function_body(src, "private var chooseStep: some View")
        self.assertIn("way = .noFile", choose)
        self.assertIn("showFinalConfirm = true", choose)
        self.assertNotIn("deleteWithoutFile()", choose, "the button asks; it does not erase")

    def test_restoring_the_kept_copy_asks_for_face_id_or_the_passcode_first(self):
        src = (ACCOUNT_DATA.parent / "AccountRestoreViews.swift").read_text(encoding="utf-8")
        button = src.index('Button("Restore the saved copy")')
        gate = src.index("DeviceOwnerCheck.confirm(", button)
        load = src.index("ForgeLocalData.kept.load()", button)
        self.assertLess(gate, load, "Face ID or the passcode comes before the copy is read")
        info = (ACCOUNT_DATA.parent / "Info-Add.plist").read_text(encoding="utf-8")
        self.assertIn("<key>NSFaceIDUsageDescription</key>", info)

    def test_erase_reaches_what_lives_outside_the_container(self):
        body = _function_body(LOCAL_DATA.read_text(encoding="utf-8"), "static func eraseEverything()")
        for piece in (
            "ForgeLocalDataStore.erase(locations)",
            "kept.markPendingErase()",
            "removeAllPendingNotificationRequests()",
            "removeAllDeliveredNotifications()",
            "URLCache.shared.removeAllCachedResponses()",
            "WidgetCenter.shared.reloadAllTimelines()",
        ):
            self.assertIn(piece, body)


if __name__ == "__main__":
    unittest.main()
