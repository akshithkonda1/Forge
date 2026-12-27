import XCTest
import ForgeCore
@testable import ForgeSwift

@MainActor
final class ForgeChromeTests: XCTestCase {

    func testTypeScaleAliasesForgeType() {
        XCTAssertEqual(FDS.Spacing.lg, ForgeDS.Spacing.lg)
        XCTAssertEqual(FDS.Radius.xl, ForgeDS.Radius.xl)
        XCTAssertEqual(FDS.minTapIfPresent, 44)
        XCTAssertEqual(ForgeDesignTokens.TypeRole.allCases.map(\.rawValue), [
            "display", "title", "headline", "body", "caption", "metric"
        ])
        XCTAssertTrue(ForgeDesignTokens.TypeRole.metric.tabular)
    }

    func testReadinessHelpersUseHomeWords() {
        XCTAssertEqual(readinessLabel(for: 90), "Peak")
        XCTAssertEqual(readinessLabel(for: 72), "Good")
        XCTAssertEqual(readinessLabel(for: 60), "Fair")
        XCTAssertEqual(readinessLabel(for: 40), "Low")
        XCTAssertEqual(HomeReadiness.label(90), "Peak")
        XCTAssertEqual(ReadinessBand(score: 72).label, "Good")
        for foreign in HomeReadinessTokens.foreignBandLabels {
            XCTAssertNotEqual(readinessLabel(for: 90), foreign)
            XCTAssertNotEqual(readinessLabel(for: 40), foreign)
        }
    }

    func testCoachCopyStaysIdentityFirst() {
        XCTAssertEqual(HomeCoachCopy.nextNow, "Do this now")
        XCTAssertEqual(HomeCoachCopy.lighterWin, "A lighter win")
        XCTAssertEqual(AriaMeetCopy.eyebrow, "Your lifestyle coach")
        XCTAssertNil(HomeReadinessTokens.containsBannedPhrase(AriaMeetCopy.eyebrow))
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(AriaMeetCopy.lead))
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(HomeCoachCopy.easyDayLow))
        XCTAssertFalse(AriaMeetCopy.eyebrow.localizedCaseInsensitiveContains("Adaptive Recovery"))
        XCTAssertFalse(AriaMeetCopy.lead.localizedCaseInsensitiveContains("recovery week"))
    }

    func testUXTokens() {
        XCTAssertEqual(ForgeUX.minTap, 44)
        XCTAssertEqual(ForgeDesignTokens.UX.navBack, "leading")
        XCTAssertEqual(ForgeDesignTokens.UX.sheetClose, "trailing")
        XCTAssertEqual(ForgeHaptic.allCases.map(\.rawValue), ["selection", "press", "success", "warning", "error"])
        XCTAssertEqual(ForgeHaptic.press.token, "light")
        XCTAssertTrue(ForgeDesignTokens.Motion.eventOnly)
        XCTAssertFalse(HomeReadinessTokens.liveGlowDefault)
    }

    func testCardPaddingHoldsAt24AndDecorativeClocksStayAtOrUnder12Hz() {
        XCTAssertEqual(FDS.Spacing.xl, 24)
        XCTAssertEqual(HomeMetrics.cardPadding, 24)
        XCTAssertEqual(ForgeLayout.cardPadding, HomeMetrics.cardPadding)
        XCTAssertEqual(HomeMetrics.cardPadding, FDS.Spacing.xl)
        XCTAssertEqual(HomeMetrics.cardRadius, FDS.Radius.xl)
        XCTAssertEqual(ForgeLayout.sectionGap, HomeMetrics.sectionGap)
        XCTAssertEqual(ForgeLayout.screenInset, HomeMetrics.inset)
        XCTAssertEqual(CelebrationOverlay.tickHz, 0, accuracy: 0.0001)
        XCTAssertTrue(CelebrationOverlay.isClockPaused(reduceMotion: false, sceneActive: true, onscreen: true))
        XCTAssertTrue(CelebrationOverlay.isClockPaused(reduceMotion: true, sceneActive: true, onscreen: true))
        XCTAssertFalse(CelebrationOverlay.title.localizedCaseInsensitiveContains("recovery"))
        XCTAssertFalse(CelebrationOverlay.line.localizedCaseInsensitiveContains("recovery"))
        XCTAssertEqual(ForgeMosaicTracks.count, 5)
        XCTAssertEqual(ForgeMosaicTracks.titles, ["Sleep", "Train", "Water", "Move", "Habits"])
        XCTAssertLessThanOrEqual(MusicControlBar.tickHz, ForgeMotion.maxTickHz)
        XCTAssertLessThanOrEqual(TypingIndicator.tickHz, ForgeMotion.maxTickHz)
        XCTAssertEqual(MusicControlBar.tickInterval, 1.0 / MusicControlBar.tickHz, accuracy: 0.0001)
        XCTAssertEqual(TypingIndicator.tickInterval, 1.0 / TypingIndicator.tickHz, accuracy: 0.0001)
        XCTAssertTrue(MusicControlBar.isClockPaused(reduceMotion: false, sceneActive: false, onscreen: true))
        XCTAssertTrue(TypingIndicator.isClockPaused(reduceMotion: false, sceneActive: true, onscreen: false))
        XCTAssertFalse(MusicControlBar.isClockPaused(reduceMotion: false, sceneActive: true, onscreen: true))
        XCTAssertFalse(TypingIndicator.isClockPaused(reduceMotion: false, sceneActive: true, onscreen: true))
    }

    func testChatTranscriptReadsAsAPage() {
        XCTAssertFalse(ChatTranscriptChrome.HeaderReadiness.paintsRing)
        XCTAssertEqual(ChatTranscriptChrome.HeaderReadiness.word(hasScore: false, score: 40), "Not yet")
        XCTAssertEqual(ChatTranscriptChrome.HeaderReadiness.figure(hasScore: false, score: 40), "—")
        XCTAssertEqual(ChatTranscriptChrome.HeaderReadiness.word(hasScore: true, score: 90), "Peak")
        XCTAssertEqual(ChatTranscriptChrome.HeaderReadiness.word(hasScore: true, score: 72), "Good")
        XCTAssertEqual(ChatTranscriptChrome.HeaderReadiness.word(hasScore: true, score: 60), "Fair")
        XCTAssertEqual(ChatTranscriptChrome.HeaderReadiness.word(hasScore: true, score: 40), "Low")
        XCTAssertEqual(ChatTranscriptChrome.HeaderReadiness.figure(hasScore: true, score: 72), "72")

        XCTAssertTrue(ChatTranscriptChrome.usesPageText(isTrainer: true))
        XCTAssertFalse(ChatTranscriptChrome.usesPageText(isTrainer: false))
        XCTAssertEqual(ChatTranscriptChrome.runGap, FDS.Spacing.xs)
        XCTAssertEqual(ChatTranscriptChrome.turnGap, ForgeLayout.sectionGap)

        let calendar = Calendar(identifier: .gregorian)
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 9))!
        let later = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
        let nextDay = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 8))!
        let turns = [
            ChatTranscriptChrome.Turn(date: morning, isTrainer: true),
            ChatTranscriptChrome.Turn(date: later, isTrainer: true),
            ChatTranscriptChrome.Turn(date: later, isTrainer: false),
            ChatTranscriptChrome.Turn(date: nextDay, isTrainer: false),
        ]
        let first = ChatTranscriptChrome.runPosition(at: 0, in: turns, calendar: calendar)
        XCTAssertTrue(first.isFirst)
        XCTAssertFalse(first.isLast)
        XCTAssertTrue(first.startsNewDay)
        XCTAssertEqual(ChatTranscriptChrome.bubbleTopGap(index: 0, position: first), 0)

        let sameRun = ChatTranscriptChrome.runPosition(at: 1, in: turns, calendar: calendar)
        XCTAssertFalse(sameRun.isFirst)
        XCTAssertTrue(sameRun.isLast)
        XCTAssertFalse(sameRun.startsNewDay)
        XCTAssertEqual(ChatTranscriptChrome.bubbleTopGap(index: 1, position: sameRun), ChatTranscriptChrome.runGap)

        let reply = ChatTranscriptChrome.runPosition(at: 2, in: turns, calendar: calendar)
        XCTAssertTrue(reply.isFirst)
        XCTAssertTrue(reply.isLast)
        XCTAssertEqual(ChatTranscriptChrome.bubbleTopGap(index: 2, position: reply), ChatTranscriptChrome.turnGap)

        let newDay = ChatTranscriptChrome.runPosition(at: 3, in: turns, calendar: calendar)
        XCTAssertTrue(newDay.startsNewDay)
        XCTAssertEqual(ChatTranscriptChrome.bubbleTopGap(index: 3, position: newDay), 0)

        XCTAssertEqual(ChatTranscriptChrome.typingTopGap(lastIsTrainer: nil), 0)
        XCTAssertEqual(ChatTranscriptChrome.typingTopGap(lastIsTrainer: true), ChatTranscriptChrome.runGap)
        XCTAssertEqual(ChatTranscriptChrome.typingTopGap(lastIsTrainer: false), ChatTranscriptChrome.turnGap)

        let batched = ChatTranscriptChrome.runPositions(in: turns, calendar: calendar)
        XCTAssertEqual(batched.count, turns.count)
        XCTAssertEqual(batched[0], first)
        XCTAssertEqual(batched[1], sameRun)
        XCTAssertEqual(batched[2], reply)
        XCTAssertEqual(batched[3], newDay)
    }

    func testChatThinkingClockAndFriendlyEmptyCopy() {
        XCTAssertLessThanOrEqual(ChatTranscriptChrome.Thinking.tickHz, ForgeMotion.maxTickHz)
        XCTAssertEqual(
            ChatTranscriptChrome.Thinking.tickInterval,
            1.0 / ChatTranscriptChrome.Thinking.tickHz,
            accuracy: 0.0001
        )
        XCTAssertTrue(ChatTranscriptChrome.Thinking.isClockPaused(reduceMotion: true, sceneActive: true, onscreen: true))
        XCTAssertTrue(ChatTranscriptChrome.Thinking.isClockPaused(reduceMotion: false, sceneActive: false, onscreen: true))
        XCTAssertTrue(ChatTranscriptChrome.Thinking.isClockPaused(reduceMotion: false, sceneActive: true, onscreen: false))
        XCTAssertFalse(ChatTranscriptChrome.Thinking.isClockPaused(reduceMotion: false, sceneActive: true, onscreen: true))
        XCTAssertEqual(ChatTranscriptChrome.Thinking.status(workerLabels: []), "ARIA is thinking")
        XCTAssertEqual(ChatTranscriptChrome.Thinking.status(workerLabels: ["Sleep"]), "ARIA is thinking with Sleep")
        XCTAssertEqual(
            ChatTranscriptChrome.Thinking.status(workerLabels: ["Sleep", "Train"]),
            "ARIA is consulting your specialists"
        )
        XCTAssertEqual(ChatTranscriptChrome.Thinking.accessibilityLabel(workerLabels: []), "ARIA is thinking")
        XCTAssertEqual(
            ChatTranscriptChrome.Thinking.accessibilityLabel(workerLabels: ["Sleep", "Train"]),
            "ARIA is thinking, consulting Sleep, Train"
        )

        let calm = ChatTranscriptChrome.Empty.subtext(mood: .calm, lifeStory: nil)
        XCTAssertEqual(calm, "We can keep tonight light.")
        XCTAssertFalse(calm.localizedCaseInsensitiveContains("recovery"))
        let lines = [
            ChatTranscriptChrome.Empty.greeting(mood: .energized, firstName: ""),
            ChatTranscriptChrome.Empty.greeting(mood: .focused, firstName: "Ada"),
            ChatTranscriptChrome.Empty.greeting(mood: .calm, firstName: ""),
            ChatTranscriptChrome.Empty.greeting(mood: .pushed, firstName: ""),
            ChatTranscriptChrome.Empty.subtext(mood: .energized, lifeStory: nil),
            ChatTranscriptChrome.Empty.subtext(mood: .focused, lifeStory: nil),
            calm,
            ChatTranscriptChrome.Empty.subtext(mood: .pushed, lifeStory: nil),
        ] + ChatTranscriptChrome.Empty.prompts.map(\.title)
        for line in lines {
            XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(line), line)
            XCTAssertNil(HomeReadinessTokens.containsBannedPhrase(line), line)
        }
        XCTAssertEqual(ChatTranscriptChrome.Empty.subtext(mood: .calm, lifeStory: "Late dinner"), "Late dinner")

        XCTAssertFalse(ChatTranscriptChrome.Composer.canSend(text: "  ", isReplying: false))
        XCTAssertFalse(ChatTranscriptChrome.Composer.canSend(text: "Hi", isReplying: true))
        XCTAssertTrue(ChatTranscriptChrome.Composer.canSend(text: "Hi", isReplying: false))
        XCTAssertEqual(ChatTranscriptChrome.Composer.placeholder(isReplying: true), ChatTranscriptChrome.Composer.replying)
        XCTAssertEqual(ChatTranscriptChrome.Composer.placeholder(isReplying: false), ChatTranscriptChrome.Composer.ask)

        XCTAssertEqual(ChatTranscriptChrome.Chart.fractions([10, 0, 20]), [0.5, 0, 1])
        XCTAssertTrue(ChatTranscriptChrome.Chart.fractions([]).isEmpty)
        XCTAssertEqual(ChatTranscriptChrome.Chart.fractions([0, -2]), [0, 0])
        XCTAssertEqual(ChatTranscriptChrome.Chart.barHeight(fraction: 1, plotHeight: 72, settled: false), 2, accuracy: 0.001)
        XCTAssertEqual(ChatTranscriptChrome.Chart.barHeight(fraction: 1, plotHeight: 72, settled: true), 72, accuracy: 0.001)
        XCTAssertEqual(ChatTranscriptChrome.Chart.emptyLine, "Not enough to draw yet")
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(ChatTranscriptChrome.Chart.emptyLine))
    }

    func testChatHeaderDoesNotPaintAReadinessRing() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let header = try String(contentsOf: root.appendingPathComponent("ForgeSwift/ChatHeaderView.swift"), encoding: .utf8)
        XCTAssertFalse(header.contains(".trim(from:"))
        XCTAssertTrue(header.contains("ChatTranscriptChrome.HeaderReadiness"))
        let thinking = try String(contentsOf: root.appendingPathComponent("ForgeSwift/ChatMessageViews.swift"), encoding: .utf8)
        XCTAssertFalse(thinking.contains("repeatForever"))
        let input = try String(contentsOf: root.appendingPathComponent("ForgeSwift/ChatInputAreaView.swift"), encoding: .utf8)
        XCTAssertFalse(input.contains("repeatForever"))
        XCTAssertFalse(input.contains("AriaSpecialistActivityView"))
        let empty = try String(contentsOf: root.appendingPathComponent("ForgeSwift/ChatEmptyStateView.swift"), encoding: .utf8)
        XCTAssertFalse(empty.localizedCaseInsensitiveContains("recovery"))
    }

    // MARK: Readable width (iPad)

    /// iPhones are never wider than the readable column, so they get no extra
    /// padding; wider screens centre a 720 pt column.
    func testReadableWidthOnlyPadsWideScreens() {
        let max = ForgeLayout.readableContentWidth
        XCTAssertEqual(ForgeReadableWidth.inset(forWidth: 440, maxWidth: max), 0)  // largest iPhone
        XCTAssertEqual(ForgeReadableWidth.inset(forWidth: 720, maxWidth: max), 0)
        XCTAssertEqual(ForgeReadableWidth.inset(forWidth: 1024, maxWidth: max), 152)
        XCTAssertEqual(ForgeReadableWidth.inset(forWidth: 1366, maxWidth: max), 323)
    }

    func testIncreaseContrastTokensAndPressPhysicsPresent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift")
        let theme = try String(contentsOf: root.appendingPathComponent("Theme.swift"), encoding: .utf8)
        for token in ["wellFill", "wellBorder", "chipFill", "chipBorder", "trackFill", "barHairline"] {
            XCTAssertTrue(theme.contains("static let \(token)"), "Missing Increase Contrast token \(token)")
        }

        let chrome = try String(contentsOf: root.appendingPathComponent("ForgeChrome.swift"), encoding: .utf8)
        for symbol in ["Color.wellFill", "Color.wellBorder", "Color.chipFill", "Color.chipBorder", "Color.trackFill", "Color.barHairline"] {
            XCTAssertTrue(chrome.contains(symbol), "ForgeChrome should use \(symbol)")
        }
        XCTAssertTrue(chrome.contains("ForgePressStyle(scale: 0.985, pressHaptic: false, dimsWhenDisabled: false)"))
    }
}

private extension FDS {
    static var minTapIfPresent: CGFloat { ForgeDS.minTap }
}
