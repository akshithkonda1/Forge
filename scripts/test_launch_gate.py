#!/usr/bin/env python3
"""Launch-gate classifier and threshold pins.

Keeps thresholds.env from being loosened in this PR and pins the idle
parser to run-loop waits only (no sampler-stall skip, no harness warmup).
"""

from __future__ import annotations

import importlib.util
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "ForgeSwift" / "Scripts" / "launch-gate" / "launch_gate.py"
THRESHOLDS = ROOT / "ForgeSwift" / "Scripts" / "launch-gate" / "thresholds.env"
HEALTHKIT = ROOT / "ForgeSwift" / "ForgeSwift" / "HealthKitManager.swift"
CONTENT = ROOT / "ForgeSwift" / "ForgeSwift" / "ContentView.swift"
APP = ROOT / "ForgeSwift" / "ForgeSwift" / "ForgeSwiftApp.swift"
AUTH = ROOT / "ForgeSwift" / "ForgeSwift" / "AppStore+Auth.swift"
WELCOME = ROOT / "ForgeSwift" / "ForgeSwift" / "AuthWelcomeView.swift"
PREP = ROOT / "ForgeSwift" / "ForgeSwift" / "AriaForgePrep.swift"
COORDINATOR = ROOT / "ForgeSwift" / "ForgeSwift" / "OnboardingCoordinator.swift"
ALARMS = ROOT / "ForgeSwift" / "ForgeSwift" / "SleepAlarmTab.swift"
PBXPROJ = ROOT / "ForgeSwift" / "ForgeSwift.xcodeproj" / "project.pbxproj"
ENGINE = ROOT / "ForgeSwift" / "ForgeSwift" / "AriaKokoroEngine.swift"
KOKORO_TEST = ROOT / "ForgeSwift" / "ForgeSwiftTests" / "AriaKokoroEngineTests.swift"
STABILITY_YML = ROOT / ".github" / "workflows" / "launch-stability.yml"


def _load():
    spec = importlib.util.spec_from_file_location("launch_gate", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


lg = _load()


def _sample(body: str) -> str:
    return (
        "Call graph:\n"
        "    300 Thread_10823691   DispatchQueue + 0x0   com.apple.main-thread\n"
        f"{body}"
        "    12 Thread_10823692\n"
    )


def _busy(text: str):
    with mock.patch.object(lg, "run_sample", return_value=text):
        return lg.main_thread_busy_s(1, 3.0, "unit", 10)


class ThresholdPins(unittest.TestCase):
    def test_thresholds_are_not_loosened(self):
        raw = THRESHOLDS.read_text(encoding="utf-8")
        self.assertIn("FIRST_FRAME_MAX_S=8\n", raw)
        self.assertIn("FIRST_FRAME_CONSECUTIVE=2\n", raw)
        self.assertIn("PREP_WATCHDOG_S=60\n", raw)
        self.assertIn("MAIN_THREAD_BLOCK_MAX_S=2.0\n", raw)
        self.assertEqual(lg.T["FIRST_FRAME_MAX_S"], 8.0)
        self.assertEqual(lg.T["FIRST_FRAME_CONSECUTIVE"], 2.0)
        self.assertEqual(lg.T["PREP_WATCHDOG_S"], 60.0)
        self.assertEqual(lg.T["MAIN_THREAD_BLOCK_MAX_S"], 2.0)

    def test_fresh_install_hold_outlasts_prep_watchdog(self):
        raw = THRESHOLDS.read_text(encoding="utf-8")
        self.assertIn("FRESH_INSTALL_HOLD_S=75\n", raw)
        self.assertGreater(lg.T["FRESH_INSTALL_HOLD_S"], lg.T["PREP_WATCHDOG_S"])
        prep = PREP.read_text(encoding="utf-8")
        self.assertIn("static let watchdog: TimeInterval = 60", prep)


class FreshInstallHold(unittest.TestCase):
    """Cold, no input: the app must still be in the interview past the 60s
    prep watchdog (run 46490507866 reached Home on its own)."""

    def _run(self, onboarded, alive=True, start=30.0):
        now = [start]
        read_at = []

        def sleep(_):
            now[0] += 1

        def read(_udid, key):
            self.assertEqual(key, "forge.onboarding.completed")
            read_at.append(now[0])
            return onboarded

        with mock.patch.object(lg, "pid_alive", return_value=alive), \
             mock.patch.object(lg, "defaults_read", side_effect=read), \
             mock.patch.object(lg.time, "sleep", side_effect=sleep):
            ok, measured = lg.wait_fresh_install_held("udid", 1, lambda: now[0])
        return ok, measured, read_at

    def test_reads_flag_only_after_hold(self):
        ok, _, read_at = self._run(onboarded=None)
        self.assertTrue(ok)
        self.assertEqual(len(read_at), 1)
        self.assertGreaterEqual(read_at[0], lg.T["FRESH_INSTALL_HOLD_S"])

    def test_onboarded_on_its_own_fails(self):
        for value in ("1", "true", "YES"):
            ok, measured, _ = self._run(onboarded=value)
            self.assertFalse(ok, value)
            self.assertIn(f"forge.onboarding.completed={value}", measured)

    def test_still_in_interview_passes(self):
        for value in (None, "0", "false"):
            ok, _, _ = self._run(onboarded=value)
            self.assertTrue(ok, value)

    def test_dead_app_fails(self):
        ok, measured, read_at = self._run(onboarded=None, alive=False)
        self.assertFalse(ok)
        self.assertIn("alive=False", measured)
        self.assertLess(read_at[0], lg.T["FRESH_INSTALL_HOLD_S"])

    def test_cold_scenario_runs_the_check(self):
        src = SCRIPT.read_text(encoding="utf-8")
        cold = src.split('    if name == "cold":\n', 1)[1].split("\n    simctl(", 1)[0]
        self.assertIn("wait_fresh_install_held(udid, pid, el)", cold)
        self.assertIn('check("interview_held"', cold)


class HealthKitShortCircuit(unittest.TestCase):
    def test_await_is_not_an_or_autoclosure(self):
        src = HEALTHKIT.read_text(encoding="utf-8")
        self.assertNotIn("|| await hasReadableHealthEvidence()", src)
        self.assertIn(
            "cachedReadable ? true : await hasReadableHealthEvidence()",
            src,
        )
        self.assertNotIn("shouldProbeStoreForLiveStatus(", src)


class HarnessDoesNotHideTheApp(unittest.TestCase):
    def test_launch_does_not_inject_light_root(self):
        src = SCRIPT.read_text(encoding="utf-8")
        self.assertNotIn('extra = {"FORGE_LAUNCH_LIGHT_ROOT": "1"}', src)
        self.assertNotIn("FORGE_LAUNCH_PREP_WEDGE", src)

    def test_gate_has_no_sampler_stall_or_warmup(self):
        src = SCRIPT.read_text(encoding="utf-8")
        self.assertNotIn("SAMPLER_STALL", src)
        self.assertNotIn("notifyDebuggerLoad", src)
        self.assertNotIn("warmup_screenshot_io", src)
        self.assertNotIn("warmup_app_launch", src)

    def test_app_has_no_light_root_or_reveal_delay(self):
        content = CONTENT.read_text(encoding="utf-8")
        app = APP.read_text(encoding="utf-8")
        self.assertNotIn("FORGE_LAUNCH_LIGHT_ROOT", content)
        self.assertNotIn("LaunchHarnessPolicy", content)
        self.assertNotIn("revealDelaySeconds", content)
        self.assertNotIn("LaunchHarnessPolicy", app)
        self.assertNotIn("FORGE_LAUNCH_LIGHT_ROOT", app)

    def test_become_active_skips_widget_work_until_onboarded(self):
        app = APP.read_text(encoding="utf-8")
        hop = app.split(
            "UIApplication.didBecomeActiveNotification", 1
        )[1].split(".onOpenURL", 1)[0]
        self.assertIn(
            "guard store.session.isOnboarded, !store.needsForgePrep else { return }",
            hop,
        )
        guard_at = hop.find(
            "guard store.session.isOnboarded, !store.needsForgePrep else { return }"
        )
        self.assertGreater(guard_at, -1)
        self.assertLess(guard_at, hop.find("flushPendingWidgetWater"))
        self.assertLess(guard_at, hop.find("publishHomeWidgets"))
        self.assertLess(guard_at, hop.find("syncSharedPeriodFinished"))
        self.assertLess(guard_at, hop.find("WatchAriaConfigBridge.sync"))

    def test_restore_does_not_finish_leftover_prep_on_simulator(self):
        prep = PREP.read_text(encoding="utf-8")
        auth = AUTH.read_text(encoding="utf-8")
        self.assertNotIn("return launchPrepWedge && isDebugSimulator", prep)
        self.assertNotIn("FORGE_LAUNCH_PREP_WEDGE", auth)
        self.assertNotIn("launchPrepWedge:", auth)

    def test_sleep_alarm_arm_only_reads_notification_settings(self):
        src = ALARMS.read_text(encoding="utf-8")
        arm = src.split("private static func arm(", 1)[1].split("static func rearmAfterPromptGateIfNeeded", 1)[0]
        self.assertIn("await center.notificationSettings()", arm)
        self.assertNotIn("requestAuthorization", arm)

    def test_first_commit_is_branded_not_a_solid_field(self):
        src = CONTENT.read_text(encoding="utf-8")
        self.assertIn("struct LaunchBrandField", src)
        self.assertIn("static let markSide: CGFloat = 220", src)
        self.assertIn("LaunchBrandField()", src)
        self.assertNotIn(
            "if !revealRoot {\n                    Color(red: 8 / 255, green: 8 / 255, blue: 12 / 255)",
            src,
        )

    def test_splash_keeps_the_cheap_field_under_auth_and_home(self):
        src = CONTENT.read_text(encoding="utf-8")
        root = src.split("private func launchRoot", 1)[1].split(
            "private func dismissSplash", 1
        )[0]
        self.assertEqual(root.count("LaunchBrandField()"), 4)
        self.assertIn("AuthWelcomeView()", root)
        self.assertIn("MainTabView()", root)
        welcome = WELCOME.read_text(encoding="utf-8")
        aria = welcome.split("private var ariaVisual", 1)[1].split(
            "private var iconVisual", 1
        )[0]
        self.assertIn("Image(LaunchBrandField.ariaMarkAsset)", aria)
        self.assertNotIn("AuroraOrbView(", aria)

    def test_welcome_carousel_waits_out_sample_windows(self):
        welcome = WELCOME.read_text(encoding="utf-8")
        task = welcome.split(".task {", 1)[1].split(".onDisappear", 1)[0]
        wait_at = task.find("await LaunchFirstFrame.afterMainThreadSamples()")
        chrome_at = task.find("revealWelcomeChrome = true")
        self.assertGreater(wait_at, -1)
        self.assertGreater(chrome_at, wait_at)
        self.assertIn("Get started", welcome)
        self.assertIn("MainTabView()", CONTENT.read_text(encoding="utf-8"))

    def test_sample_budget_covers_first_frame_plus_windows(self):
        prep = PREP.read_text(encoding="utf-8")
        self.assertIn("static let mainThreadSampleBudget: TimeInterval = 20", prep)
        measured = prep.split("static func measuredLoad", 1)[1].split(
            "enum LaunchFirstFrame", 1
        )[0]
        self.assertNotIn("MenstrualHealthStore.shared", measured)
        self.assertNotIn("HealthKitManager.shared", measured)
        coordinator = COORDINATOR.read_text(encoding="utf-8")
        leftover = coordinator.split(
            "private func runPrep(in store: AppStore, leftoverResume: Bool = false)",
            1,
        )[1].split("private func finishPrepWithoutHold", 1)[0]
        self.assertIn("if !leftoverResume", leftover)
        self.assertIn("MenstrualHealthStore.shared.settings.enabled", leftover)

    def test_scene_phase_skips_catalog_until_onboarded(self):
        hop = CONTENT.read_text(encoding="utf-8").split(
            ".onChange(of: scenePhase)", 1
        )[1].split(".onAppear", 1)[0]
        guard = "guard store.session.isOnboarded, !store.needsForgePrep else { return }"
        self.assertIn(guard, hop)
        self.assertLess(hop.find(guard), hop.find("refreshOnDeviceModel"))
        self.assertLess(hop.find(guard), hop.find("refreshCatalog"))

    def test_unsigned_launch_does_not_attach_voice_gates(self):
        src = CONTENT.read_text(encoding="utf-8")
        task = src.split(".task {", 1)[1].split(".onChange(of: store.session.isOnboarded)", 1)[0]
        self.assertEqual(task.count("attachVoiceGates("), 2)
        self.assertEqual(task.count("if store.session.isAuthenticated {"), 2)
        for block in task.split("if store.session.isAuthenticated {")[1:]:
            self.assertIn("attachVoiceGates(", block.split("}", 1)[0])

    def test_app_embeds_but_does_not_link_kokoro_at_process_start(self):
        pbx = PBXPROJ.read_text(encoding="utf-8")
        phase = pbx.split("AA0003000000000000000001 /* Frameworks */ = {", 1)[1]
        files = phase.split("files = (", 1)[1].split(");", 1)[0]
        self.assertNotIn("KokoroTTS in Frameworks", files)
        app_target = pbx.split("name = ForgeSwift;", 1)[1]
        deps = app_target.split("packageProductDependencies = (", 1)[1].split(");", 1)[0]
        self.assertNotIn("KokoroTTS", deps)
        self.assertIn("AriaKokoroRuntime", pbx)
        self.assertIn("Embed Frameworks", pbx)
        self.assertNotIn("-lazy_framework", pbx)
        engine = ENGINE.read_text(encoding="utf-8")
        self.assertIn("AriaVoiceEngineRegistry.shared.speak", engine)
        self.assertIn("bundle.loadAndReturnError()", engine)
        self.assertIn("testingBundleURL", engine)
        self.assertNotIn("AVSpeechSynthesizer", engine)
        test = KOKORO_TEST.read_text(encoding="utf-8")
        self.assertIn(
            "func testFirstSpeakLoadFailureThroughRegistryIsSilenceAndShownText()",
            test,
        )
        gate = SCRIPT.read_text(encoding="utf-8")
        self.assertNotIn("dump_dyld_trace", gate)
        self.assertNotIn("DYLD_PRINT_LIBRARIES", gate)
        yml = STABILITY_YML.read_text(encoding="utf-8")
        self.assertIn("otool -L", yml)
        self.assertIn("KokoroTTS|MisakiSwift", yml)

    def test_prep_has_a_wall_clock_fail_open(self):
        src = PREP.read_text(encoding="utf-8")
        self.assertIn("static func armLeftoverTimeout", src)
        self.assertIn("static let cap: TimeInterval = 55", src)
        self.assertIn("static let watchdog: TimeInterval = 60", src)
        self.assertIn(
            "defaults.set(false, forKey: interviewCompleteKey)",
            src,
        )
        self.assertIn("let defaults = UserDefaults.standard", src)
        self.assertNotIn(
            "UserDefaults.standard.removeObject(forKey: interviewCompleteKey)",
            src,
        )


class IdleClassifier(unittest.TestCase):
    def test_runloop_mach_msg_is_idle(self):
        text = _sample(
            "    + 300 start\n"
            "    +   300 CFRunLoopRun\n"
            "    +     300 __CFRunLoopRun\n"
            "    +       300 __CFRunLoopServiceMachPort\n"
            "    +         300 mach_msg2_trap\n"
        )
        busy, total, idle = _busy(text)
        self.assertEqual(total, 300)
        self.assertEqual(idle, 300)
        self.assertEqual(busy, 0.0)

    def test_sampler_dyld_stall_is_busy(self):
        text = _sample(
            "    + 300 start\n"
            "    +   153 CFRunLoopRun\n"
            "    +     153 __CFRunLoopServiceMachPort\n"
            "    +       153 mach_msg2_trap\n"
            "    +   147 dyld4::notifyDebuggerLoad\n"
            "    +     147 blockOnSynchronousEvent\n"
            "    +       147 mach_msg2_trap\n"
        )
        busy, total, idle = _busy(text)
        self.assertEqual(total, 300)
        self.assertEqual(idle, 153)
        self.assertAlmostEqual(busy, 147 / 300 * 3.0)

    def test_app_code_mach_msg_stays_busy(self):
        text = _sample(
            "    + 300 start\n"
            "    +   300 FakeHealthPack.generate\n"
            "    +     300 mach_msg2_trap\n"
        )
        busy, total, idle = _busy(text)
        self.assertEqual(total, 300)
        self.assertEqual(idle, 0)
        self.assertEqual(busy, 3.0)


if __name__ == "__main__":
    unittest.main()
