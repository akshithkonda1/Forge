import XCTest
@testable import ForgeSwift

/// Home's week strip and night keys run on every Home render, so they share
/// parsers instead of building formatters per day / per night. These tests pin
/// the shared-parser code to the per-call behaviour it replaced.
final class HomeDateParsingTests: XCTestCase {

    /// `DateFormatter.cachedYMD` parses in the process time zone, so the
    /// calendar does too (as `Calendar.current` does in the app).
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()
    private let posix = Locale(identifier: "en_US_POSIX")

    /// Wednesday 2026-12-02, mid-afternoon local.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15))!
    }

    /// ISO 8601 instant for local noon, so the day is the same in any zone.
    private func isoNoon(_ year: Int, _ month: Int, _ day: Int) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!)
    }

    // MARK: Week strip

    func testWeekStripIsSevenDaysOldestFirstEndingToday() {
        let days = HomeWeekStrip.days(workoutDates: [], now: now, calendar: calendar, locale: posix)
        XCTAssertEqual(days.map { $0.label }, ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"])
        XCTAssertEqual(days.map { $0.isToday }, [false, false, false, false, false, false, true])
        XCTAssertFalse(days.contains { $0.hasWorkout })
    }

    func testWeekStripMarksISOAndDateOnlyWorkouts() {
        let dates = [isoNoon(2026, 11, 26), "2026-11-29", isoNoon(2026, 12, 2), "not a date", isoNoon(2026, 10, 1)]
        let days = HomeWeekStrip.days(workoutDates: dates, now: now, calendar: calendar, locale: posix)
        XCTAssertEqual(days.map { $0.hasWorkout }, [true, false, false, true, false, false, true])
    }

    func testWeekStripMatchesThePreviousPerDayScan() {
        let dates = [
            isoNoon(2026, 11, 27), "2026-11-28", "2026-12-01", isoNoon(2026, 12, 1),
            "2026-02-30", "garbage", isoNoon(2025, 12, 1), "2026-12-02",
        ]
        let fast = HomeWeekStrip.days(workoutDates: dates, now: now, calendar: calendar, locale: posix)
        let slow: [(label: String, hasWorkout: Bool, isToday: Bool)] = (0..<7).reversed().map { offset in
            let date = calendar.date(byAdding: .day, value: -offset, to: now)!
            let label = DateFormatter()
            label.locale = posix
            label.timeZone = calendar.timeZone
            label.dateFormat = "EEE"
            let hasWorkout = dates.contains { raw in
                if let parsed = ISO8601DateFormatter().date(from: raw) {
                    return calendar.isDate(parsed, inSameDayAs: date)
                }
                if let parsed = DateFormatter.cachedYMD.date(from: raw) {
                    return calendar.isDate(parsed, inSameDayAs: date)
                }
                return false
            }
            return (label.string(from: date), hasWorkout, offset == 0)
        }
        XCTAssertEqual(fast.map { $0.label }, slow.map { $0.label })
        XCTAssertEqual(fast.map { $0.hasWorkout }, slow.map { $0.hasWorkout })
        XCTAssertEqual(fast.map { $0.isToday }, slow.map { $0.isToday })
    }

    // MARK: Night keys

    /// The per-call formatter `parseNightDate` used before it shared parsers.
    private func freshNightParse(_ raw: String, _ calendar: Calendar) -> Date? {
        if raw.contains("T"), let instant = ISO8601DateFormatter().date(from: raw) { return instant }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
    }

    func testNightDateParsingMatchesAFreshFormatterInEachTimeZone() {
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let inputs = ["2026-11-28", "2026-02-30", "2026-1-5", "nope", "2026-11-28T06:30:00Z", "2026-11-28T06:30:00+09:00"]
        // Alternate zones so a parser cached for one is never reused for the other.
        for _ in 0..<2 {
            for calendar in [losAngeles, tokyo] {
                for raw in inputs {
                    XCTAssertEqual(
                        HomeTrendSeries.parseNightDate(raw, calendar: calendar),
                        freshNightParse(raw, calendar),
                        "\(raw) in \(calendar.timeZone.identifier)"
                    )
                }
            }
        }
        XCTAssertNotEqual(
            HomeTrendSeries.parseNightDate("2026-11-28", calendar: losAngeles),
            HomeTrendSeries.parseNightDate("2026-11-28", calendar: tokyo)
        )
    }
}
