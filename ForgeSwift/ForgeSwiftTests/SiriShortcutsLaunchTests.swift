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

    func testLaunchGateLimitsWereNotChanged() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Scripts/launch-gate/thresholds.env")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("FIRST_FRAME_MAX_S=8"))
        XCTAssertTrue(text.contains("MAIN_THREAD_BLOCK_MAX_S=2.5"))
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
