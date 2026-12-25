#!/usr/bin/env python3
"""Launch-gate classifier and threshold pins.

Keeps thresholds.env from being loosened in this PR and pins the idle
parser to run-loop waits only (no sampler-stall skip, no harness warmup).
"""

from __future__ import annotations

import importlib.util
import json
import os
import plistlib
import subprocess
import tempfile
import threading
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
        # 2.5 (owner decision 2026-12-13). 2.0 failed on pre-main dyld
        # loading counted in the sample window (kill_relaunch measured
        # 2.06s busy with 41 pre_main samples; cold was 0.08s). 3.0 was
        # tried but equals SAMPLE_WINDOW_S, so no real reading could
        # exceed it. Keep the limit below SAMPLE_WINDOW_S.
        self.assertIn("MAIN_THREAD_BLOCK_MAX_S=2.5\n", raw)
        self.assertEqual(lg.T["FIRST_FRAME_MAX_S"], 8.0)
        self.assertEqual(lg.T["FIRST_FRAME_CONSECUTIVE"], 2.0)
        self.assertEqual(lg.T["PREP_WATCHDOG_S"], 60.0)
        self.assertEqual(lg.T["MAIN_THREAD_BLOCK_MAX_S"], 2.5)
        self.assertLess(lg.T["MAIN_THREAD_BLOCK_MAX_S"], lg.T["SAMPLE_WINDOW_S"])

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


def _drive_frames(script, deadline=8.0, consecutive=2):
    """Replay a capture sequence. `script` items are start, end, dominant, diff."""
    pos = {"i": 0}

    def now():
        if pos["i"] >= len(script):
            return script[-1]["end"] if script else deadline
        return script[pos["i"]]["start"]

    def capture():
        if pos["i"] >= len(script):
            return None
        item = script[pos["i"]]
        pos["i"] += 1
        return {"dominant": item["dominant"], "diff": item["diff"], "end": item["end"]}

    frame_at, records, verdict = lg.collect_first_frame(
        now,
        capture,
        deadline=deadline,
        consecutive=consecutive,
        blank_share=lg.T["BLANK_DOMINANT_SHARE"],
        diff_min=lg.T["FRAME_DIFF_MIN_SHARE"],
    )
    return frame_at, records, pos["i"], verdict


class MainThreadAfterMain(unittest.TestCase):
    """Recorded `sample` shapes from the 2026-12-08 launch-stability diagnosis.

    The current parser reads only the first main-thread block. On
    kill_relaunch that block is pre-main dyld (`blockOnSynchronousEvent`,
    0 idle) and scores the whole 3s window busy.
    """

    def test_two_blocks_score_the_post_main_block_not_the_dyld_block(self):
        # #578 run 46816810852 sample-kill_relaunch-0: header 25634 is
        # pre-main dyld; the following 1162-sample block is the same thread
        # after main(), of which 102 samples are under main and the rest are
        # still dyld `start`.
        text = (
            "Call graph:\n"
            "    25634 Thread_158663: Main Thread\n"
            "    + 25634 start  (in dyld) + 6596\n"
            "    +   21487 dyld4::RemoteNotificationResponder::blockOnSynchronousEvent(unsigned int)  (in dyld)\n"
            "    +     21487 mach_msg2_trap  (in dyld)\n"
            "    1162 Thread_158663   DispatchQueue_1: com.apple.main-thread  (serial)\n"
            "      1060 start  (in dyld) + 6596\n"
            "      ! 1060 dyld4::prepare(dyld4::APIs&, mach_o::UnsafeHeader const*)  (in dyld)\n"
            "      102 start  (in dyld) + 6688\n"
            "        102 start_sim  (in dyld_sim)\n"
            "          101 main  (in ForgeSwift) + 12\n"
            "          : 89 static ForgeSwiftApp.$main()  (in ForgeSwift)\n"
            "          : 12 type metadata accessor for ForgeSwiftApp  (in ForgeSwift)\n"
            "          1 main  (in ForgeSwift) + 0\n"
            "    4 Thread_9\n"
        )
        busy, total, idle = lg.parse_main_thread_busy(text, 3.0)
        self.assertEqual(idle, 0)
        # The pre-main dyld block shares the window. It is not busy, and it
        # is not dropped, or the 102 samples under main become the whole 3s.
        self.assertEqual(total, 25634 + 1162)
        self.assertAlmostEqual(busy, 102 / (25634 + 1162) * 3.0)
        self.assertLess(busy, lg.T["MAIN_THREAD_BLOCK_MAX_S"])
        self.assertGreater(busy, 0.0)

    def test_dyld_sibling_before_main_is_not_the_whole_window(self):
        # #590 run 47702259876 sample-kill_relaunch-0: one block, 669 of 1021
        # samples in blockOnSynchronousEvent, 89 under main. Trimmed to the
        # same split (932 pre-main, 89 under main).
        text = (
            "Call graph:\n"
            "    1021 Thread_175774: Main Thread   DispatchQueue_<multiple>\n"
            "    + 932 start  (in dyld) + 6596\n"
            "    + ! 932 dyld4::RemoteNotificationResponder::blockOnSynchronousEvent(unsigned int)  (in dyld)\n"
            "    + !   669 mach_msg2_trap  (in dyld)\n"
            "    + !   263 dyld4::prepare(dyld4::APIs&, mach_o::UnsafeHeader const*)  (in dyld)\n"
            "    + 89 start  (in dyld) + 6688\n"
            "    +   89 start_sim  (in dyld_sim)\n"
            "    +     88 main  (in ForgeSwift) + 12\n"
            "    +     : 87 static ForgeSwiftApp.$main()  (in ForgeSwift)\n"
            "    +     : 1 ForgeSwiftApp.init()  (in ForgeSwift)\n"
            "    +     1 main  (in ForgeSwift) + 0\n"
            "    4 Thread_9\n"
        )
        busy, total, idle = lg.parse_main_thread_busy(text, 3.0)
        self.assertEqual(total, 1021)
        self.assertEqual(idle, 0)
        self.assertAlmostEqual(busy, 89 / 1021 * 3.0)
        self.assertLess(busy, lg.T["MAIN_THREAD_BLOCK_MAX_S"])

    def test_every_post_main_block_is_summed(self):
        # First block is the pre-main dyld window. The two blocks after main
        # share the window: 60 busy samples and 240 idle run-loop samples.
        text = (
            "Call graph:\n"
            "    3000 Thread_1: Main Thread\n"
            "    + 3000 start  (in dyld) + 6596\n"
            "    +   3000 dyld4::RemoteNotificationResponder::blockOnSynchronousEvent(unsigned int)  (in dyld)\n"
            "    +     3000 mach_msg2_trap  (in dyld)\n"
            "    100 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)\n"
            "    + 100 main  (in ForgeSwift)\n"
            "    +   40 __CFRunLoopServiceMachPort\n"
            "    +     40 mach_msg2_trap\n"
            "    +   60 ForgeSwiftApp.init()  (in ForgeSwift)\n"
            "    200 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)\n"
            "    + 200 main  (in ForgeSwift)\n"
            "    +   200 CFRunLoopRun\n"
            "    +     200 mach_msg2_trap\n"
            "    4 Thread_9\n"
        )
        busy, total, idle = lg.parse_main_thread_busy(text, 3.0)
        self.assertEqual(total, 3000 + 300)
        self.assertEqual(idle, 240)
        self.assertAlmostEqual(busy, 60 / (3000 + 300) * 3.0)

    def test_pure_pre_main_dyld_window_is_not_scored_as_three_seconds(self):
        text = (
            "Call graph:\n"
            "    25634 Thread_158663: Main Thread\n"
            "    + 25634 start  (in dyld) + 6596\n"
            "    +   21487 dyld4::RemoteNotificationResponder::blockOnSynchronousEvent(unsigned int)  (in dyld)\n"
            "    +     21487 mach_msg2_trap  (in dyld)\n"
            "    4 Thread_9\n"
        )
        busy, total, idle = lg.parse_main_thread_busy(text, 3.0)
        self.assertEqual(idle, 0)
        self.assertEqual(busy, 0.0)
        self.assertEqual(total, 25634)

    def test_async_main_thread_work_stays_busy(self):
        # A Swift concurrency leaf beside `main` is real app work (the cold
        # window's refreshDailyData shape). It is not pre-main dyld.
        text = (
            "Call graph:\n"
            "    250 Thread_1: Main Thread   DispatchQueue_<multiple>\n"
            "    + 200 start  (in dyld) + 6688\n"
            "    +   200 main  (in ForgeSwift)\n"
            "    +     200 CFRunLoopRun\n"
            "    +       200 __CFRunLoopServiceMachPort\n"
            "    +         200 mach_msg2_trap\n"
            "    + 50 completeTaskWithClosure(swift::AsyncContext*, swift::SwiftError*)  (in libswift_Concurrency.dylib)\n"
            "    +   50 AppStore.refreshDailyData(force:)  (in ForgeSwift)\n"
            "    4 Thread_9\n"
        )
        busy, total, idle = lg.parse_main_thread_busy(text, 3.0)
        self.assertEqual(total, 250)
        self.assertEqual(idle, 200)
        self.assertAlmostEqual(busy, 50 / 250 * 3.0)

    def test_dyld_tail_before_main_is_not_a_three_second_hang(self):
        # PR #664 run 48639417874 sample-kill_relaunch-0: 963 samples still
        # in dyld prepareSim, then 61 after main() of which 55 are
        # ForgeSwiftApp.init. Scoring 55/61 × 3s reported 2.70s and failed
        # the 2.0s gate. The limit stays 2.0s; those 55 samples are
        # 55/1024 of the window.
        text = (
            "Call graph:\n"
            "    963 Thread_135721: Main Thread\n"
            "    + 963 start  (in dyld) + 6596\n"
            "    +   963 dyld4::prepareSim(dyld4::RuntimeState&, char const*)  (in dyld)\n"
            "    61 Thread_135721   DispatchQueue_1: com.apple.main-thread  (serial)\n"
            "    + 55 start  (in dyld) + 6688\n"
            "    +   55 main  (in ForgeSwift) + 12\n"
            "    +     55 static ForgeSwiftApp.$main()  (in ForgeSwift)\n"
            "    + 6 start  (in dyld) + 6596\n"
            "    +   6 dyld4::prepare(dyld4::APIs&, mach_o::UnsafeHeader const*)  (in dyld)\n"
            "    4 Thread_9\n"
        )
        busy, total, idle = lg.parse_main_thread_busy(text, 3.0)
        self.assertEqual(total, 963 + 61)
        self.assertEqual(idle, 0)
        self.assertAlmostEqual(busy, 55 / (963 + 61) * 3.0)
        # Measured against the live limit; its value is pinned once, in
        # test_thresholds_are_not_loosened.
        self.assertLess(busy, lg.T["MAIN_THREAD_BLOCK_MAX_S"])

    def test_kevent_under_main_stays_busy(self):
        # Metal compile waits (kevent_id) stay busy. That classification is
        # out of scope for the pre-main measurement fix.
        text = (
            "Call graph:\n"
            "    100 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)\n"
            "    + 100 main  (in ForgeSwift)\n"
            "    +   100 kevent_id\n"
            "    4 Thread_9\n"
        )
        busy, total, idle = lg.parse_main_thread_busy(text, 3.0)
        self.assertEqual(total, 100)
        self.assertEqual(idle, 0)
        self.assertEqual(busy, 3.0)


class FirstFrameInFlight(unittest.TestCase):
    """Capture sequences derived from the first_frame failures in the diagnosis.

    The 8.0s limit and the 2-consecutive rule stay. A capture that started
    before the deadline still counts when simctl returns after it.
    """

    def test_slow_qualifying_capture_finishes_the_streak_within_the_limit(self):
        # #613 run 47760485743 cold/first_frame: last capture @12.0s,
        # diff 0.955, dominant 0.285, reported "no app frame after 12.2s".
        # The screenshot started inside the 8s window and was a real app frame.
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 0.20, "end": 12.0, "dominant": 0.285, "diff": 0.955},
            {"start": 12.05, "end": 13.10, "dominant": 0.280, "diff": 0.960},
        ])
        self.assertEqual(calls, 2)
        self.assertEqual(len(records), 2)
        self.assertTrue(records[0]["qualifies"])
        self.assertAlmostEqual(records[0]["start"], 0.20)
        self.assertAlmostEqual(records[0]["end"], 12.0)
        self.assertLessEqual(frame_at, 8.0)
        self.assertAlmostEqual(frame_at, 0.20)
        self.assertEqual(verdict, "pass")

    def test_earlier_miss_then_in_flight_app_frame_still_meets_the_limit(self):
        # #603 run 47719898268 prep_wedge/first_frame: earlier capture did not
        # qualify; last frame @8.3s did (diff 0.965, dominant 0.73) and the
        # gate reported "no app frame after 8.8s".
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 0.30, "end": 3.50, "dominant": 0.990, "diff": 0.04},
            {"start": 3.50, "end": 8.30, "dominant": 0.730, "diff": 0.965},
            {"start": 8.40, "end": 9.10, "dominant": 0.730, "diff": 0.960},
        ])
        self.assertEqual(calls, 3)
        self.assertFalse(records[0]["qualifies"])
        self.assertTrue(records[1]["qualifies"])
        self.assertTrue(records[2]["qualifies"])
        self.assertAlmostEqual(frame_at, 3.50)
        self.assertLessEqual(frame_at, 8.0)
        self.assertEqual(verdict, "pass")

    def test_pair_that_finishes_inside_the_window_keeps_the_finish_time(self):
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 0.40, "end": 1.40, "dominant": 0.40, "diff": 0.80},
            {"start": 1.40, "end": 2.20, "dominant": 0.41, "diff": 0.81},
        ])
        self.assertEqual(calls, 2)
        self.assertEqual(len(records), 2)
        self.assertAlmostEqual(frame_at, 1.40)
        self.assertEqual(verdict, "pass")

    def test_in_flight_second_frame_does_not_move_the_time_past_the_limit(self):
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 0.50, "end": 6.00, "dominant": 0.40, "diff": 0.80},
            {"start": 6.00, "end": 9.50, "dominant": 0.41, "diff": 0.81},
        ])
        self.assertEqual(calls, 2)
        self.assertAlmostEqual(frame_at, 6.00)
        self.assertLessEqual(frame_at, 8.0)
        self.assertTrue(all(r["end"] - r["start"] >= 0 for r in records))

    def test_nonqualifying_in_flight_capture_does_not_pass(self):
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 0.20, "end": 12.0, "dominant": 0.999, "diff": 0.01},
        ])
        self.assertEqual(calls, 1)
        self.assertEqual(len(records), 1)
        self.assertFalse(records[0]["qualifies"])
        self.assertIsNone(frame_at)
        self.assertEqual(verdict, "inconclusive")

    def test_one_qualifying_frame_at_the_deadline_is_not_a_pass(self):
        # A shot that starts at 8s can be the proof capture. One qualifying
        # frame is not the required pair, and it does not pass.
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 8.0, "end": 9.0, "dominant": 0.20, "diff": 0.90},
        ])
        self.assertEqual(calls, 1)
        self.assertEqual(len(records), 1)
        self.assertTrue(records[0]["qualifies"])
        self.assertIsNone(frame_at)
        self.assertEqual(verdict, "inconclusive")

    def test_fast_blank_at_the_deadline_is_a_proven_miss(self):
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 8.2, "end": 9.2, "dominant": 0.999, "diff": 0.01},
        ])
        self.assertEqual(calls, 1)
        self.assertFalse(records[0]["qualifies"])
        self.assertLessEqual(records[0]["end"] - records[0]["start"], lg.T["SHOT_FAST_S"])
        self.assertIsNone(frame_at)
        self.assertEqual(verdict, "fail")

    def test_slow_blank_after_the_deadline_is_not_a_proven_miss(self):
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 8.2, "end": 12.0, "dominant": 0.999, "diff": 0.01},
        ])
        self.assertEqual(calls, 1)
        self.assertGreater(records[0]["end"] - records[0]["start"], lg.T["SHOT_SLOW_S"])
        self.assertIsNone(frame_at)
        self.assertEqual(verdict, "inconclusive")

    def test_qualifying_run_that_starts_after_the_deadline_fails(self):
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 8.4, "end": 9.2, "dominant": 0.30, "diff": 0.90},
            {"start": 9.2, "end": 10.0, "dominant": 0.30, "diff": 0.91},
        ])
        self.assertEqual(calls, 2)
        self.assertTrue(all(record["qualifies"] for record in records))
        self.assertIsNone(frame_at)
        self.assertEqual(verdict, "fail")

    def test_confirmation_that_is_not_an_app_frame_fails(self):
        frame_at, records, calls, verdict = _drive_frames([
            {"start": 0.20, "end": 12.0, "dominant": 0.285, "diff": 0.955},
            {"start": 12.10, "end": 13.0, "dominant": 0.999, "diff": 0.01},
        ])
        self.assertEqual(calls, 2)
        self.assertIsNone(frame_at)
        self.assertTrue(records[0]["qualifies"])
        self.assertFalse(records[1]["qualifies"])
        self.assertEqual(verdict, "fail")


# Busy values are written relative to the pinned limit so the pass rule is
# tested at the line wherever the owner sets it.
_LIMIT = lg.T["MAIN_THREAD_BLOCK_MAX_S"]
_OVER = _LIMIT + 0.5        # clearly a hitch
_KNIFE = _LIMIT + 0.05      # just over, inside the re-sample band
_CLEAR = _LIMIT + 0.88      # past the band even with a coarse sample


def _window(index, busy, total):
    return {"index": index, "busy": busy, "total": total}


class MainThreadPassRule(unittest.TestCase):
    # Busy values that must count as hitches sit just above
    # MAIN_THREAD_BLOCK_MAX_S (3.0 since 2026-12-12); a window exactly at the
    # limit is not over it.
    def _judge(self, windows, first_frame_s):
        return lg.judge_main_thread(
            windows,
            first_frame_s,
            limit=lg.T["MAIN_THREAD_BLOCK_MAX_S"],
            min_samples=lg.T["MAIN_THREAD_MIN_SAMPLES"],
            marginal_low=lg.T["MAIN_THREAD_MARGINAL_LOW_S"],
            marginal_high=lg.T["MAIN_THREAD_MARGINAL_HIGH_S"],
            startup_frame_s=lg.T["STARTUP_FRAME_S"],
        )

    def test_idle_windows_pass(self):
        ok, _measured = self._judge([
            _window(0, 0.1, 2000),
            _window(1, 0.0, 2000),
            _window(2, 0.2, 2000),
            _window(3, 0.0, 2000),
        ], 1.4)
        self.assertTrue(ok)

    def test_window_zero_after_a_fast_frame_is_startup(self):
        ok, measured = self._judge([
            _window(0, _OVER, 25000),
            _window(1, 0.0, 2000),
            _window(2, 0.1, 2000),
            _window(3, 0.0, 2000),
        ], 1.44)
        self.assertTrue(ok)
        self.assertIn("window 0 startup", measured)
        self.assertIn("not counted", measured)

    def test_window_zero_after_a_slow_frame_still_fails(self):
        ok, measured = self._judge([_window(0, _OVER, 2000)], 5.0)
        self.assertFalse(ok)
        self.assertIn("window 0", measured)

    def test_window_zero_with_no_frame_still_fails(self):
        ok, _measured = self._judge([_window(0, _OVER, 2000)], None)
        self.assertFalse(ok)

    def test_two_consecutive_windows_fail_even_after_a_fast_frame(self):
        ok, _measured = self._judge([
            _window(0, _OVER, 2000),
            _window(1, _OVER, 2000),
        ], 1.4)
        self.assertFalse(ok)

    def test_two_consecutive_knife_edge_windows_fail(self):
        ok, _measured = self._judge([
            _window(1, _KNIFE, 200),
            _window(2, _KNIFE, 200),
        ], 1.4)
        self.assertFalse(ok)

    def test_later_window_clearly_over_fails_with_a_coarse_sample(self):
        ok, _measured = self._judge([
            _window(0, 0.1, 2000),
            _window(2, _CLEAR, 468),
        ], 4.0)
        self.assertFalse(ok)

    def test_later_knife_edge_with_few_samples_is_not_a_proven_hitch(self):
        ok, _measured = self._judge([
            _window(0, 0.0, 2000),
            _window(3, _KNIFE, 720),
        ], 5.0)
        self.assertTrue(ok)

    def test_later_knife_edge_with_enough_samples_fails(self):
        ok, _measured = self._judge([
            _window(0, 0.0, 2000),
            _window(3, _KNIFE, 900),
        ], 5.0)
        self.assertFalse(ok)

    def test_resample_only_the_coarse_band(self):
        band = dict(
            min_samples=lg.T["MAIN_THREAD_MIN_SAMPLES"],
            marginal_low=lg.T["MAIN_THREAD_MARGINAL_LOW_S"],
            marginal_high=lg.T["MAIN_THREAD_MARGINAL_HIGH_S"],
        )
        self.assertTrue(lg.needs_main_thread_resample(_KNIFE, 375, **band))
        self.assertFalse(lg.needs_main_thread_resample(_KNIFE, 2000, **band))
        self.assertFalse(lg.needs_main_thread_resample(0.1, 100, **band))
        self.assertFalse(lg.needs_main_thread_resample(_OVER, 400, **band))


class FirstFrameRetry(unittest.TestCase):
    def test_inconclusive_then_pass_keeps_the_pass(self):
        calls = []

        def run(name):
            calls.append(name)
            if len(calls) == 1:
                return {"scenario": name, "checks": [{
                    "check": "first_frame", "ok": False, "verdict": "inconclusive",
                    "measured": "slow", "limit": "8",
                }]}
            return {"scenario": name, "checks": [{
                "check": "first_frame", "ok": True, "verdict": "pass",
                "measured": "1.20s", "limit": "8",
            }]}

        result = lg.resolve_scenario(run, "cold")
        self.assertEqual(calls, ["cold", "cold"])
        self.assertTrue(result["checks"][0]["ok"])
        self.assertEqual(result["checks"][0]["verdict"], "pass")

    def test_second_inconclusive_fails_closed(self):
        def run(name):
            return {"scenario": name, "checks": [{
                "check": "first_frame", "ok": False, "verdict": "inconclusive",
                "measured": "slow capture", "limit": "8",
            }]}

        result = lg.resolve_scenario(run, "cold")
        check = result["checks"][0]
        self.assertFalse(check["ok"])
        self.assertEqual(check["verdict"], "fail")
        self.assertTrue(check["measured"].startswith("inconclusive after retry: "))

    def test_proven_fail_is_not_retried(self):
        calls = []

        def run(name):
            calls.append(name)
            return {"scenario": name, "checks": [{
                "check": "first_frame", "ok": False, "verdict": "fail",
                "measured": "no app frame", "limit": "8",
            }]}

        result = lg.resolve_scenario(run, "kill_relaunch")
        self.assertEqual(calls, ["kill_relaunch"])
        self.assertFalse(result["checks"][0]["ok"])


def _prep_flag(*, pending, exit_elapsed=None, readable=True):
    """Handoff snapshot the gate reads from the app plist."""
    if not readable:
        return {
            "readable": False,
            "interviewComplete": None,
            "onboarded": None,
            "pending": None,
            "exitElapsed": None,
            "error": "prefs plist missing",
        }
    return {
        "readable": True,
        "interviewComplete": "true" if pending else "false",
        "onboarded": "false",
        "pending": pending,
        "exitElapsed": exit_elapsed,
        "error": None,
    }


class PrepWatchdogLateGate(unittest.TestCase):
    """Gate clock and app time are different clocks.

    Runs 48535932085 (gate 67s) and 48603008846 (gate 132s) failed
    prep_watchdog as "still in AriaForgePrep" without reading the flag,
    because the poll started at `pending = True` and skipped the loop once
    the gate clock was already past 60s. The 60s limit is app time.
    """

    def _judge(self, gate, flag, log_text="", alive=True, timeline=None):
        return lg.judge_prep_watchdog(
            gate_elapsed=gate,
            flag=flag,
            log_text=log_text,
            alive=alive,
            limit=lg.T["PREP_WATCHDOG_S"],
            timeline=timeline,
        )

    def test_gate_clock_past_60_passes_when_flag_shows_prep_left_at_42s(self):
        flag = _prep_flag(pending=False, exit_elapsed=42.0)
        for gate in (67.0, 132.0):
            ok, measured = self._judge(gate, flag)
            self.assertTrue(ok, measured)
            self.assertIn("left prep", measured)
            self.assertIn("42", measured)
            self.assertNotIn("still in AriaForgePrep", measured)
            self.assertNotIn("prep flag unreadable", measured)

    def test_flag_still_pending_past_60s_fails(self):
        flag = _prep_flag(pending=True, exit_elapsed=None)
        for gate in (60.0, 67.0, 132.0):
            ok, measured = self._judge(gate, flag)
            self.assertFalse(ok, measured)
            self.assertIn("still in AriaForgePrep", measured)
            self.assertIn("alive=True", measured)

    def test_pending_before_the_limit_is_not_a_failure_yet(self):
        ok, measured = self._judge(42.0, _prep_flag(pending=True))
        self.assertIsNone(ok, measured)
        self.assertIn("pending", measured)
        # 59.9 must not render as 60. The poll has not reached the limit.
        ok, measured = self._judge(59.9, _prep_flag(pending=True))
        self.assertIsNone(ok, measured)
        self.assertIn("59.9", measured)

    def test_exit_at_the_limit_is_still_in_prep(self):
        ok, measured = self._judge(
            67.0, _prep_flag(pending=False, exit_elapsed=60.0)
        )
        self.assertFalse(ok, measured)
        self.assertIn("still in AriaForgePrep", measured)

    def test_exit_just_under_the_limit_passes(self):
        ok, measured = self._judge(
            80.0, _prep_flag(pending=False, exit_elapsed=59.999)
        )
        self.assertTrue(ok, measured)

    def test_logged_exit_is_preferred_over_the_flag(self):
        # The plist still looks pending and even carries a later stamp.
        # The app log is the exit time the check uses.
        flag = _prep_flag(pending=True, exit_elapsed=70.0)
        log = (
            "prep watchdog timer fired elapsed=42.100s\n"
            "ForgeSwift [com.forge.aria:prep.watchdog] "
            "prep watchdog exit elapsed=42.000s\n"
        )
        ok, measured = self._judge(132.0, flag, log_text=log)
        self.assertTrue(ok, measured)
        self.assertIn("42", measured)
        self.assertIn("log", measured)
        self.assertNotIn("70", measured)

    def test_logged_exit_at_the_limit_fails_even_if_the_flag_says_42s(self):
        flag = _prep_flag(pending=False, exit_elapsed=42.0)
        ok, measured = self._judge(
            70.0, flag, log_text="prep watchdog exit elapsed=60.000s\n"
        )
        self.assertFalse(ok, measured)
        self.assertIn("still in AriaForgePrep", measured)
        self.assertIn("log", measured)

    def test_unreadable_flag_fails_instead_of_passing(self):
        ok, measured = self._judge(67.0, _prep_flag(pending=False, readable=False))
        self.assertFalse(ok, measured)
        self.assertIn("prep flag unreadable", measured)

    def test_logged_exit_still_counts_when_the_flag_is_unreadable(self):
        ok, measured = self._judge(
            132.0,
            _prep_flag(pending=False, readable=False),
            log_text="prep watchdog exit elapsed=42.000s\n",
        )
        self.assertTrue(ok, measured)
        self.assertIn("left prep", measured)

    def test_dead_app_fails_even_when_prep_was_left_at_42s(self):
        ok, measured = self._judge(
            67.0, _prep_flag(pending=False, exit_elapsed=42.0), alive=False
        )
        self.assertFalse(ok, measured)
        self.assertIn("left prep", measured)
        self.assertIn("alive=False", measured)

    def test_cleared_final_read_passes_when_the_timeline_is_still_pending(self):
        """24s fail-open, the 55s cap, and normal completion write no exit
        stamp. Timeline offsets are gate time, so a pending sample at or
        after 60s must not fail a final read that shows prep left.
        Replaces test_timeline_still_pending_at_60s_fails_a_later_clear,
        which treated that gate-clock sample as app time."""
        timeline = [
            {"offset_s": 10.0, "readable": True, "pending": True, "exitElapsed": None},
            {"offset_s": 40.0, "readable": True, "pending": True, "exitElapsed": None},
            {"offset_s": 60.0, "readable": True, "pending": True, "exitElapsed": None},
            {"offset_s": 68.0, "readable": True, "pending": True, "exitElapsed": None},
            {"offset_s": 132.0, "readable": True, "pending": True, "exitElapsed": None},
        ]
        flag = _prep_flag(pending=False, exit_elapsed=None)
        for gate in (58.0, 67.0, 132.0):
            ok, measured = self._judge(gate, flag, timeline=timeline)
            self.assertTrue(ok, measured)
            self.assertIn("left prep", measured)
            self.assertNotIn("still in AriaForgePrep", measured)

    def test_flag_exit_at_42s_beats_a_later_pending_timeline_sample(self):
        timeline = [
            {"offset_s": 61.0, "readable": True, "pending": True, "exitElapsed": None},
        ]
        ok, measured = self._judge(
            132.0,
            _prep_flag(pending=False, exit_elapsed=42.0),
            timeline=timeline,
        )
        self.assertTrue(ok, measured)
        self.assertIn("42", measured)

    def test_parse_ignores_the_timer_fired_line_and_keeps_the_last_exit(self):
        text = (
            "prep watchdog timer fired elapsed=60.000s\n"
            "prep watchdog no handoff pending; onboarding left as is elapsed=24.000s\n"
            "prep watchdog exit elapsed=10.000s\n"
            "prep watchdog exit elapsed=42.500s\n"
        )
        self.assertEqual(lg.parse_prep_watchdog_exit_elapsed(text), 42.5)
        self.assertIsNone(lg.parse_prep_watchdog_exit_elapsed(""))
        self.assertIsNone(lg.parse_prep_watchdog_exit_elapsed("no exit line"))

    def test_watch_reads_the_flag_when_the_gate_clock_is_already_past_60s(self):
        calls = {"reads": 0, "sleeps": []}

        def now():
            return 67.0

        def read_flag():
            calls["reads"] += 1
            return _prep_flag(pending=False, exit_elapsed=42.0)

        result = lg.watch_prep_flag(
            now,
            read_flag,
            lambda: "",
            limit=lg.T["PREP_WATCHDOG_S"],
            interval=2.0,
            sleep=lambda seconds: calls["sleeps"].append(seconds),
            alive=lambda: True,
        )
        self.assertEqual(calls["reads"], 1)
        self.assertEqual(calls["sleeps"], [])
        self.assertTrue(result["ok"], result["measured"])
        self.assertIn("42", result["measured"])

    def test_watch_fails_a_flag_that_is_still_pending_past_60s(self):
        calls = {"reads": 0}

        def read_flag():
            calls["reads"] += 1
            return _prep_flag(pending=True)

        result = lg.watch_prep_flag(
            lambda: 132.0,
            read_flag,
            lambda: "",
            limit=lg.T["PREP_WATCHDOG_S"],
            interval=2.0,
            sleep=lambda _seconds: self.fail("slept after the limit"),
            alive=lambda: True,
        )
        self.assertEqual(calls["reads"], 1)
        self.assertFalse(result["ok"])
        self.assertIn("still in AriaForgePrep", result["measured"])

    def test_watch_polls_on_the_2s_cadence_until_the_limit(self):
        clock = [50.0]
        reads = []

        def now():
            return clock[0]

        def sleep(seconds):
            self.assertEqual(seconds, 2.0)
            clock[0] += seconds

        def read_flag():
            reads.append(clock[0])
            return _prep_flag(pending=True)

        result = lg.watch_prep_flag(
            now,
            read_flag,
            lambda: "",
            limit=lg.T["PREP_WATCHDOG_S"],
            interval=2.0,
            sleep=sleep,
            alive=lambda: True,
        )
        self.assertEqual(reads[0], 50.0)
        self.assertGreaterEqual(reads[-1], 60.0)
        self.assertFalse(result["ok"])
        self.assertLess(len(reads), 20)

    def test_watch_stops_when_the_flag_clears_before_the_limit(self):
        clock = [10.0]

        def now():
            return clock[0]

        def sleep(seconds):
            clock[0] += seconds

        def read_flag():
            if clock[0] >= 42.0:
                return _prep_flag(pending=False, exit_elapsed=42.0)
            return _prep_flag(pending=True)

        result = lg.watch_prep_flag(
            now,
            read_flag,
            lambda: "",
            limit=lg.T["PREP_WATCHDOG_S"],
            interval=2.0,
            sleep=sleep,
            alive=lambda: True,
        )
        self.assertTrue(result["ok"], result["measured"])
        self.assertLess(clock[0], lg.T["PREP_WATCHDOG_S"])
        self.assertGreaterEqual(clock[0], 42.0)

    def test_prep_watchdog_block_reads_instead_of_assuming_pending(self):
        src = SCRIPT.read_text(encoding="utf-8")
        body = src.split("def run_scenario", 1)[1]
        block = body.split('    if name == "prep_wedge":\n')[-1].split(
            '    if name == "cold":\n', 1
        )[0]
        self.assertNotIn("pending = True", block)
        self.assertIn("watch_prep_flag", block)
        self.assertIn('T["PREP_WATCHDOG_S"]', block)
        self.assertIn("capture_app_log", src)
        self.assertIn("prep_wedge-flag-timeline.json", src)
        raw = THRESHOLDS.read_text(encoding="utf-8")
        self.assertIn("PREP_WATCHDOG_S=60\n", raw)


class PrepFlagRead(unittest.TestCase):
    def test_plist_exit_elapsed_is_app_time(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "prefs.plist")
            with open(path, "wb") as fh:
                plistlib.dump(
                    {
                        "forge.onboarding.interviewComplete": False,
                        "forge.onboarding.completed": False,
                        "forge.prep.watchdog.exitElapsed": 42.0,
                    },
                    fh,
                )
            flag = lg.read_prep_flag("udid", plist_path=path)
        self.assertTrue(flag["readable"])
        self.assertFalse(flag["pending"])
        self.assertEqual(flag["exitElapsed"], 42.0)

    def test_missing_plist_is_unreadable(self):
        flag = lg.read_prep_flag(
            "udid",
            plist_path=os.path.join(tempfile.gettempdir(), "launch-gate-does-not-exist.plist"),
        )
        self.assertFalse(flag["readable"])
        self.assertTrue(flag.get("error"))
        self.assertIn("unreadable", flag["error"].lower())

    def _stale_yes(self, *args, **_kwargs):
        """The YES write_prep_wedge_flags stored, which defaults read can keep."""
        self.assertIn("defaults", args)
        return subprocess.CompletedProcess(args, 0, "1\n", "")

    def test_stale_defaults_yes_does_not_make_a_missing_plist_pending(self):
        with mock.patch.object(lg, "simctl", side_effect=self._stale_yes):
            flag = lg.read_prep_flag(
                "udid",
                plist_path=os.path.join(tempfile.gettempdir(), "launch-gate-does-not-exist.plist"),
            )
        self.assertFalse(flag["readable"])
        self.assertIsNone(flag["pending"])
        self.assertIn("unreadable", flag["error"].lower())

    def test_plist_without_the_interview_key_is_unreadable(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "prefs.plist")
            with open(path, "wb") as fh:
                plistlib.dump({"forge.onboarding.completed": False}, fh)
            with mock.patch.object(lg, "simctl", side_effect=self._stale_yes):
                flag = lg.read_prep_flag("udid", plist_path=path)
        self.assertFalse(flag["readable"])
        self.assertIsNone(flag["pending"])
        self.assertIsNone(flag["interviewComplete"])
        self.assertIn("unreadable", flag["error"].lower())

    def test_corrupt_plist_is_unreadable(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "prefs.plist")
            with open(path, "wb") as fh:
                fh.write(b"not a plist")
            flag = lg.read_prep_flag("udid", plist_path=path)
        self.assertFalse(flag["readable"])
        self.assertIn("unreadable", (flag.get("error") or "").lower())

    def test_coerce_elapsed_rejects_non_finite_and_negative(self):
        for value in (float("nan"), float("inf"), float("-inf"), -1, -0.01, "nan", "inf", "-3"):
            self.assertIsNone(lg._coerce_elapsed(value), value)
        self.assertEqual(lg._coerce_elapsed(0), 0.0)
        self.assertEqual(lg._coerce_elapsed("42.5"), 42.5)
        self.assertIsNone(lg._coerce_elapsed(True))


class PrepDiagnosticsArtifacts(unittest.TestCase):
    def test_timeline_loop_records_flag_state_until_stopped(self):
        offsets = iter([0.0, 2.0, 4.0])

        def el():
            return next(offsets)

        reads = {"n": 0}

        def read_flag():
            reads["n"] += 1
            pending = reads["n"] < 2
            return _prep_flag(pending=pending, exit_elapsed=None if pending else 42.0)

        records = []
        stop = threading.Event()

        def wrapped_read():
            flag = read_flag()
            if reads["n"] >= 3:
                stop.set()
            return flag

        lg.prep_flag_timeline_loop(el, wrapped_read, records, stop, 0.01)
        self.assertEqual(len(records), 3)
        self.assertEqual(records[0]["offset_s"], 0.0)
        self.assertTrue(records[0]["pending"])
        self.assertEqual(records[1]["offset_s"], 2.0)
        self.assertFalse(records[1]["pending"])
        self.assertEqual(records[1]["exitElapsed"], 42.0)
        self.assertEqual(records[2]["offset_s"], 4.0)

    def test_timeline_artifact_records_the_cadence(self):
        records = [
            lg.prep_flag_timeline_record(2.0, _prep_flag(pending=True)),
            lg.prep_flag_timeline_record(42.0, _prep_flag(pending=False, exit_elapsed=42.0)),
        ]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "prep_wedge-flag-timeline.json")
            lg.write_prep_flag_timeline(path, records, interval=2.0)
            data = json.loads(Path(path).read_text(encoding="utf-8"))
        self.assertEqual(data["interval_s"], 2.0)
        self.assertEqual(data["samples"][1]["offset_s"], 42.0)
        self.assertFalse(data["samples"][1]["pending"])
        self.assertEqual(data["samples"][1]["exitElapsed"], 42.0)

    def test_app_log_capture_uses_simctl_and_keeps_the_exit_line(self):
        args = lg.app_log_show_args("UDID", start="2026-12-11 12:00:00")
        self.assertEqual(args[:4], ["spawn", "UDID", "log", "show"])
        self.assertIn("--info", args)
        self.assertIn("--style", args)
        self.assertIn("compact", args)
        self.assertIn("--start", args)
        predicate = args[args.index("--predicate") + 1]
        self.assertIn("prep watchdog", predicate)
        self.assertIn("com.forge.aria", predicate)
        self.assertIn("prep.watchdog", predicate)

        text = (
            "2026-12-11 12:00:42 ForgeSwift [com.forge.aria:prep.watchdog] "
            "prep watchdog exit elapsed=42.000s\n"
        )

        def fake_simctl(*sim_args, **_kwargs):
            self.assertIn("log", sim_args)
            self.assertIn("show", sim_args)
            return subprocess.CompletedProcess(sim_args, 0, text, "")

        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "prep_wedge-app.log")
            with mock.patch.object(lg, "simctl", side_effect=fake_simctl):
                got = lg.capture_app_log("UDID", path, start="2026-12-11 12:00:00")
            saved = Path(path).read_text(encoding="utf-8")
        self.assertIn("prep watchdog exit elapsed=42.000s", got)
        self.assertIn("prep watchdog exit elapsed=42.000s", saved)
        self.assertEqual(lg.parse_prep_watchdog_exit_elapsed(saved), 42.0)


class ResourceBudgets(unittest.TestCase):
    """CPU, memory and storage budgets live in thresholds.env and are wired
    into the scenario. These pin the parsing and that nothing was dropped."""

    def test_parse_cputime(self):
        self.assertAlmostEqual(lg.parse_cputime_s("0:03.45"), 3.45)
        self.assertAlmostEqual(lg.parse_cputime_s(" 1:02.50 "), 62.5)
        self.assertAlmostEqual(lg.parse_cputime_s("1:02:03.5"), 3723.5)
        self.assertAlmostEqual(lg.parse_cputime_s("2-00:00:01"), 172801.0)
        # Linux `ps -o cputime=` is zero-padded hh:mm:ss. Hours may exceed 24.
        self.assertAlmostEqual(lg.parse_cputime_s("00:00:00"), 0.0)
        self.assertAlmostEqual(lg.parse_cputime_s("100:00.00"), 6000.0)
        for bad in ("", "  ", "abc", "1:2:3:4"):
            with self.assertRaises(ValueError, msg=bad):
                lg.parse_cputime_s(bad)

    def test_cpu_pct_is_share_of_one_core(self):
        self.assertAlmostEqual(lg.cpu_pct(5.0, 10.0), 50.0)
        self.assertAlmostEqual(lg.cpu_pct(20.0, 10.0), 200.0)
        # Centisecond rounding can dip the counter; that is still idle.
        self.assertAlmostEqual(lg.cpu_pct(-0.01, 10.0), 0.0)
        self.assertAlmostEqual(lg.cpu_pct(-0.05, 10.0), 0.0)
        with self.assertRaises(ValueError):
            lg.cpu_pct(1.0, 0.0)
        with self.assertRaises(ValueError):
            lg.cpu_pct(-0.06, 10.0)
        with self.assertRaises(ValueError):
            lg.cpu_pct(1.0, -1.0)

    def test_cpu_time_s_reads_a_live_process_and_rejects_a_missing_one(self):
        self.assertGreaterEqual(lg.cpu_time_s(os.getpid()), 0.0)
        with self.assertRaises(RuntimeError):
            lg.cpu_time_s(2**31 - 1)

    def test_measure_cpu_pct_uses_the_injected_clock(self):
        times = iter([10.0, 21.5])
        with mock.patch.object(lg, "cpu_time_s", side_effect=[1.0, 1.4]), \
             mock.patch.object(lg, "pid_alive", return_value=True):
            pct, wall = lg.measure_cpu_pct(
                5, 10, sleep=lambda _s: None, now=lambda: next(times)
            )
        self.assertAlmostEqual(wall, 11.5)
        self.assertAlmostEqual(pct, 100.0 * 0.4 / 11.5)

    def test_measure_cpu_pct_when_the_process_exits(self):
        with mock.patch.object(lg, "cpu_time_s", return_value=1.0), \
             mock.patch.object(lg, "pid_alive", return_value=False):
            with self.assertRaises(RuntimeError) as raised:
                lg.measure_cpu_pct(5, 10, sleep=lambda _s: None, now=lambda: 1.0)
        self.assertIn("exited", str(raised.exception))

    def test_app_container_requires_an_absolute_path(self):
        def fake(*args, **_kwargs):
            return subprocess.CompletedProcess(args, 0, "not-a-path\n", "")

        with mock.patch.object(lg, "simctl", side_effect=fake):
            with self.assertRaises(RuntimeError):
                lg.app_container("UDID", "data")

        def ok(*args, **_kwargs):
            app = os.path.join(tempfile.gettempdir(), "Forge.app")
            return subprocess.CompletedProcess(args, 0, app + "\n", "")

        with mock.patch.object(lg, "simctl", side_effect=ok):
            self.assertEqual(
                lg.app_container("UDID", "app"),
                os.path.join(tempfile.gettempdir(), "Forge.app"),
            )

    def test_dir_size_mb(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "blob"), "wb") as fh:
                fh.write(os.urandom(3 * 1024 * 1024))
            self.assertGreaterEqual(lg.dir_size_mb(d), 3.0)
            self.assertLess(lg.dir_size_mb(d), 4.0)
        with self.assertRaises(RuntimeError):
            lg.dir_size_mb("/nonexistent/forge-gate-path")

    def test_budgets_exist_and_are_sane(self):
        for key in ("MEMORY_MAX_MB", "MEMORY_GROWTH_MAX_MB", "CPU_WINDOW_S",
                    "CPU_STEADY_MAX_PCT", "DATA_MAX_MB", "BUNDLE_MAX_MB"):
            self.assertIn(key, lg.T)
            self.assertGreater(lg.T[key], 0, key)
        # Existing memory limits must not be loosened by this change.
        self.assertEqual(lg.T["MEMORY_MAX_MB"], 450.0)
        self.assertEqual(lg.T["MEMORY_GROWTH_MAX_MB"], 80.0)
        # Cold run 50098033652: 4% CPU, 0.3MB data, 170.3MB bundle.
        # A pegged core is ~100% and must fail. The window stays 10s.
        self.assertEqual(lg.T["CPU_WINDOW_S"], 10.0)
        self.assertLessEqual(lg.T["CPU_WINDOW_S"], 30)
        self.assertEqual(lg.T["CPU_STEADY_MAX_PCT"], 50.0)
        self.assertGreater(lg.cpu_pct(10.0, 10.0), lg.T["CPU_STEADY_MAX_PCT"])
        self.assertLess(lg.cpu_pct(0.4, 10.0), lg.T["CPU_STEADY_MAX_PCT"])
        self.assertEqual(lg.T["DATA_MAX_MB"], 20.0)
        self.assertEqual(lg.T["BUNDLE_MAX_MB"], 250.0)
        self.assertGreater(lg.T["BUNDLE_MAX_MB"], 170.3)

    def test_every_budget_is_checked_in_the_scenario(self):
        src = SCRIPT.read_text(encoding="utf-8")
        for name in ("memory_peak", "memory_growth", "cpu_steady",
                     "data_size", "bundle_size"):
            self.assertIn(f'check("{name}"', src, name)
        # The scenario must use the monotonic helper, not a wall-clock sample.
        self.assertIn('measure_cpu_pct(pid, T["CPU_WINDOW_S"])', src)


class AdaptiveScenarios(unittest.TestCase):
    def test_parse_scenarios_defaults_and_subsets(self):
        self.assertEqual(lg.parse_scenarios(None), lg.ALL_SCENARIOS)
        self.assertEqual(lg.parse_scenarios(""), lg.ALL_SCENARIOS)
        self.assertEqual(lg.parse_scenarios("cold"), ("cold",))
        self.assertEqual(lg.parse_scenarios("cold, prep_wedge"), ("cold", "prep_wedge"))

    def test_parse_scenarios_rejects_unknown_or_empty(self):
        with self.assertRaises(ValueError):
            lg.parse_scenarios("bogus")
        with self.assertRaises(ValueError):
            lg.parse_scenarios(" , ")


if __name__ == "__main__":
    unittest.main()
