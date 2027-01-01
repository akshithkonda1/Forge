import XCTest
@testable import ForgeSwift

final class HealthTodayCacheTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("health-today-cache-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testTodaysStatsComeBackOnTheNextLaunch() {
        let stats = DailyHealthStats.default
        HealthTodayCache.save(stats, in: folder)
        let loaded = HealthTodayCache.load(now: stats.date, in: folder)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.steps, stats.steps)
        XCTAssertEqual(loaded?.date.timeIntervalSince1970 ?? 0, stats.date.timeIntervalSince1970, accuracy: 0.001)
    }

    func testAnEarlierDayIsDeletedNotShown() throws {
        let stats = DailyHealthStats.default
        HealthTodayCache.save(stats, in: folder)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: stats.date))
        XCTAssertNil(HealthTodayCache.load(now: tomorrow, in: folder))
        let file = folder.appendingPathComponent(HealthTodayCache.fileName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAStaleLoadKeepsASaveThatLandedForToday() throws {
        let yesterdayDate = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        let yesterday = Self.stats(date: yesterdayDate, steps: 0)
        HealthTodayCache.save(yesterday, in: folder)

        let today = Self.stats(date: Date(), steps: 4321)
        HealthTodayCache.afterDecodeForTests = {
            HealthTodayCache.saveOffMain(today, in: self.folder)
            HealthTodayCache.drainWritesForTests()
        }
        defer { HealthTodayCache.afterDecodeForTests = nil }

        // Load decodes yesterday, then today's save lands, then stale cleanup runs.
        _ = HealthTodayCache.load(now: today.date, in: folder)
        let loaded = HealthTodayCache.load(now: today.date, in: folder)
        XCTAssertEqual(loaded?.steps, 4321)
    }

    func testClearRemovesTheFile() {
        HealthTodayCache.save(.default, in: folder)
        HealthTodayCache.clear(in: folder)
        XCTAssertNil(HealthTodayCache.load(in: folder))
    }

    func testUnreadableFileIsIgnored() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent(HealthTodayCache.fileName))
        XCTAssertNil(HealthTodayCache.load(in: folder))
    }

    func testTheCacheIsNotExportedAndStaysOffBackup() throws {
        HealthTodayCache.save(.default, in: folder)
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        XCTAssertTrue(ForgeLocalData.locations.notExported.contains(HealthTodayCache.folderName))
    }

    private static func stats(date: Date, steps: Int) -> DailyHealthStats {
        let base = DailyHealthStats.default
        return DailyHealthStats(
            date: date,
            steps: steps,
            activeCalories: base.activeCalories,
            basalCalories: base.basalCalories,
            totalCalories: base.totalCalories,
            distanceWalkingRunningMeters: base.distanceWalkingRunningMeters,
            distanceCyclingMeters: base.distanceCyclingMeters,
            distanceSwimmingMeters: base.distanceSwimmingMeters,
            flightsClimbed: base.flightsClimbed,
            exerciseMinutes: base.exerciseMinutes,
            standMinutes: base.standMinutes,
            protein: base.protein,
            carbs: base.carbs,
            fat: base.fat,
            fiber: base.fiber,
            sugar: base.sugar,
            sodium: base.sodium,
            caffeine: base.caffeine,
            water: base.water,
            sleepHours: base.sleepHours,
            restingHeartRate: base.restingHeartRate,
            walkingHeartRateAverage: base.walkingHeartRateAverage,
            heartRateRecoveryOneMinute: base.heartRateRecoveryOneMinute,
            hrv: base.hrv,
            vo2Max: base.vo2Max,
            oxygenSaturation: base.oxygenSaturation,
            respiratoryRate: base.respiratoryRate,
            bodyTemperature: base.bodyTemperature,
            bloodPressureSystolic: base.bloodPressureSystolic,
            bloodPressureDiastolic: base.bloodPressureDiastolic,
            walkingSpeed: base.walkingSpeed,
            runningSpeed: base.runningSpeed,
            cyclingSpeed: base.cyclingSpeed,
            runningPower: base.runningPower,
            cyclingPower: base.cyclingPower
        )
    }
}
