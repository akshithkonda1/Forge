import XCTest
@testable import ForgeCore

final class SurfaceTalkTests: XCTestCase {

    func testMosaicTalkStaysHumanAndRoutes() {
        let empty = SurfaceTalk.mosaic(track: .sleep, headline: "—", progress: 0, empty: true)
        XCTAssertEqual(empty.place, .sleep)
        XCTAssertEqual(empty.openTitle, "Open Sleep")
        XCTAssertTrue(empty.line.localizedCaseInsensitiveContains("night"))
        XCTAssertFalse(SurfaceTalk.containsBanned(empty.line))

        let almost = SurfaceTalk.mosaic(track: .water, headline: "6", progress: 0.75, empty: false)
        XCTAssertEqual(almost.place, .water)
        XCTAssertTrue(almost.line.contains("6"))
        XCTAssertFalse(SurfaceTalk.containsBanned(almost.line))

        let done = SurfaceTalk.mosaic(track: .train, headline: "3/3", progress: 1, empty: false)
        XCTAssertEqual(done.place, .train)
        XCTAssertTrue(done.line.contains("3/3"))
        XCTAssertFalse(done.ask.isEmpty)
    }

    func testDayTrackUsesTheDetailYouCanSee() {
        let sleep = SurfaceTalk.dayTrack(id: "sleep", detail: "7.2h in", done: true)
        XCTAssertTrue(sleep.line.contains("7.2h"))
        XCTAssertEqual(sleep.place, .sleep)

        let open = SurfaceTalk.dayTrack(id: "habits", detail: "0/3 done", done: false)
        XCTAssertEqual(open.place, .habits)
        XCTAssertFalse(SurfaceTalk.containsBanned(open.line))
    }

    func testMorningActionsOpenThePlaceTheyName() {
        XCTAssertEqual(SurfaceTalk.morningPlace(for: "Drink water with the session"), .water)
        XCTAssertEqual(SurfaceTalk.morningPlace(for: "Open Sleep after tonight"), .sleep)
        XCTAssertEqual(SurfaceTalk.morningPlace(for: "Start the session already on Home"), .train)
        XCTAssertEqual(SurfaceTalk.morningPlace(for: "Use home as written"), .train)
        XCTAssertEqual(SurfaceTalk.morningPlace(for: "Protect one habit check-in"), .habits)
        XCTAssertEqual(SurfaceTalk.morningPlace(for: "Coffee moves before 1 PM today"), .chat)
        XCTAssertEqual(SurfaceTalk.morningPlace(for: "Stay on the gear you have"), .train)
    }

    func testProgressAndSleepLinesAvoidBannedWording() {
        let heavy = SurfaceTalk.calendarLine(
            level: 3,
            isToday: false,
            isFuture: false,
            sessionName: "Lower Body Strength"
        )
        XCTAssertTrue(heavy.contains("Lower Body Strength"))
        XCTAssertFalse(heavy.localizedCaseInsensitiveContains("owe"))

        let quiet = SurfaceTalk.calendarLine(level: 0, isToday: false, isFuture: false, sessionName: nil)
        XCTAssertTrue(quiet.localizedCaseInsensitiveContains("quiet"))

        let future = SurfaceTalk.calendarLine(level: 0, isToday: false, isFuture: true, sessionName: nil)
        XCTAssertTrue(future.localizedCaseInsensitiveContains("hasn't happened"))

        let nights = SurfaceTalk.monthLine(
            focus: .nights,
            workouts: "18",
            marks: "3",
            nights: "+22%",
            overview: "Keep going."
        )
        XCTAssertTrue(nights.contains("+22%"))
        XCTAssertFalse(SurfaceTalk.containsBanned(nights))

        let missing = SurfaceTalk.monthLine(
            focus: .nights,
            workouts: "0",
            marks: "0",
            nights: "—",
            overview: "Keep going."
        )
        XCTAssertTrue(missing.localizedCaseInsensitiveContains("isn't in yet"))

        let mark = SurfaceTalk.recordLine(exercise: "Bench Press", value: "225", unit: "lbs")
        XCTAssertTrue(mark.contains("Bench Press"))
        XCTAssertFalse(SurfaceTalk.containsBanned(mark))

        for name in ["Deep", "REM", "Light", "Awake"] {
            let line = SurfaceTalk.sleepStage(name: name, minutes: name == "Awake" ? 20 : 90)
            XCTAssertFalse(SurfaceTalk.containsBanned(line), line)
            XCTAssertFalse(line.isEmpty)
        }
        let quietWeek = SurfaceTalk.rangeLine(focus: .workouts, value: "0", range: "Week")
        XCTAssertTrue(quietWeek.localizedCaseInsensitiveContains("still open"))
        XCTAssertFalse(SurfaceTalk.containsBanned(quietWeek))
        let minutes = SurfaceTalk.rangeLine(focus: .minutes, value: "48", range: "Month")
        XCTAssertTrue(minutes.contains("48"))

        XCTAssertTrue(SurfaceTalk.sleepStage(name: "Awake", minutes: 12).contains("12"))
        XCTAssertFalse(SurfaceTalk.containsBanned(SurfaceTalk.sleepStage(name: "Deep", minutes: 0)))
    }
}
