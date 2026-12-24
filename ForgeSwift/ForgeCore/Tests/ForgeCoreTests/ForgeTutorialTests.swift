import XCTest
@testable import ForgeCore

final class ForgeTutorialTests: XCTestCase {

    func testBeatListWalksEverySurface() {
        XCTAssertEqual(ForgeTutorial.Beat.teachingOrder.map(\.rawValue), [
            "welcome", "home", "sleep", "train", "progress", "lifestyle",
            "hydration", "cycle", "aria", "you", "watchWidgets", "done",
        ])
        XCTAssertEqual(ForgeTutorial.Beat.tourChapters.count, 11)
        XCTAssertFalse(ForgeTutorial.Beat.aria.isOptional)
        for beat in ForgeTutorial.Beat.teachingOrder where beat != .done {
            XCTAssertFalse(beat.prompt.lowercased().contains("national"))
            XCTAssertFalse(beat.prompt.lowercased().contains("buy"))
            XCTAssertFalse(beat.prompt.lowercased().contains("upgrade"))
            XCTAssertFalse(beat.title.isEmpty)
            XCTAssertEqual(beat.target, .acknowledge)
        }
    }

    func testOpeningStaysATourNotAPersonalityQuiz() {
        XCTAssertEqual(ForgeTutorial.Opening.resolve(experience: "beginner", goals: []), .beginner)
        XCTAssertEqual(
            ForgeTutorial.Opening.resolve(experience: "elite", goals: ["competition"]),
            .competitor
        )
        XCTAssertEqual(ForgeTutorial.Opening.resolve(experience: "intermediate", goals: []), .everyday)
        XCTAssertEqual(
            ForgeTutorial.Opening.beginner.welcome,
            ForgeTutorial.Opening.competitor.welcome
        )
        XCTAssertTrue(ForgeTutorial.Opening.beginner.welcome.lowercased().contains("tour"))
        XCTAssertFalse(ForgeTutorial.Opening.beginner.welcome.lowercased().contains("learning"))
        XCTAssertFalse(ForgeTutorial.Opening.beginner.welcome.lowercased().contains("recovery"))
        let beginnerHome = ForgeTutorial.Beat.home.prompt(opening: .beginner)
        let competitorHome = ForgeTutorial.Beat.home.prompt(opening: .competitor)
        XCTAssertEqual(beginnerHome, competitorHome)
        XCTAssertTrue(beginnerHome.lowercased().contains("ring"))
        XCTAssertFalse(beginnerHome.lowercased().contains("recovery"))
    }

    func testHappyPathAdvancesOnlyOnNext() {
        var state = ForgeTutorial.start(hasRealMosaicData: true, experience: "beginner")
        XCTAssertEqual(state.beat, .welcome)

        let ignored = apply(state, .openedSleep, 0.4)
        XCTAssertEqual(ignored.state.beat, .welcome)
        XCTAssertFalse(ignored.rewarded)

        for expected in ForgeTutorial.Beat.teachingOrder.dropFirst() {
            state = apply(state, .acknowledge, 2.0).state
            XCTAssertEqual(state.beat, expected)
        }
        XCTAssertTrue(state.isComplete)
    }

    func testTabVisitsDoNotSkipChapters() {
        var state = ForgeTutorial.start(hasRealMosaicData: true)
        state = apply(state, .acknowledge, 0.4).state
        XCTAssertEqual(state.beat, .home)
        state = apply(state, .openedTrain, 0.4).state
        XCTAssertEqual(state.beat, .home)
        state = apply(state, .askedAria, 0.4).state
        XCTAssertEqual(state.beat, .home)
    }

    func testSkipNeverBlocksAndCompletesFromAnyBeat() {
        let mid = ForgeTutorial.State(beat: .train)
        let outcome = ForgeTutorial.apply(state: mid, gesture: .skip, latency: 0)
        XCTAssertEqual(outcome.state.beat, .done)
        XCTAssertTrue(outcome.state.isComplete)
    }

    func testTutorialContinuesAndSkipsWhileAriaPaused() {
        let paused = ForgeTutorial.State(beat: .welcome, ariaPaused: true)
        let walked = ForgeTutorial.apply(state: paused, gesture: .acknowledge, latency: 0.4)
        XCTAssertEqual(walked.state.beat, .home)
        XCTAssertTrue(walked.state.ariaPaused)
        let skipped = ForgeTutorial.apply(state: walked.state, gesture: .skip, latency: 0)
        XCTAssertTrue(skipped.state.isComplete)
        XCTAssertTrue(skipped.state.ariaPaused)
        XCTAssertTrue(ForgeTutorial.pausedLine.lowercased().contains("taking a break"))
        XCTAssertTrue(ForgeTutorial.pausedLine.lowercased().contains("skip"))
    }

    func testCopyNeverDiagnosesRanksOrSaysRecovery() {
        for opening in ForgeTutorial.Opening.allCases {
            for beat in ForgeTutorial.Beat.allCases {
                let line = beat.prompt(opening: opening)
                XCTAssertFalse(line.lowercased().contains("recovery"), "\(opening.rawValue).\(beat.rawValue)")
                XCTAssertFalse(ForgeHealthPotential.containsBanned(line), "\(opening.rawValue).\(beat.rawValue)")
                XCTAssertFalse(line.lowercased().contains("learning you"))
                XCTAssertFalse(beat.title.lowercased().contains("recovery"))
            }
        }
        XCTAssertTrue(ForgeTutorial.Beat.aria.prompt.lowercased().contains("never diagnoses"))
        XCTAssertTrue(ForgeTutorial.pausedLine.lowercased().contains("taking a break"))
    }

    func testHesitationDoesNotNagOrAdvance() {
        let state = ForgeTutorial.State(beat: .home)
        let outcome = ForgeTutorial.apply(state: state, gesture: .hesitated, latency: 9)
        XCTAssertEqual(outcome.state.beat, .home)
        XCTAssertFalse(outcome.rehint)
    }

    func testDemoMosaicIsTheFallbackWhenHealthIsEmpty() {
        let empty = StatsMosaic.snapshot(StatsMosaic.Input())
        XCTAssertFalse(ForgeTutorial.hasRealMosaicData(empty))
        let started = ForgeTutorial.start(hasRealMosaicData: false)
        XCTAssertTrue(started.usingDemoMosaic)
        let demo = ForgeTutorial.mosaic(for: started, live: empty)
        XCTAssertGreaterThan(demo.dayPercent, 0)
        XCTAssertFalse(demo.mosaicLine.lowercased().contains("recovery"))
    }

    private func apply(
        _ state: ForgeTutorial.State,
        _ gesture: ForgeTutorial.Gesture,
        _ latency: Double
    ) -> ForgeTutorial.Outcome {
        ForgeTutorial.apply(state: state, gesture: gesture, latency: latency)
    }
}
