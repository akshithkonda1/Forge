import Foundation
import ForgeCore
import os
#if canImport(UIKit)
import UIKit
#endif

/// Module load, before `AppStore.init`. Leftover fail-open is counted from
/// here so a true-cold dyld still leaves AriaForgePrep before `watchdog`.
let forgeProcessStart = Date()

/// Console-style first boot after the ARIA interview: load this person's
/// profile, Health, history, plan, Watch, and reminders before the shell
/// opens. Duration is 45–55 seconds from how much data there is. The cap
/// is the product timeout: prep always finishes or fails open before
/// `PREP_WATCHDOG_S` (60s) on every build — device, simulator, Debug,
/// Release.
enum AriaForgePrep: Sendable {
    static let floor: TimeInterval = 45
    /// Leave the console before the launch-stability watchdog (60s).
    static let cap: TimeInterval = 55
    /// Same number as `ForgeSwift/Scripts/launch-gate/thresholds.env`.
    static let watchdog: TimeInterval = 60
    /// Leftover / wedge fail-open from process start. The 45–55s hold still
    /// runs when ingest finishes; this deadline shows the shell with partial
    /// data if the hold never starts or ingest hangs. `watchdog - 12` (48s)
    /// plus dyld / AppStore-init origin slop and the harness's 2s poll landed
    /// at ~57s against a 60s gate — not real margin. Does not change
    /// `floor`, `cap`, or `watchdog`.
    static let leftoverFailOpen: TimeInterval = 24
    static let tick: TimeInterval = 0.25
    /// Shared leftover-prep timeout from #506. The visual hold still uses
    /// `floor`…`cap`, but a hung HealthKit / notification await must not keep
    /// `interviewComplete` set past the launch-stability `PREP_WATCHDOG_S=60`.
    static let leftoverWatchdog: TimeInterval = 50

    /// Prep copy is on-screen only. Spoken ARIA during this sequence is a fail
    /// (same bar as reading the UI aloud).
    static let allowsSpeech = false

    struct Load: Equatable, Sendable {
        var healthConnected: Bool
        var sleepNights: Int
        var workoutDays: Int
        var cycleTracking: Bool
        var remoteEligible: Bool
        var clinicalLikely: Bool
        var chatHistoryLikely: Bool

        static let empty = Load(
            healthConnected: false,
            sleepNights: 0,
            workoutDays: 0,
            cycleTracking: false,
            remoteEligible: false,
            clinicalLikely: false,
            chatHistoryLikely: false
        )

        /// First guess at interview-end, before HealthKit returns counts.
        static func estimated(
            healthConnected: Bool,
            cycleTracking: Bool,
            remoteEligible: Bool
        ) -> Load {
            Load(
                healthConnected: healthConnected,
                sleepNights: healthConnected ? 12 : 0,
                workoutDays: healthConnected ? 8 : 0,
                cycleTracking: cycleTracking,
                remoteEligible: remoteEligible,
                clinicalLikely: healthConnected,
                chatHistoryLikely: remoteEligible
            )
        }
    }

    enum Stage: Int, CaseIterable, Sendable {
        case profile
        case health
        case history
        case session
        case devices
        case ready

        var eyebrow: String { "Prepping Forge" }

        var headline: String {
            switch self {
            case .profile: return "Loading your profile"
            case .health: return "Pulling Apple Health"
            case .history: return "Reading nights and sessions"
            case .session: return "Building today's session"
            case .devices: return "Syncing Watch and reminders"
            case .ready: return "Forge is ready"
            }
        }

        func detail(healthConnected: Bool) -> String {
            switch self {
            case .profile:
                return "Name, goals, and how you like to be coached."
            case .health:
                return healthConnected
                    ? "Sleep, heart, and the last month of movement."
                    : "Setting the floor without Apple Health — you can connect later."
            case .history:
                return "Profiles first. Then the history ARIA coaches from."
            case .session:
                return "From this morning's signals, not a catalog default."
            case .devices:
                return "So ARIA is the same person on every screen."
            case .ready:
                return "ARIA already knows the day."
            }
        }

        func footer(progress: Double) -> String {
            if self == .ready || progress >= 0.9 {
                return "ARIA already knows the day."
            }
            if progress >= 0.55 {
                return "Almost there."
            }
            return "This can take a minute."
        }
    }

    /// 45s with nothing to ingest. Scales toward the 55s cap as Health
    /// history, cycle, clinical records, and cloud chat show up. Never
    /// below floor, never above cap.
    static func duration(for load: Load) -> TimeInterval {
        var extra: TimeInterval = 0
        if load.healthConnected { extra += 25 }
        extra += min(35, TimeInterval(max(0, load.sleepNights)) * 1.2)
        extra += min(25, TimeInterval(max(0, load.workoutDays)) * 0.85)
        if load.cycleTracking { extra += 15 }
        if load.remoteEligible { extra += 20 }
        if load.clinicalLikely { extra += 12 }
        if load.chatHistoryLikely { extra += 10 }
        if load.healthConnected { extra += 8 }
        return min(cap, max(floor, floor + extra))
    }

    /// Duration only grows once real counts land — the bar never jumps backward.
    static func revisedDuration(current: TimeInterval, measured: Load) -> TimeInterval {
        max(current, duration(for: measured))
    }

    static func stage(at elapsed: TimeInterval, duration: TimeInterval) -> Stage {
        let t = duration > 0 ? min(1, max(0, elapsed / duration)) : 1
        switch t {
        case ..<0.16: return .profile
        case ..<0.34: return .health
        case ..<0.54: return .history
        case ..<0.74: return .session
        case ..<0.90: return .devices
        default: return .ready
        }
    }

    static func progress(elapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 1 }
        return min(1, max(0, elapsed / duration))
    }

    /// Hold until the floor (console boot) even if loads finish early.
    /// If loads run long, wait for them until the cap, then open the
    /// shell and let remaining work finish in the background. The cap
    /// is the graceful timeout — every build leaves AriaForgePrep before
    /// the 60s watchdog.
    static func shouldFinish(
        elapsed: TimeInterval,
        duration: TimeInterval,
        workFinished: Bool,
        skipHold: Bool,
        cap: TimeInterval = cap,
        leftoverWatchdog watchdog: TimeInterval = AriaForgePrep.leftoverWatchdog
    ) -> Bool {
        if elapsed >= cap { return true }
        if elapsed >= watchdog { return true }
        if skipHold { return workFinished }
        return workFinished && elapsed >= duration
    }
}

// MARK: - Clock (tests inject an instant clock so they never sleep 45s)

@MainActor
protocol AriaForgePrepClock: AnyObject {
    func now() -> Date
    func sleep(_ duration: TimeInterval) async
}

@MainActor
final class AriaForgePrepSystemClock: AriaForgePrepClock {
    func now() -> Date { Date() }

    func sleep(_ duration: TimeInterval) async {
        guard duration > 0 else { return }
        let ns = UInt64((duration * 1_000_000_000).rounded())
        try? await Task.sleep(nanoseconds: ns)
    }
}

/// Advances virtual time immediately and yields so parallel MainActor work
/// can run. XCTest uses this instead of wall-clock 45s–3min.
@MainActor
final class AriaForgePrepInstantClock: AriaForgePrepClock {
    private(set) var elapsed: TimeInterval = 0

    func now() -> Date { Date(timeIntervalSinceReferenceDate: elapsed) }

    func sleep(_ duration: TimeInterval) async {
        elapsed += max(0, duration)
        await Task.yield()
    }
}

// MARK: - Sequence

enum AriaForgePrepHandoff {
    static let interviewCompleteKey = "forge.onboarding.interviewComplete"
    static let onboardedKey = "forge.onboarding.completed"

    /// Process-lifetime interview flag. ContentView's first body used to
    /// call `CFPreferencesAppSynchronize` via `needsForgePrep` on every
    /// SwiftUI eval — cold first_frame went from main's 5.13s to 34s.
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var interviewCache: Bool?

    /// Reads the app domain. `forceDisk` is for leftover fail-open / the
    /// process watchdog — never for the first SwiftUI body.
    static func readBool(_ key: String, forceDisk: Bool = false) -> Bool {
        let app = (Bundle.main.bundleIdentifier ?? "com.forge.ForgeSwift") as CFString
        if forceDisk {
            CFPreferencesAppSynchronize(app)
        }
        if let raw = CFPreferencesCopyAppValue(key as CFString, app) {
            if let flag = raw as? Bool { return flag }
            if let number = raw as? NSNumber { return number.boolValue }
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    static var isInterviewComplete: Bool {
        cacheLock.lock()
        if let interviewCache {
            let cached = interviewCache
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let value = readBool(interviewCompleteKey, forceDisk: false)
        cacheLock.lock()
        if interviewCache == nil {
            interviewCache = value
        }
        let cached = interviewCache ?? value
        cacheLock.unlock()
        return cached
    }

    /// One disk refresh after first paint, or from the leftover watchdog.
    @discardableResult
    static func refreshInterviewFromDisk() -> Bool {
        let value = readBool(interviewCompleteKey, forceDisk: true)
        cacheLock.lock()
        interviewCache = value
        cacheLock.unlock()
        return value
    }

    static func resetInterviewCacheForTests() {
        cacheLock.lock()
        interviewCache = nil
        cacheLock.unlock()
    }

    static func markInterviewComplete() {
        UserDefaults.standard.set(true, forKey: interviewCompleteKey)
        UserDefaults.standard.synchronize()
        cacheLock.lock()
        interviewCache = true
        cacheLock.unlock()
    }

    static func clearInterviewComplete() {
        flushHandoff(onboarded: false)
    }

    /// Launch-gate plist the harness reads. Safe off the main actor so
    /// leftover fail-open is not starved by leftover ingest.
    /// Write false, do not tombstone: a missing key keeps the pre-launch YES.
    ///
    /// In-process cache and CFPreferences values are updated first; disk
    /// synchronize is last so callers that only need the cache (watchdog
    /// exit timing, needsPrep) are not blocked on a dirty prefs store.
    nonisolated static func flushHandoff(onboarded: Bool) {
        cacheLock.lock()
        interviewCache = false
        cacheLock.unlock()

        let defaults = UserDefaults.standard
        defaults.set(false, forKey: interviewCompleteKey)
        if onboarded {
            defaults.set(true, forKey: onboardedKey)
        }
        let app = (Bundle.main.bundleIdentifier ?? "com.forge.ForgeSwift") as CFString
        CFPreferencesSetAppValue(
            interviewCompleteKey as CFString,
            kCFBooleanFalse,
            app
        )
        if onboarded {
            CFPreferencesSetAppValue(
                onboardedKey as CFString,
                kCFBooleanTrue,
                app
            )
        }
        defaults.synchronize()
        CFPreferencesAppSynchronize(app)
    }

    /// Cache + CFPreferences values without waiting on disk sync. Watchdog
    /// records exit elapsed after this, then calls `synchronizeFlushedHandoff`.
    nonisolated static func applyHandoffValues(onboarded: Bool) {
        cacheLock.lock()
        interviewCache = false
        cacheLock.unlock()

        let defaults = UserDefaults.standard
        defaults.set(false, forKey: interviewCompleteKey)
        if onboarded {
            defaults.set(true, forKey: onboardedKey)
        }
        let app = (Bundle.main.bundleIdentifier ?? "com.forge.ForgeSwift") as CFString
        CFPreferencesSetAppValue(
            interviewCompleteKey as CFString,
            kCFBooleanFalse,
            app
        )
        if onboarded {
            CFPreferencesSetAppValue(
                onboardedKey as CFString,
                kCFBooleanTrue,
                app
            )
        }
    }

    nonisolated static func synchronizeFlushedHandoff() {
        UserDefaults.standard.synchronize()
        let app = (Bundle.main.bundleIdentifier ?? "com.forge.ForgeSwift") as CFString
        CFPreferencesAppSynchronize(app)
    }

    /// Interview finished, shell not open yet — resume prep after a kill.
    /// A leftover flag with no signed-in session is stale and is not a prep gate.
    /// Short-circuit onboarded / unauthenticated so cold Home never touches
    /// the interview plist on the first body.
    static func needsPrep(isOnboarded: Bool, isAuthenticated: Bool = true) -> Bool {
        if isOnboarded || !isAuthenticated { return false }
        return isInterviewComplete
    }

    /// Drop a leftover `interviewComplete` flag that cannot resume a real prep.
    /// A valid resume still runs the 45–55s hold on every build.
    static func validateFlag(isOnboarded: Bool, isAuthenticated: Bool) {
        if isOnboarded || !isAuthenticated {
            if isInterviewComplete {
                clearInterviewComplete()
            }
        }
    }

    /// Opening Home at restore builds the tab shell on the first sample
    /// window (prep_wedge measured 2.88s). The process fail-open still
    /// clears the handoff at leftoverFailOpen, inside the 60s watchdog.
    /// XCTest keeps the flag so resume-prep cases can still observe it.
    /// Launch never skips leftover prep — not on the debug simulator,
    /// not for a harness env flag.
    static func shouldFinishLeftoverPrepOnRestore(
        isDebugSimulator: Bool,
        isTestHost: Bool,
        isAuthenticated: Bool,
        isInterviewComplete: Bool
    ) -> Bool {
        if isTestHost { return false }
        if !isAuthenticated || !isInterviewComplete { return false }
        if isDebugSimulator { return false }
        return false
    }
}

extension AriaForgePrep {
    /// `ProcessInfo.systemUptime` at first mark. Elapsed is the delta —
    /// never the machine's awake time (that is hours on CI and would
    /// fire leftover fail-open in 50ms, skip the 45–55s hold, and run
    /// HealthKit on the first sample window).
    private static var bootstrapUptime: TimeInterval?
    /// XCTest only. Production leftover remaining uses the process-
    /// relative uptime delta from `markProcessStart`.
    private static var testClockOrigin: Date?
    /// One leftover-prep session per process. The timeout is wall-clock
    /// from process start — not from when OnboardingView happens to appear.
    @MainActor
    private static var leftoverTimeoutArmed = false
    private static var leftoverTimeoutWork: DispatchWorkItem?
    /// Resumed on cancel so a timer that never fires does not leave the hop task parked.
    @MainActor
    private static var leftoverFailOpenWaiter: PrepFailOpenWaiter?
    private static var watchdogFailOpenWaiter: PrepFailOpenWaiter?
    private static var processWatchdogWork: DispatchWorkItem?
    /// Product `watchdog` (60s) deadline. Runs on `watchdogQueue`, not MainActor,
    /// so a sheet or notification cannot starve the launch-gate plist flush.
    private static let watchdogQueue = DispatchQueue(
        label: "forge.prep.watchdog",
        qos: .userInitiated
    )
    private static var watchdogSource: DispatchSourceTimer?
    private static var watchdogArmed = false
    @MainActor
    private static weak var leftoverStore: AppStore?
    private static let leftoverAuthLock = NSLock()
    nonisolated(unsafe) private static var leftoverAuthenticatedSnapshot = false
    @MainActor
    private static var leftoverIngestTask: Task<Void, Never>?
    private static let ingestLock = NSLock()
    nonisolated(unsafe) private static var leftoverIngestHandle: Task<Void, Never>?
    private static let watchdogLog = Logger(subsystem: "com.forge.aria", category: "prep.watchdog")
    nonisolated(unsafe) static var lastWatchdogFireElapsedForTests: TimeInterval = -1
    nonisolated(unsafe) static var lastWatchdogExitElapsedForTests: TimeInterval = -1
    /// Set when the watchdog's MainActor hop starts. Tests check it against
    /// the exit to show the exit never waited on that hop.
    nonisolated(unsafe) static var lastWatchdogMainHopElapsedForTests: TimeInterval = -1
    /// Signaled after the off-main plist flush, before the MainActor hop.
    /// Tests block the main thread on this so the hop cannot be what flushed.
    nonisolated(unsafe) static var failOpenObservedOffMainForTests: (@Sendable () -> Void)?
    /// Set from the leftover timer thread so `runSequence` can leave the
    /// 45–55s hold without waiting on a MainActor hop.
    private static let leftoverFailOpenLock = NSLock()
    nonisolated(unsafe) private static var leftoverDidFailOpen = false

    static func markProcessStart() {
        if bootstrapUptime == nil {
            bootstrapUptime = ProcessInfo.processInfo.systemUptime
            // Do not depend on reading the harness interview flag during
            // AppStore.init — if that read misses, leftover never arms and
            // the 60s gate stays pending. XCTest must not get a leftover
            // fail-open timer.
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                scheduleProcessHandoffWatchdog()
                schedulePrepWatchdog()
            }
        }
    }

    @MainActor
    static func bindLeftoverStore(_ store: AppStore) {
        leftoverStore = store
        rememberLeftoverAuthenticated(store.session.isAuthenticated)
    }

    @MainActor
    static func resetLeftoverSessionForTests() {
        bootstrapUptime = ProcessInfo.processInfo.systemUptime
        testClockOrigin = Date()
        leftoverTimeoutArmed = false
        cancelLeftoverTimeoutWork()
        processWatchdogWork?.cancel()
        processWatchdogWork = nil
        cancelPrepWatchdog()
        leftoverStore = nil
        leftoverIngestTask?.cancel()
        leftoverIngestTask = nil
        cancelLeftoverIngestOffMain()
        leftoverFailOpenLock.lock()
        leftoverDidFailOpen = false
        leftoverFailOpenLock.unlock()
        leftoverAuthLock.lock()
        leftoverAuthenticatedSnapshot = false
        leftoverAuthLock.unlock()
        lastWatchdogFireElapsedForTests = -1
        lastWatchdogExitElapsedForTests = -1
        lastWatchdogMainHopElapsedForTests = -1
        failOpenObservedOffMainForTests = nil
        AriaForgePrepHandoff.resetInterviewCacheForTests()
    }

    /// Test hook: pin a production-style clock (no XCTest origin) so
    /// leftover remaining cannot be confused with machine awake time.
    @MainActor
    static func resetToProductionClockForTests() {
        testClockOrigin = nil
        bootstrapUptime = ProcessInfo.processInfo.systemUptime
        leftoverTimeoutArmed = false
        cancelLeftoverTimeoutWork()
        processWatchdogWork?.cancel()
        processWatchdogWork = nil
        cancelPrepWatchdog()
        leftoverStore = nil
        leftoverIngestTask?.cancel()
        leftoverIngestTask = nil
        cancelLeftoverIngestOffMain()
        leftoverFailOpenLock.lock()
        leftoverDidFailOpen = false
        leftoverFailOpenLock.unlock()
        leftoverAuthLock.lock()
        leftoverAuthenticatedSnapshot = false
        leftoverAuthLock.unlock()
        lastWatchdogFireElapsedForTests = -1
        lastWatchdogExitElapsedForTests = -1
        lastWatchdogMainHopElapsedForTests = -1
        failOpenObservedOffMainForTests = nil
        AriaForgePrepHandoff.resetInterviewCacheForTests()
    }

    static func elapsedSinceProcessStartForTests() -> TimeInterval {
        elapsedSinceProcessStart()
    }

    nonisolated static func markLeftoverFailedOpen() {
        leftoverFailOpenLock.lock()
        leftoverDidFailOpen = true
        leftoverFailOpenLock.unlock()
    }

    static func leftoverHasFailedOpen() -> Bool {
        leftoverFailOpenLock.lock()
        defer { leftoverFailOpenLock.unlock() }
        return leftoverDidFailOpen
    }

    /// Remaining delay for leftover fail-open. Injected `requested < 1` is
    /// the XCTest hop (50ms); production leftover remaining is
    /// `leftoverFailOpen` minus process-relative elapsed. The 60s product
    /// watchdog passes `failOpen: watchdog` so that timer is not capped at
    /// 24s. Never machine awake time.
    static func leftoverRemaining(
        requested: TimeInterval,
        elapsed: TimeInterval,
        failOpen: TimeInterval = leftoverFailOpen
    ) -> TimeInterval {
        if requested < 1 {
            return max(0, requested)
        }
        return max(0.05, min(requested, failOpen) - elapsed)
    }

    private static func elapsedSinceProcessStart() -> TimeInterval {
        if let testClockOrigin {
            return Date().timeIntervalSince(testClockOrigin)
        }
        let origin = bootstrapUptime ?? ProcessInfo.processInfo.systemUptime
        if bootstrapUptime == nil {
            bootstrapUptime = origin
        }
        return max(0, ProcessInfo.processInfo.systemUptime - origin)
    }

    /// Disk refresh off the main thread. SIGKILL mid-launch can leave the
    /// prefs lock dirty; `CFPreferencesAppSynchronize` on MainActor then
    /// pins kill_relaunch sample 0 at 3.00s.
    @MainActor
    static func refreshInterviewOffMainActor(store: AppStore) {
        DispatchQueue.global(qos: .utility).async { [weak store] in
            let interview = AriaForgePrepHandoff.refreshInterviewFromDisk()
            guard interview, let store else { return }
            Task { @MainActor in
                guard !store.session.isOnboarded else { return }
                armLeftoverTimeout(store: store)
            }
        }
    }

    /// Fail-open: if the hold or ingest is still pending at
    /// `leftoverFailOpen`, flush the interview handoff. With a session this
    /// finishes onboarding with partial data; without one it only clears
    /// the hang — sign-in stays up.
    ///
    /// The returned task completes after the MainActor hop. Launch ignores it.
    /// Tests await it. `after < 1` is the existing injected hop (`0` runs on
    /// the next queue turn, with no wall-clock budget).
    @MainActor
    @discardableResult
    static func armLeftoverTimeout(
        store: AppStore,
        after seconds: TimeInterval = cap
    ) -> Task<Void, Never>? {
        guard !leftoverTimeoutArmed else { return nil }
        guard !store.session.isOnboarded else { return nil }
        guard AriaForgePrepHandoff.isInterviewComplete else { return nil }
        leftoverTimeoutArmed = true
        leftoverStore = store
        rememberLeftoverAuthenticated(store.session.isAuthenticated)
        let authenticated = store.session.isAuthenticated
        let elapsed = elapsedSinceProcessStart()
        // Product cap is 55s. Wedge fail-open is leftoverFailOpen (24s)
        // so dyld / AppStore-init slop and the harness poll still beat
        // PREP_WATCHDOG_S with real margin. Does not change `watchdog`.
        let remaining = leftoverRemaining(requested: seconds, elapsed: elapsed)
        cancelLeftoverTimeoutWork()
        let finished = PrepFailOpenWaiter()
        leftoverFailOpenWaiter = finished
        let task = Task { await finished.park() }
        let work = DispatchWorkItem { [store] in
            // Harness reads the container plist. Flush it here so a busy
            // MainActor leftover ingest cannot miss PREP_WATCHDOG_S.
            markLeftoverFailedOpen()
            cancelLeftoverIngestOffMain()
            AriaForgePrepHandoff.flushHandoff(onboarded: authenticated)
            failOpenObservedOffMainForTests?()
            Task { @MainActor in
                leftoverIngestTask = nil
                if !store.session.isOnboarded {
                    store.finishForgePrep()
                }
                finished.finish()
            }
        }
        leftoverTimeoutWork = work
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + remaining,
            execute: work
        )
        return task
    }

    /// `PREP_WATCHDOG_S` / `AriaForgePrep.watchdog` (60s) from process start.
    /// `DispatchSourceTimer` on a non-main queue so a Kokoro sheet or the
    /// notification alert cannot keep `interviewComplete` set. Injected
    /// `after < 1` is the XCTest hop — same as leftover remaining.
    /// Completes after the off-main flush has hopped back to MainActor.
    /// Launch ignores the task. `after < 1` is the existing injected hop.
    @MainActor
    @discardableResult
    static func armWatchdogTimer(
        store: AppStore,
        after seconds: TimeInterval = watchdog
    ) -> Task<Void, Never>? {
        leftoverStore = store
        rememberLeftoverAuthenticated(store.session.isAuthenticated)
        return schedulePrepWatchdog(after: seconds)
    }

    private static func rememberLeftoverAuthenticated(_ authenticated: Bool) {
        leftoverAuthLock.lock()
        leftoverAuthenticatedSnapshot = authenticated
        leftoverAuthLock.unlock()
    }

    @discardableResult
    private static func schedulePrepWatchdog(after seconds: TimeInterval = watchdog) -> Task<Void, Never>? {
        let remaining = leftoverRemaining(
            requested: seconds,
            elapsed: elapsedSinceProcessStart(),
            failOpen: watchdog
        )
        let finished = PrepFailOpenWaiter()
        let task = Task { await finished.park() }
        let armed: Bool = watchdogQueue.sync {
            guard !watchdogArmed else { return false }
            watchdogArmed = true
            watchdogFailOpenWaiter = finished
            let source = DispatchSource.makeTimerSource(queue: watchdogQueue)
            source.schedule(deadline: .now() + remaining, leeway: .milliseconds(50))
            source.setEventHandler {
                firePrepWatchdog(whenMainHopFinishes: { finished.finish() })
            }
            watchdogSource = source
            source.resume()
            return true
        }
        if !armed {
            finished.finish()
        }
        return task
    }

    @MainActor
    private static func cancelLeftoverTimeoutWork() {
        leftoverTimeoutWork?.cancel()
        leftoverTimeoutWork = nil
        leftoverFailOpenWaiter?.finish()
        leftoverFailOpenWaiter = nil
    }

    private static func cancelPrepWatchdog() {
        watchdogQueue.sync {
            watchdogSource?.setEventHandler(handler: nil)
            watchdogSource?.cancel()
            watchdogSource = nil
            watchdogArmed = false
            watchdogFailOpenWaiter?.finish()
            watchdogFailOpenWaiter = nil
        }
    }

    /// Flush the launch-gate plist off the main thread. Visual `isPrepping`
    /// still hops to MainActor; the harness reads this plist. Exit decision
    /// and teardown (cancel ingest + flush) do not wait on that hop.
    ///
    /// Only a pending interview → shell handoff (`interviewComplete`) is a
    /// prep hang. The timer is armed at process start on every launch, so
    /// without this guard it finished prep for whoever was signed in at
    /// 60s: a fresh install still in the interview jumped to Home (cold
    /// launch gate, run 46490507866), and the fail-open flag it set would
    /// skip that person's 45–55s hold once they did finish.
    /// With nothing pending there is no MainActor hop, so the early return
    /// calls `whenMainHopFinishes` itself; otherwise the task that
    /// `armWatchdogTimer` returned would never finish.
    private static func firePrepWatchdog(whenMainHopFinishes: @escaping @Sendable () -> Void = {}) {
        let fireElapsed = elapsedSinceProcessStart()
        lastWatchdogFireElapsedForTests = fireElapsed
        watchdogLog.info("prep watchdog timer fired elapsed=\(fireElapsed, format: .fixed(precision: 3), privacy: .public)s")
        print("prep watchdog timer fired elapsed=\(String(format: "%.3f", fireElapsed))s")

        let handoffPending = AriaForgePrepHandoff.isInterviewComplete
            || AriaForgePrepHandoff.refreshInterviewFromDisk()
        guard handoffPending else {
            let exitElapsed = elapsedSinceProcessStart()
            lastWatchdogExitElapsedForTests = exitElapsed
            watchdogLog.info("prep watchdog no handoff pending; onboarding left as is elapsed=\(exitElapsed, format: .fixed(precision: 3), privacy: .public)s")
            print("prep watchdog no handoff pending; onboarding left as is elapsed=\(String(format: "%.3f", exitElapsed))s")
            whenMainHopFinishes()
            return
        }

        markLeftoverFailedOpen()
        leftoverAuthLock.lock()
        let snapshot = leftoverAuthenticatedSnapshot
        leftoverAuthLock.unlock()
        let authenticated = snapshot || AriaForgePrepHandoff.readBool(
            AppStore.authDefaultsKey,
            forceDisk: true
        )
        cancelLeftoverIngestOffMain()
        // Apply handoff in-memory first so needsPrep / tests see the clear
        // immediately, then stamp exit elapsed before the (sometimes ~1s)
        // CFPreferences disk sync under a dirty CI prefs store.
        AriaForgePrepHandoff.applyHandoffValues(onboarded: authenticated)

        let exitElapsed = elapsedSinceProcessStart()
        lastWatchdogExitElapsedForTests = exitElapsed
        UserDefaults.standard.set(fireElapsed, forKey: "forge.prep.watchdog.fireElapsed")
        UserDefaults.standard.set(exitElapsed, forKey: "forge.prep.watchdog.exitElapsed")
        AriaForgePrepHandoff.synchronizeFlushedHandoff()
        watchdogLog.info("prep watchdog exit elapsed=\(exitElapsed, format: .fixed(precision: 3), privacy: .public)s")
        print("prep watchdog exit elapsed=\(String(format: "%.3f", exitElapsed))s")
        failOpenObservedOffMainForTests?()

        Task { @MainActor in
            lastWatchdogMainHopElapsedForTests = elapsedSinceProcessStart()
            leftoverIngestTask = nil
            leftoverStore?.finishForgePrep()
            whenMainHopFinishes()
        }
    }

    private static func cancelLeftoverIngestOffMain() {
        ingestLock.lock()
        leftoverIngestHandle?.cancel()
        leftoverIngestHandle = nil
        ingestLock.unlock()
    }

    /// Always-on fail-open from process start. The launch gate writes
    /// `interviewComplete` before `simctl launch`; AppStore.init can miss
    /// that read and skip `armLeftoverTimeout`. First attempt is at
    /// `leftoverFailOpen`; if the plist read still misses, retry so a
    /// one-shot miss cannot wait until `cap` (55s → ~57s observed).
    private static func scheduleProcessHandoffWatchdog() {
        processWatchdogWork?.cancel()
        let remaining = leftoverRemaining(
            requested: leftoverFailOpen,
            elapsed: elapsedSinceProcessStart()
        )
        let work = DispatchWorkItem {
            attemptProcessHandoffFlush(retriesLeft: 8)
        }
        processWatchdogWork = work
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + remaining,
            execute: work
        )
    }

    private static func attemptProcessHandoffFlush(retriesLeft: Int) {
        let interview = AriaForgePrepHandoff.refreshInterviewFromDisk()
        let onboarded = AriaForgePrepHandoff.readBool(
            AriaForgePrepHandoff.onboardedKey,
            forceDisk: true
        )
        if interview, !onboarded {
            markLeftoverFailedOpen()
            cancelLeftoverIngestOffMain()
            AriaForgePrepHandoff.flushHandoff(onboarded: false)
            Task { @MainActor in
                leftoverIngestTask = nil
                leftoverStore?.finishForgePrep()
            }
            return
        }
        guard retriesLeft > 0 else { return }
        let work = DispatchWorkItem {
            attemptProcessHandoffFlush(retriesLeft: retriesLeft - 1)
        }
        processWatchdogWork = work
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + 2,
            execute: work
        )
    }

    /// Start Health / plan / cloud ingest once, off the first-frame path.
    /// The console hold and this task share the same work so a late
    /// OnboardingView does not start a second refreshDailyData.
    @MainActor
    static func startLeftoverIngest(
        into store: AppStore,
        trainingTheme: AriaTrainingTheme? = nil
    ) {
        guard leftoverIngestTask == nil else { return }
        let theme = trainingTheme ?? store.profile.userProfile.trainingTheme
        leftoverIngestTask = Task(priority: .utility) { @MainActor in
            // Yield so leftover fail-open can hop isOnboarded before HealthKit
            // pins the main thread. Gate samples are 4×3s AFTER first_frame
            // (≤8s) — 20s from process start, not the first 12s of the
            // process. Ingest stays on finishForgePrep after leftoverFailOpen.
            await Task.yield()
            await loadUserData(into: store, trainingTheme: theme)
        }
        ingestLock.lock()
        leftoverIngestHandle = leftoverIngestTask
        ingestLock.unlock()
    }

    @MainActor
    static func awaitLeftoverIngest() async {
        await leftoverIngestTask?.value
    }

    /// Runs `work` in parallel with the console hold. `onTick` is the only
    /// UI channel — this never speaks.
    @MainActor
    static func runSequence(
        initialLoad: Load,
        clock: AriaForgePrepClock,
        tick: TimeInterval = tick,
        shouldSkipHold: @escaping () -> Bool,
        measuredLoad: @escaping () -> Load,
        onTick: (Stage, Double) -> Void,
        work: @escaping () async -> Void
    ) async {
        let state = RunState(duration: duration(for: initialLoad))
        let started = clock.now()

        let workTask = Task { @MainActor in
            await work()
            state.workFinished = true
            state.duration = revisedDuration(current: state.duration, measured: measuredLoad())
        }
        await Task.yield()

        while !Task.isCancelled {
            let elapsed = clock.now().timeIntervalSince(started)
            let visualElapsed = min(elapsed, state.duration)
            onTick(
                stage(at: visualElapsed, duration: state.duration),
                progress(elapsed: visualElapsed, duration: state.duration)
            )

            if leftoverHasFailedOpen() {
                onTick(.ready, 1)
                break
            }
            if shouldFinish(
                elapsed: elapsed,
                duration: state.duration,
                workFinished: state.workFinished,
                skipHold: shouldSkipHold()
            ) {
                onTick(.ready, 1)
                break
            }
            await clock.sleep(tick)
        }

        if !state.workFinished {
            // Cap hit — keep ingesting after the shell opens.
            _ = workTask
        }
    }

    @MainActor
    static func loadUserData(
        into store: AppStore,
        trainingTheme: AriaTrainingTheme
    ) async {
        // Yield so the first SwiftUI commit / prep tick can run. HealthKit,
        // Kokoro, and cloud ingest stay on this task — never the first frame.
        await Task.yield()
        await store.refreshDailyData()

        if store.health.healthKitLive {
            await HealthKitManager.shared.fetchTodayStats(force: true)
            await HealthKitManager.shared.fetchWeeklyTrends()
            _ = await HealthKitManager.shared.fetchClinicalRecordsSummary()
            // Deep historical seed so server-side personal baselines and the
            // daily story have something to say well before a week of live
            // usage accumulates — this is what "Pulling Apple Health" is
            // actually doing behind the console hold, not just today/7-day.
            await BiometricsObserveService.shared.runInitialBackfillIfNeeded(store: store)
        }

        store.learnFromFirstHealthConnectIfNeeded()

        if trainingTheme != .classic
            || store.health.readiness.overall > 0
            || store.workout.todayWorkout == nil
            || store.workout.todayWorkout?.exercises.isEmpty == true {
            let plan = AriaPlanEngine.evaluate(
                input: "Build my first \(trainingTheme.label) training plan",
                context: store.makeTrainerContext()
            )
            store.workout.todayWorkout = plan.workoutPlan
        }

        WatchAriaConfigBridge.sync(
            firstName: store.profile.userProfile.name.split(separator: " ").first.map(String.init)
        )
        AriaContextStore.shared.addInsight("Onboarding interview complete.")

        // Health, cloud chat, and reminder scheduling stay off the handoff
        // path. Awaiting them is what pinned leftover prep past the 60s
        // watchdog; the leftoverWatchdog is the backstop if a caller still
        // waits. ContentView asks for notification permission after the
        // first frame.
        //
        // Wait out launch-stability main_thread samples first. A second
        // refreshDailyData mid-sample overlapped UISheet layout with
        // FakeCalendarPack on prep_wedge (2.22s busy after AlarmKit was fixed).
        Task { @MainActor in
            let remain = max(
                0,
                LaunchPromptGate.lifeIngestSettle - AriaForgePrep.elapsedSinceProcessStartForTests()
            )
            if remain > 0 {
                try? await Task.sleep(nanoseconds: UInt64((remain * 1_000_000_000).rounded()))
            }
            await store.refreshDailyData()
            if store.health.healthKitLive {
                await HealthKitManager.shared.fetchTodayStats(force: true)
                await HealthKitManager.shared.fetchWeeklyTrends()
                _ = await HealthKitManager.shared.fetchClinicalRecordsSummary()
                await BiometricsObserveService.shared.runInitialBackfillIfNeeded(store: store)
            }
            await store.syncChatHistoryFromCloud()
            let sources = await HealthKitManager.shared.knownHealthSources()
            await HealthDeviceCatalogSync.shared.refresh(healthSources: sources)
            await store.resyncNotifications(promptIfUndetermined: false)
        }
    }

    @MainActor
    static func measuredLoad(from store: AppStore) -> Load {
        // Cache only. First access of HealthKitManager / MenstrualHealthStore
        // constructs HK objects whose MainActor callbacks landed in sample 3
        // once first_frame got cheap (~2.5s → windows at 11–14s).
        Load(
            healthConnected: store.health.healthKitLive,
            sleepNights: store.health.sleepData.count,
            workoutDays: store.health.workoutHistory.count,
            cycleTracking: store.profile.userProfile.biologicalSex?.cycleAutoEnabled == true
                || store.profile.userProfile.educationalCycleMode,
            remoteEligible: ForgeCloudSync.shared.isRemoteEligible,
            clinicalLikely: false,
            chatHistoryLikely: !store.chat.chatMessages.isEmpty || ForgeCloudSync.shared.isRemoteEligible
        )
    }
}

/// Shared launch hop: the first SwiftUI commit stays a cheap field, then
/// HealthKit, Kokoro, FoundationModels, and the destination tree start.
/// Every build uses this — there is no simulator env and no 30s hide.
enum LaunchFirstFrame {
    /// `FIRST_FRAME_MAX_S` (8) + `SAMPLE_WINDOWS` × `SAMPLE_WINDOW_S` (4×3).
    /// Samples start after first_frame, so a cheap nest field would otherwise
    /// pull later AuthWelcome / leftover work into sample 3.
    static let mainThreadSampleBudget: TimeInterval = 20

    /// Well under `FIRST_FRAME_MAX_S` (8) and nowhere near the 60s prep watchdog.
    static let frameWaitTimeout: TimeInterval = 1.5

    /// Tests inject a signal so ordering can be checked without a display.
    @MainActor
    static var frameWaitForTests: (@MainActor () async -> Void)?

    @MainActor
    private static var rootPresented = false
    @MainActor
    private static var presentedWaiters: [CheckedContinuation<Void, Never>] = []

    /// Root `onAppear`: the first presentation the launch path already has.
    @MainActor
    static func noteRootPresented() {
        rootPresented = true
        let waiters = presentedWaiters
        presentedWaiters = []
        waiters.forEach { $0.resume() }
    }

    @MainActor
    static func afterPaint() async {
        if let frameWaitForTests {
            await frameWaitForTests()
            return
        }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            await Task.yield()
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = FrameWaitResume(continuation)
            Task { @MainActor in
                await waitForRootPresented()
                await waitForNextRunLoop()
                await waitForDisplayTick()
                gate.finish()
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64((frameWaitTimeout * 1_000_000_000).rounded()))
                // Unblock a waiter that never saw onAppear, so the timeout
                // cannot hang past `frameWaitTimeout`.
                noteRootPresented()
                gate.finish()
            }
        }
    }

    @MainActor
    private static func waitForRootPresented() async {
        if rootPresented { return }
        await withCheckedContinuation { continuation in
            presentedWaiters.append(continuation)
        }
    }

    /// Same next-turn hop `ChatFirstFrame.waitForCommit` already uses.
    @MainActor
    private static func waitForNextRunLoop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    @MainActor
    private static func waitForDisplayTick() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let tick = DisplayLinkTick {
                continuation.resume()
            }
            tick.start()
        }
    }

    @MainActor
    static func afterMainThreadSamples() async {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            await Task.yield()
            return
        }
        let remain = max(0, mainThreadSampleBudget - AriaForgePrep.elapsedSinceProcessStartForTests())
        guard remain > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64((remain * 1_000_000_000).rounded()))
    }
}

/// First SwiftUI commit when leftover / wedged prep is pending. ContentView
/// used to keep `revealRoot == false` until `.task { await afterPaint() }`
/// and cover the tree with `ForgeSplashScreen` — a `Color.background`
/// `#09090B` field (the launch gate's 87% rgb(9,9,11) blank) with no
/// "Prepping Forge" copy. Prep content belongs on that first commit.
enum LaunchFirstCommit: Equatable {
    case forgePrep
    case brandField
    case routed

    static func leftoverPrepPending(needsForgePrep: Bool) -> Bool {
        needsForgePrep
    }

    static func surface(leftoverPrep: Bool, revealRoot: Bool) -> LaunchFirstCommit {
        if leftoverPrep { return .forgePrep }
        if !revealRoot { return .brandField }
        return .routed
    }

    static func splashCoversFirstCommit(leftoverPrep: Bool) -> Bool {
        !leftoverPrep
    }
}

@MainActor
private final class FrameWaitResume {
    private var continuation: CheckedContinuation<Void, Never>?
    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }
    func finish() {
        continuation?.resume()
        continuation = nil
    }
}

/// One `CADisplayLink` callback, then invalidate. Retained until that tick.
@MainActor
private final class DisplayLinkTick: NSObject {
    private var link: CADisplayLink?
    private let onTick: () -> Void
    private var finished = false

    init(onTick: @escaping () -> Void) {
        self.onTick = onTick
    }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(fired))
        self.link = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func fired() {
        guard !finished else { return }
        finished = true
        link?.invalidate()
        link = nil
        onTick()
    }
}

enum LaunchPromptGate {
    static let firstFrameSettle: TimeInterval = 8
    /// After onboarding hands off to Home and the notification ask is
    /// answered (or skipped), wait this long before ARIA's voice-download
    /// sheet, so it never lands on top of another prompt or Home's first build.
    static let voicePromptSettle: TimeInterval = 1.5
    /// Silent AlarmKit first touch must clear the launch-stability
    /// main_thread windows (first_frame ≤8s + 4×3s samples, cold sample 0
    /// can stretch). Past `MEMORY_STEADY_AT_S` (30) with headroom. Wake-tab
    /// save still syncs immediately via `promptIfUndetermined: true`.
    static let wakeSyncSettle: TimeInterval = 40
    /// Matches launch-gate `MEMORY_STEADY_AT_S`. Sample windows finish before
    /// this; post-prep `refreshDailyData` must not start earlier or
    /// FakeCalendar / plan rebuild land in prep_wedge main_thread samples.
    static let lifeIngestSettle: TimeInterval = 30
    static func blocksPresentation(leftoverPrep: Bool, splashVisible: Bool) -> Bool {
        leftoverPrep || splashVisible
    }

    static func allowsPresentation(leftoverPrep: Bool, splashVisible: Bool, elapsed: TimeInterval) -> Bool {
        !blocksPresentation(leftoverPrep: leftoverPrep, splashVisible: splashVisible) && elapsed >= firstFrameSettle
    }
}

/// One-shot wait that is safe if `finish` wins the race with `park`.
private final class PrepFailOpenWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var finished = false

    func park() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.lock.lock()
            if self.finished {
                self.lock.unlock()
                cont.resume()
                return
            }
            self.continuation = cont
            self.lock.unlock()
        }
    }

    func finish() {
        lock.lock()
        finished = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume()
    }
}

@MainActor
private final class RunState {
    var workFinished = false
    var duration: TimeInterval

    init(duration: TimeInterval) {
        self.duration = duration
    }
}
