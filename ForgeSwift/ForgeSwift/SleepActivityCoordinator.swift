import Foundation
import ActivityKit
import ForgeCore

/// Publishes short-stretch / need / energy onto a Sleep Live Activity when
/// wind-down is near or there is a stretch to glance. Ends otherwise.
@MainActor
enum SleepActivityCoordinator {

    /// Keep the activity warm from ~3h before wind-down through an hour after.
    private static let leadSeconds: TimeInterval = 3 * 3600
    private static let trailSeconds: TimeInterval = 3600

    /// Last content pushed — skip no-op updates so snapshot refreshes do not
    /// thrash Lock Screen / Dynamic Island.
    private static var lastPublished: SleepLiveActivityAttributes.ContentState?

    static func publish(from snapshot: HomeWidgetSnapshot, now: Date = Date()) async {
        // Home may refresh the widget snapshot while the splash still covers
        // first paint — keep ActivityKit off that hop.
        guard SleepAlarmScheduler.allowsLaunchDeferredWork else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            await endAll()
            return
        }

        let shouldShow = shouldPresent(snapshot: snapshot, now: now)
        let state = SleepLiveActivityAttributes.ContentState(
            sleepNeedHours: snapshot.sleepNeedHours,
            shortStretchHours: snapshot.shortStretchHours,
            energyWindowTitle: snapshot.sleepWindowTitle,
            tonightWindDown: snapshot.tonightWindDown,
            tonightNextAction: snapshot.tonightNextAction
        )

        if shouldShow {
            if state == lastPublished, !Activity<SleepLiveActivityAttributes>.activities.isEmpty {
                return
            }
            let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(6 * 3600))
            if let existing = Activity<SleepLiveActivityAttributes>.activities.first {
                await existing.update(content)
            } else {
                _ = try? Activity.request(
                    attributes: SleepLiveActivityAttributes(),
                    content: content
                )
            }
            lastPublished = state
        } else {
            await endAll()
        }
    }

    static func shouldPresent(snapshot: HomeWidgetSnapshot, now: Date = Date()) -> Bool {
        let hasGlance = HomeWidgetSleepDisplay.debtNeedLine(snapshot) != nil
            || HomeWidgetSleepDisplay.energyGlanceLine(snapshot) != nil
            || HomeWidgetSleepDisplay.tonightActionLine(snapshot) != nil
        guard hasGlance else { return false }

        if let wind = snapshot.tonightWindDown {
            let start = wind.addingTimeInterval(-leadSeconds)
            let end = wind.addingTimeInterval(trailSeconds)
            if now >= start && now <= end { return true }
        }

        // Daytime energy glance when short stretch is present.
        let hour = Calendar.current.component(.hour, from: now)
        if let stretch = snapshot.shortStretchHours, stretch > 0.05, (6...21).contains(hour) {
            return true
        }
        return false
    }

    private static func endAll() async {
        lastPublished = nil
        for activity in Activity<SleepLiveActivityAttributes>.activities {
            let final = ActivityContent(state: activity.content.state, staleDate: Date())
            await activity.end(final, dismissalPolicy: .immediate)
        }
    }
}
