import Foundation
import ActivityKit
import ForgeCore

/// Publishes short-stretch / need / energy onto a Sleep Live Activity when
/// wind-down is near or there is a stretch to glance. Ends otherwise.
@MainActor
enum SleepActivityCoordinator {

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
            if SleepActivityPublishPolicy.shouldSkipUpdate(
                contentMatchesLastPublish: state == lastPublished,
                activityAlreadyUp: !Activity<SleepLiveActivityAttributes>.activities.isEmpty
            ) {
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
        // Main's tonight-action line counts as a glance alongside energy.
        SleepActivityPublishPolicy.shouldPresent(
            hasDebtNeedGlance: HomeWidgetSleepDisplay.debtNeedLine(snapshot) != nil,
            hasEnergyGlance: HomeWidgetSleepDisplay.energyGlanceLine(snapshot) != nil
                || HomeWidgetSleepDisplay.tonightActionLine(snapshot) != nil,
            tonightWindDown: snapshot.tonightWindDown,
            shortStretchHours: snapshot.shortStretchHours,
            now: now
        )
    }

    private static func endAll() async {
        lastPublished = nil
        for activity in Activity<SleepLiveActivityAttributes>.activities {
            let final = ActivityContent(state: activity.content.state, staleDate: Date())
            await activity.end(final, dismissalPolicy: .immediate)
        }
    }
}
