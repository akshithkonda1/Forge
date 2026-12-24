import XCTest
import ForgeCore
@testable import ForgeSwift

/// Locks Today's Progress math, solid chrome clamp, Lifestyle/At Home
/// placement, motivation psychology, and coach copy so Home cannot slide
/// back into a stub or a suit overlay.
@MainActor
final class HomeTodayProgressTests: XCTestCase {

    func testEmptyDayIsZeroAndHonest() {
        let snap = TodayProgress.snapshot(TodayProgress.Input(
            readiness: 40,
            sleepHours: nil,
            didTrain: false,
            isWorkoutActive: false,
            hasSession: false,
            waterGlasses: 0,
            steps: 0,
            habitDone: 0,
            habitTotal: 6,
            hasLifeSignal: false
        ))
        XCTAssertEqual(snap.percent, 0)
        XCTAssertEqual(snap.completed, 0)
        XCTAssertEqual(snap.total, TodayProgress.trackCount)
        XCTAssertTrue(snap.empty)
        XCTAssertEqual(snap.vibeLine, TodayProgress.emptyLine)
        XCTAssertTrue(snap.voiceOverLabel.contains("Today's progress 0 out of 100"))
    }

    func testFullDayIsOneHundred() {
        let snap = TodayProgress.snapshot(TodayProgress.Input(
            readiness: 88,
            sleepHours: 7.4,
            didTrain: true,
            isWorkoutActive: false,
            hasSession: true,
            waterGlasses: 2.0,
            steps: 8_400,
            habitDone: 2,
            habitTotal: 6,
            hasLifeSignal: true
        ))
        XCTAssertEqual(snap.percent, 100)
        XCTAssertEqual(snap.completed, 5)
        XCTAssertEqual(snap.vibeLabel, "Peak")
        XCTAssertFalse(snap.empty)
        XCTAssertTrue(snap.tracks.allSatisfy(\.done))
    }

    func testPartialDayCountsSleepAndWaterOnly() {
        let snap = TodayProgress.snapshot(TodayProgress.Input(
            readiness: 72,
            sleepHours: 6.5,
            didTrain: false,
            isWorkoutActive: false,
            hasSession: true,
            waterGlasses: 1.0,
            steps: 0,
            habitDone: 0,
            habitTotal: 6,
            hasLifeSignal: true
        ))
        XCTAssertEqual(snap.completed, 2)
        XCTAssertEqual(snap.percent, 40)
        XCTAssertEqual(snap.vibeLabel, "Good")
        XCTAssertFalse(snap.tracks.first { $0.id == "train" }?.done ?? true)
        XCTAssertTrue(snap.tracks.first { $0.id == "sleep" }?.done ?? false)
    }

    func testActiveSessionCountsAsTrain() {
        let snap = TodayProgress.snapshot(TodayProgress.Input(
            readiness: 70,
            sleepHours: nil,
            didTrain: false,
            isWorkoutActive: true,
            hasSession: true,
            waterGlasses: 0,
            steps: 0,
            habitDone: 0,
            habitTotal: 0,
            hasLifeSignal: true
        ))
        XCTAssertEqual(snap.tracks.first { $0.id == "train" }?.done, true)
        XCTAssertEqual(snap.tracks.first { $0.id == "train" }?.detail, "In session")
    }

    func testCopyNeverSoundsMedical() {
        let lines = [
            TodayProgress.emptyLine,
            TodayProgress.vibeLine(score: 90, empty: false, hasLife: true),
            TodayProgress.vibeLine(score: 40, empty: true, hasLife: false),
            HomeCoachCopy.easyDayLow,
            HomeCoachCopy.pulledBack(score: 62),
        ]
        for line in lines {
            for banned in TodayProgress.bannedPhrases {
                XCTAssertFalse(line.lowercased().contains(banned), "\(line) contained \(banned)")
            }
        }
    }

    func testProgressSweepClamps() {
        XCTAssertEqual(ForgeProgressChrome.sweep(from: -12), 0)
        XCTAssertEqual(ForgeProgressChrome.sweep(from: 0), 0)
        XCTAssertEqual(ForgeProgressChrome.sweep(from: 50), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ForgeProgressChrome.sweep(from: 100), 1)
        XCTAssertEqual(ForgeProgressChrome.sweep(from: 140), 1)
        XCTAssertEqual(ForgeProgressChrome.tickCount, HomeReadinessTokens.tickCount)
        XCTAssertEqual(ForgeProgressChrome.majorEvery, HomeReadinessTokens.majorEvery)
        XCTAssertEqual(ForgeProgressChrome.tickCount, 0)
        XCTAssertEqual(ForgeProgressChrome.majorEvery, 0)
        XCTAssertEqual(ForgeProgressChrome.tickHz, 6, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(ForgeProgressChrome.tickHz, HomeReadinessTokens.eventHzCeiling)
        XCTAssertLessThanOrEqual(ForgeProgressChrome.tickHz, AriaNestGeometry.paintHz)
        XCTAssertGreaterThan(HomeMetrics.cardRadius, 0)
        XCTAssertEqual(ForgeProgressChrome.plate.forgeHexString, HomeReadinessTokens.plateHex)
        XCTAssertEqual(ForgeProgressChrome.emberSteel.forgeHexString, HomeReadinessTokens.emberSteelHex)
        XCTAssertEqual(ForgeProgressChrome.inArcMinimumScale, 0.7, accuracy: 0.0001)
        XCTAssertEqual(ForgeProgressChrome.inArcMinimumScale, CGFloat(HomeReadinessTokens.glanceMinimumScale), accuracy: 0.0001)
        XCTAssertTrue(HomeReadinessTokens.showsInArcMeta(isAccessibilitySize: false))
        XCTAssertFalse(HomeReadinessTokens.showsInArcMeta(isAccessibilitySize: true))
        XCTAssertEqual(HomeReadinessTokens.paintedTickOpacity(major: true, armed: true, glow: 0.62), 0, accuracy: 0.0001)
    }

    func testReduceMotionPaintsFinalValueAndPausesClock() {
        XCTAssertEqual(
            HomeReadinessTokens.ringSweep(percent: 80, reduceMotion: true, animatedProgress: 0),
            0.8,
            accuracy: 0.0001
        )
        XCTAssertTrue(
            ForgeProgressChrome.isClockPaused(
                reduceMotion: true, sceneActive: true, onscreen: true, animate: true
            )
        )
        XCTAssertTrue(
            ForgeProgressChrome.isClockPaused(
                reduceMotion: false, sceneActive: false, onscreen: true, animate: true
            )
        )
        XCTAssertTrue(
            ForgeProgressChrome.isClockPaused(
                reduceMotion: false, sceneActive: true, onscreen: false, animate: true
            )
        )
        XCTAssertFalse(
            ForgeProgressChrome.isClockPaused(
                reduceMotion: false, sceneActive: true, onscreen: true, animate: true
            )
        )
        XCTAssertEqual(HomeReadinessTokens.headGlow(time: 0.4, paused: true), 1, accuracy: 0.0001)
        XCTAssertEqual(HomeReadinessTokens.headGlow(time: 9, paused: true), 1, accuracy: 0.0001)
        XCTAssertTrue(HomeTrendMath.isFrozen(reduceMotion: true, minimal: false))
    }

    func testCopyNeverUsesClinicalOrForeignBandNames() {
        let surface = [
            TodayProgress.headerTitle,
            TodayProgress.emptyLine,
            TodayProgress.vibeLine(score: 90, empty: false, hasLife: true),
            TodayProgress.vibeLine(score: 72, empty: false, hasLife: true),
            TodayProgress.vibeLine(score: 60, empty: true, hasLife: true),
            TodayProgress.vibeLine(score: 40, empty: true, hasLife: false),
            TodayProgress.closingLine(score: 40),
            TodayProgress.closedLine,
            HomeCoachCopy.nextNow,
            HomeCoachCopy.lighterWin,
            HomeReadiness.label(90),
            HomeReadiness.label(72),
            HomeReadiness.label(60),
            HomeReadiness.label(40),
            HomeReadiness.voiceOverLabel(72),
            HomeCoachCopy.easyDayLow,
            HomeCoachCopy.pulledBack(score: 62),
        ]
        for line in surface {
            for banned in TodayProgress.bannedPhrases {
                XCTAssertFalse(line.lowercased().contains(banned), "\(line) contained \(banned)")
            }
            for foreign in HomeReadinessTokens.foreignBandLabels {
                XCTAssertFalse(line == foreign, "foreign band slid into \(foreign)")
            }
        }
        XCTAssertEqual(HomeReadiness.label(90), "Peak")
        XCTAssertEqual(HomeReadiness.label(72), "Good")
        XCTAssertEqual(HomeReadiness.label(60), "Fair")
        XCTAssertEqual(HomeReadiness.label(40), "Low")
        XCTAssertEqual(HomeReadiness.color(90).forgeHexString, "22C55E")
        XCTAssertEqual(HomeReadiness.color(72).forgeHexString, "F5A524")
        XCTAssertEqual(HomeReadiness.color(60).forgeHexString, "5B8DEF")
        XCTAssertEqual(HomeReadiness.color(40).forgeHexString, "7BA6F7")
    }

    func testNestGeometryUntouchedAndNotUsedAsProgressChrome() {
        XCTAssertEqual(AriaNestGeometry.kind, "soft-hex-field")
        XCTAssertEqual(AriaNestGeometry.mixLock, "B+E")
        XCTAssertEqual(AriaNestGeometry.ringCount, 3)
        XCTAssertEqual(AriaNestGeometry.ringHex, ["F7F4F0", "A9D8FF", "FF4D00"])
        XCTAssertEqual(AriaNestGeometry.radii, [0.46, 0.52, 0.58])
        XCTAssertEqual(AriaNestGeometry.tickHz, 12, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.stillPoseAngleDeg, 18, accuracy: 0.0001)
        XCTAssertNotEqual(HomeReadinessTokens.kind, AriaNestGeometry.kind)
        XCTAssertNotEqual(ForgeProgressChrome.tickCount, AriaNestGeometry.ringCount)
        XCTAssertLessThan(ForgeProgressChrome.tickHz, AriaNestGeometry.tickHz)
        XCTAssertEqual(HomeTrendMath.isFrozen(reduceMotion: true, minimal: false), true)
    }

    func testLifestyleDeepLinkSendsTomorrowAndAtHomeToWellbeing() {
        XCTAssertEqual(LifestyleDeepLink.segment(from: "tomorrow"), .wellbeing)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "home"), .wellbeing)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "athome"), .wellbeing)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "at-home"), .wellbeing)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "wellbeing"), .wellbeing)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "cook"), .homeCooking)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "nutrition"), .nutrition)
    }

    func testPredictiveCoachPictureCachesUntilInputsChange() {
        let store = AppStore()
        store.health.readiness.overall = 74
        store.health.dailyMetrics.hrv = 48
        let first = store.predictiveCoachPicture()
        let second = store.predictiveCoachPicture()
        XCTAssertEqual(first.forecast.predictedScore, second.forecast.predictedScore)
        XCTAssertEqual(first.forecast.posture, second.forecast.posture)
        XCTAssertNotNil(store.cachedPredictiveCoachKey)
        store.health.readiness.overall = 40
        let third = store.predictiveCoachPicture()
        XCTAssertNotEqual(store.cachedPredictiveCoachKey, nil)
        XCTAssertLessThanOrEqual(third.forecast.predictedScore, first.forecast.predictedScore + 5)
    }

    func testTodayHeaderAndRingStayPresentable() {
        XCTAssertEqual(TodayProgress.headerTitle, "TODAY'S PROGRESS")
        XCTAssertEqual(TodayProgress.trackCount, 5)
        XCTAssertGreaterThanOrEqual(ForgeProgressChrome.ringSize, 160)
        XCTAssertGreaterThanOrEqual(ForgeProgressChrome.compactRingSize, 80)
        XCTAssertEqual(ForgeProgressChrome.ringSize, CGFloat(HomeReadinessTokens.ringSize))
        XCTAssertEqual(ForgeProgressChrome.stroke, CGFloat(HomeReadinessTokens.stroke), accuracy: 0.0001)
    }

    func testAlmostThereMakesClosingMomentumVisible() {
        let snap = TodayProgress.snapshot(TodayProgress.Input(
            readiness: 74,
            sleepHours: 7.2,
            didTrain: true,
            isWorkoutActive: false,
            hasSession: true,
            waterGlasses: 2.0,
            steps: 4_200,
            habitDone: 0,
            habitTotal: 6,
            hasLifeSignal: true
        ))
        XCTAssertEqual(snap.completed, 4)
        XCTAssertEqual(snap.percent, 80)
        XCTAssertTrue(snap.almostThere)
        XCTAssertEqual(snap.closingTrackID, "habits")
        XCTAssertEqual(snap.nextOpenTrack?.id, "habits")
        XCTAssertEqual(snap.vibeLine, TodayProgress.closingLine(score: 74))
        XCTAssertTrue(snap.voiceOverLabel.contains("One left: Habits"))
        XCTAssertFalse(HomeReadinessTokens.brackets)
        XCTAssertEqual(ForgeProgressChrome.miss.forgeHexString, HomeReadinessTokens.missHex)
    }

    func testClosedDayUsesIdentityRewardCopy() {
        let snap = TodayProgress.snapshot(TodayProgress.Input(
            readiness: 88,
            sleepHours: 7.4,
            didTrain: true,
            isWorkoutActive: false,
            hasSession: true,
            waterGlasses: 2.0,
            steps: 8_400,
            habitDone: 2,
            habitTotal: 6,
            hasLifeSignal: true
        ))
        XCTAssertTrue(snap.closed)
        XCTAssertEqual(snap.vibeLine, TodayProgress.closedLine)
        XCTAssertTrue(snap.vibeLine.localizedCaseInsensitiveContains("who you are"))
    }

    func testMissAndLowCopyStayForwardLooking() {
        XCTAssertEqual(
            TodayProgress.vibeLine(score: 40, empty: true, hasLife: true),
            "A lighter win still counts. The day is open."
        )
        XCTAssertEqual(HomeCoachCopy.nextNow, "Do this now")
        XCTAssertEqual(HomeCoachCopy.lighterWin, "A lighter win")
        XCTAssertEqual(HomeCoachCopy.nextNowEyebrow(isLighter: true), HomeCoachCopy.lighterWin)
        XCTAssertEqual(HomeCoachCopy.nextNowEyebrow(isLighter: false), HomeCoachCopy.nextNow)
        XCTAssertTrue(HomeCoachCopy.easyDayLow.localizedCaseInsensitiveContains("lighter win"))
        XCTAssertFalse(HomeCoachCopy.easyDayLow.localizedCaseInsensitiveContains("fail"))
        XCTAssertFalse(TodayProgress.closedLine.localizedCaseInsensitiveContains("recovery week"))
        XCTAssertEqual(TodayProgress.trackCount, ForgeMosaicTracks.count)
        XCTAssertFalse(CelebrationOverlay.title.localizedCaseInsensitiveContains("recovery"))
        XCTAssertFalse(CelebrationOverlay.line.localizedCaseInsensitiveContains("recovery"))
        XCTAssertFalse(HomeInsightFlow.weekPlanPrompt.localizedCaseInsensitiveContains("recovery"))
        for line in [
            TodayProgress.closingLine(score: 40),
            TodayProgress.vibeLine(score: 40, empty: false, hasLife: true, remaining: 2, percent: 60),
            HomeCoachCopy.pulledBack(score: 62),
        ] {
            XCTAssertFalse(line.localizedCaseInsensitiveContains("guilt"))
            XCTAssertFalse(line.localizedCaseInsensitiveContains("missed"))
            for banned in TodayProgress.bannedPhrases {
                XCTAssertFalse(line.lowercased().contains(banned), "\(line) contained \(banned)")
            }
        }
    }

    func testPremiumLookStaysHealthAppNotCockpit() {
        XCTAssertEqual(HomeReadinessTokens.Band.allCases.map(\.label), ["Peak", "Good", "Fair", "Low"])
        XCTAssertEqual(HomeReadinessTokens.tickCount, 0)
        XCTAssertFalse(HomeReadinessTokens.scanlines)
        XCTAssertFalse(HomeReadinessTokens.brackets)
        XCTAssertLessThanOrEqual(HomeReadinessTokens.eventHz, 12)
        XCTAssertEqual(HomeReadinessTokens.eventHzCeiling, 12)
        XCTAssertTrue(HomeReadinessTokens.eventGlowOnly)
        XCTAssertFalse(HomeReadinessTokens.foreignBandLabels.contains("Peak"))
    }

    func testHomeHeroIsTheRestoredProgressRing() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let hero = try String(
            contentsOf: root.appendingPathComponent("ForgeSwift/HomeHeroCards.swift"),
            encoding: .utf8
        )
        // Restored composition (Akshith, Dec 2026): TODAY'S PROGRESS header
        // + vibe chip, tracks, then the progress ring as the centerpiece —
        // percent in the arc, vibe + completed/total inside it.
        XCTAssertTrue(hero.contains("TodayProgress.headerTitle"))
        XCTAssertTrue(hero.contains("ForgeVibeChip(label: snap.vibeLabel"))
        XCTAssertTrue(hero.contains("ForgeProgressRing("))
        XCTAssertTrue(hero.contains("progress: snap.percent"))
        XCTAssertTrue(hero.contains("almostThere: snap.almostThere"))
        XCTAssertTrue(hero.contains("eventGlow: eventGlow"))
        XCTAssertTrue(hero.contains("snap.voiceOverLabel"))
        // The ring-field / readiness-ring detour stays out of the hero.
        XCTAssertFalse(hero.contains("AriaRingFieldHero("))
        XCTAssertFalse(hero.contains("HomeReadinessRing"))
        XCTAssertFalse(hero.contains("HomeDayProgressHeader"))
        XCTAssertFalse(hero.contains("AriaLogo"))
        XCTAssertFalse(hero.localizedCaseInsensitiveContains("recovery week"))
        // Editorial hero: one sentence, quieter details, no settings chevron
        // on the why-today line, and no stacked vibe line beside it.
        XCTAssertTrue(hero.contains("Today's details"))
        XCTAssertTrue(hero.contains("HomeWhyTodayLine("))
        XCTAssertTrue(hero.contains("picture.readiness.headline"))
        XCTAssertTrue(hero.contains("HomeType.stance"))
        XCTAssertFalse(hero.contains("chevron.down"))
        XCTAssertFalse(hero.contains("Cycles your Forge Aura theme"))
    }

    func testHomeRestIsEditorialChaptersNotAHiddenDump() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let home = try String(
            contentsOf: root.appendingPathComponent("ForgeSwift/HomeView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(home.contains("HomeChapterHeader"))
        XCTAssertTrue(home.contains("What this morning asks of you."))
        XCTAssertTrue(home.contains("The next few hours, in order."))
        XCTAssertTrue(home.contains("How the week is filling in."))
        XCTAssertFalse(home.contains("The rest of today"))
        XCTAssertFalse(home.contains("showMoreToday"))
    }

    func testDefaultStudioChromeIsRestrained() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let theme = try String(
            contentsOf: root.appendingPathComponent("ForgeSwift/Theme.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(theme.contains("?? .minimal"))
        XCTAssertTrue(theme.contains("?? .subtle"))
        XCTAssertTrue(theme.contains("?? false"))
        let ring = try String(
            contentsOf: root.appendingPathComponent("ForgeSwift/ForgeProgressChrome.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(ring.contains("restrainedRing"))
        XCTAssertTrue(ring.contains("style == .minimal"))
    }

    func testEventGlowStaysOffUntilAClose() {
        XCTAssertFalse(
            HomeReadinessTokens.shouldRunClock(
                reduceMotion: false, sceneActive: true, onscreen: true, eventGlow: false
            )
        )
        XCTAssertTrue(HomeReadinessTokens.eventGlowOnly)
        XCTAssertEqual(ForgeProgressChrome.glowRadius, CGFloat(HomeReadinessTokens.glowRadius), accuracy: 0.0001)
    }

    // MARK: WorkoutHistoryDate

    func testWorkoutHistoryDateReadsInstantsAndDayKeys() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let instant = WorkoutHistoryDate.parse("2026-12-13T09:30:00Z", calendar: utc)
        XCTAssertEqual(instant, Date(timeIntervalSince1970: 1_797_154_200))
        let day = WorkoutHistoryDate.parse("2026-12-13", calendar: utc)
        XCTAssertEqual(day, Date(timeIntervalSince1970: 1_797_120_000))
        XCTAssertNil(WorkoutHistoryDate.parse("soon", calendar: utc))
    }

    /// The day-key parser is cached per time zone: the same key lands on
    /// that zone's midnight, not the first zone's.
    func testWorkoutHistoryDayKeyFollowsTheCalendarsTimeZone() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var tokyo = utc
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let inUTC = WorkoutHistoryDate.dayKey("2026-12-13", calendar: utc)
        let inTokyo = WorkoutHistoryDate.dayKey("2026-12-13", calendar: tokyo)
        XCTAssertEqual(inUTC.map { $0.timeIntervalSince(inTokyo!) }, 9 * 3600)
    }
}

/// Locks the Home hero's one-line "why today" copy (Slice 1).
@MainActor
final class HomeWhyTodayCopyTests: XCTestCase {

    private func result(stance: ReadinessBand?, status: BaselineReadiness.Status, headline: String) -> BaselineReadiness.Result {
        BaselineReadiness.Result(
            status: status,
            stance: stance,
            score: stance == nil ? nil : 72,
            contributors: [],
            effort: BaselineReadiness.Effort(todayMinutes: nil, baselineMedianMinutes: nil, historyDays: 0),
            headline: headline,
            speechLine: nil,
            followUpLines: []
        )
    }

    func testStanceWordLeadsTheHeadline() {
        let line = HomeWhyTodayCopy.line(result(stance: .good, status: .ready, headline: "You're in line with your usual."))
        XCTAssertTrue(line.hasPrefix(ReadinessBand.good.label))
        XCTAssertTrue(line.hasSuffix("You're in line with your usual."))
    }

    func testStillFormingShowsTheHeadlineAlone() {
        let headline = "Your baseline is still forming. 3 of 7 days are in."
        let line = HomeWhyTodayCopy.line(result(stance: nil, status: .forming(days: 3, needed: 7), headline: headline))
        XCTAssertEqual(line, headline)
    }

    func testLoadingPlaceholderHoldsUntilPictureLands() {
        // Launch refresh publishes idle -> loaded, never .loading; the
        // placeholder must show in both until the picture arrives.
        XCTAssertTrue(HomeWhyTodayCopy.isLoading(picture: nil, loadState: .idle))
        XCTAssertTrue(HomeWhyTodayCopy.isLoading(picture: nil, loadState: .loaded))
        XCTAssertFalse(HomeWhyTodayCopy.isLoading(picture: nil, loadState: .failed))
    }

    func testCopyAvoidsBannedWording() {
        for text in [HomeWhyTodayCopy.loading] {
            XCTAssertFalse(text.lowercased().contains("recovery"))
        }
    }
}

/// Missing Sleep/HRV days are stored as 0 upstream; the weekly chart must
/// treat them as gaps, not zero readings (Bugbot, PR #721).
final class WeeklyTrendGapTests: XCTestCase {

    private func trend(day: Int, sleep: Double, hrv: Double, steps: Int = 0) -> WeeklyHealthTrend {
        WeeklyHealthTrend(
            date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400),
            steps: steps,
            activeCalories: 0,
            sleepHours: sleep,
            avgHRV: hrv
        )
    }

    func testZeroSleepAndHRVAreMissing() {
        let gap = trend(day: 1, sleep: 0, hrv: 0)
        XCTAssertTrue(TrendMetric.sleep.isMissing(gap))
        XCTAssertTrue(TrendMetric.hrv.isMissing(gap))
    }

    func testZeroStepsIsARealReading() {
        let sedentary = trend(day: 1, sleep: 7, hrv: 50, steps: 0)
        XCTAssertFalse(TrendMetric.steps.isMissing(sedentary))
        XCTAssertFalse(TrendMetric.activeCalories.isMissing(sedentary))
        XCTAssertFalse(TrendMetric.sleep.isMissing(sedentary))
    }

    func testObservedRunsBreakAtGaps() {
        let trends = [
            trend(day: 0, sleep: 7, hrv: 50),
            trend(day: 1, sleep: 0, hrv: 0),
            trend(day: 2, sleep: 8, hrv: 55),
            trend(day: 3, sleep: 7.5, hrv: 52),
            trend(day: 4, sleep: 0, hrv: 0),
        ]
        let runs = TrendMetric.sleep.observedRuns(trends)
        XCTAssertEqual(runs.map(\.count), [1, 2])
    }

    func testAllMissingYieldsNoRuns() {
        let trends = [trend(day: 0, sleep: 0, hrv: 0), trend(day: 1, sleep: 0, hrv: 0)]
        XCTAssertTrue(TrendMetric.hrv.observedRuns(trends).isEmpty)
    }
}
