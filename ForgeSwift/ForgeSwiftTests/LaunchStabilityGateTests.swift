// Pins the real launch path: no notification sheet at launch, leftover
// prep runs the 45–55s hold on every build, and the cap beats the 60s
// watchdog even when ingest hangs.
import XCTest
import Combine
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
        // Repeat the cap check. Awaiting `resumePrep` follows the injected
        // clock. 30s is only a hang guard; a pass finishes in milliseconds.
        for iteration in 1...20 {
            AriaForgePrep.resetLeftoverSessionForTests()
            store.session.isAuthenticated = true
            store.session.isOnboarded = false
            AriaForgePrepHandoff.markInterviewComplete()
            XCTAssertTrue(store.needsForgePrep)

            let coordinator = OnboardingCoordinator()
            let clock = AriaForgePrepInstantClock()
            coordinator.prepClock = clock
            coordinator.skipPrepHold = false
            // Park until after the cap. A 60s Task.sleep is wall-clock work,
            // and a Date()+2s yield poll shares the main actor with the hold.
            let hang = HungPrepWork()
            coordinator.prepWorkOverride = { await hang.park() }
            let prep = coordinator.resumePrep(in: store)
            guard await awaitWithinHangGuard(
                prep,
                test: "testWatchdogCapFinishesEvenWhenWorkNeverReturns",
                iteration: iteration
            ) else { return }

            XCTAssertNotNil(prep)
            XCTAssertFalse(
                hang.finished,
                "Cap must open the shell while prep work is still parked"
            )
            XCTAssertGreaterThanOrEqual(clock.elapsed, AriaForgePrep.leftoverWatchdog)
            XCTAssertLessThan(clock.elapsed, AriaForgePrep.leftoverWatchdog + AriaForgePrep.tick)
            XCTAssertFalse(coordinator.isPrepping)
            XCTAssertTrue(store.session.isOnboarded)
            XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
            XCTAssertFalse(store.needsForgePrep)
            print("watchdog-cap iteration \(iteration) elapsed=\(clock.elapsed) prepping=\(coordinator.isPrepping)")

            hang.release()
            var spins = 0
            while !hang.finished && spins < 64 {
                await Task.yield()
                spins += 1
            }
        }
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
        for iteration in 1...20 {
            AriaForgePrep.resetLeftoverSessionForTests()
            store.session.isAuthenticated = false
            store.session.isOnboarded = false
            AriaForgePrepHandoff.markInterviewComplete()
            XCTAssertFalse(store.needsForgePrep)

            // `after: 0` is the existing injected hop. The 30s bound is a
            // hang guard; a healthy hop finishes on the next queue turn.
            let finished = AriaForgePrep.armLeftoverTimeout(store: store, after: 0)
            guard await awaitWithinHangGuard(
                finished,
                test: "testLeftoverTimeoutArmsWithoutRestoredAuth",
                iteration: iteration
            ) else { return }
            XCTAssertNotNil(finished)
            XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
            XCTAssertFalse(store.session.isOnboarded)
            XCTAssertEqual(store.launchRootDestination, .authWelcome)
            print("leftover-no-auth iteration \(iteration) destination=\(store.launchRootDestination)")
        }
    }

    func testLeftoverTimeoutWithoutSessionDoesNotSkipAuth() async {
        AriaForgePrep.resetLeftoverSessionForTests()
        defer { AriaForgePrep.resetLeftoverSessionForTests() }

        let store = AppStore()
        for iteration in 1...20 {
            AriaForgePrep.resetLeftoverSessionForTests()
            store.session.isAuthenticated = false
            store.session.isOnboarded = false
            AriaForgePrepHandoff.markInterviewComplete()
            XCTAssertEqual(store.launchRootDestination, .authWelcome)

            // Injected hop — not the 55s product cap.
            let finished = AriaForgePrep.armLeftoverTimeout(store: store, after: 0)
            guard await awaitWithinHangGuard(
                finished,
                test: "testLeftoverTimeoutWithoutSessionDoesNotSkipAuth",
                iteration: iteration
            ) else { return }
            XCTAssertNotNil(finished)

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
            print("leftover-keep-auth iteration \(iteration) destination=\(store.launchRootDestination)")
        }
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
        for iteration in 1...20 {
            AriaForgePrep.resetLeftoverSessionForTests()
            store.session.isAuthenticated = true
            store.session.isOnboarded = false
            AriaForgePrepHandoff.markInterviewComplete()
            XCTAssertTrue(store.needsForgePrep)

            // Await the hop. Flush still clears interview off-actor before
            // finishForgePrep sets isOnboarded. 30s is a hang guard only.
            let finished = AriaForgePrep.armLeftoverTimeout(store: store, after: 0)
            guard await awaitWithinHangGuard(
                finished,
                test: "testLeftoverTimeoutFinishesWhenHoldNeverStarts",
                iteration: iteration
            ) else { return }
            XCTAssertNotNil(finished)
            XCTAssertTrue(store.session.isOnboarded)
            XCTAssertFalse(store.needsForgePrep)
            XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
            print("leftover-finish iteration \(iteration) onboarded=\(store.session.isOnboarded)")
        }
    }

    func testLeftoverTimeoutFlushesHandoffOffMainActor() async {
        AriaForgePrep.resetLeftoverSessionForTests()
        let previousOnboarded = UserDefaults.standard.object(forKey: AppStore.onboardedDefaultsKey)
        defer {
            AriaForgePrep.failOpenObservedOffMainForTests = nil
            AriaForgePrep.resetLeftoverSessionForTests()
            if let previousOnboarded {
                UserDefaults.standard.set(previousOnboarded, forKey: AppStore.onboardedDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppStore.onboardedDefaultsKey)
            }
            UserDefaults.standard.synchronize()
        }

        let store = AppStore()
        for iteration in 1...20 {
            AriaForgePrep.resetLeftoverSessionForTests()
            store.session.isAuthenticated = true
            store.session.isOnboarded = false
            AriaForgePrepHandoff.markInterviewComplete()
            XCTAssertTrue(store.needsForgePrep)

            // Block the main thread until the off-main flush signals.
            // finishForgePrep cannot hop back until wait returns.
            let flushed = DispatchSemaphore(value: 0)
            AriaForgePrep.failOpenObservedOffMainForTests = { flushed.signal() }
            let finished = AriaForgePrep.armLeftoverTimeout(store: store, after: 0)
            XCTAssertNotNil(finished)
            guard waitForOffMainFlush(
                flushed,
                test: "testLeftoverTimeoutFlushesHandoffOffMainActor",
                iteration: iteration
            ) else { return }
            XCTAssertFalse(
                AriaForgePrepHandoff.isInterviewComplete,
                "Leftover fail-open must flush CFPreferences without waiting on MainActor"
            )
            XCTAssertTrue(
                AriaForgePrepHandoff.readBool(AppStore.onboardedDefaultsKey),
                "Authenticated leftover fail-open marks onboarded on disk"
            )
            print("leftover-off-main iteration \(iteration) interview=\(AriaForgePrepHandoff.isInterviewComplete)")
            guard await awaitWithinHangGuard(
                finished,
                test: "testLeftoverTimeoutFlushesHandoffOffMainActor",
                iteration: iteration
            ) else { return }
        }
    }

    func testWatchdogExitsPrepWhileKokoroSheetIsShowing() async {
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
        gate.showPrompt = true
        for iteration in 1...20 {
            AriaForgePrep.resetLeftoverSessionForTests()
            store.session.isAuthenticated = true
            store.session.isOnboarded = false
            AriaForgePrepHandoff.markInterviewComplete()
            XCTAssertTrue(store.needsForgePrep)

            // Wedge: Kokoro 210 MB sheet is up. The 60s deadline must still
            // flush off-main. `after: 0` is the existing injected hop. The
            // semaphore blocks main until that flush, so the hop cannot be
            // what wrote the plist.
            let flushed = DispatchSemaphore(value: 0)
            AriaForgePrep.failOpenObservedOffMainForTests = { flushed.signal() }
            let finished = AriaForgePrep.armWatchdogTimer(store: store, after: 0)
            XCTAssertNotNil(finished)
            guard waitForOffMainFlush(
                flushed,
                test: "testWatchdogExitsPrepWhileKokoroSheetIsShowing",
                iteration: iteration
            ) else { return }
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
            let delta = AriaForgePrep.lastWatchdogExitElapsedForTests
                - AriaForgePrep.lastWatchdogFireElapsedForTests
            XCTAssertLessThan(
                delta,
                0.2,
                "watchdog exit must not wait on MainActor"
            )
            print("watchdog-off-main iteration \(iteration) delta=\(String(format: "%.3f", delta))")
            guard await awaitWithinHangGuard(
                finished,
                test: "testWatchdogExitsPrepWhileKokoroSheetIsShowing",
                iteration: iteration
            ) else { return }
        }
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

        // `after: 0` stands in for the 60s product deadline. With nothing
        // pending there is no MainActor hop, so the returned task finishes
        // only if the early return calls `whenMainHopFinishes` (else the
        // hang guard fails). Without the guard the task finishes after
        // finishForgePrep, and the asserts below catch that instead.
        let finished = AriaForgePrep.armWatchdogTimer(store: store, after: 0)
        XCTAssertNotNil(finished)
        guard await awaitWithinHangGuard(
            finished,
            test: "testWatchdogDoesNotFinishOnboardingWhileInterviewIsInProgress",
            iteration: 1
        ) else { return }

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

    /// Hang guard only. A healthy iteration finishes in milliseconds, so
    /// this 30s bound is not a timing assertion and does not flap.
    private func awaitWithinHangGuard(
        _ task: Task<Void, Never>?,
        test: String,
        iteration: Int,
        file: StaticString = #file,
        line: UInt = #line
    ) async -> Bool {
        let expectation = XCTestExpectation(description: "\(test) iteration \(iteration)")
        Task { @MainActor in
            await task?.value
            expectation.fulfill()
        }
        let result = await withCheckedContinuation { (cont: CheckedContinuation<XCTWaiter.Result, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: XCTWaiter.wait(for: [expectation], timeout: 30))
            }
        }
        if result != .completed {
            XCTFail(
                "\(test) iteration \(iteration) hung past the 30s hang guard",
                file: file,
                line: line
            )
            return false
        }
        return true
    }

    /// Blocks the main thread until the off-main flush signals. The signal
    /// does not need the main thread, so the 30s timeout cannot hide a hop.
    private func waitForOffMainFlush(
        _ flushed: DispatchSemaphore,
        test: String,
        iteration: Int,
        file: StaticString = #file,
        line: UInt = #line
    ) -> Bool {
        if flushed.wait(timeout: .now() + 30) == .timedOut {
            XCTFail(
                "\(test) iteration \(iteration) hung past the 30s hang guard",
                file: file,
                line: line
            )
            return false
        }
        return true
    }

    func testWeeklyReviewStaysDownUntilChatIsIdle() {
        XCTAssertFalse(ChatHandoffIdle.mayPresentWeeklyReview(firstChatFrameCommitted: false, handoffSettled: false))
        XCTAssertFalse(ChatHandoffIdle.mayPresentWeeklyReview(firstChatFrameCommitted: true, handoffSettled: false))
        XCTAssertFalse(ChatHandoffIdle.mayPresentWeeklyReview(firstChatFrameCommitted: false, handoffSettled: true))
        XCTAssertTrue(ChatHandoffIdle.mayPresentWeeklyReview(firstChatFrameCommitted: true, handoffSettled: true))
    }

    func testChatPresentsWeeklyReviewOnlyAfterIdle() throws {
        let source = try sourceFile("ChatView.swift")
        let present = swiftFunctionBody(source, name: "presentWeeklyReviewWhenChatIdle")
        XCTAssertFalse(present.isEmpty)
        XCTAssertTrue(present.contains("ChatFirstFrame.waitForCommit"))
        XCTAssertTrue(present.contains("waitUntilPrepHandoffSettled"))
        XCTAssertTrue(present.contains("ChatHandoffIdle.mayPresentWeeklyReview"))
        XCTAssertTrue(present.contains("weeklyReview.considerPresenting()"))
        XCTAssertFalse(present.contains("Task.sleep"))
        XCTAssertFalse(present.contains("chatHandoffSettle"))
        guard let onAppear = source.range(of: ".onAppear {"),
              let onDisappear = source.range(of: ".onDisappear {"),
              onAppear.lowerBound < onDisappear.lowerBound else {
            XCTFail("ChatView onAppear")
            return
        }
        let appear = String(source[onAppear.lowerBound..<onDisappear.lowerBound])
        XCTAssertTrue(appear.contains("presentWeeklyReviewWhenChatIdle()"))
        XCTAssertFalse(
            appear.contains("considerPresenting()"),
            "onAppear must not present the sheet in the handoff turn"
        )
    }

    func testRefreshDailyDataPublishesOnceOffTheMainThread() async {
        DailyRefreshTrace.reset()
        let store = AppStore()
        var sends = 0
        let ticket = store.objectWillChange.sink { sends += 1 }
        let computed = await AppStore.computeDailyRefreshOffMain(dailyRefreshFixture(store))
        XCTAssertFalse(computed.ranOnMainThread)
        store.commitDailyRefresh(
            seeded: false,
            hasSignal: false,
            readinessContext: nil,
            snapshot: nil,
            pack: nil,
            computed: computed
        )
        XCTAssertEqual(DailyRefreshTrace.loadStates, [.loaded])
        XCTAssertEqual(DailyRefreshTrace.willChangeSends, 1)
        XCTAssertEqual(sends, 1)
        XCTAssertEqual(store.health.dataLoadState, .loaded)
        ticket.cancel()
    }

    func testExecuteRefreshDailyDataDoesNotPublishLoading() throws {
        let source = try sourceFile("AppStore+Readiness.swift")
        let body = swiftFunctionBody(source, name: "executeRefreshDailyData")
        XCTAssertFalse(body.isEmpty)
        XCTAssertFalse(body.contains("dataLoadState = .loading"))
        XCTAssertFalse(body.contains("objectWillChange.send()"))
        XCTAssertTrue(body.contains("computeDailyRefreshOffMain"))
        XCTAssertTrue(body.contains("commitDailyRefresh"))
        let commit = swiftFunctionBody(source, name: "commitDailyRefresh")
        XCTAssertEqual(commit.components(separatedBy: "objectWillChange.send()").count - 1, 1)
        XCTAssertTrue(commit.contains("dataLoadState = .loaded"))
        XCTAssertFalse(commit.contains("dataLoadState = .loading"))
    }

    func testOlderCycleSideEffectsDoNotOverwriteNewerSnapshot() async {
        let store = MenstrualHealthStore.shared
        let savedSnapshot = store.snapshot
        let savedReport = store.accuracyReport
        defer {
            store.snapshot = savedSnapshot
            store.accuracyReport = savedReport
        }
        var olderSnap = savedSnapshot
        olderSnap.asOfDayKey = "2000-01-01"
        var newerSnap = savedSnapshot
        newerSnap.asOfDayKey = "2099-01-01"
        let older = CycleRefreshComputation(snapshot: olderSnap, report: savedReport)
        let newer = CycleRefreshComputation(snapshot: newerSnap, report: savedReport)
        let stale = store.installSnapshot(older)
        _ = store.installSnapshot(newer)
        await store.publishCycleSideEffects(older, generation: stale)
        XCTAssertEqual(store.snapshot.asOfDayKey, "2099-01-01")
        XCTAssertNotEqual(store.snapshot.asOfDayKey, olderSnap.asOfDayKey)
    }

    func testStaleHealthKitProbeDoesNotOverwriteNewerGrant() async {
        let hk = HealthKitManager.shared
        let primed = await hk.publishWriteGrantProbe { true }
        XCTAssertTrue(primed)
        XCTAssertTrue(hk.canWriteAnyRequestedType)
        let started = ProbeFlag()
        let hold = ProbeHold()
        let first = Task {
            await hk.publishWriteGrantProbe {
                await started.mark()
                await hold.park()
                return true
            }
        }
        await started.wait()
        let newer = await hk.publishWriteGrantProbe { false }
        await hold.release()
        let older = await first.value
        XCTAssertFalse(newer)
        XCTAssertFalse(older)
        XCTAssertFalse(
            hk.canWriteAnyRequestedType,
            "an older probe that finishes last must not replace the newer grant"
        )
    }

    func testDailyRefreshPublishUsesTheCurrentGrantNotTheEarlierProbe() async {
        let hk = HealthKitManager.shared
        let store = AppStore()
        defer {
            _ = hk.publishLiveAuthorization(hasReadableSamples: false, onboardingConnected: false)
        }
        _ = await hk.publishWriteGrantProbe { true }
        let published = hk.publishLiveAuthorization(hasReadableSamples: false, onboardingConnected: false)
        XCTAssertTrue(published)
        XCTAssertTrue(hk.isAuthorized)

        _ = await hk.publishWriteGrantProbe { false }
        store.health.healthKitLive = true
        let computed = await AppStore.computeDailyRefreshOffMain(dailyRefreshFixture(store))
        store.commitDailyRefresh(
            seeded: false,
            hasSignal: false,
            readinessContext: nil,
            snapshot: nil,
            pack: nil,
            computed: computed
        )
        XCTAssertFalse(hk.canWriteAnyRequestedType)
        XCTAssertFalse(
            hk.isAuthorized,
            "publishing live status must read the current grant, not the earlier true probe"
        )
        XCTAssertFalse(store.health.healthKitLive)
    }

    func testPrepHandoffWaitSuspendsUntilSettled() async {
        let store = AppStore()
        store.prepHandoffSettled = false
        let finished = ProbeFlag()
        let task = Task {
            await store.waitUntilPrepHandoffSettled()
            await finished.mark()
        }
        var spins = 0
        while store.prepHandoffWaiters.isEmpty && spins < 100 {
            await Task.yield()
            spins += 1
        }
        XCTAssertEqual(store.prepHandoffWaiters.count, 1)
        let stillWaiting = await finished.isMarked()
        XCTAssertFalse(stillWaiting)
        store.settlePrepHandoff()
        await task.value
        let resumed = await finished.isMarked()
        XCTAssertTrue(resumed)
        XCTAssertTrue(store.prepHandoffSettled)
        XCTAssertTrue(store.prepHandoffWaiters.isEmpty)
    }

    private func dailyRefreshFixture(_ store: AppStore) -> DailyRefreshInput {
        let cycle = MenstrualHealthStore.shared
        return DailyRefreshInput(
            history: [],
            now: Date(),
            shouldRebuildPlan: false,
            workoutActive: false,
            trainerContext: nil,
            readiness: store.health.readiness,
            experience: store.profile.userProfile.experienceLevel,
            cycleEnabled: false,
            cycleLogs: [],
            cycleSettings: cycle.settings,
            cycleFeedback: [],
            cyclePhysiology: [],
            hrv: 0,
            restingHR: 0,
            ingest: nil
        )
    }

    private func sourceFile(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func swiftFunctionBody(_ source: String, name: String) -> String {
        guard let signature = source.range(of: "func \(name)") else { return "" }
        guard let open = source[signature.upperBound...].firstIndex(of: "{") else { return "" }
        var depth = 0
        var index = open
        while index < source.endIndex {
            let character = source[index]
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(source[open...index])
                }
            }
            index = source.index(after: index)
        }
        return ""
    }
}

/// Prep work that does not return until `release`. No wall clock: the cap
/// has to win while this is still suspended.
@MainActor
private final class HungPrepWork {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    private(set) var finished = false

    func park() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            if self.released {
                cont.resume()
                return
            }
            self.continuation = cont
        }
        finished = true
    }

    func release() {
        guard !released else { return }
        released = true
        let cont = continuation
        continuation = nil
        cont?.resume()
    }
}

private actor ProbeFlag {
    private var marked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func mark() {
        marked = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }

    func isMarked() -> Bool {
        marked
    }

    func wait() async {
        if marked { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

private actor ProbeHold {
    private var parked: [CheckedContinuation<Void, Never>] = []

    func park() async {
        await withCheckedContinuation { parked.append($0) }
    }

    func release() {
        let pending = parked
        parked = []
        pending.forEach { $0.resume() }
    }
}
