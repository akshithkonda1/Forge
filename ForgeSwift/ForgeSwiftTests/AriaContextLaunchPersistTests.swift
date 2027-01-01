import XCTest
import UIKit
@testable import ForgeSwift

/// Launch `configure(userId:)` must not write the context store before the
/// first frame. The write still has to land after that signal, and a
/// background flush before the signal must land it too.
@MainActor
final class AriaContextLaunchPersistTests: XCTestCase {
    private let contextKey = "forge.aria.userContext" // gitleaks:allow — UserDefaults key name, not a credential
    private var savedContext: AriaContext!
    private var savedData: Data?
    private var events: [String] = []

    override func setUp() {
        super.setUp()
        let aria = AriaContextStore.shared
        savedContext = aria.context
        savedData = UserDefaults.standard.data(forKey: contextKey)
        events = []
        aria.resetLaunchPersistDeferralForTests()
        AriaContextStore.launchPersistSignalForTests = { [weak self] in
            self?.events.append("firstFrame")
        }
        AriaContextStore.contextWriteLandedForTests = { [weak self] in
            self?.events.append("write")
        }
    }

    override func tearDown() {
        let aria = AriaContextStore.shared
        AriaContextStore.launchPersistSignalForTests = nil
        AriaContextStore.contextWriteLandedForTests = nil
        aria.context = savedContext
        aria.releaseLaunchPersistAfterFirstFrame()
        aria.flushPendingContextWrites()
        if let savedData {
            UserDefaults.standard.set(savedData, forKey: contextKey)
        } else {
            UserDefaults.standard.removeObject(forKey: contextKey)
        }
        super.tearDown()
    }

    func testConfigureDefersWriteUntilFirstFrameSignal() throws {
        let aria = AriaContextStore.shared
        let before = UserDefaults.standard.data(forKey: contextKey)
        let launchUserId = "launch-persist-\(UUID().uuidString)"

        aria.configure(userId: launchUserId)

        XCTAssertEqual(aria.context.userId, launchUserId)
        XCTAssertEqual(
            UserDefaults.standard.data(forKey: contextKey),
            before,
            "configure during launch must not write the context before the first frame"
        )
        XCTAssertFalse(events.contains("write"))

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertEqual(events, ["firstFrame", "write"])
        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: contextKey))
        let decoded = try JSONDecoder().decode(AriaContext.self, from: stored)
        XCTAssertEqual(decoded.userId, launchUserId)

        events = []
        aria.releaseLaunchPersistAfterFirstFrame()
        XCTAssertEqual(events, [], "The first-frame release must write only once")
    }

    func testBackgroundFlushBeforeFirstFrameLandsDeferredWrite() throws {
        let aria = AriaContextStore.shared
        let launchUserId = "launch-flush-\(UUID().uuidString)"

        aria.configure(userId: launchUserId)
        XCTAssertFalse(events.contains("write"))

        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)

        XCTAssertFalse(events.contains("firstFrame"), "Backgrounding before the first frame must not pretend the frame arrived")
        XCTAssertTrue(events.contains("write"), "The existing flush path must land the deferred launch write")
        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: contextKey))
        let decoded = try JSONDecoder().decode(AriaContext.self, from: stored)
        XCTAssertEqual(decoded.userId, launchUserId)
    }
}
