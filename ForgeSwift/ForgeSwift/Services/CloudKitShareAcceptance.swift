import CloudKit
import ForgeCore
import SwiftUI
import UIKit
import UserNotifications

// ============================================================
// MARK: - Accepting a support share
// ============================================================

/// The receiving half of partner sharing.
///
/// A supporter taps the invite in Messages, iOS opens the CloudKit share URL,
/// and the system hands the share metadata back to whichever app declares
/// `CKSharingSupported` for that container — us. Accepting it is what actually
/// grants access; until this runs, an invite is an offer nobody took up.
///
/// This is also the only place that may write to `PartnerInviteAcceptance`. The
/// Messages extension deliberately cannot: it is gone by the time CloudKit
/// answers, so anything it recorded would be an intention, not an acceptance.
enum PartnerShareAcceptance {

    static let containerIdentifier = "iCloud.com.forge.ForgeSwift"

    /// Posted once a share is accepted, so open cycle UI can refresh without
    /// polling. Carries no digest — only the fact that something changed.
    static let didAcceptNotification = Notification.Name("forge.partnerShare.didAccept")

    static func accept(_ metadata: CKShare.Metadata) {
        // Only accept shares from our own container. A share URL is a link
        // anyone can send; without this check, tapping a stranger's invite for
        // an unrelated app would still route through Forge.
        guard metadata.containerIdentifier == containerIdentifier else { return }

        Task { @MainActor in
            do {
                let share = try await CKContainer(identifier: containerIdentifier)
                    .accept(metadata)
                if let url = share.url {
                    PartnerInviteAcceptance.record(shareURL: url)
                }
                // Now that this device actually holds a share, a refetch is worth
                // doing in the foreground. The silent background wake stays off
                // unless FORGEPartnerCyclePushEnabled is true — sharing's
                // survival is undecided, so a default build does not ask APNs
                // for a token.
                await PartnerCycleSharing.shared.subscribeToUpdates()
                await PartnerCycleSharing.shared.fetchSharedDigest()
                if PartnerCycleSharing.silentPushEnabled {
                    UIApplication.shared.registerForRemoteNotifications()
                }
                NotificationCenter.default.post(name: didAcceptNotification, object: nil)
            } catch {
                // Left unrecorded on purpose. A failed accept that still marked
                // itself accepted would show the supporter a "you're following
                // along" bubble for a share they cannot read.
                #if DEBUG
                print("[PartnerShareAcceptance] accept failed: \(error.localizedDescription)")
                #endif
            }
        }
    }
}

// ============================================================
// MARK: - Delegates
// ============================================================

/// SwiftUI's `App` has no hook for CloudKit share acceptance, so the app vends a
/// delegate purely to receive it.
///
/// Both the application-level and scene-level callbacks are implemented. iOS
/// calls the scene one for scene-based apps — which this is — but the
/// application one still fires in launch paths where no scene has connected yet,
/// and a share dropped on the floor at cold launch is precisely the case a
/// supporter hits when they tap the invite without Forge already running.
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

    func application(_ application: UIApplication,
                     userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        PartnerShareAcceptance.accept(metadata)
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

    /// The silent push a `CKDatabaseSubscription` sends when the owner writes a
    /// new digest. It carries no payload by design, so the only correct response
    /// is to go and fetch.
    ///
    /// Without this the subscription is inert: it wakes the device and the app
    /// does nothing with the wake-up. Returning the right `UIBackgroundFetchResult`
    /// matters too — iOS throttles apps that report `.noData` for pushes it
    /// delivered, so a wrong answer here degrades future delivery.
    ///
    /// Stay on UIKit's caller isolation so the non-Sendable `userInfo` is never
    /// transferred into the MainActor. `nonsending` is SE-0461; Xcode 27 accepts it.
    nonisolated(nonsending) func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async
    -> UIBackgroundFetchResult {
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo),
              notification.containerIdentifier == PartnerShareAcceptance.containerIdentifier
        else { return .noData }

        let digests = await PartnerCycleSharing.shared.fetchSharedDigest()
        return digests.isEmpty ? .noData : .newData
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Simulator and unprovisioned builds land here. Not surfaced: the
        // Support pane refetches on appear, so a supporter without push sees
        // fresh data a moment later rather than never.
        #if DEBUG
        print("[PartnerShareAcceptance] APNs registration failed: \(error.localizedDescription)")
        #endif
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil,
                                                 sessionRole: connectingSceneSession.role)
        // Only the delegate class is set. `sceneClass` stays nil so SwiftUI keeps
        // providing the scene itself — overriding it here would replace the
        // WindowGroup and leave the app with no UI.
        configuration.delegateClass = ForgeSceneDelegate.self
        return configuration
    }
}

final class ForgeSceneDelegate: NSObject, UIWindowSceneDelegate {

    func windowScene(_ windowScene: UIWindowScene,
                     userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        PartnerShareAcceptance.accept(cloudKitShareMetadata)
    }
}
