import Foundation

/// Two gentle weekly targets a person can set for themselves: sessions and
/// active minutes. Zero means "no goal". Progress is shown against the last
/// seven days, which roll forward on their own, so there is no streak to
/// break and no week to fail. Nothing here ever says a goal was missed.
public struct WeeklyGoals: Equatable, Codable, Sendable {
    public static let maxSessions = 7
    public static let maxMinutes = 600
    public static let minutesStep = 30

    public var sessions: Int
    public var minutes: Int

    public init(sessions: Int = 0, minutes: Int = 0) {
        self.sessions = min(max(0, sessions), Self.maxSessions)
        self.minutes = min(max(0, minutes), Self.maxMinutes)
    }

    public var isEmpty: Bool { sessions == 0 && minutes == 0 }

    public struct Progress: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case sessions, minutes }
        public var kind: Kind
        public var done: Int
        public var target: Int
        public var id: String { kind.rawValue }

        public var isReached: Bool { done >= target }
        /// 0...1 for a progress bar.
        public var fraction: Double { target > 0 ? min(1, Double(done) / Double(target)) : 0 }

        public var line: String {
            switch kind {
            case .sessions:
                return isReached
                    ? "\(ForgePlural.count(done, "session")). Goal reached."
                    : "\(done) of \(ForgePlural.count(target, "session"))"
            case .minutes:
                return isReached
                    ? "\(done) min. Goal reached."
                    : "\(done) of \(target) min"
            }
        }
    }

    /// Progress for each goal that is set, against this week's sessions and minutes.
    public func progress(sessions doneSessions: Int, minutes doneMinutes: Int) -> [Progress] {
        var out: [Progress] = []
        if sessions > 0 { out.append(Progress(kind: .sessions, done: max(0, doneSessions), target: sessions)) }
        if minutes > 0 { out.append(Progress(kind: .minutes, done: max(0, doneMinutes), target: minutes)) }
        return out
    }
}
