import Foundation

/// Write-authorization decision for the types Forge asks to share.
///
/// `HKAuthorizationStatus` raw values are 0 notDetermined, 1 sharingDenied,
/// 2 sharingAuthorized. HealthKit stays out of ForgeCore; callers pass those
/// raw values. The predicates match the old synchronous loops:
/// `contains(.sharingAuthorized)` and `allSatisfy(.notDetermined)`, including
/// the empty-catalog cases (`contains` is false, `allSatisfy` is true).
public enum HealthKitWriteAuthorizationProbe {

    public static let notDeterminedRawValue = 0
    public static let sharingDeniedRawValue = 1
    public static let sharingAuthorizedRawValue = 2

    public static func canWrite(statusRawValues: [Int]) -> Bool {
        statusRawValues.contains(sharingAuthorizedRawValue)
    }

    public static func canPresentSheet(statusRawValues: [Int]) -> Bool {
        statusRawValues.allSatisfy { $0 == notDeterminedRawValue }
    }

    /// Runs `read` on a detached utility task. `authorizationStatus(for:)` is
    /// a synchronous healthd XPC; on the main thread that loop stalled launch
    /// (the cold window in #571). The returned value is `read`'s value.
    public static func readOffMain<T: Sendable>(
        _ read: @escaping @Sendable () -> T
    ) async -> T {
        await Task.detached(priority: .utility) {
            read()
        }.value
    }
}

/// What a finished probe is allowed to publish.
public struct HealthKitProbeFinish: Sendable, Equatable {
    /// Value that stays published after this finish.
    public let published: Bool
    /// True when this generation was still the latest and its value was stored.
    public let applied: Bool

    public init(published: Bool, applied: Bool) {
        self.published = published
        self.applied = applied
    }
}

/// Drops a probe that finishes after a newer one has started.
///
/// `begin` / `finish` suspend only long enough to touch the counter, so a
/// second probe can start while the first read is still in flight. The older
/// finish then sees a newer generation and leaves the published value alone.
public actor HealthKitProbeGeneration {
    private var latest: UInt64 = 0
    private var published = false

    public init() {}

    public var current: Bool { published }

    public func begin() -> UInt64 {
        latest &+= 1
        return latest
    }

    public func finish(generation: UInt64, value: Bool) -> HealthKitProbeFinish {
        guard generation == latest else {
            return HealthKitProbeFinish(published: published, applied: false)
        }
        published = value
        return HealthKitProbeFinish(published: published, applied: true)
    }

    /// `begin`, await `read`, `finish`. `read` runs outside the actor so
    /// another probe can begin before this one finishes.
    public func run(_ read: @Sendable () async -> Bool) async -> HealthKitProbeFinish {
        let generation = begin()
        let value = await read()
        return finish(generation: generation, value: value)
    }
}

/// Source contract for the iPhone authorization probes. A revert to the
/// synchronous main-actor `authorizationStatus` loops, or to publishing
/// `isAuthorized` from whichever probe happens to finish last, fails tests
/// that assert these checks on `HealthKitManager.swift`.
public enum HealthKitAuthorizationProbeCallSite {

    public static func loadProbeSource() throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath), encoding: .utf8)
    }

    public static func functionBody(_ source: String, named signature: String) -> String {
        guard let start = source.range(of: signature) else { return "" }
        let from = source[start.lowerBound...]
        guard let brace = from.firstIndex(of: "{") else { return "" }
        var depth = 0
        var index = brace
        while index < from.endIndex {
            let character = from[index]
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(from[brace...index])
                }
            }
            index = from.index(after: index)
        }
        return String(from[brace...])
    }

    /// The main-actor probe methods hop via `readOffMain` and do not call
    /// `authorizationStatus` themselves.
    public static func statusLoopStaysOffMainActorFunctions(_ source: String) -> Bool {
        let write = functionBody(source, named: "func canWriteAnyRequestedType()")
        let sheet = functionBody(source, named: "func canPresentAuthorizationSheet()")
        guard !write.isEmpty, !sheet.isEmpty else { return false }
        guard write.contains("isHealthDataAvailable()"), sheet.contains("isHealthDataAvailable()") else {
            return false
        }
        guard !write.contains("authorizationStatus(for:)"),
              !sheet.contains("authorizationStatus(for:)") else {
            return false
        }
        return write.contains("HealthKitWriteAuthorizationProbe.readOffMain")
            && sheet.contains("HealthKitWriteAuthorizationProbe.readOffMain")
            && write.contains("probeWriteAuthorization")
            && sheet.contains("probeCanPresentSheet")
    }

    /// Already-requested skips the XPC loop. The flag is read before the hop.
    public static func presentSheetSkipsProbeWhenAlreadyRequested(_ source: String) -> Bool {
        let body = functionBody(source, named: "func canPresentAuthorizationSheet()")
        guard let flag = body.range(of: "authorizationRequestedKey"),
              let hop = body.range(of: "readOffMain") else {
            return false
        }
        return flag.lowerBound < hop.lowerBound
    }

    /// Status loops live in the nonisolated probes and use the shared predicates.
    public static func predicatesAreShared(_ source: String) -> Bool {
        let write = functionBody(source, named: "func probeWriteAuthorization(")
        let sheet = functionBody(source, named: "func probeCanPresentSheet(")
        guard !write.isEmpty, !sheet.isEmpty else { return false }
        return write.contains("HKHealthStore.isHealthDataAvailable()")
            && sheet.contains("HKHealthStore.isHealthDataAvailable()")
            && write.contains("HealthKitWriteAuthorizationProbe.canWrite(statusRawValues:")
            && sheet.contains("HealthKitWriteAuthorizationProbe.canPresentSheet(statusRawValues:")
    }

    /// `checkAuthorizationStatus` takes a generation before the write probe
    /// and publishes only through `applyLiveStatus`.
    public static func checkPublishesCurrentGenerationOnly(_ source: String) -> Bool {
        let body = functionBody(source, named: "func checkAuthorizationStatus()")
        guard let begin = body.range(of: "liveStatusProbes.begin()"),
              let probe = body.range(of: "await canWriteAnyRequestedType()"),
              let apply = body.range(of: "applyLiveStatus(") else {
            return false
        }
        guard begin.lowerBound < probe.lowerBound, probe.lowerBound < apply.lowerBound else {
            return false
        }
        return !body.contains("isAuthorized = HealthKitOnboardingAuthorization")
    }

    /// Sample evidence is known before a generation is taken, so an empty
    /// upgrade does not invalidate a check that is already in flight.
    public static func upgradePublishesCurrentGenerationOnly(_ source: String) -> Bool {
        let body = functionBody(source, named: "func upgradeLiveStatusFromHealthEvidence()")
        guard let samples = body.range(of: "await hasReadableHealthEvidence()"),
              let skip = body.range(of: "guard probed else { return }"),
              let begin = body.range(of: "liveStatusProbes.begin()"),
              let probe = body.range(of: "await canWriteAnyRequestedType()"),
              let apply = body.range(of: "applyLiveStatus(") else {
            return false
        }
        guard samples.lowerBound < skip.lowerBound,
              skip.lowerBound < begin.lowerBound,
              begin.lowerBound < probe.lowerBound,
              probe.lowerBound < apply.lowerBound else {
            return false
        }
        return !body.contains("isAuthorized =")
    }

    /// Stale generations do not write `isAuthorized`.
    public static func applyDropsStaleGeneration(_ source: String) -> Bool {
        let body = functionBody(source, named: "func applyLiveStatus(")
        guard let finish = body.range(of: "liveStatusProbes.finish("),
              let write = body.range(of: "isAuthorized =") else {
            return false
        }
        return finish.lowerBound < write.lowerBound && body.contains("outcome.applied")
    }

    /// `readOffMain` is a detached utility task, not a main-actor hop.
    public static func readOffMainIsDetachedUtility(_ source: String) -> Bool {
        let body = functionBody(source, named: "static func readOffMain")
        guard !body.isEmpty else { return false }
        return body.contains("Task.detached(priority: .utility)")
            && !body.contains("MainActor")
    }
}
