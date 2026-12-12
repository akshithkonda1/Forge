import XCTest
@testable import ForgeCore

/// Locks the off-main HealthKit write probes.
///
/// Fails on the synchronous main-actor loops (status read still on the
/// caller thread, `checkAuthorizationStatus` writing `isAuthorized` from
/// whichever await finished last). Predicates match
/// `contains(.sharingAuthorized)` and `allSatisfy(.notDetermined)`.
final class HealthKitWriteAuthorizationProbeTests: XCTestCase {

    func testCanWriteMatchesAnySharingAuthorized() {
        let samples: [[Int]] = [
            [],
            [0],
            [1],
            [2],
            [0, 1],
            [0, 1, 2],
            [1, 1, 1],
            [0, 0, 0],
            [2, 2],
            [3],
            [0, 3],
        ]
        for raw in samples {
            let expected = raw.contains(HealthKitWriteAuthorizationProbe.sharingAuthorizedRawValue)
            XCTAssertEqual(
                HealthKitWriteAuthorizationProbe.canWrite(statusRawValues: raw),
                expected,
                "\(raw)"
            )
        }
    }

    func testCanPresentMatchesAllNotDetermined() {
        let samples: [[Int]] = [
            [],
            [0],
            [0, 0],
            [0, 1],
            [1],
            [2],
            [0, 2],
            [1, 2],
            [3],
            [0, 3],
        ]
        for raw in samples {
            let expected = raw.allSatisfy { $0 == HealthKitWriteAuthorizationProbe.notDeterminedRawValue }
            XCTAssertEqual(
                HealthKitWriteAuthorizationProbe.canPresentSheet(statusRawValues: raw),
                expected,
                "\(raw)"
            )
        }
    }

    func testReadOffMainReturnsTheProbeResult() async {
        let denied = await HealthKitWriteAuthorizationProbe.readOffMain {
            HealthKitWriteAuthorizationProbe.canWrite(statusRawValues: [0, 1])
        }
        let granted = await HealthKitWriteAuthorizationProbe.readOffMain {
            HealthKitWriteAuthorizationProbe.canWrite(statusRawValues: [1, 2])
        }
        let present = await HealthKitWriteAuthorizationProbe.readOffMain {
            HealthKitWriteAuthorizationProbe.canPresentSheet(statusRawValues: [0, 0])
        }
        XCTAssertFalse(denied)
        XCTAssertTrue(granted)
        XCTAssertTrue(present)
    }

    func testReadOffMainDoesNotRunOnTheMainThread() async {
        let flag = ProbeThreadFlag()
        // HealthKitManager is @MainActor, so the hop has to be real when the
        // caller is already on the main actor. Thread identity catches a
        // read that runs inline on that caller.
        let value = await Task { @MainActor in
            let caller = currentThreadToken()
            let probed = await HealthKitWriteAuthorizationProbe.readOffMain {
                flag.record(isMain: Thread.isMainThread, token: currentThreadToken())
                return true
            }
            return (caller, probed)
        }.value
        XCTAssertTrue(value.1)
        XCTAssertTrue(flag.didRecord)
        XCTAssertNotEqual(flag.token, value.0, "status read ran on the caller's thread")
        XCTAssertFalse(
            flag.wasMain,
            "authorizationStatus loop must leave the main thread"
        )
    }

    func testConcurrentReadsReturnTheirOwnResults() async {
        async let first = HealthKitWriteAuthorizationProbe.readOffMain { 1 }
        async let second = HealthKitWriteAuthorizationProbe.readOffMain { 2 }
        let results = await [first, second]
        XCTAssertEqual(results.sorted(), [1, 2])
    }

    func testCurrentProbeStillPublishes() async {
        let probes = HealthKitProbeGeneration()
        let generation = await probes.begin()
        let outcome = await probes.finish(generation: generation, value: true)
        XCTAssertTrue(outcome.applied)
        XCTAssertTrue(outcome.published)
        let current = await probes.current
        XCTAssertTrue(current)
    }

    func testOlderProbeFinishingLastDoesNotReplaceNewerResult() async {
        let probes = HealthKitProbeGeneration()
        let olderGeneration = await probes.begin()
        let newerGeneration = await probes.begin()
        let hold = ProbeHold()

        let older = Task { () -> HealthKitProbeFinish in
            await hold.wait()
            return await probes.finish(generation: olderGeneration, value: false)
        }
        let newer = await probes.finish(generation: newerGeneration, value: true)
        hold.release()
        let olderResult = await older.value

        XCTAssertTrue(newer.applied)
        XCTAssertTrue(newer.published)
        XCTAssertFalse(olderResult.applied)
        XCTAssertTrue(olderResult.published)
        let current = await probes.current
        XCTAssertTrue(current)
    }

    func testOlderGrantFinishingFirstDoesNotOverrideANewerDenial() async {
        let probes = HealthKitProbeGeneration()
        let olderGeneration = await probes.begin()
        let newerGeneration = await probes.begin()
        let older = await probes.finish(generation: olderGeneration, value: true)
        XCTAssertFalse(older.applied)
        XCTAssertFalse(older.published)
        let afterStale = await probes.current
        XCTAssertFalse(afterStale)
        let newer = await probes.finish(generation: newerGeneration, value: false)
        XCTAssertTrue(newer.applied)
        XCTAssertFalse(newer.published)
        let afterNewer = await probes.current
        XCTAssertFalse(afterNewer)
    }

    func testRunDropsTheOlderReadWhenTheNewerOneFinishesFirst() async {
        let probes = HealthKitProbeGeneration()
        let releaseOlder = ProbeHold()
        let olderStarted = ProbeHold()

        let older = Task {
            await probes.run {
                olderStarted.release()
                await releaseOlder.wait()
                return false
            }
        }
        let didStart = await olderStarted.wait(timeoutSeconds: 2)
        XCTAssertTrue(didStart, "older probe did not begin; the actor may be blocked across the read")
        let newer = await probes.run { true }
        releaseOlder.release()
        let olderResult = await older.value

        XCTAssertTrue(newer.applied)
        XCTAssertTrue(newer.published)
        XCTAssertFalse(olderResult.applied)
        XCTAssertTrue(olderResult.published)
        let current = await probes.current
        XCTAssertTrue(current)
    }

    func testDirectPublishOfProbeResultIsRejected() {
        let old = """
        func checkAuthorizationStatus() async -> Bool {
            let canWrite = await canWriteAnyRequestedType()
            isAuthorized = HealthKitOnboardingAuthorization.isLive(
                canWrite: canWrite,
                hasReadableSamples: true,
                onboardingConnected: false
            )
            return isAuthorized
        }
        """
        XCTAssertFalse(HealthKitAuthorizationProbeCallSite.checkPublishesCurrentGenerationOnly(old))
        let synchronous = """
        func canWriteAnyRequestedType() -> Bool {
            guard isHealthDataAvailable() else { return false }
            return writeTypes.contains { type in
                healthStore.authorizationStatus(for: type) == .sharingAuthorized
            }
        }
        func canPresentAuthorizationSheet() -> Bool {
            guard isHealthDataAvailable() else { return false }
            return writeTypes.allSatisfy { type in
                healthStore.authorizationStatus(for: type) == .notDetermined
            }
        }
        """
        XCTAssertFalse(
            HealthKitAuthorizationProbeCallSite.statusLoopStaysOffMainActorFunctions(synchronous)
        )
    }

    func testHealthKitManagerKeepsProbesOffMainAndDropsStalePublishes() throws {
        let source = try HealthKitObserverCallSite.loadHealthKitManagerSource()
        XCTAssertTrue(HealthKitAuthorizationProbeCallSite.statusLoopStaysOffMainActorFunctions(source))
        XCTAssertTrue(
            HealthKitAuthorizationProbeCallSite.presentSheetSkipsProbeWhenAlreadyRequested(source)
        )
        XCTAssertTrue(HealthKitAuthorizationProbeCallSite.predicatesAreShared(source))
        XCTAssertTrue(HealthKitAuthorizationProbeCallSite.checkPublishesCurrentGenerationOnly(source))
        XCTAssertTrue(HealthKitAuthorizationProbeCallSite.upgradePublishesCurrentGenerationOnly(source))
        XCTAssertTrue(HealthKitAuthorizationProbeCallSite.applyDropsStaleGeneration(source))

        let probeSource = try HealthKitAuthorizationProbeCallSite.loadProbeSource()
        XCTAssertTrue(HealthKitAuthorizationProbeCallSite.readOffMainIsDetachedUtility(probeSource))
    }
}

/// `Thread.current` is unavailable in an async context under Swift 6.
/// The read closure and this helper are synchronous, which is the context
/// the authorization loop actually runs in.
private func currentThreadToken() -> UInt64 {
    ProbeThreadFlag.token(for: Thread.current)
}

private final class ProbeThreadFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded = false
    private var main = true
    private var seen = UInt64.max

    static func token(for thread: Thread) -> UInt64 {
        UInt64(UInt(bitPattern: ObjectIdentifier(thread)))
    }

    func record(isMain: Bool, token: UInt64) {
        lock.lock()
        recorded = true
        main = isMain
        seen = token
        lock.unlock()
    }

    var didRecord: Bool {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var wasMain: Bool {
        lock.lock()
        defer { lock.unlock() }
        return main
    }

    var token: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }
}

private final class ProbeResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func resume(_ value: Bool, _ continuation: CheckedContinuation<Bool, Never>) {
        lock.lock()
        if done {
            lock.unlock()
            return
        }
        done = true
        lock.unlock()
        continuation.resume(returning: value)
    }
}

private final class ProbeHold: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if released {
                lock.unlock()
                continuation.resume()
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func wait(timeoutSeconds: Double) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = ProbeResumeOnce()
            Task {
                await self.wait()
                once.resume(true, continuation)
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                once.resume(false, continuation)
            }
        }
    }

    func release() {
        lock.lock()
        released = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending {
            waiter.resume()
        }
    }
}
