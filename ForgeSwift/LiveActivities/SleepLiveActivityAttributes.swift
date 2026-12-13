import Foundation
import ActivityKit

/// Lock Screen / Dynamic Island glance for short stretch, sleep need, and
/// the energy window already staged on `HomeWidgetSnapshot`.
struct SleepLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var sleepNeedHours: Double?
        var shortStretchHours: Double?
        var energyWindowTitle: String?
        var tonightWindDown: Date?
        /// Same decisive next action as in-app Tonight (glance-sized).
        var tonightNextAction: String?
    }
}
