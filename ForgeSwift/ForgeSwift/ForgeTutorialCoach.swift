import SwiftUI
import ForgeCore

/// One-time tour, given while the person uses the app. A small card docks
/// above the tab bar on the real screen each chapter is about, so the screen
/// stays visible and usable. A few chapters offer one thing to try. Skip is
/// always visible. ARIA reads a fixed line. The person is not asked to hunt
/// through the app.
struct ForgeTutorialCoach: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var ariaService = AriaService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var appeared = false

    private var state: ForgeTutorial.State { store.session.mosaicTutorial }
    private var beat: ForgeTutorial.Beat { state.beat }

    var body: some View {
        if !state.isComplete {
            VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                HStack {
                    Text("\(beat.chapterNumber) of \(beat.chapterCount)")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .monospacedDigit()
                    chapterMarks
                    Spacer()
                    Button(ForgeTutorialSkip.label) {
                        store.recordTutorial(.skip)
                    }
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                    .accessibilityLabel("Skip tutorial")
                    .accessibilityHint("Leaves the tour. You can replay it in Settings.")
                }

                if scrollsChapterBody {
                    // Big text and landscape scroll inside the card, so Next stays
                    // on screen and the page behind stays usable.
                    ScrollView {
                        chapterBody
                    }
                    .id(beat)
                    .frame(maxHeight: chapterBodyMaxHeight)
                } else {
                    chapterBody
                }

                ForgePrimaryButton(
                    title: beat == .watchWidgets ? "Done" : "Next",
                    action: { store.recordTutorial(.acknowledge) }
                )
                .accessibilityHint(beat.voiceOverHint)
            }
            .padding(ForgeLayout.cardPadding)
            .background(
                RoundedRectangle(cornerRadius: FDS.Radius.xl, style: .continuous)
                    .fill(Color.background)
                    .overlay(
                        RoundedRectangle(cornerRadius: FDS.Radius.xl, style: .continuous)
                            .strokeBorder(Color.borderHairline, lineWidth: ForgeUX.hairline)
                    )
            )
            .padding(.horizontal, HomeMetrics.inset)
            .padding(.bottom, FDS.Spacing.sm)
            .frame(maxHeight: compactCardMaxHeight, alignment: .bottom)
            .opacity(appeared || reduceMotion ? 1 : 0)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Forge tour. \(beat.title). \(coachLine)")
            .onAppear {
                showCard()
                announceIfNew()
            }
            .onChange(of: beat) { _, _ in
                appeared = reduceMotion
                showCard()
                announceIfNew()
            }
        }
    }

    private var chapterBody: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            ForgeTourPagePreview(beat: beat)
            textBlock
        }
    }

    private var scrollsChapterBody: Bool {
        typeSize.isAccessibilitySize || verticalSizeClass == .compact
    }

    private var chapterBodyMaxHeight: CGFloat {
        verticalSizeClass == .compact
            ? ForgeLayout.tourCompactBodyMaxHeight
            : ForgeLayout.tourTextMaxHeight
    }

    private var compactCardMaxHeight: CGFloat? {
        verticalSizeClass == .compact ? ForgeLayout.tourCompactCardMaxHeight : nil
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            Text(beat.eyebrow)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .accessibilityHidden(true)
            Text(beat.title)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(coachLine)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let tryIt = beat.tryIt {
                tryItRow(tryIt)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tryItRow(_ tryIt: ForgeTutorial.TryIt) -> some View {
        let done = state.didTryIt(beat)
        return HStack(alignment: .top, spacing: FDS.Spacing.sm) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .forgeIconFont(FDS.Icon.md, weight: .semibold)
                .foregroundStyle(done ? Color.vitality : Color.textTertiary)
                .accessibilityHidden(true)
            Text(done ? tryIt.doneLine : "Try it: \(tryIt.instruction)")
                .font(HomeType.body)
                .foregroundStyle(done ? Color.textPrimary : Color.ember)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, FDS.Spacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(done ? "Done. \(tryIt.doneLine)" : "Optional: \(tryIt.instruction)")
    }

    private var chapterMarks: some View {
        HStack(spacing: FDS.Spacing.xs) {
            ForEach(ForgeTutorial.Beat.tourChapters, id: \.self) { chapter in
                Capsule()
                    .fill(chapter.index <= beat.index ? Color.paper : Color.trackFill)
                    .frame(width: chapter == beat ? 14 : 5, height: 5)
            }
        }
        .accessibilityHidden(true)
    }

    private var coachLine: String {
        if state.ariaPaused || ariaService.lastRemoteError == AriaPaused.line {
            return ForgeTutorial.pausedLine
        }
        return beat.prompt(opening: state.opening)
    }

    /// Opens the tab this chapter is about, so the card sits on the real screen.
    private func openChapterScreen() {
        guard let tab = Self.tab(for: beat.place), store.navigation.activeTab != tab else { return }
        withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
            store.navigation.activeTab = tab
        }
    }

    static func tab(for place: ForgeTutorial.Place) -> TabItem? {
        switch place {
        case .home: return .home
        case .sleep: return .sleep
        case .train: return .workout
        case .progress: return .progress
        case .lifestyle: return .lifestyle
        case .aria: return .chat
        case .you: return .profile
        case .none: return nil
        }
    }

    private func showCard() {
        if reduceMotion {
            appeared = true
        } else {
            withAnimation(ForgeMotion.gentle) { appeared = true }
        }
    }

    /// Opens the chapter's tab and speaks its line once per chapter, not every
    /// time the card comes back on screen.
    private func announceIfNew() {
        guard store.session.tourAnnouncedBeat != beat else { return }
        store.session.tourAnnouncedBeat = beat
        openChapterScreen()
        store.noteTutorialBeatAppeared()
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        AriaPresence.shared.speak(beat.spokenLine, interrupt: true)
    }
}

enum ForgeTutorialSkip {
    static let label = "Skip"
}
