import Foundation

/// Shared 30-second cardiac emergency check-in. Pure state machine so Watch
/// and iPhone can run the same countdown and tests can prove cancel vs expiry
/// without dialing.
public enum AriaCardiacCountdownPhase: String, Sendable, Codable, Equatable {
    case idle
    case counting
    case cancelled
    case expired
}

public struct AriaCardiacCountdownState: Sendable, Equatable {
    public var phase: AriaCardiacCountdownPhase
    public var remainingSeconds: Int
    public var emergencyID: String?
    public var startedAt: Date?
    public var lastHapticAt: Date?

    public init(
        phase: AriaCardiacCountdownPhase = .idle,
        remainingSeconds: Int = AriaCardiacEmergencyCountdown.durationSeconds,
        emergencyID: String? = nil,
        startedAt: Date? = nil,
        lastHapticAt: Date? = nil
    ) {
        self.phase = phase
        self.remainingSeconds = remainingSeconds
        self.emergencyID = emergencyID
        self.startedAt = startedAt
        self.lastHapticAt = lastHapticAt
    }

    public var isCounting: Bool { phase == .counting }

    /// Same emergency must not start a second 30-second check-in after it
    /// already counted, expired, or was cancelled.
    public func holdsCountdown(for emergencyID: String) -> Bool {
        self.emergencyID == emergencyID && (phase == .counting || phase == .expired || phase == .cancelled)
    }
}

public struct AriaCardiacCountdownTick: Sendable, Equatable {
    public var state: AriaCardiacCountdownState
    public var shouldPlayHaptic: Bool
    public var shouldOpenTel911: Bool
    public var unresponsiveCountdownExpired: Bool
    public var shouldStopHaptics: Bool

    public init(
        state: AriaCardiacCountdownState,
        shouldPlayHaptic: Bool = false,
        shouldOpenTel911: Bool = false,
        unresponsiveCountdownExpired: Bool = false,
        shouldStopHaptics: Bool = false
    ) {
        self.state = state
        self.shouldPlayHaptic = shouldPlayHaptic
        self.shouldOpenTel911 = shouldOpenTel911
        self.unresponsiveCountdownExpired = unresponsiveCountdownExpired
        self.shouldStopHaptics = shouldStopHaptics
    }
}

public enum AriaCardiacEmergencyCountdown {
    public static let durationSeconds = 30
    public static let hapticInterval: TimeInterval = 1

    public static let honestDialCopy =
        "If this countdown reaches 0, Forge opens the 911 dialer. iPhone and Apple Watch still ask you to confirm the call. Forge never silently auto-dials."

    public static func start(
        emergencyID: String,
        now: Date = Date()
    ) -> AriaCardiacCountdownTick {
        let state = AriaCardiacCountdownState(
            phase: .counting,
            remainingSeconds: durationSeconds,
            emergencyID: emergencyID,
            startedAt: now,
            lastHapticAt: now
        )
        return AriaCardiacCountdownTick(state: state, shouldPlayHaptic: true)
    }

    public static func tick(
        _ state: AriaCardiacCountdownState,
        now: Date = Date()
    ) -> AriaCardiacCountdownTick {
        guard state.phase == .counting, let startedAt = state.startedAt else {
            return AriaCardiacCountdownTick(state: state)
        }
        let elapsed = max(0, Int(now.timeIntervalSince(startedAt)))
        let remaining = max(0, durationSeconds - elapsed)
        var next = state
        next.remainingSeconds = remaining

        if remaining == 0 {
            next.phase = .expired
            return AriaCardiacCountdownTick(
                state: next,
                shouldOpenTel911: true,
                unresponsiveCountdownExpired: true,
                shouldStopHaptics: true
            )
        }

        let shouldHaptic: Bool
        if let last = state.lastHapticAt {
            shouldHaptic = now.timeIntervalSince(last) >= hapticInterval
        } else {
            shouldHaptic = true
        }
        if shouldHaptic {
            next.lastHapticAt = now
        }
        return AriaCardiacCountdownTick(state: next, shouldPlayHaptic: shouldHaptic)
    }

    public static func cancel(
        _ state: AriaCardiacCountdownState
    ) -> AriaCardiacCountdownTick {
        var next = state
        next.phase = .cancelled
        next.remainingSeconds = state.remainingSeconds
        return AriaCardiacCountdownTick(state: next, shouldStopHaptics: true)
    }
}

/// WatchConnectivity payload for countdown cancel / unacknowledged expiry.
public struct AriaCardiacCountdownLinkEvent: Sendable, Codable, Equatable {
    public var emergencyID: String
    public var kind: String
    public var remainingSeconds: Int
    public var at: Date

    public init(emergencyID: String, kind: String, remainingSeconds: Int, at: Date = Date()) {
        self.emergencyID = emergencyID
        self.kind = kind
        self.remainingSeconds = remainingSeconds
        self.at = at
    }

    public static let cancelKind = "cancelled"
    public static let expiredKind = "unresponsiveCountdownExpired"
}
