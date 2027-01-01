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

    func testEveryChapterOpensTheScreenItIsAbout() {
        XCTAssertEqual(ForgeTutorial.Beat.welcome.place, .home)
        XCTAssertEqual(ForgeTutorial.Beat.cycle.place, .home)
        XCTAssertEqual(ForgeTutorial.Beat.hydration.place, .lifestyle)
        XCTAssertEqual(ForgeTutorial.Beat.train.place, .train)
        XCTAssertEqual(ForgeTutorial.Beat.aria.place, .aria)
        XCTAssertEqual(ForgeTutorial.Beat.you.place, .you)
        // The watch chapter and the close leave the person where they are.
        XCTAssertEqual(ForgeTutorial.Beat.watchWidgets.place, .none)
        XCTAssertEqual(ForgeTutorial.Beat.done.place, .none)
    }

    func testTryItTicksOffAndNeverMovesTheChapter() {
        var state = ForgeTutorial.State(beat: .progress)
        XCTAssertFalse(state.didTryIt(.progress))
        let wrong = apply(state, .askedAria, 1)
        XCTAssertFalse(wrong.state.didTryIt(.progress))
        let done = apply(state, .focusedTile, 1)
        XCTAssertTrue(done.state.didTryIt(.progress))
        XCTAssertEqual(done.state.beat, .progress)
        XCTAssertTrue(done.rewarded)
        state = done.state
        let again = apply(state, .focusedTile, 1)
        XCTAssertEqual(again.state.doneTryIts, [.progress])
        XCTAssertFalse(again.rewarded)
        // Next still works whether or not the try-it was done.
        XCTAssertEqual(apply(state, .acknowledge, 1).state.beat, .lifestyle)
        XCTAssertEqual(apply(ForgeTutorial.State(beat: .progress), .acknowledge, 1).state.beat, .lifestyle)
    }

    func testOnlyAFewChaptersAskForAnything() {
        let asked = ForgeTutorial.Beat.allCases.filter { $0.tryIt != nil }
        XCTAssertEqual(asked, [.progress, .aria])
        for beat in asked {
            let tryIt = beat.tryIt!
            for line in [tryIt.instruction, tryIt.doneLine] {
                XCTAssertFalse(line.lowercased().contains("recovery"))
                XCTAssertFalse(ForgeHealthPotential.containsBanned(line))
            }
        }
    }

    func testATourSavedBeforeTryItsExistedStillLoads() throws {
        let old = """
        {"beat":"sleep","nailStreak":0,"hesitateStreak":0,"usingDemoMosaic":false,
         "rehint":false,"winPulse":3,"opening":"everyday","ariaPaused":false}
        """
        let state = try JSONDecoder().decode(ForgeTutorial.State.self, from: Data(old.utf8))
        XCTAssertEqual(state.beat, .sleep)
        XCTAssertEqual(state.doneTryIts, [])
        var finished = try JSONDecoder().decode(
            ForgeTutorial.State.self,
            from: Data(old.replacingOccurrences(of: "\"sleep\"", with: "\"done\"").utf8)
        )
        XCTAssertTrue(finished.isComplete)
        finished.doneTryIts = [.aria]
        let round = try JSONDecoder().decode(ForgeTutorial.State.self, from: JSONEncoder().encode(finished))
        XCTAssertEqual(round, finished)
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

    func testEveryChapterHasAPagePreviewAndAHighlight() {
        for beat in ForgeTutorial.Beat.tourChapters {
            XCTAssertNotEqual(beat.preview, .none, beat.rawValue)
            XCTAssertFalse(beat.previewHighlight.isEmpty, beat.rawValue)
            XCTAssertFalse(beat.eyebrow.isEmpty, beat.rawValue)
            XCTAssertFalse(beat.previewHighlight.lowercased().contains("recovery"))
        }
        XCTAssertEqual(ForgeTutorial.Beat.done.preview, .none)
        XCTAssertEqual(ForgeTutorial.Beat.home.preview, .home)
        XCTAssertEqual(ForgeTutorial.Beat.sleep.previewHighlight, "last night's duration")
        XCTAssertEqual(Set(ForgeTutorial.Beat.tourChapters.map(\.preview)).count, ForgeTutorial.Beat.tourChapters.count)
    }

    func testTourCoachShowsEachPageMiniature() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let coach = try String(
            contentsOf: root.appendingPathComponent("ForgeSwift/ForgeTutorialCoach.swift"),
            encoding: .utf8
        )
        let preview = try String(
            contentsOf: root.appendingPathComponent("ForgeSwift/ForgeTourPagePreview.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(coach.contains("ForgeTourPagePreview(beat: beat)"))
        XCTAssertTrue(coach.contains("beat.eyebrow"))
        XCTAssertTrue(coach.contains("ForgeTutorialSkip.label"))
        XCTAssertTrue(coach.contains("beat.spokenLine"))
        XCTAssertTrue(preview.contains("allowsHitTesting(false)"))
        XCTAssertTrue(preview.contains("Sample of the"))
        XCTAssertTrue(preview.contains("ForgeMosaicStrip"))
        XCTAssertTrue(preview.contains("TODAY’S MOSAIC"))
        XCTAssertTrue(preview.contains("minHeight: 132"))
        XCTAssertFalse(preview.contains("THIS WEEK"))
        XCTAssertFalse(preview.contains("frame(height: 132)"))
        XCTAssertTrue(coach.contains("verticalSizeClass"))
        XCTAssertTrue(coach.contains("tourCompactCardMaxHeight"))
        XCTAssertTrue(coach.contains("tourCompactBodyMaxHeight"))
        XCTAssertTrue(coach.contains(".id(beat)"))
        XCTAssertFalse(preview.contains("Image(\""))
        XCTAssertFalse(coach.localizedCaseInsensitiveContains("recovery"))
        XCTAssertFalse(preview.localizedCaseInsensitiveContains("recovery"))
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
