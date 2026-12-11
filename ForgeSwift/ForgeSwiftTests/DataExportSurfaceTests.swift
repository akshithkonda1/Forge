import XCTest
import ForgeCore
@testable import ForgeSwift

@MainActor
final class DataExportSurfaceTests: XCTestCase {

    func testQuietFileUsesAnEmDashAndLeavesPrivateDomainsOut() throws {
        let snapshot = ForgeDataExport.Snapshot(
            exportedAt: utc("2026-12-06T15:00:00Z"),
            profileName: "  ",
            readinessOverall: 0,
            steps: 0,
            activeCalories: 0,
            hrv: 0,
            restingHR: 0,
            totalSleepMinutes: 0,
            sources: [],
            workouts: [],
            personalRecords: []
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let document = try ForgeDataExport.document(from: snapshot, calendar: calendar, token: "abcd1234").get()
        XCTAssertTrue(document.isQuiet)
        XCTAssertEqual(document.fileName, "Forge-data-2026-12-06-150000-abcd1234.json")
        XCTAssertEqual(row("Readiness", document).value, "—")
        XCTAssertEqual(row("Steps", document).value, "—")
        XCTAssertEqual(row("Sleep", document).value, "—")
        XCTAssertEqual(row("Name", document).value, "Not set")
        XCTAssertEqual(row("Account", document).value, "On this iPhone")
        XCTAssertEqual(row("Sources", document).value, "None yet")
        XCTAssertFalse(row("Readiness", document).value.localizedCaseInsensitiveContains("low"))

        let object = try jsonObject(document.json)
        XCTAssertEqual(object["format"] as? String, "forge-data")
        XCTAssertEqual(object["readiness"] as? Int, 0)
        XCTAssertNil(object["userId"])
        XCTAssertFalse(document.json.contains("local-1"))
        for banned in ["userId", "chatMessages", "medicine", "dose", "diagnosis", "cycle", "people"] {
            XCTAssertNil(object[banned], banned)
            XCTAssertFalse(document.json.localizedCaseInsensitiveContains("\"\(banned)\""))
        }
    }

    func testFilledFileMatchesTheRowsAndTheStoreString() throws {
        let store = AppStore()
        store.profile.userProfile.name = "Ada"
        store.health.readiness.overall = 80
        store.health.dailyMetrics.steps = 4200
        store.health.dailyMetrics.activeCalories = 180
        store.health.dailyMetrics.hrv = 54
        store.health.dailyMetrics.restingHR = 58
        store.health.dailyMetrics.totalSleep = 372
        store.health.metricSources = ["apple-health", "whoop"]
        store.health.workoutHistory = [
            WorkoutHistory(
                id: "w1",
                date: "2026-12-06",
                name: "Easy session",
                type: .strength,
                duration: 40,
                volume: 0,
                intensity: .low
            )
        ]
        store.health.personalRecords = [
            PersonalRecord(exercise: "Row", value: 100, unit: "lb", date: "2026-12-01")
        ]
        let now = utc("2026-12-06T15:00:00Z")
        let snapshot = store.dataExportSnapshot(now: now)
        let document = try ForgeDataExport.document(from: snapshot).get()

        XCTAssertFalse(document.isQuiet)
        XCTAssertEqual(store.exportUserDataJSON(now: now), document.json)
        XCTAssertEqual(row("Name", document).value, "Ada")
        XCTAssertEqual(row("Readiness", document).value, "80")
        XCTAssertEqual(row("Steps", document).value, "4,200")
        XCTAssertEqual(row("Steps", document).unit, "steps")
        XCTAssertEqual(row("Sleep", document).value, "6h 12m")
        XCTAssertEqual(row("Active energy", document).value, "180")
        XCTAssertEqual(row("HRV", document).value, "54")
        XCTAssertEqual(row("Resting heart rate", document).value, "58")
        XCTAssertEqual(row("Sessions", document).value, "1")
        XCTAssertEqual(row("Records", document).value, "1")
        XCTAssertEqual(row("Sources", document).value, "2")
        XCTAssertEqual(row("Sources", document).detail, "Apple Health, WHOOP via Open Wearables")

        let object = try jsonObject(document.json)
        XCTAssertNil(object["userId"])
        XCTAssertFalse(document.json.contains(store.persistenceUserId()))
        let metrics = try XCTUnwrap(object["dailyMetrics"] as? [String: Any])
        XCTAssertEqual(metrics["totalSleepMinutes"] as? Int, 372)
        let workouts = try XCTUnwrap(object["workouts"] as? [[String: Any]])
        XCTAssertEqual(workouts.first?["name"] as? String, "Easy session")
        XCTAssertEqual(workouts.first?["duration"] as? Int, 40)
    }

    func testSleepTextAndFileNameStayStable() {
        XCTAssertEqual(ForgeDataExport.sleepText(0), "—")
        XCTAssertEqual(ForgeDataExport.sleepText(45), "45m")
        XCTAssertEqual(ForgeDataExport.sleepText(60), "1h")
        XCTAssertEqual(ForgeDataExport.sleepText(372), "6h 12m")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(
            ForgeDataExport.fileName(exportedAt: utc("2026-12-06T03:30:00Z"), calendar: calendar, token: "abcd1234"),
            "Forge-data-2026-12-06-033000-abcd1234.json"
        )
    }

    func testSameDayExportsKeepBothFiles() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let snapshot = ForgeDataExport.Snapshot(
            exportedAt: utc("2026-12-06T15:00:00Z"),
            profileName: "Ada",
            readinessOverall: 70,
            steps: 1000,
            activeCalories: 0,
            hrv: 0,
            restingHR: 0,
            totalSleepMinutes: 0,
            sources: [],
            workouts: [],
            personalRecords: []
        )
        let first = try ForgeDataExport.document(from: snapshot, calendar: calendar).get()
        let second = try ForgeDataExport.document(from: snapshot, calendar: calendar).get()
        XCTAssertNotEqual(first.fileName, second.fileName)
        XCTAssertTrue(first.fileName.hasPrefix("Forge-data-2026-12-06-150000-"))
        XCTAssertTrue(second.fileName.hasPrefix("Forge-data-2026-12-06-150000-"))
        XCTAssertEqual(first.json, second.json)

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("forge-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let firstURL = try ForgeDataExport.write(first, to: folder).get()
        let secondURL = try ForgeDataExport.write(second, to: folder).get()
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
        XCTAssertEqual(try String(contentsOf: firstURL, encoding: .utf8), first.json)
        XCTAssertEqual(try String(contentsOf: secondURL, encoding: .utf8), second.json)
    }

    func testWriteRoundTripsAndAMissingFolderFailsClosed() throws {
        let snapshot = ForgeDataExport.Snapshot(
            exportedAt: utc("2026-12-06T15:00:00Z"),
            profileName: "Ada",
            readinessOverall: 70,
            steps: 1000,
            activeCalories: 0,
            hrv: 0,
            restingHR: 0,
            totalSleepMinutes: 0,
            sources: [],
            workouts: [],
            personalRecords: []
        )
        let document = try ForgeDataExport.document(from: snapshot).get()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("forge-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let url = try XCTUnwrap(try ForgeDataExport.write(document, to: folder).get())
        XCTAssertEqual(url.lastPathComponent, document.fileName)
        let written = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(written, document.json)

        let missing = folder.appendingPathComponent("missing", isDirectory: true)
        let failed = ForgeDataExport.write(document, to: missing)
        guard case .failure(.couldNotWrite) = failed else {
            return XCTFail("expected a write failure, got \(failed)")
        }
    }

    func testCopyStaysFriendCoachAndKeepsTheOnDevicePromise() {
        let blob = [
            ForgeDataExport.shareLine,
            ForgeDataExport.quietTitle,
            ForgeDataExport.quietMessage,
            ForgeDataExport.preparingTitle,
            ForgeDataExport.errorTitle,
            ForgeDataExport.errorMessage,
            ForgeDataExport.promise,
        ].joined(separator: " ") + " " + ForgeDataExport.leftOnPhone.joined(separator: " ")
        XCTAssertEqual(ForgeDataExport.promise, ForgePrivacyCopy.healthStaysOnDevice)
        XCTAssertFalse(blob.localizedCaseInsensitiveContains("recovery week"))
        XCTAssertFalse(blob.localizedCaseInsensitiveContains("recovery-first"))
        XCTAssertFalse(blob.localizedCaseInsensitiveContains("http"))
    }

    func testSurfaceOpensFromSettingsAndKeepsTheRepoPrivacyURL() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settings = try String(contentsOf: root.appendingPathComponent("ForgeSwift/SettingsPageView.swift"), encoding: .utf8)
        let progress = try String(contentsOf: root.appendingPathComponent("ForgeSwift/ProgressStatsView.swift"), encoding: .utf8)
        let surface = try String(contentsOf: root.appendingPathComponent("ForgeSwift/DataExportView.swift"), encoding: .utf8)
        XCTAssertTrue(settings.contains("DataExportView()"))
        XCTAssertTrue(progress.contains("DataExportView()"))
        XCTAssertFalse(settings.contains("ShareLink(item: store.exportUserDataJSON())"))
        XCTAssertFalse(progress.contains("ShareLink(item: store.exportUserDataJSON())"))
        XCTAssertTrue(settings.contains("static let privacyPolicyURLString = \"https://akshithkonda1.github.io/Forge/privacy.html\""))
        let hosted = root
            .deletingLastPathComponent()
            .appendingPathComponent("docs/privacy.html")
        let hostedText = try String(contentsOf: hosted, encoding: .utf8)
        XCTAssertTrue(hostedText.localizedCaseInsensitiveContains("privacy"))
        XCTAssertFalse(surface.contains("http"))
        XCTAssertFalse(surface.contains("withAnimation"))
        XCTAssertTrue(surface.contains("accessibilityReduceMotion"))
        XCTAssertTrue(surface.contains("ForgeDataExport.preparingTitle"))
        XCTAssertTrue(surface.contains("ForgeDataExport.quietTitle"))
        XCTAssertTrue(surface.contains("ForgeDataExport.errorTitle"))
        XCTAssertTrue(surface.contains("Share file"))
        XCTAssertTrue(surface.contains("Opens the share sheet with your JSON file"))
    }

    private func row(_ label: String, _ document: ForgeDataExport.Document) -> ForgeDataExport.Row {
        document.rows.first { $0.label == label }!
    }

    private func jsonObject(_ json: String) throws -> [String: Any] {
        let data = Data(json.utf8)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func utc(_ string: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)!
    }
}
