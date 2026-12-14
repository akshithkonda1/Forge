import SwiftUI
import ForgeCore

struct ChatEmptyStateView: View {
    let mood: ARIAMood
    let onQuickActionTap: (String) -> Void
    var onVoiceTap: (() -> Void)? = nil
    @EnvironmentObject var store: AppStore
    /// Observed so ARIA's context (habits, life tags) redraws when it changes.
    @ObservedObject private var ariaContext = AriaContextStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var greeting: String {
        let first = store.profile.userProfile.name.components(separatedBy: " ").first ?? ""
        return ChatTranscriptChrome.Empty.greeting(mood: mood, firstName: first)
    }

    private var subtext: String {
        let life = AriaLifeRead.from(tags: ariaContext.context.lifestyleTags)
        return ChatTranscriptChrome.Empty.subtext(mood: mood, lifeStory: life.story)
    }

    private var prompts: [(title: String, icon: String)] {
        ChatTranscriptChrome.Empty.prompts
    }

    var body: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            heroBlock

            if let onVoiceTap {
                ForgePrimaryButton(title: "Talk to ARIA", icon: "waveform") {
                    onVoiceTap()
                }
            }

            promptsCard
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, FDS.Spacing.lg)
        .padding(.bottom, ForgeLayout.scrollBottomClearance)
        .frame(maxWidth: .infinity)
    }

    // MARK: Hero

    private var heroBlock: some View {
        VStack(spacing: ForgeLayout.blockGap) {
            orb
            VStack(spacing: ForgeLayout.rowGap) {
                Text(greeting)
                    .font(ForgeType.pageTitle)
                    .foregroundStyle(Color.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .forgeWrapping()
                    .accessibilityAddTraits(.isHeader)

                Text(subtext)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .forgeWrapping()
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// ARIA's mark: big enough to read and watch turn, flat, no halo.
    static let orbSize: CGFloat = 96

    private var orb: some View {
        AuroraOrbView(
            state: .idle,
            amplitude: 0.32,
            mood: mood,
            size: Self.orbSize,
            followPresence: true
        )
        .environment(\.forgeMinimalAnimation, reduceMotion)
        .accessibilityHidden(true)
    }

    // MARK: Prompts

    private var promptsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: onVoiceTap == nil ? "Start with a question" : "Or start with a question") {
                Text(mood.displayName.lowercased())
                    .font(HomeType.micro)
                    .foregroundStyle(mood.accentColor)
                    .lineLimit(1)
            }

            VStack(spacing: ForgeLayout.rowGap) {
                ForEach(Array(prompts.enumerated()), id: \.offset) { _, prompt in
                    promptRow(prompt)
                }
            }
        }
        .forgeContentCard()
    }

    private func promptRow(_ prompt: (title: String, icon: String)) -> some View {
        Button {
            ForgeHaptics.play(.press)
            onQuickActionTap(prompt.title)
        } label: {
            ForgeListRow(
                icon: prompt.icon,
                iconColor: mood.accentColor,
                title: prompt.title,
                showChevron: true
            )
        }
        .buttonStyle(ForgePressStyle())
    }
}
