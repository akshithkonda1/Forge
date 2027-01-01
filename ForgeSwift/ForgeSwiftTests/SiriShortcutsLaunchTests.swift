import XCTest
@testable import ForgeSwift
import ForgeCore

/// Launch-path pins for the Siri / Shortcuts hand-off. Each case fails if
/// the matching performance fix is reverted.
final class SiriShortcutsLaunchTests: XCTestCase {

    func testAppInitAndBodyDoNotReadThePendingRoute() throws {
        let source = try sourceFile("ForgeSwiftApp.swift")
        guard let initStart = source.range(of: "init() {"),
              let bodyStart = source.range(of: "var body: some Scene") else {
            XCTFail("ForgeSwiftApp init/body")
            return
        }
        let initBody = String(source[initStart.lowerBound..<bodyStart.lowerBound])
        XCTAssertTrue(
            initBody.contains("PendingSiriRoute.purgeExpiredOrCorrupt()"),
            "init may drop stale pending data, and must not execute it"
        )
        XCTAssertFalse(initBody.contains("PendingSiriRoute.consume"), "init must not consume or run a Siri route")
        XCTAssertFalse(
            source.contains("PendingSiriRoute.consume()"),
            "the launch path must not consume the route synchronously on main"
        )
        XCTAssertTrue(source.contains("SiriRoutePickup.deliver"))
        XCTAssertTrue(source.contains("LaunchFirstFrame.afterPaint()"))
        let pickup = try sourceFile("ForgeSiriShortcuts.swift")
        XCTAssertTrue(pickup.contains("PendingSiriRoute.consumeOffMain()"))
    }

    func testActivationHandlerDoesNotConsumeOnMain() throws {
        let source = try sourceFile("ForgeSwiftApp.swift")
        guard let start = source.range(of: "didBecomeActiveNotification"),
              let end = source.range(of: ".onOpenURL") else {
            XCTFail("activation handler")
            return
        }
        let activation = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertFalse(activation.contains("PendingSiriRoute.consume()"))
        XCTAssertFalse(activation.contains("UserDefaults."))
        XCTAssertFalse(activation.contains("UserDefaults("))
        XCTAssertFalse(activation.contains("suiteName"))
        XCTAssertTrue(activation.contains("SiriRoutePickup.deliver"))
        XCTAssertFalse(activation.contains("Timer"))
        XCTAssertFalse(activation.contains("Task.sleep"))
    }

    func testScenePhaseDoesNotReadTheSiriRoute() throws {
        let source = try sourceFile("ContentView.swift")
        guard let start = source.range(of: "scenePhase") else {
            XCTFail("scenePhase")
            return
        }
        let rest = String(source[start.lowerBound...])
        XCTAssertFalse(rest.contains("PendingSiriRoute"))
        XCTAssertFalse(rest.contains("SiriRoutePickup"))
    }

    func testPickupWaitsForFirstPaintThenReadsOffMain() throws {
        let source = try sourceFile("ForgeSiriShortcuts.swift")
        let body = swiftFunctionBody(source, name: "deliver")
        XCTAssertFalse(body.isEmpty)
        XCTAssertTrue(body.contains("LaunchFirstFrame.afterPaint()"))
        XCTAssertTrue(body.contains("PendingSiriRoute.consumeOffMain()"))
        XCTAssertFalse(body.contains("PendingSiriRoute.consume()"))
        XCTAssertFalse(body.contains("Timer"))
        XCTAssertFalse(body.contains("Task.sleep"))
        XCTAssertEqual(
            source.components(separatedBy: "PendingSiriRoute.storedNotification").count - 1,
            1,
            "leaveRoute posts once; the app owns the single observer"
        )
        let app = try sourceFile("ForgeSwiftApp.swift")
        XCTAssertEqual(
            app.components(separatedBy: "PendingSiriRoute.storedNotification").count - 1,
            1,
            "one stored-route observer, not two"
        )
    }

    func testIntentPerformStaysCheapAndOffHealthKit() throws {
        let source = try sourceFile("ForgeSiriShortcuts.swift")
        XCTAssertFalse(source.contains("HealthKit"))
        XCTAssertFalse(source.contains("HKHealthStore"))
        XCTAssertFalse(source.contains("URLSession"))
        XCTAssertFalse(source.contains("HomeWidgetSnapshotStore.load()"))
        XCTAssertTrue(source.contains("SiriReadinessAnswer.spokenLineOffMain()"))
        guard let start = source.range(of: "struct ForgeReadinessSiriIntent"),
              let end = source.range(of: "struct ForgeAskARIASiriIntent") else {
            XCTFail("readiness intent")
            return
        }
        let readiness = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(readiness.contains("spokenLineOffMain()"))
        XCTAssertFalse(readiness.contains("HealthKit"))
        XCTAssertFalse(readiness.contains("HomeWidgetSnapshotStore.load()"))
    }

    @MainActor
    func testSignedOutRouteIsNotDeliveredAndIsDeliveredOnceAfterSignIn() async {
        let store = makeStore(authenticated: false, onboarded: true)
        defer { clearPendingRoute() }
        PendingSiriRoute.store(SiriRoute.logWater.url)
        store.navigation.pendingHydrationOpen = false

        await SiriRoutePickup.deliver(to: store)
        XCTAssertFalse(store.navigation.pendingHydrationOpen, "signed out must not log water or open Hydration")
        XCTAssertNotNil(
            UserDefaults.standard.data(forKey: PendingSiriRoute.key),
            "the pending route stays until sign-in"
        )

        store.session.isAuthenticated = true
        await SiriRoutePickup.deliver(to: store)
        XCTAssertTrue(store.navigation.pendingHydrationOpen)
        XCTAssertNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))

        store.navigation.pendingHydrationOpen = false
        await SiriRoutePickup.deliver(to: store)
        XCTAssertFalse(store.navigation.pendingHydrationOpen, "the route is delivered once")
    }

    @MainActor
    func testRouteWaitsThroughOnboardingAndDeliversWhenOnboarded() async {
        let store = makeStore(authenticated: true, onboarded: false)
        defer { clearPendingRoute() }
        PendingSiriRoute.store(SiriRoute.logWater.url)
        store.navigation.pendingHydrationOpen = false

        await SiriRoutePickup.deliver(to: store)
        XCTAssertFalse(store.navigation.pendingHydrationOpen, "onboarding must not follow the Siri route yet")
        XCTAssertNotNil(
            UserDefaults.standard.data(forKey: PendingSiriRoute.key),
            "the pending route stays until onboarding finishes"
        )

        store.session.isOnboarded = true
        await SiriRoutePickup.deliver(to: store)
        XCTAssertTrue(store.navigation.pendingHydrationOpen)
        XCTAssertNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
    }

    func testFinishingOnboardingDeliversAWaitingSiriRoute() throws {
        let app = try sourceFile("ForgeSwiftApp.swift")
        guard let start = app.range(of: "onChange(of: store.session.isOnboarded)"),
              let end = app.range(of: "didBecomeActiveNotification") else {
            XCTFail("onboarded observer")
            return
        }
        let observer = String(app[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(observer.contains("SiriRoutePickup.deliver"))
        XCTAssertTrue(observer.contains("needsForgePrep"))
    }

    @MainActor
    func testExpiredRouteIsDroppedAfterSignIn() async {
        let store = makeStore(authenticated: false, onboarded: true)
        defer { clearPendingRoute() }
        let stale = Date().addingTimeInterval(-(PendingSiriRoute.maxAge + 1))
        PendingSiriRoute.store(SiriRoute.openTonight.url, now: stale)
        store.navigation.pendingSleepTab = nil

        store.session.isAuthenticated = true
        await SiriRoutePickup.deliver(to: store)
        XCTAssertNil(store.navigation.pendingSleepTab, "an expired route must not open Sleep")
        XCTAssertNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
    }

    @MainActor
    func testOnOpenURLIsBlockedWhileSignedOut() throws {
        let store = makeStore(authenticated: false, onboarded: true)
        store.navigation.pendingHydrationOpen = false
        XCTAssertFalse(store.handleDeepLink(SiriRoute.logWater.url))
        XCTAssertFalse(store.navigation.pendingHydrationOpen)
        XCTAssertFalse(store.handleDeepLink(SiriRoute.askARIA("hello").url))
        XCTAssertNotEqual(store.navigation.activeTab, .chat)

        let app = try sourceFile("ForgeSwiftApp.swift")
        guard let start = app.range(of: ".onOpenURL { url in"),
              let end = app.range(of: "PartnerShareAcceptance.didAcceptNotification") else {
            XCTFail("onOpenURL")
            return
        }
        let openURL = String(app[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(openURL.contains("store.handleDeepLink(url)"))
        let handler = try sourceFile("AppStore+Navigation.swift")
        let body = swiftFunctionBody(handler, name: "handleDeepLink")
        XCTAssertTrue(body.contains("session.isAuthenticated"))
    }

    func testReadinessIntentRequiresAuthentication() throws {
        let source = try sourceFile("ForgeSiriShortcuts.swift")
        guard let start = source.range(of: "struct ForgeReadinessSiriIntent"),
              let end = source.range(of: "struct ForgeAskARIASiriIntent") else {
            XCTFail("readiness intent")
            return
        }
        let readiness = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(readiness.contains("static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication"))
        XCTAssertTrue(readiness.contains("openAppWhenRun: Bool = false"))
        // Every iPhone intent requires an unlocked phone: water and ARIA queue work
        // that runs as the signed-in person, readiness speaks health data.
        let intentCount = source.components(separatedBy: ": AppIntent {").count - 1
        XCTAssertGreaterThan(intentCount, 0)
        XCTAssertEqual(
            source.components(separatedBy: "static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication").count - 1,
            intentCount
        )
    }

    func testWatchLogWaterIntentRequiresAuthentication() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeWatch/Intents/ForgeWatchIntents.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        guard let start = source.range(of: "struct LogWaterIntent"),
              let end = source.range(of: "enum WaterSize") else {
            XCTFail("watch log water intent")
            return
        }
        let intent = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(intent.contains("static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication"))
        XCTAssertTrue(intent.contains("openAppWhenRun: Bool = false"))
    }

    @MainActor
    func testSignOutClearsThePendingSiriRoute() {
        let store = makeStore(authenticated: true, onboarded: true)
        defer { clearPendingRoute() }
        PendingSiriRoute.store(SiriRoute.logWater.url)
        XCTAssertNotNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
        store.signOut()
        XCTAssertNil(
            UserDefaults.standard.data(forKey: PendingSiriRoute.key),
            "sign-out must drop the waiting route so the next account cannot receive it"
        )
        XCTAssertFalse(store.session.isAuthenticated)
    }

    @MainActor
    func testSiriRouteWaitsForTheInjectedFrameSignal() async {
        let store = makeStore(authenticated: true, onboarded: true)
        defer {
            clearPendingRoute()
            LaunchFirstFrame.frameWaitForTests = nil
        }
        PendingSiriRoute.store(SiriRoute.openTonight.url)
        store.navigation.pendingSleepTab = nil

        let hold = AsyncStream<Void>.makeStream()
        LaunchFirstFrame.frameWaitForTests = {
            for await _ in hold.stream { break }
        }

        let delivery = Task { await SiriRoutePickup.deliver(to: store) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(store.navigation.pendingSleepTab, "the route must not land before the frame signal")
        XCTAssertNotNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))

        hold.continuation.yield(())
        hold.continuation.finish()
        await delivery.value
        XCTAssertEqual(store.navigation.pendingSleepTab, "night")
        XCTAssertNil(UserDefaults.standard.data(forKey: PendingSiriRoute.key))
    }

    func testFirstFrameWaitIsBoundedWellUnderTheLaunchLimits() throws {
        XCTAssertEqual(LaunchFirstFrame.frameWaitTimeout, 1.5)
        XCTAssertLessThan(LaunchFirstFrame.frameWaitTimeout, 8)
        XCTAssertLessThan(LaunchFirstFrame.frameWaitTimeout, AriaForgePrep.watchdog)
        let source = try sourceFile("AriaForgePrep.swift")
        XCTAssertTrue(source.contains("noteRootPresented()"))
        XCTAssertTrue(source.contains("CADisplayLink") || source.contains("DisplayLinkTick"))
        XCTAssertTrue(source.contains("frameWaitTimeout"))
        let content = try sourceFile("ContentView.swift")
        XCTAssertTrue(content.contains("LaunchFirstFrame.noteRootPresented()"))
        let thresholds = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Scripts/launch-gate/thresholds.env"),
            encoding: .utf8
        )
        XCTAssertTrue(thresholds.contains("MAIN_THREAD_BLOCK_MAX_S=2.5"))
        XCTAssertTrue(thresholds.contains("FIRST_FRAME_MAX_S=8"))
    }

    func testLaunchGateLimitsWereNotChanged() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Scripts/launch-gate/thresholds.env")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("FIRST_FRAME_MAX_S=8"))
        XCTAssertTrue(text.contains("MAIN_THREAD_BLOCK_MAX_S=2.5"))
    }

    @MainActor
    private func makeStore(authenticated: Bool, onboarded: Bool) -> AppStore {
        let store = AppStore()
        store.session.isAuthenticated = authenticated
        store.session.isOnboarded = onboarded
        return store
    }

    private func clearPendingRoute() {
        UserDefaults.standard.removeObject(forKey: PendingSiriRoute.key)
    }

    private func sourceFile(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func swiftFunctionBody(_ source: String, name: String) -> String {
        guard let signature = source.range(of: "func \(name)") else { return "" }
        guard let open = source[signature.upperBound...].firstIndex(of: "{") else { return "" }
        var depth = 0
        var index = open
        while index < source.endIndex {
            let character = source[index]
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(source[open...index])
                }
            }
            index = source.index(after: index)
        }
        return ""
    }
}
