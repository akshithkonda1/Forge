import ForgeCore
import SwiftUI
import UIKit
import UserNotifications

// ============================================================
// MARK: - Support shares
// ============================================================

/// Kept so existing observers still compile. Cycle digests are not stored in
/// iCloud, so nothing posts this notification anymore.
enum PartnerShareAcceptance {
    static let didAcceptNotification = Notification.Name("forge.partnerShare.didAccept")
}

// ============================================================
// MARK: - App delegate
// ============================================================

/// Local notification routing. Remote push and CloudKit share acceptance
/// are not part of this build: health data stays on device.
final class ForgeAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let openURLNotification = Notification.Name("forge.app.openURL")


    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AriaForgePrep.markProcessStart()
        UNUserNotificationCenter.current().delegate = self
        // MetricKit + crash-free session tracking. Off the launch main
        // thread — sysctl / MetricKit subscribe / ledger I/O must not sit
        // in first_frame or kill_relaunch samples.
        ReliabilityMonitor.scheduleStart()
        SleepAlarmScheduler.registerCategories()
        Task { @MainActor in _ = ForgeAlarmStore.shared }
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let id = notification.request.identifier
        guard SleepWakeEngine.isWakeNotification(id) else {
            return [.banner, .sound, .list]
        }
        let alarmID = (notification.request.content.userInfo["alarmID"] as? String)
            .flatMap(UUID.init(uuidString:))
        await MainActor.run {
            SleepWakeStore.shared.ringFromNotification(alarmID: alarmID)
        }
        return [.sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        let destination = response.notification.request.content.userInfo["destination"] as? String
        if SleepWakeEngine.isWakeNotification(id) {
            let alarmID = (response.notification.request.content.userInfo["alarmID"] as? String)
                .flatMap(UUID.init(uuidString:))
            switch response.actionIdentifier {
            case SleepWakeEngine.actionSnooze:
                await SleepWakeStore.shared.handleSnoozeAction(alarmID: alarmID)
            case SleepWakeEngine.actionUp:
                await MainActor.run { SleepWakeStore.shared.dismiss() }
            default:
                await MainActor.run { SleepWakeStore.shared.ringFromNotification(alarmID: alarmID) }
                if let url = URL(string: destination ?? "forge://wake") {
                    NotificationCenter.default.post(name: ForgeAppDelegate.openURLNotification, object: url)
                }
            }
            return
        }
        if id == ForgeNotificationScheduler.ID.weeklyAriaReview
            || destination == "forge://aria/weekly" {
            NotificationCenter.default.post(name: WeeklyAriaReviewStore.openNotification, object: nil)
        }
        if id == ForgeNotificationScheduler.ID.partnerSupport
            || destination == ForgeWidgetLink.support.absoluteString,
           let url = URL(string: destination ?? ForgeWidgetLink.support.absoluteString) {
            NotificationCenter.default.post(name: ForgeAppDelegate.openURLNotification, object: url)
            return
        }
        if let destination, let url = URL(string: destination) {
            NotificationCenter.default.post(name: ForgeAppDelegate.openURLNotification, object: url)
        }
        if id.hasPrefix("forge.notif.aria.risk")
            || destination == AriaHealthRiskBridge.destination,
           let url = URL(string: destination ?? AriaHealthRiskBridge.destination) {
            NotificationCenter.default.post(name: ForgeAppDelegate.openURLNotification, object: url)
        }
    }
}
