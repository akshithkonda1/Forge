import XCTest

/// Source contracts for the #765 logic-lane performance and stability pass.
/// Each assertion fails if the matching call site is reverted.
final class HealthLogicPerfCallSiteTests: XCTestCase {

    func testHealthKitManagerInitDoesNotLoadCacheOnMain() throws {
        let source = try Self.loadAppSource("HealthKitManager.swift")
        let initBody = Self.slice(source, from: "private init() {", until: "func isHealthDataAvailable()")
        XCTAssertFalse(initBody.isEmpty, "HealthKitManager.init must be readable")
        XCTAssertFalse(
            initBody.contains("HealthTodayCache.load()"),
            "Home observes HealthKitManager.shared on first paint; cache JSON must not decode in init on the main actor"
        )
        XCTAssertFalse(
            initBody.contains("loadPersistedMeals()"),
            "Meal JSON must not decode in HealthKitManager.init on the main actor"
        )
        XCTAssertTrue(
            initBody.contains("hydratePersistedStateOffMain"),
            "Init must start an off-main hydrate and publish on the main actor"
        )
    }

    func testHealthTodayCacheCanLoadAndSaveOffMain() throws {
        let source = try Self.loadAppSource("HealthTodayCache.swift")
        XCTAssertTrue(source.contains("static func loadOffMain"), "Cache load must have an off-main API")
        XCTAssertTrue(source.contains("static func saveOffMain"), "Cache save must have an off-main API")
        XCTAssertTrue(source.contains("Task.detached"), "Off-main cache I/O must leave the calling actor")
    }

    func testFetchTodayStatsSavesCacheOffMain() throws {
        let source = try Self.loadAppSource("HealthKitManager+DailyStats.swift")
        XCTAssertTrue(
            source.contains("HealthTodayCache.saveOffMain"),
            "Today's stats JSON write must leave the main actor"
        )
        XCTAssertFalse(
            source.contains("HealthTodayCache.save(todayStats)"),
            "fetchTodayStats must not write the cache file on the main actor"
        )
    }

    // MARK: - Source loading

    static func loadAppSource(_ relative: String) throws -> String {
        let url = try appSourceURL(relative)
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func appSourceURL(_ relative: String) throws -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            let nested = directory.appendingPathComponent("ForgeSwift/\(relative)")
            if FileManager.default.fileExists(atPath: nested.path) { return nested }
            let direct = directory.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
            directory.deleteLastPathComponent()
        }
        var searchRoots = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]
        if let repo = ProcessInfo.processInfo.environment["FORGE_REPO_ROOT"], !repo.isEmpty {
            searchRoots.insert(URL(fileURLWithPath: repo), at: 0)
        }
        for root in searchRoots {
            var directory = root
            for _ in 0..<6 {
                let candidates = [
                    directory.appendingPathComponent("ForgeSwift/ForgeSwift/\(relative)"),
                    directory.appendingPathComponent("ForgeSwift/\(relative)"),
                    directory.appendingPathComponent(relative),
                ]
                if let match = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                    return match
                }
                directory.deleteLastPathComponent()
            }
        }
        throw NSError(domain: "HealthLogicPerfCallSiteTests", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Could not find \(relative)"
        ])
    }

    static func slice(_ source: String, from start: String, until end: String) -> String {
        guard let startRange = source.range(of: start) else { return "" }
        let rest = source[startRange.lowerBound...]
        if let endRange = rest.range(of: end) {
            return String(rest[..<endRange.lowerBound])
        }
        return String(rest.prefix(2_500))
    }
}
