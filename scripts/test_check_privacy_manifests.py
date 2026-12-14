#!/usr/bin/env python3
"""Regressions for the privacy-manifest gate and the default-off partner wake."""

from __future__ import annotations

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "check-privacy-manifests.py"


def _load():
    spec = importlib.util.spec_from_file_location("check_privacy_manifests", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


mod = _load()


def _manifest(*categories: tuple[str, list[str]]) -> str:
    blocks = []
    for name, reasons in categories:
        reason_xml = "\n".join(f"\t\t\t\t<string>{reason}</string>" for reason in reasons)
        blocks.append(
            "\t\t<dict>\n"
            "\t\t\t<key>NSPrivacyAccessedAPIType</key>\n"
            f"\t\t\t<string>{name}</string>\n"
            "\t\t\t<key>NSPrivacyAccessedAPITypeReasons</key>\n"
            "\t\t\t<array>\n"
            f"{reason_xml}\n"
            "\t\t\t</array>\n"
            "\t\t</dict>"
        )
    body = "\n".join(blocks)
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0">\n'
        "<dict>\n"
        "\t<key>NSPrivacyTracking</key>\n"
        "\t<false/>\n"
        "\t<key>NSPrivacyTrackingDomains</key>\n"
        "\t<array/>\n"
        "\t<key>NSPrivacyAccessedAPITypes</key>\n"
        "\t<array>\n"
        f"{body}\n"
        "\t</array>\n"
        "</dict>\n"
        "</plist>\n"
    )


APP_OK = _manifest(
    ("NSPrivacyAccessedAPICategoryUserDefaults", ["CA92.1", "1C8F.1"]),
    ("NSPrivacyAccessedAPICategorySystemBootTime", ["35F9.1"]),
)

SILENT_SUBSCRIPTION = """
static var silentPushEnabled: Bool {
    Bundle.main.object(forInfoDictionaryKey: "FORGEPartnerCyclePushEnabled") as? Bool == true
}
func subscribeToUpdates() async {
    guard Self.silentPushEnabled else { return }
    let subscription = CKDatabaseSubscription(subscriptionID: "partner-digest-updates")
    info.shouldSendContentAvailable = true
}
"""

UNGATED_SUBSCRIPTION = """
func subscribeToUpdates() async {
    let subscription = CKDatabaseSubscription(subscriptionID: "partner-digest-updates")
    info.shouldSendContentAvailable = true
}
"""

SILENT_HANDLER = """
func application(_ application: UIApplication,
                 didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async
-> UIBackgroundFetchResult {
    return .noData
}
"""


class PrivacyManifestTests(unittest.TestCase):
    def test_repo_declarations_match_the_code(self):
        findings = mod.evaluate(ROOT)
        self.assertEqual(findings, [], "\n".join(findings))

    def test_partner_cycle_push_ships_off(self):
        parsed = mod.load_plist(
            (ROOT / "ForgeSwift/ForgeSwift/Info-Add.plist").read_text(encoding="utf-8")
        )
        self.assertIn("audio", parsed["UIBackgroundModes"])
        self.assertNotIn("remote-notification", parsed["UIBackgroundModes"])
        self.assertIsNot(parsed.get("FORGEPartnerCyclePushEnabled"), True)

    def test_boot_time_without_reason_fails(self):
        manifest = _manifest(("NSPrivacyAccessedAPICategoryUserDefaults", ["CA92.1", "1C8F.1"]))
        findings = mod.manifest_findings(
            "ForgeSwift",
            mod.load_plist(manifest),
            uses_app_group=True,
            uses_standard_defaults=True,
            boot_files=["ForgeSwift/ForgeSwift/AriaForgePrep.swift"],
            boot_leaks=[],
        )
        self.assertTrue(any("35F9.1" in item for item in findings), findings)

    def test_unknown_reason_code_fails(self):
        manifest = _manifest(("NSPrivacyAccessedAPICategorySystemBootTime", ["35F9.2"]))
        findings = mod.manifest_findings(
            "ForgeSwift",
            mod.load_plist(manifest),
            uses_app_group=False,
            uses_standard_defaults=False,
            boot_files=[],
            boot_leaks=[],
        )
        self.assertTrue(any("35F9.2" in item for item in findings), findings)

    def test_new_system_uptime_call_site_fails_even_with_the_reason(self):
        findings = mod.manifest_findings(
            "ForgeSwift",
            mod.load_plist(APP_OK),
            uses_app_group=True,
            uses_standard_defaults=True,
            boot_files=["ForgeSwift/ForgeSwift/SomeNewClock.swift"],
            boot_leaks=[],
        )
        self.assertTrue(any("SomeNewClock.swift" in item for item in findings), findings)

    def test_uptime_sent_off_device_fails(self):
        findings = mod.manifest_findings(
            "ForgeSwift",
            mod.load_plist(APP_OK),
            uses_app_group=True,
            uses_standard_defaults=True,
            boot_files=["ForgeSwift/ForgeSwift/AriaForgePrep.swift"],
            boot_leaks=["ForgeSwift/ForgeSwift/AriaForgePrep.swift"],
        )
        self.assertTrue(any("URLSession" in item for item in findings), findings)

    def test_app_group_without_1c8f_fails(self):
        manifest = _manifest(
            ("NSPrivacyAccessedAPICategoryUserDefaults", ["CA92.1"]),
            ("NSPrivacyAccessedAPICategorySystemBootTime", ["35F9.1"]),
        )
        findings = mod.manifest_findings(
            "ForgeWidgetExtension",
            mod.load_plist(manifest),
            uses_app_group=True,
            uses_standard_defaults=False,
            boot_files=[],
            boot_leaks=[],
        )
        self.assertTrue(any("1C8F.1" in item for item in findings), findings)

    def test_tracking_flag_must_stay_off(self):
        text = APP_OK.replace("<false/>", "<true/>", 1)
        findings = mod.manifest_findings(
            "ForgeSwift",
            mod.load_plist(text),
            uses_app_group=True,
            uses_standard_defaults=True,
            boot_files=["ForgeSwift/ForgeSwift/AriaForgePrep.swift"],
            boot_leaks=[],
        )
        self.assertTrue(any("NSPrivacyTracking" in item for item in findings), findings)

    def test_background_mode_while_flag_is_off_fails(self):
        findings = mod.background_findings(
            ["audio", "remote-notification"],
            SILENT_SUBSCRIPTION,
            SILENT_HANDLER,
            sleep_audio_present=True,
            push_enabled=False,
        )
        self.assertTrue(any("remote-notification" in item for item in findings), findings)

    def test_ungated_subscription_fails_while_flag_is_off(self):
        findings = mod.background_findings(
            ["audio"],
            UNGATED_SUBSCRIPTION,
            SILENT_HANDLER,
            sleep_audio_present=True,
            push_enabled=False,
        )
        self.assertTrue(any("CKDatabaseSubscription" in item for item in findings), findings)

    def test_no_subscription_needs_no_gate(self):
        stub = "func subscribeToUpdates() async {}\n"
        self.assertEqual(mod.gate_findings(stub), [])

    def test_ungated_subscription_needs_the_gate(self):
        findings = mod.gate_findings(UNGATED_SUBSCRIPTION)
        self.assertTrue(any(mod.PUSH_FLAG in item for item in findings), findings)

    def test_gated_subscription_passes_the_gate(self):
        self.assertEqual(mod.gate_findings(SILENT_SUBSCRIPTION), [])

    def test_commented_subscription_needs_no_gate(self):
        text = "// let s = CKDatabaseSubscription(subscriptionID: \"x\")\n"
        self.assertEqual(mod.gate_findings(text), [])

    def test_subscription_outside_partner_sharing_fails(self):
        findings = mod.stray_subscription_findings({
            mod.SUBSCRIPTION: UNGATED_SUBSCRIPTION,
            "ForgeSwift/ForgeSwift/Services/Other.swift":
                'let s = CKQuerySubscription(recordType: "Cycle", predicate: p)\n',
        })
        self.assertEqual(len(findings), 1, findings)
        self.assertIn("Other.swift", findings[0])

    def test_flag_on_without_background_mode_fails(self):
        findings = mod.background_findings(
            ["audio"],
            SILENT_SUBSCRIPTION,
            SILENT_HANDLER,
            sleep_audio_present=True,
            push_enabled=True,
        )
        self.assertTrue(any("remote-notification" in item for item in findings), findings)

    def test_visible_push_payload_fails(self):
        noisy = SILENT_SUBSCRIPTION.replace(
            "info.shouldSendContentAvailable = true",
            'info.shouldSendContentAvailable = true\n    info.alertBody = "Cycle update"',
        )
        findings = mod.background_findings(
            ["audio", "remote-notification"],
            noisy,
            SILENT_HANDLER,
            sleep_audio_present=True,
            push_enabled=True,
        )
        self.assertTrue(any("alertBody" in item for item in findings), findings)

    def test_dropping_audio_fails_while_sleep_sounds_exist(self):
        findings = mod.background_findings(
            ["remote-notification"],
            SILENT_SUBSCRIPTION,
            SILENT_HANDLER,
            sleep_audio_present=True,
            push_enabled=True,
        )
        self.assertTrue(any("audio" in item for item in findings), findings)

    def test_gated_off_with_only_audio_is_allowed(self):
        findings = mod.background_findings(
            ["audio"],
            SILENT_SUBSCRIPTION,
            SILENT_HANDLER,
            sleep_audio_present=True,
            push_enabled=False,
        )
        self.assertEqual(findings, [], findings)

    def test_comments_do_not_count_as_api_use(self):
        text = "/// ProcessInfo.systemUptime is mentioned only here.\nlet ready = true\n"
        self.assertEqual(mod.boot_files_in({"ForgeSwift/ForgeSwift/Notes.swift": text}), [])

    def test_real_app_manifest_parses_with_its_comments(self):
        text = (ROOT / "ForgeSwift/ForgeSwift/PrivacyInfo.xcprivacy").read_text(encoding="utf-8")
        reasons = mod.reason_map(mod.load_plist(text))
        self.assertIn("35F9.1", reasons["NSPrivacyAccessedAPICategorySystemBootTime"])
        self.assertIn("1C8F.1", reasons["NSPrivacyAccessedAPICategoryUserDefaults"])
        self.assertIn("CA92.1", reasons["NSPrivacyAccessedAPICategoryUserDefaults"])


if __name__ == "__main__":
    unittest.main()
