import Foundation
import WatchConnectivity
import ForgeCore

// MARK: - WatchAriaConfigBridge
//
// Mirrors iPhone ARIA/backend config into the shared App Group **and** pushes
// it over WatchConnectivity. Simulators often do not share App Group data
// reliably between iPhone and Watch — WCSession application context is the
// reliable companion path for testing in Xcode.

enum WatchCompanionSyncPolicy {
    static let coalesceSeconds: TimeInterval = 8

    static func shouldPush(
        force: Bool,
        lastSync: Date?,
        now: Date = Date(),
        mayTalkToWatch: Bool
    ) -> Bool {
        guard mayTalkToWatch else { return false }
        if force { return true }
        guard let lastSync else { return true }
        return now.timeIntervalSince(lastSync) >= coalesceSeconds
    }
}

enum WatchAriaConfigBridge {
    static let appGroupID = "group.com.forge.ForgeSwift"
    static var lastSuccessfulPushAt: Date?

    enum Keys {
        static let baseURL = "forge.aria.baseURL"
        static let userId = "forge.aria.userId"
        static let authToken = "forge.aria.authToken"
        static let firstName = "forge.user.firstName"
        /// ISO8601 stamp so the watch can ignore stale contexts.
        static let syncedAt = "forge.companion.syncedAt"
    }

    /// Payload keys used inside WCSession applicationContext / transferUserInfo.
    enum WC {
        static let config = "forge.companion.config"
    }

    @MainActor
    static func sync(firstName: String? = nil, force: Bool = false) {
        let baseURL = AriaService.shared.baseURL.absoluteString
        let userId = AriaContextStore.shared.context.userId
        let name = firstName
            ?? UserDefaults.standard.string(forKey: Keys.firstName)

        var payload: [String: String] = [
            Keys.baseURL: baseURL,
            Keys.userId: userId,
            Keys.syncedAt: ISO8601DateFormatter().string(from: Date()),
        ]
        if let name, !name.isEmpty {
            payload[Keys.firstName] = name
        }
        if let token = ForgeAuthClient.shared.session?.accessToken, !token.isEmpty {
            payload[Keys.authToken] = token
        }
        payload[SleepNudgePolicy.quietWeekDefaultsKey] =
            SleepNudgePolicy.isQuietWeek() ? "true" : "false"
        payload[SleepNudgePolicy.phoneWindDownScheduledKey] =
            SleepNudgePolicy.isPhoneWindDownScheduled() ? "true" : "false"
        if let scheduledAt = SleepNudgePolicy.phoneWindDownScheduledAt() {
            payload[SleepNudgePolicy.phoneWindDownScheduledAtKey] =
                ISO8601DateFormatter().string(from: scheduledAt)
        }

        // Persist non-secrets only. Auth tokens / user ids are secrets
        // (`CompanionConfig.secretKeys`) and must never land in App Group or
        // standard UserDefaults plists (those ride along in backups). The
        // watch still receives secrets over the encrypted WCSession channel
        // and stores them in Keychain via PhoneLinkService.
        let preferencePayload = payload.filter { CompanionConfig.preferenceKeys.contains($0.key) }
        if let shared = UserDefaults(suiteName: appGroupID) {
            for (k, v) in preferencePayload { shared.set(v, forKey: k) }
            for secret in CompanionConfig.secretKeys {
                shared.removeObject(forKey: secret)
            }
        }
        for (k, v) in preferencePayload {
            UserDefaults.standard.set(v, forKey: k)
        }
        for secret in CompanionConfig.secretKeys {
            UserDefaults.standard.removeObject(forKey: secret)
        }

        // WatchConnectivity — reliable for paired simulator + device.
        // Full payload (including secrets) is pushed here only.
        // Hard no-op when the phone should not talk to Watch.
        #if os(iOS)
        guard WCSession.isSupported() else { return }
        #if targetEnvironment(simulator)
        // Unpaired simulator: touching WCSession.default.isPaired can stall
        // MainActor during skip-hold prep. Companion launch is explicit.
        let companion = ProcessInfo.processInfo.environment["FORGE_LAUNCH_WATCH_COMPANION"] == "1"
        guard companion else { return }
        #endif
        let session = WCSession.default
        let mayTalk = PhoneDependency.phoneMayTalkToWatch(
            isActivated: session.activationState == .activated,
            isPaired: session.isPaired,
            isWatchAppInstalled: session.isWatchAppInstalled
        )
        guard WatchCompanionSyncPolicy.shouldPush(
            force: force,
            lastSync: lastSuccessfulPushAt,
            mayTalkToWatch: mayTalk
        ) else { return }
        pushOverWatchConnectivity(payload)
        lastSuccessfulPushAt = Date()
        #endif
    }

    private static func pushOverWatchConnectivity(_ payload: [String: String]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        // Only the iPhone side should push companion config.
        #if os(iOS)
        // Unpaired Simulator: pairingID is null. Do not updateApplicationContext.
        guard PhoneDependency.phoneMayTalkToWatch(
            isActivated: session.activationState == .activated,
            isPaired: session.isPaired,
            isWatchAppInstalled: session.isWatchAppInstalled
        ) else { return }

        let envelope: [String: Any] = [WC.config: payload]
        // Merge with any in-flight workout context so we don't clobber Live Activity state.
        var merged = session.applicationContext
        merged[WC.config] = payload
        merged[SleepNudgePolicy.quietWeekDefaultsKey] = SleepNudgePolicy.isQuietWeek()
        merged[SleepNudgePolicy.phoneWindDownScheduledKey] = SleepNudgePolicy.isPhoneWindDownScheduled()
        if let scheduledAt = SleepNudgePolicy.phoneWindDownScheduledAt() {
            merged[SleepNudgePolicy.phoneWindDownScheduledAtKey] = scheduledAt
        }
        do {
            try session.updateApplicationContext(merged)
            Task { @MainActor in
                WorkoutActivityCoordinator.shared.recordConfigPush(transport: "Context")
            }
        } catch {
            Task { @MainActor in
                WorkoutActivityCoordinator.shared.recordConfigPush(transport: "Context", error: error.localizedDescription)
            }
            guard session.isWatchAppInstalled else { return }
            session.transferUserInfo(envelope)
            Task { @MainActor in
                WorkoutActivityCoordinator.shared.recordConfigPush(transport: "UserInfo")
            }
        }
        guard session.isWatchAppInstalled else { return }
        if session.isReachable {
            session.sendMessage(envelope, replyHandler: { _ in
                Task { @MainActor in
                    WorkoutActivityCoordinator.shared.recordConfigPush(transport: "Direct")
                }
            }, errorHandler: { _ in
                guard WCSession.default.isWatchAppInstalled else { return }
                WCSession.default.transferUserInfo(envelope)
                Task { @MainActor in
                    WorkoutActivityCoordinator.shared.recordConfigPush(transport: "UserInfo")
                }
            })
        } else {
            session.transferUserInfo(envelope)
            Task { @MainActor in
                WorkoutActivityCoordinator.shared.recordConfigPush(transport: "UserInfo")
            }
        }
        #endif
    }

    /// Apply a config dictionary received on the watch (or mirrored back).
    static func applyReceivedConfig(_ payload: [String: String]) {
        // Mirror the phone-side rule: preferences may live in defaults;
        // secrets never do. Watch Keychain ingestion is owned by PhoneLinkService.
        let preferencePayload = payload.filter { CompanionConfig.preferenceKeys.contains($0.key) }
        if let shared = UserDefaults(suiteName: appGroupID) {
            for (k, v) in preferencePayload { shared.set(v, forKey: k) }
            for secret in CompanionConfig.secretKeys {
                shared.removeObject(forKey: secret)
            }
        }
        for (k, v) in preferencePayload {
            UserDefaults.standard.set(v, forKey: k)
        }
        for secret in CompanionConfig.secretKeys {
            UserDefaults.standard.removeObject(forKey: secret)
        }
    }

    /// Extract config from a WCSession message / context dictionary.
    static func config(from message: [String: Any]) -> [String: String]? {
        if let nested = message[WC.config] as? [String: String] {
            return nested
        }
        // Flat fallback
        var flat: [String: String] = [:]
        for key in [Keys.baseURL, Keys.userId, Keys.authToken, Keys.firstName, Keys.syncedAt] {
            if let v = message[key] as? String { flat[key] = v }
        }
        return flat.isEmpty ? nil : flat
    }
}
