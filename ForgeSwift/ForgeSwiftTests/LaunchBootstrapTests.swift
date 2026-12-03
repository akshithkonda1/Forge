// Tess equivalent — LaunchBootstrapTests was not on any branch or PR.
// Pins that a kill mid-prep resumes into a visible prep state, never a
// blank root, and that the interviewComplete flag is the resume signal.
import XCTest
import ForgeCore
@testable import ForgeSwift

@MainActor
final class LaunchBootstrapTests: XCTestCase {

    private var previousFlag: Any?

    override func setUp() {
        super.setUp()
        previousFlag = UserDefaults.standard.object(forKey: AriaForgePrepHandoff.interviewCompleteKey)
        AriaForgePrepHandoff.clearInterviewComplete()
    }

    override func tearDown() {
        if let previousFlag {
            UserDefaults.standard.set(previousFlag, forKey: AriaForgePrepHandoff.interviewCompleteKey)
        } else {
            UserDefaults.standard.removeObject(forKey: AriaForgePrepHandoff.interviewCompleteKey)
        }
        super.tearDown()
    }

    func testKillDuringPrepResumesIntoVisiblePrepNotBlank() {
        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()

        XCTAssertTrue(store.needsForgePrep)

        let coordinator = OnboardingCoordinator()
        coordinator.prepClock = AriaForgePrepInstantClock()
        coordinator.skipPrepHold = true
        coordinator.prepWorkOverride = { }
        XCTAssertFalse(coordinator.prepStage.eyebrow.isEmpty)
        XCTAssertFalse(coordinator.prepStage.headline.isEmpty)
        XCTAssertFalse(coordinator.prepStage.detail(healthConnected: false).isEmpty)

        coordinator.resumePrep(in: store)
        XCTAssertTrue(coordinator.isPrepping)
        XCTAssertFalse(coordinator.prepStage.headline.isEmpty)
        XCTAssertEqual(coordinator.prepStage.eyebrow, "Prepping Forge")
    }

    func testDebugSimulatorResumePrepLeavesWithoutWaitingOnIngest() async {
        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        let coordinator = OnboardingCoordinator()
        coordinator.prepClock = AriaForgePrepInstantClock()
        coordinator.skipPrepHold = true
        coordinator.resumePrep(in: store)
        for _ in 0..<80 where AriaForgePrepHandoff.isInterviewComplete {
            await Task.yield()
        }
        XCTAssertFalse(
            AriaForgePrepHandoff.isInterviewComplete,
            "DEBUG skipHold resume must clear the handoff flag without Health ingest"
        )
        XCTAssertTrue(store.session.isOnboarded)
    }

    func testUnauthenticatedLeftoverFlagDoesNotForcePrep() {
        let store = AppStore()
        store.session.isAuthenticated = false
        store.session.isOnboarded = false
        AriaForgePrepHandoff.markInterviewComplete()
        AriaForgePrepHandoff.validateFlag(
            isOnboarded: store.session.isOnboarded,
            isAuthenticated: store.session.isAuthenticated
        )
        XCTAssertFalse(store.needsForgePrep)
        XCTAssertFalse(AriaForgePrepHandoff.isInterviewComplete)
    }

    func testStartIfNeededResumesPrepWhenFlagAppearsLater() {
        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = false

        let coordinator = OnboardingCoordinator()
        coordinator.prepClock = AriaForgePrepInstantClock()
        coordinator.skipPrepHold = true
        coordinator.prepWorkOverride = { }

        coordinator.startIfNeeded(in: store)
        XCTAssertFalse(coordinator.isPrepping)
        XCTAssertFalse(store.needsForgePrep)

        AriaForgePrepHandoff.markInterviewComplete()
        XCTAssertTrue(store.needsForgePrep)
        coordinator.startIfNeeded(in: store)
        XCTAssertTrue(coordinator.isPrepping)
    }

    func testDeviceHoldPolicyUnchanged() {
        XCTAssertFalse(
            AriaForgePrep.shouldFinish(
                elapsed: 10,
                duration: 45,
                workFinished: true,
                skipHold: false
            )
        )
        XCTAssertTrue(
            AriaForgePrep.shouldFinish(
                elapsed: 45,
                duration: 45,
                workFinished: true,
                skipHold: false
            )
        )
        XCTAssertTrue(
            AriaForgePrep.shouldFinish(
                elapsed: AriaForgePrep.cap,
                duration: 90,
                workFinished: false,
                skipHold: false
            )
        )
        XCTAssertTrue(
            AriaForgePrep.shouldFinish(
                elapsed: AriaForgePrep.leftoverWatchdog,
                duration: 90,
                workFinished: false,
                skipHold: false
            )
        )
    }
}
