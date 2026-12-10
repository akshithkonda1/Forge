import Foundation
import UserNotifications
import WidgetKit
import ForgeCore

/// The app side of the context file and of "Delete local data".
///
/// ForgeCore's `ForgeLocalDataStore` does the capture, erase and restore;
/// this names Forge's real locations, builds the plain-language summary from
/// the app's stores, and covers what lives outside the container (scheduled
/// notifications, web caches, widgets).
///
/// Erase and import both finish on the next launch, before any store loads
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
            preserved: [ForgeContextKeptCopy.folderName, AriaKokoroDelivery.applicationSupportFolder],
            notExported: ["Forge/Reliability", "health-device-catalog.json"],
            scratchFolders: scratch
        )
    }

    static var kept: ForgeContextKeptCopy {
        ForgeContextKeptCopy(applicationSupport: applicationSupport)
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
    /// context-file copy and the downloaded voice model, and marks the next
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

    // MARK: Build

    @MainActor
    static func buildContextFile(store: AppStore, now: Date = Date()) -> ForgeContextFile {
        let restore = ForgeLocalDataStore.capture(locations)
        return ForgeContextFile(
            createdAt: now,
            appVersion: appVersion,
            summary: ForgeContextSummary.make(store: store, now: now),
            readable: ForgeLocalDataStore.readable(restore, extras: decryptedExtras()),
            restore: restore
        )
    }

    /// The vaults seal their files with Keychain keys, so the generic
    /// `readable` view would only show their size. Decrypt them here.
    @MainActor
    static func decryptedExtras() -> [String: ForgeContextJSON] {
        var extras: [String: ForgeContextJSON] = [:]
        if let live = try? MenstrualHealthStore.makeVault().readLive() {
            extras["cycle"] = ForgeContextJSON.from(live)
        }
        let lifeVault = LifeContextVault(
            secureStore: KeychainStore(service: "com.forge.ForgeSwift.lifeContext"),
            rootDirectory: LifeContextVault.defaultRoot()
        )
        if let facts = try? lifeVault.loadFacts(), !facts.isEmpty,
           let data = try? JSONEncoder().encode(facts) {
            extras["lifeContext"] = ForgeContextJSON.from(data)
        }
        return extras
    }

    // MARK: Import

    /// Opens a context file's bytes. A locked file needs its password.
    static func open(_ data: Data, password: String?) throws -> ForgeContextFile {
        if ForgeContextCrypto.isLocked(data) {
            guard let password, !password.isEmpty else { throw ForgeContextCryptoError.locked }
            return try ForgeContextFile.decode(ForgeContextCrypto.unlock(data, password: password))
        }
        return try ForgeContextFile.decode(data)
    }

    /// Import replaces everything. It is staged here and applied by the next
    /// launch, after an erase, before any store loads.
    static func stageImport(_ file: ForgeContextFile) throws {
        try kept.stageImport(file.restore)
    }
}

/// Why Forge is showing the close-and-reopen screen.
enum ForgeRestartNotice: Equatable {
    case erased
    case importStaged
}

// MARK: - Summary

/// The plain-language part of the context file: what another AI model reads
/// to pick up where ARIA left off.
enum ForgeContextSummary {
    static let chatMessageLimit = 60
    static let workoutLimit = 20

    @MainActor
    static func make(store: AppStore, now: Date = Date()) -> String {
        var out: [String] = []
        let day = ForgeDates.yyyyMMdd(from: now)
        out.append("# Forge context")
        out.append("Saved \(day) from Forge on iPhone. Everything Forge knew about this person, written so another AI model can use it as context. The `readable` and `restore` sections of this file hold the full data.")

        let profile = store.profile.userProfile
        var about: [String] = []
        if !profile.name.isEmpty { about.append("Name: \(profile.name)") }
        if let age = profile.age { about.append("Age: \(age)") }
        if let height = profile.height { about.append("Height: \(Int(height.rounded())) cm") }
        if let weight = profile.weight { about.append("Weight: \(Int(weight.rounded())) kg") }
        if !profile.fitnessGoals.isEmpty {
            about.append("Fitness goals: " + profile.fitnessGoals.map { String(describing: $0) }.joined(separator: ", "))
        }
        about.append("Experience: \(String(describing: profile.experienceLevel))")
        if !profile.interestTags.isEmpty {
            about.append("Interests: " + profile.interestTags.joined(separator: ", "))
        }
        section("Profile", about, into: &out)

        let aria = AriaContextStore.shared.context
        var knows: [String] = []
        if !aria.currentGoals.isEmpty { knows.append("Goals: " + aria.currentGoals.joined(separator: "; ")) }
        if !aria.constraints.isEmpty { knows.append("Constraints: " + aria.constraints.joined(separator: "; ")) }
        if !aria.recentPatterns.isEmpty { knows.append("Patterns: " + aria.recentPatterns.joined(separator: "; ")) }
        if !aria.lastInsights.isEmpty { knows.append("Recent insights: " + aria.lastInsights.prefix(10).joined(separator: "; ")) }
        knows.append("Relationship level with ARIA: \(aria.relationshipLevel) of 10")
        section("What ARIA knows", knows, into: &out)

        section("ARIA's memory", AriaContextStore.shared.memory.items.map(\.text), into: &out)
        section("Notes", AriaKnowledgeLedgerStore.load().facts.map { "[\($0.category.title)] \($0.summary)" }, into: &out)

        let persona = QualityOfLifeLivingStore.loadPersona()
        var living: [String] = ["Archetype: \(persona.archetype.title)"]
        if let food = persona.nutritionRelationship, !food.isEmpty { living.append("Relationship with food: \(food)") }
        section("Living profile", living, into: &out)

        let prefs = AriaCompanionPreferencesStore.load()
        section("ARIA settings", [
            "Tone: \(prefs.tone.title)",
            "Check-ins: \(prefs.checkInCadence.title)",
            "Memory: \(prefs.memoryEnabled ? "on" : "off")",
        ], into: &out)

        section("Medicines", MedicationPharmacy.savedNames(), into: &out)
        section("People", PeopleDirectoryStore.load().people.map { "\($0.firstName) (\($0.relation.rawValue))" }, into: &out)

        section("Recent workouts", store.health.workoutHistory.prefix(workoutLimit).map {
            "\($0.name), \($0.date), \($0.duration)"
        }, into: &out)
        section("Personal records", store.health.personalRecords.map {
            "\($0.exercise): \($0.value) \($0.unit) (\($0.date))"
        }, into: &out)

        let chat = store.chat.chatMessages.suffix(chatMessageLimit).map { message in
            let who = message.role == .user ? "Person" : "ARIA"
            return "\(who): \(message.content)"
        }
        section("Latest conversation with ARIA", chat, into: &out)

        return out.joined(separator: "\n")
    }

    private static func section(_ title: String, _ lines: [String], into out: inout [String]) {
        let kept = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !kept.isEmpty else { return }
        out.append("")
        out.append("## \(title)")
        out.append(contentsOf: kept.map { "- \($0)" })
    }
}
