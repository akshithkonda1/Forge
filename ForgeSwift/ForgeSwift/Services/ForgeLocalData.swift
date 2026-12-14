import Foundation
import UserNotifications
import WidgetKit
import ForgeCore

/// The app side of the full erase and of restoring a departure export.
///
/// ForgeCore's `ForgeLocalDataStore` does the capture, erase and restore;
/// this names Forge's real locations and covers what lives outside the
/// container (scheduled notifications, web caches, widgets).
///
/// Erase and restore both finish on the next launch, before any store loads
/// (`finishPendingAtLaunch`). Dozens of stores hold data in memory while Forge
/// runs; a fresh process is the only way none of them shows, or saves back,
/// what was just erased or replaced.
enum ForgeLocalData {
    static let keychainServices = [
        "com.forge.ForgeSwift",
        "com.forge.ForgeSwift.lifeContext",
        "com.forge.ForgeSwift.cycleVault",
        "com.forge.ForgeSwift.pharmacy",
        "com.forge.ForgeSwift.people",
    ]

    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Application Support", isDirectory: true)
    }

    static var locations: ForgeLocalDataLocations {
        let fm = FileManager.default
        var scratch: [URL] = [fm.temporaryDirectory]
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            scratch.append(caches)
        }
        if let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
            // App-switcher snapshots can show personal screens.
            scratch.append(library.appendingPathComponent("SplashBoard", isDirectory: true))
        }
        var keychain: [String: EnumerableSecureStore] = [:]
        for service in keychainServices {
            keychain[service] = KeychainStore(service: service)
        }
        return ForgeLocalDataLocations(
            defaults: .standard,
            defaultsDomain: Bundle.main.bundleIdentifier ?? "com.forge.ForgeSwift",
            sharedDefaults: UserDefaults(suiteName: WatchSnapshotStore.appGroupID),
            sharedDomain: WatchSnapshotStore.appGroupID,
            keychain: keychain,
            applicationSupport: applicationSupport,
            preserved: [ForgeDepartureCopy.folderName, AriaKokoroDelivery.applicationSupportFolder],
            notExported: ["Forge/Reliability", "health-device-catalog.json", HealthTodayCache.folderName],
            scratchFolders: scratch
        )
    }

    static var kept: ForgeDepartureCopy {
        ForgeDepartureCopy(applicationSupport: applicationSupport)
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    // MARK: Launch

    /// First thing in `ForgeSwiftApp.init`, before any store loads.
    @discardableResult
    static func finishPendingAtLaunch() -> ForgeLocalDataLaunch.Outcome {
        ForgeLocalDataLaunch.finishPending(locations: locations, kept: kept)
    }

    // MARK: Erase

    /// Erases everything Forge keeps on this iPhone now, except the kept
    /// departure copy and the downloaded voice model, and marks the next
    /// launch to sweep once more before anything loads.
    @MainActor
    static func eraseEverything() {
        ForgeLocalDataStore.erase(locations)
        try? kept.markPendingErase()
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Departure export

    /// The exact copy a departure export carries so it can be restored after
    /// the erase. Only when the file runs through today: an earlier
    /// membership end can't be applied to raw settings and files, so those
    /// exports get no restore copy.
    static func restoreCopy(
        for archive: AccountExportArchive,
        now: Date = Date()
    ) -> ForgeLocalDataRestore? {
        guard archive.purpose == .departure,
              archive.membershipThroughDay == AccountExportDay.key(for: now) else { return nil }
        return ForgeLocalDataStore.capture(locations)
    }

    // MARK: Restore

    /// Restore replaces everything. It is staged here and applied by the next
    /// launch, after an erase, before any store loads.
    static func stageRestore(_ restore: ForgeLocalDataRestore) throws {
        try kept.stageImport(restore)
    }
}

/// Why Forge is showing the close-and-reopen screen.
enum ForgeRestartNotice: Equatable {
    case erased
    case importStaged
}
