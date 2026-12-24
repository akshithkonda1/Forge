import SwiftUI
import ForgeCore

/// One-time tour. Full-screen, one idea per chapter, Skip always visible.
/// ARIA reads a fixed line. The person is not asked to hunt through the app.
struct ForgeTutorialCoach: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var ariaService = AriaService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var state: ForgeTutorial.State { store.session.mosaicTutorial }
    private var beat: ForgeTutorial.Beat { state.beat }

    var body: some View {
        if !state.isComplete {
            ZStack {
                Color.background.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("\(beat.chapterNumber) of \(beat.chapterCount)")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .monospacedDigit()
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

                    Spacer(minLength: FDS.Spacing.xl)

                    ARIAIdentityMark(state: .idle, mood: .focused, size: 36, amplitude: 0.18)
                        .environment(\.forgeMinimalAnimation, true)
                        .padding(.bottom, FDS.Spacing.lg)

                    Text(beat.eyebrow)
                        .forgeSectionLabel()
                        .padding(.bottom, FDS.Spacing.sm)

                    Text(beat.title)
                        .font(HomeType.greeting)
                        .foregroundStyle(Color.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, FDS.Spacing.md)

                    Text(coachLine)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: FDS.Spacing.xl)

                    chapterMarks
                        .padding(.bottom, FDS.Spacing.lg)

                    ForgePrimaryButton(
                        title: beat == .watchWidgets ? "Done" : "Next",
                        action: { store.recordTutorial(.acknowledge) }
                    )
                    .accessibilityHint(beat.voiceOverHint)
                }
                .padding(.horizontal, HomeMetrics.inset)
                .padding(.top, FDS.Spacing.md)
                .padding(.bottom, FDS.Spacing.xl)
                .opacity(appeared || reduceMotion ? 1 : 0)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Forge tour. \(beat.title). \(coachLine)")
            .onAppear {
                appearAndSpeak()
            }
            .onChange(of: beat) { _, _ in
                appeared = reduceMotion
                appearAndSpeak()
            }
        }
    }

    private var chapterMarks: some View {
        HStack(spacing: FDS.Spacing.xs) {
            ForEach(ForgeTutorial.Beat.tourChapters, id: \.self) { chapter in
                Capsule()
                    .fill(chapter.index <= beat.index ? Color.paper : Color.trackFill)
                    .frame(width: chapter == beat ? 16 : 6, height: 6)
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

    private func appearAndSpeak() {
        if reduceMotion {
            appeared = true
        } else {
            withAnimation(ForgeMotion.gentle) { appeared = true }
        }
        store.noteTutorialBeatAppeared()
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        AriaPresence.shared.speak(beat.spokenLine, interrupt: true)
    }
}

enum ForgeTutorialSkip {
    static let label = "Skip"
}
