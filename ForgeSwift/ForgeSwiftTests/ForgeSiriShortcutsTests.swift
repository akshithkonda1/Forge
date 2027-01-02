import XCTest
@testable import ForgeSwift
import ForgeCore

/// Session gates and Siri route application. Goes through
/// `SiriRouteDecision` so the cases do not depend on first paint.
@MainActor
final class ForgeSiriShortcutsTests: XCTestCase {

    private var savedRoute: Data?
    private var savedAuth: Any?
    private var savedOnboarded: Any?

    override func setUp() {
        super.setUp()
        savedRoute = UserDefaults.standard.data(forKey: PendingSiriRoute.key)
        savedAuth = UserDefaults.standard.object(forKey: AppStore.authDefaultsKey)
        savedOnboarded = UserDefaults.standard.object(forKey: AppStore.onboardedDefaultsKey)
        UserDefaults.standard.removeObject(forKey: PendingSiriRoute.key)
    }

    override func tearDown() {
        if let savedRoute {
            UserDefaults.standard.set(savedRoute, forKey: PendingSiriRoute.key)
        } else {
            UserDefaults.standard.removeObject(forKey: PendingSiriRoute.key)
        }
        restore(AppStore.authDefaultsKey, savedAuth)
        restore(AppStore.onboardedDefaultsKey, savedOnboarded)
        super.tearDown()
    }

    private func restore(_ key: String, _ value: Any?) {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func readyStore() -> AppStore {
        let store = AppStore()
        store.session.isAuthenticated = true
        store.session.isOnboarded = true
        store.session.restartNotice = nil
        store.navigation.activeTab = .home
        store.navigation.pendingHydrationOpen = false
        store.chat.ariaPendingChatPrompt = nil
        return store
    }

    func testAuthenticatedAndOnboardedRouteExecutesOnce() async {
        XCTAssertTrue(
            SiriRouteDecision.mayConsume(
                isAuthenticated: true,
                isOnboarded: true,
                needsForgePrep: false,
                hasRestartNotice: false
            )
        )
        let store = readyStore()
        PendingSiriRoute.store(SiriRoute.openTodaysWorkout.url)
        await SiriRoutePickup.deliver(to: store)
        XCTAssertEqual(store.navigation.activeTab, .workout)
        XCTAssertNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))

        store.navigation.activeTab = .home
        await SiriRoutePickup.deliver(to: store)
        XCTAssertEqual(store.navigation.activeTab, .home, "the route is read once")
    }

    func testUnauthenticatedAfterColdRestoreDoesNotWriteHealthKitOrPromptARIA() async {
        XCTAssertFalse(
            SiriRouteDecision.mayConsume(
                isAuthenticated: false,
                isOnboarded: true,
                needsForgePrep: false,
                hasRestartNotice: false
            )
        )
        let store = AppStore()
        store.session.isAuthenticated = false
        store.session.isOnboarded = true
        store.session.restartNotice = nil
        store.navigation.pendingHydrationOpen = false
        store.chat.ariaPendingChatPrompt = nil

        PendingSiriRoute.store(SiriRoute.logWater.url)
        await SiriRoutePickup.deliver(to: store)
        XCTAssertFalse(store.navigation.pendingHydrationOpen)
        XCTAssertNotNil(
            UserDefaults.standard.data(forKey: PendingSiriRoute.key),
            "an unsigned-in session must not consume the route"
        )

        PendingSiriRoute.store(SiriRoute.askARIA("How did I sleep?").url)
        await SiriRoutePickup.deliver(to: store)
        XCTAssertNil(store.chat.ariaPendingChatPrompt)
        XCTAssertNotNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
    }

    func testRestartNoticeTakesNoSiriAction() async {
        XCTAssertFalse(
            SiriRouteDecision.mayConsume(
                isAuthenticated: true,
                isOnboarded: true,
                needsForgePrep: false,
                hasRestartNotice: true
            )
        )
        let store = readyStore()
        PendingSiriRoute.store(SiriRoute.logWater.url)
        store.session.restartNotice = .erased
        await SiriRoutePickup.deliver(to: store)
        XCTAssertFalse(store.navigation.pendingHydrationOpen)
        XCTAssertNil(store.chat.ariaPendingChatPrompt)
        XCTAssertNil(
            UserDefaults.standard.data(forKey: PendingSiriRoute.key),
            "staging an erase discards the waiting route"
        )
    }

    func testSignOutClearsThePendingRoute() {
        let store = readyStore()
        PendingSiriRoute.store(SiriRoute.openTonight.url)
        XCTAssertNotNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
        store.signOut(persistChat: false)
        XCTAssertNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
        XCTAssertNil(PendingSiriRoute.consume())
    }

    func testABlankSiriQuestionSendsNothing() {
        let store = readyStore()
        store.navigation.activeTab = .home
        store.chat.ariaPendingChatPrompt = nil
        SiriRouteDecision.apply(URL(string: "forge://aria")!, to: store)
        XCTAssertEqual(store.navigation.activeTab, .chat)
        XCTAssertNil(store.chat.ariaPendingChatPrompt)

        store.chat.ariaPendingChatPrompt = nil
        SiriRouteDecision.apply(URL(string: "forge://aria?prompt=%20%20")!, to: store)
        XCTAssertEqual(store.navigation.activeTab, .chat)
        XCTAssertNil(store.chat.ariaPendingChatPrompt)

        // Signed out, a blank question must not open Chat. apply used to skip
        // handleDeepLink, so the signed-out check never ran.
        store.session.isAuthenticated = false
        store.navigation.activeTab = .home
        SiriRouteDecision.apply(URL(string: "forge://aria")!, to: store)
        XCTAssertEqual(store.navigation.activeTab, .home)
        XCTAssertNil(store.chat.ariaPendingChatPrompt)

        // External forge://aria stays on the existing handler, which seeds a prompt.
        store.navigation.activeTab = .home
        store.chat.ariaPendingChatPrompt = nil
        store.session.isAuthenticated = true
        XCTAssertTrue(store.handleDeepLink(URL(string: "forge://aria")!))
        XCTAssertNotNil(store.chat.ariaPendingChatPrompt)
    }

    func testSignOutDuringConsumeDoesNotNavigateOrLogWater() async {
        let store = readyStore()
        defer { SiriRoutePickup.suspendAfterConsumeForTests = nil }
        PendingSiriRoute.store(SiriRoute.logWater.url)
        store.navigation.activeTab = .home
        store.navigation.pendingHydrationOpen = false
        let waterBefore = HealthKitManager.shared.todayWaterMilliliters

        SiriRoutePickup.suspendAfterConsumeForTests = {
            store.signOut(persistChat: false)
        }
        await SiriRoutePickup.deliver(to: store)

        XCTAssertFalse(store.session.isAuthenticated)
        XCTAssertEqual(store.navigation.activeTab, .home)
        XCTAssertFalse(store.navigation.pendingHydrationOpen)
        XCTAssertEqual(HealthKitManager.shared.todayWaterMilliliters, waterBefore)
        XCTAssertNil(
            UserDefaults.standard.data(forKey: PendingSiriRoute.key),
            "a route consumed before sign-out is dropped, not stored again"
        )
    }

    func testRestartNoticeDuringConsumeTakesNoAction() async {
        let store = readyStore()
        defer { SiriRoutePickup.suspendAfterConsumeForTests = nil }
        PendingSiriRoute.store(SiriRoute.logWater.url)
        store.navigation.activeTab = .home
        store.navigation.pendingHydrationOpen = false

        SiriRoutePickup.suspendAfterConsumeForTests = {
            store.session.restartNotice = .erased
        }
        await SiriRoutePickup.deliver(to: store)

        XCTAssertEqual(store.navigation.activeTab, .home)
        XCTAssertFalse(store.navigation.pendingHydrationOpen)
        XCTAssertNil(store.chat.ariaPendingChatPrompt)
        XCTAssertNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
    }

    func testBlankARIARouteWhileSignedOutDoesNothing() async {
        let store = readyStore()
        store.session.isAuthenticated = false
        store.navigation.activeTab = .home
        store.chat.ariaPendingChatPrompt = nil
        PendingSiriRoute.store(URL(string: "forge://aria")!)

        await SiriRoutePickup.deliver(to: store)

        XCTAssertEqual(store.navigation.activeTab, .home)
        XCTAssertNil(store.chat.ariaPendingChatPrompt)
        XCTAssertNotNil(
            UserDefaults.standard.data(forKey: PendingSiriRoute.key),
            "signed out, the blank route stays pending and is not applied"
        )
    }
}
