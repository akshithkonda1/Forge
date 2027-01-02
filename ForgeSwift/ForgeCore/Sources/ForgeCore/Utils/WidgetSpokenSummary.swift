import Foundation

// MARK: - Widget VoiceOver summaries
//
// Lock Screen widgets are an icon plus a number. Read element by element,
// VoiceOver says the SF Symbol's name and a bare value ("bolt heart fill,
// 72"). Each accessory widget speaks one of these lines instead.

public enum WidgetSpokenSummary {
    /// "Readiness 72, Good" or "Readiness not measured yet".
    public static func readiness(_ snapshot: HomeWidgetSnapshot) -> String {
        guard snapshot.hasReadiness else { return "Readiness not measured yet" }
        return "Readiness \(snapshot.readiness), \(ReadinessBand(score: snapshot.readiness).label)"
    }

    /// "Water, 45 percent of today's goal".
    public static func hydration(_ snapshot: HomeWidgetSnapshot) -> String {
        let percent = (snapshot.hydrationFraction * 100).forgeRoundedInt
        return "Water, \(percent) percent of today's goal"
    }

    /// "Sleep, 7.2 hours last night", plus tonight's action when there is one.
    public static func sleep(_ snapshot: HomeWidgetSnapshot) -> String {
        var line = HomeWidgetSleepDisplay.hasHoursToShow(snapshot.sleepHours)
            ? "Sleep, \(String(format: "%.1f", snapshot.sleepHours)) hours last night"
            : "Sleep, no night recorded yet"
        if let action = HomeWidgetSleepDisplay.tonightActionLine(snapshot) {
            line += ". Tonight: \(action)"
        }
        return line
    }
}
