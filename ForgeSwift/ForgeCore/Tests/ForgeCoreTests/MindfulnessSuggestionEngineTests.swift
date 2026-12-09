import XCTest
@testable import ForgeCore

final class MindfulnessSuggestionEngineTests: XCTestCase {

    /// Builds a context pinned to a specific hour so tests are independent
    /// of when they run.
    private func context(hour: Int) -> WatchARIAContext {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        components.minute = 0
        var ctx = WatchARIAContext(timestamp: Calendar.current.date(from: components)!)
        ctx.readinessOverall = 75
        ctx.readinessConfidence = 0.9
        return ctx
    }

    func testLongDeskBlockWithHRVDipSuggests90SecondSigh() {
        var ctx = context(hour: 14)
        ctx.lifestyleMode = .deskCoding
        ctx.minutesInCurrentMode = 95
        ctx.hrvTrendMs = -8

        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertEqual(rec.practice, .physiologicalSigh)
        XCTAssertEqual(rec.duration, 90)
        XCTAssertEqual(rec.trigger, "desk-block-hrv-dip")
    }

    func testLongDeskBlockWithoutDipSuggestsFocusReset() {
        var ctx = context(hour: 14)
        ctx.lifestyleMode = .deepFocus
        ctx.minutesInCurrentMode = 120

        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertEqual(rec.practice, .focusReset)
        XCTAssertEqual(rec.trigger, "desk-block-90m")
    }

    func testShortDeskBlockDoesNotTriggerDeskRule() {
        var ctx = context(hour: 14)
        ctx.lifestyleMode = .deskCoding
        ctx.minutesInCurrentMode = 30

        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertNotEqual(rec.trigger, "desk-block-90m")
    }

    func testPostWorkoutWinsOverEverything() {
        var ctx = context(hour: 14)
        ctx.hoursSinceLastWorkout = 0.25
        ctx.lifestyleMode = .deskCoding
        ctx.minutesInCurrentMode = 200
        ctx.hrvTrendMs = -10

        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertEqual(rec.practice, .bodyScan)
        XCTAssertEqual(rec.trigger, "post-workout-reset")
    }

    func testElevatedWristTemperatureSuggestsEaseNotDiagnosis() {
        var ctx = context(hour: 14)
        ctx.wristTemperatureDeviationC = 0.7
        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertEqual(rec.trigger, "elevated-temperature")
        XCTAssertTrue(rec.reason.lowercased().contains("clinician"))
        XCTAssertFalse(rec.reason.lowercased().contains("you have a fever"))
    }

    func testPostWorkoutStillWinsOverHighTemperature() {
        var ctx = context(hour: 14)
        ctx.hoursSinceLastWorkout = 0.25
        ctx.bodyTemperatureF = 100.6
        XCTAssertEqual(
            MindfulnessSuggestionEngine.suggest(for: ctx).trigger,
            "post-workout-reset"
        )
    }

    func testGreetingMentionsHighWristTemperature() {
        var ctx = context(hour: 9)
        ctx.readinessOverall = 70
        ctx.readinessConfidence = 0.9
        ctx.wristTemperatureDeviationC = 0.9
        let line = MindfulnessSuggestionEngine.greeting(for: ctx, userName: "Sam")
        XCTAssertTrue(line.lowercased().contains("temperature"))
    }

    func testEveningSuggestsWindDown() {
        let rec = MindfulnessSuggestionEngine.suggest(for: context(hour: 21))
        XCTAssertEqual(rec.practice, .windDown)
    }

    func testEveningAfterPoorSleepExtendsWindDown() {
        var poor = context(hour: 21)
        poor.sleepQualityScore = 40
        var good = context(hour: 21)
        good.sleepQualityScore = 90

        XCTAssertGreaterThan(
            MindfulnessSuggestionEngine.suggest(for: poor).duration,
            MindfulnessSuggestionEngine.suggest(for: good).duration
        )
    }

    func testLowReadinessMorningIsGentle() {
        var ctx = context(hour: 7)
        ctx.readinessOverall = 42

        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertEqual(rec.practice, .morningGrounding)
        XCTAssertEqual(rec.trigger, "low-readiness-morning")
    }

    func testLowConfidenceReadinessIsNotTreatedAsFact() {
        // SimRunner honesty: a low score backed by almost no data must not
        // drive the "low readiness" coaching path.
        var ctx = context(hour: 15)
        ctx.readinessOverall = 30
        ctx.readinessConfidence = 0.1

        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertNotEqual(rec.trigger, "low-readiness")
    }

    func testEveryRecommendationHasSupportiveNonEmptyReason() {
        var contexts: [WatchARIAContext] = []
        for hour in [7, 12, 15, 21] {
            var ctx = context(hour: hour)
            contexts.append(ctx)
            ctx.lifestyleMode = .deskCoding
            ctx.minutesInCurrentMode = 100
            contexts.append(ctx)
            ctx.hrvTrendMs = -9
            contexts.append(ctx)
        }
        for ctx in contexts {
            let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
            XCTAssertFalse(rec.reason.isEmpty)
            // Max two sentences, per the ARIA watch voice rules.
            let sentences = rec.reason.split(whereSeparator: { ".!?".contains($0) })
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            XCTAssertLessThanOrEqual(sentences.count, 2, "reason too long: \(rec.reason)")
            // Guilt words are banned from the wrist.
            for banned in ["should have", "failed", "lazy", "guilt", "missed your"] {
                XCTAssertFalse(rec.reason.lowercased().contains(banned))
            }
        }
    }

    func testGreetingWithoutDataIsHonest() {
        var ctx = context(hour: 9)
        ctx.readinessOverall = nil
        ctx.readinessConfidence = nil
        let greeting = MindfulnessSuggestionEngine.greeting(for: ctx)
        XCTAssertTrue(greeting.contains("still gathering"), "no-data greeting must not fake a score")
    }

    func testBreathingPatternPhaseResolution() {
        let pattern = PracticeType.boxBreathing.pattern
        XCTAssertEqual(pattern.cycleDuration, 16)

        let (p0, prog0) = pattern.phase(at: 0)
        XCTAssertEqual(p0.kind, .inhale)
        XCTAssertEqual(prog0, 0, accuracy: 0.001)

        let (p1, _) = pattern.phase(at: 5)     // 4s inhale → in holdIn
        XCTAssertEqual(p1.kind, .holdIn)

        let (p2, prog2) = pattern.phase(at: 18) // wraps to second cycle, 2s in
        XCTAssertEqual(p2.kind, .inhale)
        XCTAssertEqual(prog2, 0.5, accuracy: 0.001)
    }

    func testAllPracticesHaveSafeSlowTimings() {
        // Epilepsy-safety invariant: no phase may be shorter than 1 second.
        for practice in PracticeType.allCases {
            for phase in practice.pattern.phases {
                XCTAssertGreaterThanOrEqual(phase.duration, 1.0,
                    "\(practice.rawValue) has a phase faster than 1s")
            }
            XCTAssertFalse(practice.offeredDurations.isEmpty)
        }
    }

    func testBreathingPhasesStayOnTheEpilepsyBar() throws {
        // Accent renames in the design-system consolidation point at the same
        // hex the old aliases used (violet was aurora, jade was success).
        // Pace is the flash bar: one direction per phase, nothing under 1s,
        // and this table is the whole catalog. A shorter phase has to edit
        // this test on purpose.
        let expected: [PracticeType: [(BreathPhaseKind, TimeInterval)]] = [
            .physiologicalSigh: [(.inhale, 4), (.quickInhale, 1.5), (.exhale, 7), (.holdOut, 1.5)],
            .boxBreathing: [(.inhale, 4), (.holdIn, 4), (.exhale, 4), (.holdOut, 4)],
            .focusReset: [(.inhale, 4), (.holdIn, 2), (.exhale, 6)],
            .bodyScan: [(.inhale, 5), (.exhale, 7), (.rest, 8)],
            .windDown: [(.inhale, 4), (.holdIn, 6), (.exhale, 8)],
            .morningGrounding: [(.inhale, 4), (.holdIn, 3), (.exhale, 5), (.rest, 3)],
            .stressRelease: [(.inhale, 4), (.exhale, 8)],
        ]
        XCTAssertEqual(Set(expected.keys), Set(PracticeType.allCases))
        for practice in PracticeType.allCases {
            let phases = practice.pattern.phases
            let want = try XCTUnwrap(expected[practice])
            XCTAssertEqual(phases.map(\.kind), want.map(\.0), practice.rawValue)
            XCTAssertEqual(phases.map(\.duration), want.map(\.1), practice.rawValue)
            for phase in phases {
                XCTAssertGreaterThanOrEqual(phase.duration, 1, "\(practice.rawValue) \(phase.kind)")
            }
            XCTAssertGreaterThanOrEqual(practice.offeredDurations.min() ?? 0, 90, practice.rawValue)
        }
        XCTAssertEqual(PracticeType.bodyScan.accentColor, ForgePalette.aurora)
        XCTAssertEqual(PracticeType.stressRelease.accentColor, ForgePalette.success)
        XCTAssertEqual(ForgeDesignTokens.ColorHex.aurora, "A78BFA")
        XCTAssertEqual(ForgeDesignTokens.ColorHex.success, "34D399")
    }

    func testRecentSkipTooBusyShortensSuggestion() {
        var ctx = context(hour: 14)
        ctx.lifestyleMode = .deskCoding
        ctx.minutesInCurrentMode = 120
        ctx.recentSkipReason = .tooBusy

        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertLessThanOrEqual(rec.duration, 90)
        XCTAssertTrue(rec.trigger.contains("short-after-skip"))
    }

    func testRecentSkipAlreadyDidOneAcknowledgesWithoutGuilt() {
        var ctx = context(hour: 14)
        ctx.recentSkipReason = .alreadyDidOne
        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        XCTAssertEqual(rec.practice, .focusReset)
        XCTAssertTrue(rec.reason.lowercased().contains("counts"))
        XCTAssertFalse(rec.reason.lowercased().contains("should have"))
    }

    func testDayBriefIncludesReadinessAndNextAction() {
        var ctx = context(hour: 9)
        ctx.readinessOverall = 72
        ctx.readinessConfidence = 0.9
        ctx.sleepQualityScore = 82
        let rec = MindfulnessSuggestionEngine.suggest(for: ctx)
        let brief = AriaDayBrief.line(for: ctx, recommendation: rec)
        XCTAssertTrue(brief.contains("Readiness 72"))
        XCTAssertTrue(brief.lowercased().contains("sleep"))
        XCTAssertTrue(brief.contains("Next:"))
    }

}
