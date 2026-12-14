import XCTest
@testable import ForgeSwift
import ForgeCore

/// Locks the persisted setters and AppStore hooks in AppDomainStores.swift.
/// They replaced `@Published` + `didSet` on AppStore, so every write must
/// still reach UserDefaults (or the hook), whoever makes it, including an
/// in-place mutation such as `profile.userProfile.name = …`.
@MainActor
final class AppDomainStoresTests: XCTestCase {

    /// Every UserDefaults key these tests write. Saved in setUp and put back
    /// in tearDown so no other test sees them.
    private static let touchedKeys = [
        AppStore.onboardedDefaultsKey,
        AppStore.authDefaultsKey,
        AppStore.ariaMeetKey,
        AppStore.trainingHabitsKey,
        AppStore.chatXPKey,
        AppStore.chatLevelKey,
        "forge.aria.pinnedCoach.v1",
        "forge.notificationSettings",
        "forge.briefNotificationsEnabled",
    ]
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        saved = [:]
        for key in Self.touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                saved[key] = value
            }
        }
    }

    override func tearDown() {
        for key in Self.touchedKeys {
            if let value = saved[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        saved = [:]
        super.tearDown()
    }

    // MARK: - SessionStore

    func testOnboardedAndAuthenticatedWriteThrough() {
        let session = SessionStore()

        session.isOnboarded = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: AppStore.onboardedDefaultsKey))
        session.isOnboarded = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: AppStore.onboardedDefaultsKey))

        session.isAuthenticated = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: AppStore.authDefaultsKey))
        session.isAuthenticated = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: AppStore.authDefaultsKey))
    }

    func testHasMetAriaWritesThroughAndReloads() {
        UserDefaults.standard.set(false, forKey: AppStore.ariaMeetKey)
        let session = SessionStore()
        XCTAssertFalse(session.hasMetAria)

        session.hasMetAria = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: AppStore.ariaMeetKey))
        XCTAssertTrue(SessionStore().hasMetAria, "A new store starts from the persisted value")
    }

    // MARK: - ProfileStore

    func testAccountDeletionDoesNotReportSuccessWhileDataRemains() {
        let store = AppStore()
        store.profile.userProfile.name = "Akshith"
        store.health.sleepData = [
            SleepData(
                date: "2026-12-01",
                totalHours: 7,
                deepMinutes: 60,
                remMinutes: 80,
                lightMinutes: 200,
                awakeMinutes: 20,
                score: 80
            )
        ]
        store.chat.chatMessages = [
            ChatMessage(
                id: "m1",
                role: .user,
                content: "keep this",
                timestamp: Date(),
                richCard: nil,
                toolCallsMade: nil
            )
        ]

        let reported = store.deleteLocalAccount()
        let profileLeft = !store.profile.userProfile.name.isEmpty
        let healthLeft = !store.health.sleepData.isEmpty
        let chatLeft = !store.chat.chatMessages.isEmpty
        if reported {
            XCTAssertEqual(store.profile.userProfile.name, "")
            XCTAssertTrue(store.health.sleepData.isEmpty)
            XCTAssertTrue(store.chat.chatMessages.isEmpty)
        }
        XCTAssertFalse(
            reported && (profileLeft || healthLeft || chatLeft),
            "deletion reported success while account data was still in memory"
        )
    }

    func testInPlaceProfileEditRunsTheProfileHook() {
        let profile = ProfileStore()
        var calls = 0
        profile.onUserProfileChange = { calls += 1 }

        profile.userProfile.name = "Maya"
        XCTAssertEqual(calls, 1, "An in-place mutation is a write and must persist")
        XCTAssertEqual(profile.userProfile.name, "Maya")

        profile.userProfile = emptyProfile
        XCTAssertEqual(calls, 2)
    }

    func testNotificationChangesSaveAndRunTheResyncHook() {
        let profile = ProfileStore()
        var calls = 0
        profile.onNotificationPreferencesChange = { calls += 1 }

        var settings = profile.notificationSettings
        settings.weeklySummary.toggle()
        profile.notificationSettings = settings
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(ForgePersistence.loadNotificationSettings(), settings)

        let brief = !profile.briefNotificationsEnabled
        profile.briefNotificationsEnabled = brief
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(ForgePersistence.loadBriefNotificationsEnabled(), brief)
    }

    func testTrainingHabitsEncodeOnEveryWrite() throws {
        let profile = ProfileStore()
        profile.trainingHabits.mode = .ariaLeads

        let data = try XCTUnwrap(UserDefaults.standard.data(forKey: AppStore.trainingHabitsKey))
        let decoded = try JSONDecoder().decode(TrainingHabits.self, from: data)
        XCTAssertEqual(decoded.mode, .ariaLeads)
    }

    // MARK: - ChatStore

    func testChatMomentumWritesThrough() {
        let chat = ChatStore()
        chat.chatXP = 42
        chat.chatLevel = 3
        XCTAssertEqual(UserDefaults.standard.integer(forKey: AppStore.chatXPKey), 42)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: AppStore.chatLevelKey), 3)
    }

    func testChatLevelNeverStartsBelowOne() {
        UserDefaults.standard.set(0, forKey: AppStore.chatLevelKey)
        XCTAssertEqual(ChatStore().chatLevel, 1)
    }

    func testPinnedCoachPersistsAndClearsToEmpty() {
        let chat = ChatStore()
        chat.pinnedCoachAgent = .sleep
        XCTAssertEqual(UserDefaults.standard.string(forKey: "forge.aria.pinnedCoach.v1"), "sleep")
        XCTAssertEqual(ChatStore().pinnedCoachAgent, .sleep)

        chat.pinnedCoachAgent = nil
        XCTAssertEqual(UserDefaults.standard.string(forKey: "forge.aria.pinnedCoach.v1"), "")
        XCTAssertNil(ChatStore().pinnedCoachAgent)
    }

    // MARK: - AppStore wiring

    func testAppStoreInstallsTheProfileHooks() {
        let store = AppStore()
        XCTAssertNotNil(store.profile.onUserProfileChange, "Profile writes would skip the Keychain")
        XCTAssertNotNil(
            store.profile.onNotificationPreferencesChange,
            "Notification toggles would not reschedule"
        )
    }
}
