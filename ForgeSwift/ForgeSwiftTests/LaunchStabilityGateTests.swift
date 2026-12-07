// Pins the real launch path: no notification sheet at launch, leftover
// prep runs the 45–55s hold on every build, and the cap beats the 60s
// watchdog even when ingest hangs.
import XCTest
import UserNotifications
import ForgeCore
@testable import ForgeSwift

@MainActor
final class LaunchStabilityGateTests: XCTestCase {

    override func setUp() {
        super.setUp()
        AriaForgePrep.resetLeftoverSessionForTests()
    }

    override func tearDown() {
        AriaForgePrep.resetLeftoverSessionForTests()
        super.tearDown()
    }

    func testDisabledCycleTrackingSkipsNotificationCenterOnLaunch() {
        XCTAssertFalse(
            ForgeNotificationScheduler.shouldTouchCycleNotificationCenter(
                enabled: false,
                previouslyScheduled: false
            ),
            "MenstrualHealthStore.init must not XPC UNUserNotificationCenter when cycle tracking was never on"
        )
        XCTAssertTrue(
            ForgeNotificationScheduler.shouldTouchCycleNotificationCenter(
                enabled: true,
                previouslyScheduled: false
            )
        )
        XCTAssertTrue(
            ForgeNotificationScheduler.shouldTouchCycleNotificationCenter(
                enabled: false,
                previouslyScheduled: true
            ),
            "Turning tracking off still clears previously scheduled cycle ids"
        )
    }

    func testLaunchDoesNotPromptForNotificationPermission() {
        XCTAssertEqual(
            ForgeNotificationScheduler.authorizationIntent(
                status: .notDetermined,
                promptIfUndetermined: false
            ),
            .skipPrompt
        )
        XCTAssertEqual(
            ForgeNotificationScheduler.authorizationIntent(
                status: .notDetermined,
                promptIfUndetermined: true
            ),
            .prompt
        )
        XCTAssertEqual(
            ForgeNotificationScheduler.authorizationIntent(
                status: .authorized,
                promptIfUndetermined: false
            ),
            .alreadyGranted
        )
        XCTAssertEqual(
            ForgeNotificationScheduler.authorizationIntent(
                status: .denied,
                promptIfUndetermined: true
            ),
            .denied
        )
        XCTAssertEqual(
            ForgeNotificationScheduler.authorizationIntent(
                status: .provisional,
                promptIfUndetermined: false
            ),
            .alreadyGranted
        )
    }

    func testPrepHoldDefaultsOffAndCapBeatsWatchdog() {
        let coordinator = OnboardingCoordinator()
        XCTAssertFalse(coordinator.skipPrepHold)
        XCTAssertEqual(AriaForgePrep.floor, 45)
        XCTAssertEqual(AriaForgePrep.cap, 55)
        XCTAssertEqual(AriaForgePrep.watchdog, 60)
        XCTAssertLessThan(AriaForgePrep.cap, AriaForgePrep.watchdog)
        XCTAssertEqual(AriaForgePrepHandoff.onboardedKey, AppStore.onboardedDefaultsKey)
    }

    func testMainThreadSampleBudgetCoversGateWindows() {
        // FIRST_FRAME_MAX_S (8) + SAMPLE_WINDOWS × SAMPLE_WINDOW_S (4×3).
        XCTAssertEqual(LaunchFirstFrame.mainThreadSampleBudget, 20)
        XCTAssertEqual(LaunchPromptGate.firstFrameSettle, 8)
        XCTAssertLessThan(
            LaunchFirstFrame.mainThreadSampleBudget,
            AriaForgePrep.leftoverFailOpen + 1,
            "Leftover fail-open (24s) must stay after the sample budget"
        )
    }

    func testLeftoverCapUsesProcessRelativeClockNotMachineUptime() {
        AriaForgePrep.resetToProductionClockForTests()
        defer { AriaForgePrep.resetLeftoverSessionForTests() }
        let elapsed = AriaForgePrep.elapsedSinceProcessStartForTests()
        XCTAssertLessThan(
            elapsed,
            2,
            "Leftover remaining must be process-relative, not CI machine awake time"
        )
        let machine = ProcessInfo.processInfo.systemUptime
        if machine > 5 {
            XCTAssertLessThan(elapsed, machine - 2, "Machine systemUptime is not leftover elapsed")
        }
    }

    func testWatchdogCapFinishesEvenWhenWorkNeverReturns() async {
        let previousFlag = UserDefaults.standard.object(
            forKey: AriaForgePrepHandoff.interviewCompleteKey
        )
        let previousOnboarded = UserDefaults.standard.object(forKey: AppStore.onboardedDefaultsKey)
        defer {
            if let previousFlag {
                UserDefaults.standard.set(previousFlag, forKey: AriaForgePrepHandoff.interviewCompleteKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AriaForgePrepHandoff.interviewCompleteKey)
            }
            if let previousOnboarded {
                UserDefaults.standard.set(previousOnboarded, forKey: AppStore.onboardedDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppStore.onboardedDefaultsKey)
            }
        }

        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertTrue(store.needsForgePrep)

        let coordinator = OnboardingCoordinator()
        coordinator.prepClock = AriaForgePrepInstantClock()
        coordinator.skipPrepHold = false
        coordinator.prepWorkOverride = {
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
        coordinator.resumePrep(in: store)
        let deadline = Date().addingTimeInterval(2)
        while coordinator.isPrepping && Date() < deadline {
            await Task.yield()
        }
        XCTAssertFalse(coordinator.isPrepping)
        XCTAssertTrue(store.session.isOnboarded)
        XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
        XCTAssertFalse(store.needsForgePrep)
    }

    func testRestoreDoesNotFinishLeftoverPrep() {
        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        AriaForgePrepHandoff.validateFlag(
            isOnboarded: store.session.isOnboarded,
            isAuthenticated: store.session.isAuthenticated
        )
        XCTAssertTrue(store.needsForgePrep)
        XCTAssertTrue(AriaForgePrepHandoff.isInterviewComplete)
        XCTAssertFalse(store.session.isOnboarded)
    }

    func testFirstFrameRevealIsNotAThirtySecondHide() {
        XCTAssertFalse(
            ProcessInfo.processInfo.environment["FORGE_LAUNCH_LIGHT_ROOT"] == "1"
        )
        XCTAssertEqual(LaunchBrandField.markSide, 220)
    }

    func testKokoroOnlyStopAndIsSpeakingDoNotAllocateSynthesizer() {
        let presence = AriaPresence.shared
        presence.resetSynthesizerStorageForTests()
        XCTAssertNil(presence.synthesizerStorageForTests)

        presence.stopSpeaking()
        XCTAssertNil(
            presence.synthesizerStorageForTests,
            "stopSpeaking must use synthesizerStorage?, not the lazy getter"
        )
        XCTAssertFalse(presence.isSpeaking)

        XCTAssertFalse(presence.appleSynthesizerIsSpeaking)
        XCTAssertNil(
            presence.synthesizerStorageForTests,
            "isSpeaking must return false when storage is nil, without allocating"
        )
    }

    func testAriaPresenceNeverPlaysAppleFallbackVoice() {
        let presence = AriaPresence.shared
        presence.resetSynthesizerStorageForTests()
        let previousMute = AriaSpokenMute.isMuted
        AriaSpokenMute.isMuted = false
        defer {
            AriaSpokenMute.isMuted = previousMute
            presence.resetSynthesizerStorageForTests()
            presence.stopSpeaking()
        }

        XCTAssertFalse(
            AriaPresence.appleFallbackPlaybackEnabled,
            "Kokoro-82M is ARIA's only voice — AVSpeechSynthesizer must not play"
        )
        presence.speak("Kokoro-82M is the only voice.")
        XCTAssertNil(
            presence.synthesizerStorageForTests,
            "speak() must not allocate AVSpeechSynthesizer as an Apple fallback"
        )
        XCTAssertFalse(presence.appleSynthesizerIsSpeaking)
        presence.stopSpeaking()
        XCTAssertNil(presence.synthesizerStorageForTests)
    }

    func testNeedsPrepShortCircuitsOnboardedWithoutInterviewPlist() {
        AriaForgePrepHandoff.markInterviewComplete()
        defer { AriaForgePrepHandoff.clearInterviewComplete() }
        XCTAssertFalse(
            AriaForgePrepHandoff.needsPrep(isOnboarded: true, isAuthenticated: true),
            "Cold Home must not read the interview plist on the first body"
        )
        XCTAssertFalse(
            AriaForgePrepHandoff.needsPrep(isOnboarded: false, isAuthenticated: false)
        )
        XCTAssertTrue(
            AriaForgePrepHandoff.needsPrep(isOnboarded: false, isAuthenticated: true)
        )
    }

    func testLeftoverPrepFirstCommitIsForgePrepNotBrandField() {
        XCTAssertTrue(LaunchFirstCommit.leftoverPrepPending(needsForgePrep: true))
        XCTAssertFalse(LaunchFirstCommit.leftoverPrepPending(needsForgePrep: false))
        XCTAssertEqual(
            LaunchFirstCommit.surface(leftoverPrep: true, revealRoot: false),
            .forgePrep,
            "Wedged prep must draw AriaForgePrep before afterPaint / splash"
        )
        XCTAssertEqual(
            LaunchFirstCommit.surface(leftoverPrep: false, revealRoot: false),
            .brandField
        )
        XCTAssertEqual(
            LaunchFirstCommit.surface(leftoverPrep: false, revealRoot: true),
            .routed
        )
        XCTAssertFalse(
            LaunchFirstCommit.splashCoversFirstCommit(leftoverPrep: true),
            "ForgeSplashScreen is the brand field — it must not cover leftover prep"
        )
        XCTAssertTrue(LaunchFirstCommit.splashCoversFirstCommit(leftoverPrep: false))

        let coordinator = OnboardingCoordinator()
        XCTAssertEqual(coordinator.prepStage, .profile)
        XCTAssertEqual(coordinator.prepStage.eyebrow, "Prepping Forge")
        XCTAssertFalse(coordinator.prepStage.headline.isEmpty)
        XCTAssertFalse(coordinator.prepStage.detail(healthConnected: false).isEmpty)
        XCTAssertEqual(AriaForgePrep.Stage.profile.eyebrow, "Prepping Forge")
        XCTAssertEqual(AriaForgePrep.Stage.profile.headline, "Loading your profile")
    }

    func testLeftoverFailOpenBeatsWatchdogWithMargin() {
        XCTAssertEqual(AriaForgePrep.floor, 45)
        XCTAssertEqual(AriaForgePrep.cap, 55)
        XCTAssertEqual(AriaForgePrep.watchdog, 60)
        XCTAssertEqual(AriaForgePrep.leftoverFailOpen, 24)
        // Origin slop (dyld / AppStore init) plus the harness's 2s poll
        // must still leave real margin under PREP_WATCHDOG_S. The old
        // watchdog-12 (48s) path ended near 57s.
        XCTAssertLessThan(AriaForgePrep.leftoverFailOpen + 8 + 2, AriaForgePrep.watchdog)
        XCTAssertLessThan(AriaForgePrep.leftoverFailOpen, AriaForgePrep.watchdog - 20)
        // Process-handoff retries are 8 × 2s after leftoverFailOpen.
        XCTAssertLessThan(AriaForgePrep.leftoverFailOpen + 16 + 8, AriaForgePrep.watchdog)

        let atProcessStart = AriaForgePrep.leftoverRemaining(
            requested: AriaForgePrep.cap,
            elapsed: 0
        )
        XCTAssertEqual(atProcessStart, AriaForgePrep.leftoverFailOpen)
        XCTAssertLessThan(atProcessStart, AriaForgePrep.watchdog)

        let afterTenSeconds = AriaForgePrep.leftoverRemaining(
            requested: AriaForgePrep.cap,
            elapsed: 10
        )
        XCTAssertEqual(afterTenSeconds, AriaForgePrep.leftoverFailOpen - 10)
        XCTAssertLessThan(afterTenSeconds + 10 + 8 + 2, AriaForgePrep.watchdog)

        let injected = AriaForgePrep.leftoverRemaining(requested: 0.05, elapsed: 0)
        XCTAssertEqual(injected, 0.05)
    }

    func testLeftoverTimeoutArmsWithoutRestoredAuth() async {
        AriaForgePrep.resetLeftoverSessionForTests()
        defer { AriaForgePrep.resetLeftoverSessionForTests() }

        let store = AppStore()
        store.session.isAuthenticated = false
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertFalse(store.needsForgePrep)

        AriaForgePrep.armLeftoverTimeout(store: store, after: 0.05)
        let deadline = Date().addingTimeInterval(2)
        while AriaForgePrepHandoff.isInterviewComplete && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
        XCTAssertFalse(store.session.isOnboarded)
        XCTAssertEqual(store.launchRootDestination, .authWelcome)
    }

    func testLeftoverTimeoutWithoutSessionDoesNotSkipAuth() async {
        AriaForgePrep.resetLeftoverSessionForTests()
        defer { AriaForgePrep.resetLeftoverSessionForTests() }

        let store = AppStore()
        store.session.isAuthenticated = false
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertEqual(store.launchRootDestination, .authWelcome)

        // Injected duration — not the 55s product cap.
        AriaForgePrep.armLeftoverTimeout(store: store, after: 0.05)
        let deadline = Date().addingTimeInterval(2)
        while AriaForgePrepHandoff.isInterviewComplete && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
        XCTAssertFalse(store.session.isAuthenticated)
        XCTAssertFalse(store.session.isOnboarded)
        XCTAssertFalse(store.needsForgePrep)
        XCTAssertEqual(
            store.launchRootDestination,
            .authWelcome,
            "Leftover fail-open must clear the prep hang, not skip sign-in"
        )
        XCTAssertNotEqual(store.launchRootDestination, .home)
    }

    func testStaleSessionV1AloneDoesNotAuthenticateOutsideHarnessPath() {
        let client = ForgeAuthClient.shared
        let previousOverride = client.devOverrideEnabled
        let previousAuth = UserDefaults.standard.object(forKey: AppStore.authDefaultsKey)
        let previousOnboarded = UserDefaults.standard.object(forKey: AppStore.onboardedDefaultsKey)
        let previousInterview = UserDefaults.standard.object(
            forKey: AriaForgePrepHandoff.interviewCompleteKey
        )
        defer {
            client.devOverrideEnabled = previousOverride
            if previousOverride {
                _ = client.installTestReadySessionIfNeeded()
            }
            if let previousAuth {
                UserDefaults.standard.set(previousAuth, forKey: AppStore.authDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppStore.authDefaultsKey)
            }
            if let previousOnboarded {
                UserDefaults.standard.set(previousOnboarded, forKey: AppStore.onboardedDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppStore.onboardedDefaultsKey)
            }
            if let previousInterview {
                UserDefaults.standard.set(
                    previousInterview,
                    forKey: AriaForgePrepHandoff.interviewCompleteKey
                )
            } else {
                UserDefaults.standard.removeObject(
                    forKey: AriaForgePrepHandoff.interviewCompleteKey
                )
            }
            UserDefaults.standard.synchronize()
        }

        // Outside the test-ready / harness path: no auto-minted tester.
        client.devOverrideEnabled = false
        client.signOut()
        UserDefaults.standard.set(false, forKey: AppStore.onboardedDefaultsKey)
        UserDefaults.standard.set(true, forKey: AppStore.authDefaultsKey)
        UserDefaults.standard.synchronize()
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertTrue(
            AriaForgePrepHandoff.readBool(AppStore.authDefaultsKey),
            "Fixture: leftover forge.auth.session.v1 is YES"
        )
        XCTAssertNil(client.session)

        let store = AppStore()
        XCTAssertFalse(
            store.session.isAuthenticated,
            "Stale forge.auth.session.v1 alone must not authenticate outside harness"
        )
        XCTAssertNil(ForgeAuthClient.shared.session)
        XCTAssertFalse(store.session.isOnboarded)
        XCTAssertEqual(store.launchRootDestination, .authWelcome)
        XCTAssertNotEqual(store.launchRootDestination, .home)
    }

    func testLeftoverTimeoutFinishesWhenHoldNeverStarts() async {
        AriaForgePrep.resetLeftoverSessionForTests()
        defer { AriaForgePrep.resetLeftoverSessionForTests() }

        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertTrue(store.needsForgePrep)

        AriaForgePrep.armLeftoverTimeout(store: store, after: 0.05)
        // Flush clears interview off-actor so needsForgePrep goes false
        // before finishForgePrep hops isOnboarded. Wait on isOnboarded;
        // do not `await` inside XCTAssert (autoclosure) or to the right of `||`.
        let deadline = Date().addingTimeInterval(2)
        var onboarded = false
        while Date() < deadline {
            onboarded = store.session.isOnboarded
            if onboarded { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(onboarded)
        XCTAssertFalse(store.needsForgePrep)
        XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
    }

    func testLeftoverTimeoutFlushesHandoffOffMainActor() {
        AriaForgePrep.resetLeftoverSessionForTests()
        let previousOnboarded = UserDefaults.standard.object(forKey: AppStore.onboardedDefaultsKey)
        defer {
            AriaForgePrep.resetLeftoverSessionForTests()
            if let previousOnboarded {
                UserDefaults.standard.set(previousOnboarded, forKey: AppStore.onboardedDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppStore.onboardedDefaultsKey)
            }
            UserDefaults.standard.synchronize()
        }

        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertTrue(store.needsForgePrep)

        AriaForgePrep.armLeftoverTimeout(store: store, after: 0.05)
        // Block the main thread so finishForgePrep cannot hop back.
        // The detached fail-open must still flush the launch-gate plist.
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(
            AriaForgePrepHandoff.isInterviewComplete,
            "Leftover fail-open must flush CFPreferences without waiting on MainActor"
        )
        XCTAssertTrue(
            AriaForgePrepHandoff.readBool(AppStore.onboardedDefaultsKey),
            "Authenticated leftover fail-open marks onboarded on disk"
        )
    }

    func testWatchdogExitsPrepWhileKokoroSheetIsShowing() {
        AriaForgePrep.resetLeftoverSessionForTests()
        let previousOnboarded = UserDefaults.standard.object(forKey: AppStore.onboardedDefaultsKey)
        let gate = AriaKokoroVoiceGate.shared
        let previousPrompt = gate.showPrompt
        defer {
            gate.showPrompt = previousPrompt
            AriaForgePrep.resetLeftoverSessionForTests()
            if let previousOnboarded {
                UserDefaults.standard.set(previousOnboarded, forKey: AppStore.onboardedDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppStore.onboardedDefaultsKey)
            }
            UserDefaults.standard.synchronize()
        }

        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertTrue(store.needsForgePrep)

        // Wedge: Kokoro 210 MB sheet is up. The 60s deadline must still
        // flush off-main. Injected `after: 0.05` is the existing leftover
        // hop — the tree has no fake clock for DispatchSourceTimer.
        gate.showPrompt = true
        AriaForgePrep.armWatchdogTimer(store: store, after: 0.05)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(
            AriaForgePrepHandoff.isInterviewComplete,
            "Prep watchdog must flush the handoff while the Kokoro sheet is showing"
        )
        XCTAssertTrue(
            AriaForgePrepHandoff.readBool(AppStore.onboardedDefaultsKey),
            "Authenticated leftover watchdog marks onboarded on disk at or before 60s"
        )
        XCTAssertGreaterThanOrEqual(AriaForgePrep.lastWatchdogFireElapsedForTests, 0)
        XCTAssertGreaterThanOrEqual(
            AriaForgePrep.lastWatchdogExitElapsedForTests,
            AriaForgePrep.lastWatchdogFireElapsedForTests
        )
        XCTAssertLessThan(
            AriaForgePrep.lastWatchdogExitElapsedForTests - AriaForgePrep.lastWatchdogFireElapsedForTests,
            0.2,
            "watchdog exit must not wait on MainActor"
        )
    }

    /// Cold launch gate, run 46490507866: a fresh install (Debug simulator
    /// tester session, interview at Name) reached Home ~60s after launch
    /// with no input. The process-start prep watchdog finished prep with no
    /// interview handoff pending. It must leave an in-progress interview alone.
    func testWatchdogDoesNotFinishOnboardingWhileInterviewIsInProgress() async {
        let previousOnboarded = UserDefaults.standard.object(forKey: AppStore.onboardedDefaultsKey)
        defer {
            AriaForgePrep.resetLeftoverSessionForTests()
            if let previousOnboarded {
                UserDefaults.standard.set(previousOnboarded, forKey: AppStore.onboardedDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppStore.onboardedDefaultsKey)
            }
            UserDefaults.standard.synchronize()
        }

        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.clearInterviewComplete()
        XCTAssertFalse(store.needsForgePrep)
        XCTAssertEqual(store.launchRootDestination, .onboarding)

        // Injected `after: 0.05` stands in for the 60s product deadline.
        AriaForgePrep.armWatchdogTimer(store: store, after: 0.05)
        let deadline = Date().addingTimeInterval(2)
        while AriaForgePrep.lastWatchdogExitElapsedForTests < 0 && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        // Give a MainActor finishForgePrep hop, if one was scheduled, time to land.
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertGreaterThanOrEqual(
            AriaForgePrep.lastWatchdogFireElapsedForTests,
            0,
            "watchdog must have fired for this test to mean anything"
        )
        XCTAssertFalse(store.session.isOnboarded, "watchdog must not finish an interview the person is still in")
        XCTAssertEqual(store.launchRootDestination, .onboarding)
        XCTAssertFalse(
            AriaForgePrepHandoff.readBool(AppStore.onboardedDefaultsKey, forceDisk: true),
            "watchdog must not mark onboarded on disk, or the next launch opens Home"
        )
        XCTAssertFalse(
            AriaForgePrep.leftoverHasFailedOpen(),
            "a later real prep must still run its 45–55s hold"
        )
    }

    func testKokoroPromptDoesNotPresentDuringLeftoverPrep() async {
        AriaForgePrep.resetLeftoverSessionForTests()
        let gate = AriaKokoroVoiceGate.shared
        let previousPrompt = gate.showPrompt
        defer {
            gate.showPrompt = previousPrompt
            AriaForgePrep.resetLeftoverSessionForTests()
        }

        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertTrue(store.needsForgePrep)

        gate.showPrompt = false
        await gate.refresh(presentPrompt: true)
        XCTAssertFalse(
            gate.showPrompt,
            "210 MB download prompt must not present during leftover prep"
        )
        XCTAssertFalse(gate.isDownloading)
    }
}
