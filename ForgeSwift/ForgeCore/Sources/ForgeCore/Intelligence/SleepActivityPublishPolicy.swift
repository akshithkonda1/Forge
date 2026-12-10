import Foundation

/// When a Sleep Live Activity should be on screen, and when a snapshot
/// refresh should leave the one already up alone.
public enum SleepActivityPublishPolicy: Sendable {

    /// Keep the activity warm from ~3h before wind-down through an hour after.
    public static let leadSeconds: TimeInterval = 3 * 3600
    public static let trailSeconds: TimeInterval = 3600

    public static func shouldSkipUpdate(
        contentMatchesLastPublish: Bool,
        activityAlreadyUp: Bool
    ) -> Bool {
        contentMatchesLastPublish && activityAlreadyUp
    }

    public static func shouldPresent(
        hasDebtNeedGlance: Bool,
        hasEnergyGlance: Bool,
        tonightWindDown: Date?,
        shortStretchHours: Double?,
        now: Date,
        calendar: Calendar = .current
    ) -> Bool {
        let hasGlance = hasDebtNeedGlance || hasEnergyGlance
        guard hasGlance else { return false }

        if let wind = tonightWindDown {
            let start = wind.addingTimeInterval(-leadSeconds)
            let end = wind.addingTimeInterval(trailSeconds)
            if now >= start && now <= end { return true }
        }

        let hour = calendar.component(.hour, from: now)
        if let stretch = shortStretchHours, stretch > 0.05, (6...21).contains(hour) {
            return true
        }
        return false
    }
}
