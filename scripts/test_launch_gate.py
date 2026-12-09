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
            raise AssertionError("first-frame loop asked for a capture past the script")
        item = script[pos["i"]]
        pos["i"] += 1
        return {"dominant": item["dominant"], "diff": item["diff"], "end": item["end"]}

    frame_at, records = lg.collect_first_frame(
        now,
        capture,
        deadline=deadline,
        consecutive=consecutive,
        blank_share=lg.T["BLANK_DOMINANT_SHARE"],
        diff_min=lg.T["FRAME_DIFF_MIN_SHARE"],
    )
    return frame_at, records, pos["i"]


def _fails_main_thread_cap(busy):
    return busy > lg.T["MAIN_THREAD_BLOCK_MAX_S"]


class MainThreadAfterMain(unittest.TestCase):
    """Recorded `sample` shapes from the 2026-12-08 launch-stability diagnosis.

    main scores the first main-thread block and counts dyld before main()
    as busy. On kill_relaunch that block is pre-main dyld
    (`blockOnSynchronousEvent`, 0 idle) and the whole 3s window is busy.
    Dropping those samples can score the same window under the 2.0s cap.
    The gate keeps the busy score. The looser number is only on
    `diagnostic_excluding_pre_main_s`.
    """

    def test_recorded_kill_relaunch_pre_main_block_still_fails_the_cap(self):
        # #578 run 46816810852 sample-kill_relaunch-0: header 25634 is
        # pre-main dyld; the following 1162-sample block has 102 samples
        # under main. Scoring only those 102 is about 0.26s and would pass.
        # main scores the first block as 3.0s and fails.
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
        measured = lg.parse_main_thread_busy(text, 3.0)
        busy, total, idle = measured
        self.assertEqual(measured.blocks, 2)
        self.assertEqual(idle, 0)
        self.assertEqual(total, 25634)
        self.assertEqual(busy, 3.0)
        self.assertTrue(_fails_main_thread_cap(busy))
        self.assertAlmostEqual(measured.diagnostic_excluding_pre_main_s, 102 / 1162 * 3.0)
        self.assertFalse(_fails_main_thread_cap(measured.diagnostic_excluding_pre_main_s))
        self.assertGreater(measured.pre_main, 0)

    def test_dyld_sibling_before_main_counts_as_busy(self):
        # #590 run 47702259876 sample-kill_relaunch-0: one block, 932 samples
        # on the pre-main dyld branch and 89 under main. Excluding the 932
        # is about 0.26s. main counts them busy, so the window is 3.0s.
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
        measured = lg.parse_main_thread_busy(text, 3.0)
        busy, total, idle = measured
        self.assertEqual(total, 1021)
        self.assertEqual(idle, 0)
        self.assertEqual(busy, 3.0)
        self.assertTrue(_fails_main_thread_cap(busy))
        self.assertAlmostEqual(measured.diagnostic_excluding_pre_main_s, 89 / 1021 * 3.0)
        self.assertEqual(measured.pre_main, 932)

    def test_later_idle_blocks_do_not_dilute_a_pre_main_stall(self):
        # Pooling the two post-main blocks is 60/300 of the window (0.6s)
        # and would pass. The pre-main block is the whole window and fails.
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
        measured = lg.parse_main_thread_busy(text, 3.0)
        busy, total, idle = measured
        self.assertEqual(measured.blocks, 3)
        self.assertEqual(total, 3000)
        self.assertEqual(idle, 0)
        self.assertEqual(busy, 3.0)
        self.assertTrue(_fails_main_thread_cap(busy))
        self.assertAlmostEqual(measured.diagnostic_excluding_pre_main_s, 60 / 300 * 3.0)

    def test_later_busy_block_is_not_hidden_by_an_idle_first_block(self):
        # main reads only the first block, which is an idle run loop (0s)
        # and would pass. A later block of app work is the whole window.
        # The worst block is the gate score, so this fails the 2.0s cap.
        text = (
            "Call graph:\n"
            "    300 Thread_1: Main Thread\n"
            "    + 300 main  (in ForgeSwift)\n"
            "    +   300 CFRunLoopRun\n"
            "    +     300 mach_msg2_trap\n"
            "    80 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)\n"
            "    + 80 main  (in ForgeSwift)\n"
            "    +   80 ForgeSwiftApp.init()  (in ForgeSwift)\n"
            "    4 Thread_9\n"
        )
        measured = lg.parse_main_thread_busy(text, 3.0)
        busy, total, idle = measured
        self.assertEqual(measured.blocks, 2)
        self.assertEqual(total, 80)
        self.assertEqual(idle, 0)
        self.assertEqual(busy, 3.0)
        self.assertTrue(_fails_main_thread_cap(busy))
        self.assertAlmostEqual(measured.diagnostic_excluding_pre_main_s, 80 / 380 * 3.0)
        self.assertFalse(_fails_main_thread_cap(measured.diagnostic_excluding_pre_main_s))

    def test_pure_pre_main_dyld_window_scores_the_full_window(self):
        # A window that never reaches main() or the run loop is a startup
        # stall. Scoring it 0.0 would let that stall pass the gate.
        text = (
            "Call graph:\n"
            "    25634 Thread_158663: Main Thread\n"
            "    + 25634 start  (in dyld) + 6596\n"
            "    +   21487 dyld4::RemoteNotificationResponder::blockOnSynchronousEvent(unsigned int)  (in dyld)\n"
            "    +     21487 mach_msg2_trap  (in dyld)\n"
            "    4 Thread_9\n"
        )
        measured = lg.parse_main_thread_busy(text, 3.0)
        busy, total, idle = measured
        self.assertEqual(idle, 0)
        self.assertEqual(total, 25634)
        self.assertEqual(busy, 3.0)
        self.assertEqual(measured.blocks, 1)
        self.assertEqual(measured.pre_main, 25634)
        self.assertEqual(measured.diagnostic_excluding_pre_main_s, 0.0)
        self.assertTrue(_fails_main_thread_cap(busy))

    def test_scenario_compares_the_worst_block_to_the_cap(self):
        scenario = SCRIPT.read_text(encoding="utf-8").split("def run_scenario", 1)[1]
        compared = scenario.split('check("main_thread"', 1)[1].split("\n", 1)[0]
        self.assertIn("worst = max(worst, busy)", scenario)
        self.assertIn("worst <= T[\"MAIN_THREAD_BLOCK_MAX_S\"]", compared)
        self.assertNotIn("diagnostic_excluding_pre_main", compared)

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


def _passes_first_frame(frame_at, deadline=8.0):
    return frame_at is not None and frame_at <= deadline


class FirstFrameInFlight(unittest.TestCase):
    """Capture sequences from the first_frame failures in the diagnosis.

    The 8.0s limit and the 2-consecutive rule stay. A capture counts only
    when it starts before the deadline, and the credited time is the first
    qualifier's finish. Crediting an in-flight capture's start, or taking
    a confirming capture after the deadline, would pass a frame main rejects.
    """

    def test_capture_that_returns_after_the_deadline_does_not_pass(self):
        # #613 run 47760485743 cold/first_frame: a qualifying capture started
        # at 0.20s and returned at 12.0s (diff 0.955, dominant 0.285).
        # Crediting 0.20s would pass. main does not start the confirming
        # capture after the deadline, so the run never completes.
        frame_at, records, calls = _drive_frames([
            {"start": 0.20, "end": 12.0, "dominant": 0.285, "diff": 0.955},
            {"start": 12.05, "end": 13.10, "dominant": 0.280, "diff": 0.960},
        ])
        self.assertEqual(calls, 1)
        self.assertEqual(len(records), 1)
        self.assertTrue(records[0]["qualifies"])
        self.assertAlmostEqual(records[0]["end"], 12.0)
        self.assertIsNone(frame_at)
        self.assertFalse(_passes_first_frame(frame_at))

    def test_confirming_capture_after_the_deadline_does_not_pass(self):
        # #603 run 47719898268 prep_wedge/first_frame: an earlier capture
        # missed, the next finished at 8.3s, and the confirming one would
        # start at 8.4s. main does not take that capture.
        frame_at, records, calls = _drive_frames([
            {"start": 0.30, "end": 3.50, "dominant": 0.990, "diff": 0.04},
            {"start": 3.50, "end": 8.30, "dominant": 0.730, "diff": 0.965},
            {"start": 8.40, "end": 9.10, "dominant": 0.730, "diff": 0.960},
        ])
        self.assertEqual(calls, 2)
        self.assertFalse(records[0]["qualifies"])
        self.assertTrue(records[1]["qualifies"])
        self.assertGreater(records[1]["end"], 8.0)
        self.assertIsNone(frame_at)
        self.assertFalse(_passes_first_frame(frame_at))

    def test_pair_that_finishes_inside_the_window_keeps_the_finish_time(self):
        frame_at, records, calls = _drive_frames([
            {"start": 0.40, "end": 1.40, "dominant": 0.40, "diff": 0.80},
            {"start": 1.40, "end": 2.20, "dominant": 0.41, "diff": 0.81},
        ])
        self.assertEqual(calls, 2)
        self.assertEqual(len(records), 2)
        self.assertAlmostEqual(frame_at, 1.40)
        self.assertTrue(_passes_first_frame(frame_at))

    def test_second_capture_started_inside_the_window_keeps_the_first_finish(self):
        # The confirming capture starts at 6.0s, before the deadline, and
        # returns at 9.5s. main still credits the first finish (6.0s).
        frame_at, records, calls = _drive_frames([
            {"start": 0.50, "end": 6.00, "dominant": 0.40, "diff": 0.80},
            {"start": 6.00, "end": 9.50, "dominant": 0.41, "diff": 0.81},
        ])
        self.assertEqual(calls, 2)
        self.assertAlmostEqual(frame_at, 6.00)
        self.assertNotAlmostEqual(frame_at, 0.50)
        self.assertTrue(_passes_first_frame(frame_at))
        self.assertTrue(all(r["end"] - r["start"] >= 0 for r in records))

    def test_nonqualifying_capture_does_not_pass(self):
        frame_at, records, calls = _drive_frames([
            {"start": 0.20, "end": 12.0, "dominant": 0.999, "diff": 0.01},
        ])
        self.assertEqual(calls, 1)
        self.assertEqual(len(records), 1)
        self.assertFalse(records[0]["qualifies"])
        self.assertIsNone(frame_at)
        self.assertFalse(_passes_first_frame(frame_at))

    def test_capture_that_starts_at_the_deadline_is_not_taken(self):
        frame_at, records, calls = _drive_frames([
            {"start": 8.0, "end": 9.0, "dominant": 0.20, "diff": 0.90},
        ])
        self.assertEqual(calls, 0)
        self.assertEqual(records, [])
        self.assertIsNone(frame_at)
        self.assertFalse(_passes_first_frame(frame_at))

    def test_confirmation_that_is_not_an_app_frame_fails(self):
        frame_at, records, calls = _drive_frames([
            {"start": 0.20, "end": 1.20, "dominant": 0.285, "diff": 0.955},
            {"start": 1.20, "end": 8.0, "dominant": 0.999, "diff": 0.01},
        ])
        self.assertEqual(calls, 2)
        self.assertIsNone(frame_at)
        self.assertTrue(records[0]["qualifies"])
        self.assertFalse(records[1]["qualifies"])
        self.assertFalse(_passes_first_frame(frame_at))

    def test_scenario_requires_the_finish_time_inside_the_deadline(self):
        scenario = SCRIPT.read_text(encoding="utf-8").split("def run_scenario", 1)[1]
        compared = scenario.split('check("first_frame"', 1)[1].split("\n", 1)[0]
        self.assertIn(
            "frame_at is not None and frame_at <= T[\"FIRST_FRAME_MAX_S\"]",
            compared,
        )


if __name__ == "__main__":
    unittest.main()
