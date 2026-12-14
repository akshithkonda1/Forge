import Foundation

// MARK: - Apple Health write failures
//
// Forge keeps its own copy of every workout, in-bed window and cycle log, and
// also writes them to Apple Health. When that second write fails, the person
// should know: the app promises "saves this session to Apple Health".
//
// The notice is shown as a toast over whatever screen is up, so a cycle log's
// wording never names the cycle, and each kind is shown at most once per app
// launch so a deliberate "don't let Forge write" choice doesn't nag.

public enum HealthWriteKind: String, Sendable, CaseIterable {
    case workout
    case sleep
    case cycleLog
}

public struct HealthWriteNotice: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let kind: HealthWriteKind
    public let title: String
    public let message: String

    public init(id: UUID = UUID(), kind: HealthWriteKind, title: String, message: String) {
        self.id = id
        self.kind = kind
        self.title = title
        self.message = message
    }

    /// What VoiceOver announces when the notice appears.
    public var announcement: String { "\(title). \(message)" }

    public static func make(kind: HealthWriteKind, permissionDenied: Bool) -> HealthWriteNotice {
        let title: String
        switch kind {
        case .workout: title = "Workout not saved to Apple Health"
        case .sleep: title = "Sleep window not saved to Apple Health"
        // Shown over any screen: say nothing about what was logged.
        case .cycleLog: title = "Not saved to Apple Health"
        }
        let message = permissionDenied
            ? "It's saved in Forge. To add it to Health, allow Forge in Settings › Health › Data Access & Devices."
            : "It's saved in Forge, but Apple Health didn't accept it this time."
        return HealthWriteNotice(kind: kind, title: title, message: message)
    }
}

/// Lets each kind of failure through once per app launch.
public struct HealthWriteFailureGate: Sendable {
    private var shown: Set<HealthWriteKind> = []

    public init() {}

    public mutating func notice(for kind: HealthWriteKind, permissionDenied: Bool) -> HealthWriteNotice? {
        guard shown.insert(kind).inserted else { return nil }
        return HealthWriteNotice.make(kind: kind, permissionDenied: permissionDenied)
    }
}
