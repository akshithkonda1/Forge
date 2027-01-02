import XCTest
import UIKit
import ForgeCore
@testable import ForgeSwift

/// Launch `configure(userId:)` must not write the context store before the
/// first frame. The write still has to land after that signal, and a
/// background flush before the signal must land it too.
@MainActor
final class AriaContextLaunchPersistTests: XCTestCase {
    private let contextKey = "forge.aria.userContext" // gitleaks:allow — UserDefaults key name, not a credential
    private let userIdKey = "forge.aria.userId" // gitleaks:allow — UserDefaults key name, not a credential
    private let continuityKey = "forge.health.continuity.v1" // gitleaks:allow — UserDefaults key name, not a credential
    private var savedContext: AriaContext!
    private var savedData: Data?
    private var savedMemory: AriaContextMemory.Snapshot!
    private var savedUserId: String?
    private var savedContinuity: Any?
    private var savedDreamJournal: Any?
    private var savedLedger: Any?
    private var savedInsight: String?
    private var savedObserved: ARIAContextPayload?
    private var savedStory: DailyStoryPayload?
    private var savedScout: HealthScoutReport?
    private var events: [String] = []

    override func setUp() {
        super.setUp()
        let aria = AriaContextStore.shared
        let defaults = UserDefaults.standard
        savedContext = aria.context
        savedData = defaults.data(forKey: contextKey)
        savedMemory = aria.memory
        savedUserId = defaults.string(forKey: userIdKey)
        savedContinuity = defaults.object(forKey: continuityKey)
        savedDreamJournal = defaults.object(forKey: AriaDreamJournal.storageKey)
        savedLedger = defaults.object(forKey: AriaKnowledgeLedgerStore.defaultsKey)
        savedInsight = aria.lastProactiveInsight
        savedObserved = aria.lastObservedContext
        savedStory = aria.lastDailyStory
        savedScout = aria.lastHealthScout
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
        NSLog("[STALEGATE] before tearDown")
        restoreSharedLaunchPersistState()
        NSLog("[STALEGATE] after tearDown")
        super.tearDown()
    }

    /// Safe to call from both the test `defer` and `tearDown`. A failed
    /// assertion with `continueAfterFailure = false` can skip the `defer`.
    private func restoreSharedLaunchPersistState() {
        let aria = AriaContextStore.shared
        let defaults = UserDefaults.standard
        AriaContextStore.launchPersistSignalForTests = nil
        AriaContextStore.contextWriteLandedForTests = nil
        AriaContextStore.memoryWriteLandedForTests = nil
        AriaContextStore.contextPersistDebounceForTests = nil
        AriaContextStore.forceAsyncContextPersistForTests = false
        AriaContextStore.releaseContextWritesForTests()
        aria.context = savedContext
        aria.replaceMemory(savedMemory)
        aria.restoreErasedSessionStateForTests(
            insight: savedInsight,
            observed: savedObserved,
            story: savedStory,
            scout: savedScout
        )
        aria.releaseLaunchPersistAfterFirstFrame()
        aria.flushPendingContextWrites()
        if let savedData {
            defaults.set(savedData, forKey: contextKey)
        } else {
            defaults.removeObject(forKey: contextKey)
        }
        if let savedUserId {
            defaults.set(savedUserId, forKey: userIdKey)
        } else {
            defaults.removeObject(forKey: userIdKey)
        }
        restoreDefault(savedContinuity, forKey: continuityKey, defaults: defaults)
        restoreDefault(savedDreamJournal, forKey: AriaDreamJournal.storageKey, defaults: defaults)
        restoreDefault(savedLedger, forKey: AriaKnowledgeLedgerStore.defaultsKey, defaults: defaults)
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

    /// An older context or memory save that finishes after a newer persist has
    /// started must leave the newer pending flag set, so a background flush
    /// still writes the newer snapshot. A completion that lands after flush or
    /// erase must be dropped for the same reason.
    ///
    /// The test host normally writes context synchronously and clears the
    /// pending flag before `persist()` returns. `forceAsyncContextPersistForTests`
    /// selects the debounced path, where that flag stays set until the save completes.
    func testStaleCompletionKeepsNewerPersistPendingAcrossFlushAndErase() throws {
        continueAfterFailure = false
        let aria = AriaContextStore.shared
        defer {
            NSLog("[STALEGATE] before defer")
            restoreSharedLaunchPersistState()
            NSLog("[STALEGATE] after defer")
        }
        AriaContextStore.forceAsyncContextPersistForTests = true

        aria.releaseLaunchPersistAfterFirstFrame()

        let olderId = "stale-old-\(UUID().uuidString)"
        let newerId = "stale-new-\(UUID().uuidString)"
        let olderMemory = "stale race older memory"
        let newerMemory = "stale race newer memory"

        try persistSnapshot(aria, userId: olderId, memoryText: olderMemory, waitForWrite: true)
        let olderContext = aria.context
        try persistNewerThenFlush(
            aria,
            userId: newerId,
            memoryText: newerMemory,
            staleContext: olderContext,
            staleMemory: olderMemory,
            message: "A background flush must still write the newer snapshot after an older save completes"
        )

        let flushedId = "stale-flush-\(UUID().uuidString)"
        NSLog("[STALEGATE] before round two")
        try persistSnapshot(aria, userId: olderId, memoryText: olderMemory, waitForWrite: true)
        aria.flushPendingContextWrites()
        try persistNewerThenFlush(
            aria,
            userId: flushedId,
            memoryText: newerMemory,
            staleContext: olderContext,
            staleMemory: olderMemory,
            message: "A completion from before the flush must not clear the pending flag"
        )
        NSLog("[STALEGATE] after round two")

        try persistSnapshot(aria, userId: olderId, memoryText: olderMemory, waitForWrite: true)
        NSLog("[STALEGATE] before eraseForAccountDeletion")
        aria.eraseForAccountDeletion()
        NSLog("[STALEGATE] after eraseForAccountDeletion")
        let erasedId = aria.context.userId
        let writeLanded = TestFlag()
        AriaContextStore.contextWriteLandedForTests = { writeLanded.set() }
        AriaContextStore.holdContextWritesForTests()
        aria.persist()
        drainMainCompletions()
        XCTAssertFalse(writeLanded.value, "test setup: newer write was not held by the gate")
        XCTAssertTrue(aria.contextWritePendingForTests, "A completion from before erase must not clear the pending flag")
        UserDefaults.standard.removeObject(forKey: contextKey)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        let restored = try XCTUnwrap(UserDefaults.standard.data(forKey: contextKey), "A completion from before erase must not clear the pending flag")
        let decoded = try JSONDecoder().decode(AriaContext.self, from: restored)
        XCTAssertEqual(decoded.userId, erasedId)
        AriaContextStore.releaseContextWritesForTests()
    }

    /// Start a newer persist while the previous save's completion is still
    /// queued, let that completion run, then require the background flush to
    /// write the newer snapshot. The newer context write is debounced, so this
    /// has to finish before that write's own completion clears the flag.
    private func persistNewerThenFlush(
        _ aria: AriaContextStore,
        userId: String,
        memoryText: String,
        staleContext: AriaContext,
        staleMemory: String,
        message: String
    ) throws {
        let writeLanded = TestFlag()
        AriaContextStore.contextWriteLandedForTests = { writeLanded.set() }
        let memoryLanded = DispatchSemaphore(value: 0)
        AriaContextStore.memoryWriteLandedForTests = { memoryLanded.signal() }
        pendingMemoryLanded = memoryLanded
        AriaContextStore.holdContextWritesForTests()
        defer { AriaContextStore.releaseContextWritesForTests() }
        try persistSnapshot(aria, userId: userId, memoryText: memoryText, waitForWrite: false)
        drainMainCompletions()
        waitForMemorySaves(2)
        XCTAssertFalse(writeLanded.value, "test setup: newer write was not held by the gate")
        XCTAssertTrue(
            aria.contextWritePendingForTests,
            "The stale completion must not clear the newer pending flag"
        )
        drainMainCompletions()
        XCTAssertFalse(writeLanded.value, "The newer context write finished before the background flush")
        let beforeFlush = try XCTUnwrap(UserDefaults.standard.data(forKey: contextKey))
        let beforeDecoded = try JSONDecoder().decode(AriaContext.self, from: beforeFlush)
        XCTAssertEqual(beforeDecoded.userId, staleContext.userId, "The held write must leave the older snapshot on disk")
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        try assertDisk(userId: userId, memoryText: memoryText, message)

        let releasedWrite = TestFlag()
        AriaContextStore.contextWriteLandedForTests = { releasedWrite.set() }
        AriaContextStore.releaseContextWritesForTests()
        waitForReleasedContextWrite(releasedWrite)
        try assertDisk(
            userId: userId,
            memoryText: memoryText,
            "A released context write must leave the newer snapshot on disk"
        )
    }

    private func persistSnapshot(
        _ aria: AriaContextStore,
        userId: String,
        memoryText: String,
        waitForWrite: Bool
    ) throws {
        var next = aria.context
        next.userId = userId
        aria.context = next
        let landed = DispatchSemaphore(value: 0)
        let memoryLanded = DispatchSemaphore(value: 0)
        if waitForWrite {
            AriaContextStore.contextWriteLandedForTests = { landed.signal() }
            AriaContextStore.memoryWriteLandedForTests = { memoryLanded.signal() }
        }
        aria.replaceMemory(AriaContextMemory.Snapshot(items: [
            AriaContextMemory.Item(text: memoryText, source: "test", domain: .goals),
        ]))
        aria.persist()
        if waitForWrite {
            XCTAssertEqual(landed.wait(timeout: .now() + 2), .success, "The context write never landed")
            waitForMemorySaves(2, semaphore: memoryLanded)
        }
    }

    private var pendingMemoryLanded: DispatchSemaphore?

    private func waitForMemorySaves(_ count: Int, semaphore: DispatchSemaphore? = nil) {
        guard let semaphore = semaphore ?? pendingMemoryLanded else {
            XCTFail("The memory write hook was not installed")
            return
        }
        for _ in 0..<count {
            XCTAssertEqual(semaphore.wait(timeout: .now() + 2), .success, "The memory write never landed")
        }
    }

    private func drainMainCompletions() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    /// The held write may be dropped as stale after flush, so the landed hook
    /// is not required. The bound still gives a late write time to finish
    /// before the disk check.
    private func waitForReleasedContextWrite(_ landed: TestFlag) {
        let deadline = Date().addingTimeInterval(2)
        while !landed.value, Date() < deadline {
            drainMainCompletions()
        }
    }

    private func restoreDefault(_ value: Any?, forKey key: String, defaults: UserDefaults) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private func assertDisk(userId: String, memoryText: String, _ message: String) throws {
        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: contextKey), message)
        let decoded = try JSONDecoder().decode(AriaContext.self, from: stored)
        XCTAssertEqual(decoded.userId, userId, message)
        XCTAssertTrue(
            AriaContextMemoryStore.load().items.contains(where: { $0.text == memoryText }),
            message
        )
    }
}

/// The context write hook runs on the write queue. The test reads the flag
/// from the main actor.
private final class TestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var landed = false

    func set() {
        lock.lock()
        landed = true
        lock.unlock()
    }

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return landed
    }
}
