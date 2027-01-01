import SwiftUI
import ForgeCore

struct ChatHeaderView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var ariaService = AriaService.shared
    @ObservedObject private var soul = AriaSoulStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mood:              ARIAMood
    var onAvatarLongPress: (() -> Void)? = nil

    private var scoreColor: Color {
        store.health.readiness.hasScore ? HomeReadiness.color(store.health.readiness.overall) : ForgeProgressChrome.miss
    }

    var body: some View {
        HStack(spacing: FDS.Spacing.md) {
            avatar

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text("ARIA")
                    .font(ForgeType.title)
                    .foregroundColor(.textPrimary)
                    .tracking(ForgeType.tracking(.title))
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                statusRow
                personalitySwitcher
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            AriaSpokenMuteButton()

            readinessMark
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.vertical, FDS.Spacing.sm)
        .forgeBarChrome(edge: .top, visible: true)
    }

    // MARK: Avatar

    /// 40 pt mark inside a 44 pt target: big enough to read and to orbit
    /// (compact marks ≤32 pt hold still), small enough to stay in the bar.
    /// Long-press (or the VoiceOver action) opens the context inspector.
    static let avatarSize: CGFloat = 40

    private var avatar: some View {
        ARIAIdentityMark(state: .idle, mood: mood, size: Self.avatarSize, amplitude: 0.2)
            .frame(width: ForgeUX.minTap, height: ForgeUX.minTap)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.45) {
                ForgeHaptics.play(.selection)
                onAvatarLongPress?()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("ARIA")
            .accessibilityHint("Press and hold to see what ARIA sees")
            .accessibilityAction(named: "What ARIA sees") {
                onAvatarLongPress?()
            }
    }

    // MARK: Status

    /// Coach routing text, or nil when ARIA is answering on its own.
    private var routingText: String? {
        if store.chat.lastCoachWorkers.count > 1 {
            return store.chat.lastCoachWorkers.map(\.kind.label).joined(separator: " + ")
        }
        if store.chat.lastRoutedCoachAgent != .aria {
            return store.chat.lastRoutedCoachAgent.label
        }
        return nil
    }

    /// One row under the title: a status pill, plus Skip during first bond.
    /// Wraps instead of squeezing when the row runs out of width.
    private var statusRow: some View {
        ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap) {
            statusPill
            if store.session.isInAriaFirstBond {
                skipButton
            }
        }
        .animation(reduceMotion ? nil : ForgeMotion.smooth, value: ariaService.isLocalFallback)
        .animation(reduceMotion ? nil : ForgeMotion.smooth, value: ariaService.lastRemoteError)
    }

    @ViewBuilder
    private var statusPill: some View {
        if ariaService.isTestReady || AriaOperatingMode.current.isDummy {
            pill(icon: "checkmark.seal", tint: .steelLight, text: "Dummy · tune without AI")
        } else if ariaPaused {
            pill(icon: "pause.fill", tint: .steelLight, text: AriaPaused.line, lines: 2)
        } else if let remoteError = ariaService.lastRemoteError {
            pill(icon: "exclamationmark.triangle.fill", tint: .danger, text: remoteError, lines: 2)
        } else if ariaService.isLocalFallback {
            pill(icon: "bolt.fill", tint: .ember, text: "On this phone")
        } else if let routing = routingText {
            pill(icon: nil, tint: store.chat.lastRoutedCoachAgent.accent, text: routing)
        } else {
            pill(icon: nil, tint: .vitality, text: headerStatusLine)
        }
    }

    /// Home's live status pill: 6 pt dot (or glyph), micro text, h9 v5,
    /// white 0.05 fill with a 0.08 edge. No shadow.
    private func pill(icon: String?, tint: Color, text: String, lines: Int = 1) -> some View {
        HStack(spacing: FDS.Spacing.xs) {
            if let icon {
                Image(systemName: icon)
                    .font(HomeType.micro)
                    .foregroundColor(tint)
                    .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(HomeType.micro)
                .foregroundColor(.textSecondary)
                .lineLimit(lines)
                .minimumScaleFactor(ForgeLayout.labelMinScale)
        }
        .padding(.horizontal, FDS.Spacing.sm)
        .padding(.vertical, FDS.Spacing.xs)
        .background(Color.white.opacity(0.05))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: ForgeUX.hairline))
        .accessibilityElement(children: .combine)
    }

    private var ariaPaused: Bool {
        ariaService.lastRemoteError == AriaPaused.line
    }

    private var personalitySwitcher: some View {
        Menu {
            ForEach(AriaSoul.Personality.allCases, id: \.self) { personality in
                Button {
                    soul.setPersonality(personality)
                } label: {
                    Text(personality.label)
                    Text(personality.pacing)
                }
            }
        } label: {
            HStack(spacing: FDS.Spacing.xs) {
                Text(soul.config.blend.dominant.label)
                    .font(HomeType.micro)
                    .foregroundColor(.textSecondary)
                Image(systemName: "chevron.down")
                    .font(HomeType.micro)
                    .foregroundColor(.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .disabled(ariaPaused)
        .accessibilityLabel("ARIA personality, \(soul.config.blend.dominant.label)")
        .accessibilityHint(ariaPaused ? AriaPaused.switcherLine : "Changes the next reply. No restart.")
    }

    private var skipButton: some View {
        Button {
            store.skipAriaFirstBond()
        } label: {
            ForgeChip(label: AriaFirstBond.skipLabel)
                .forgeTapOutset(vertical: ForgeLayout.chipTapOutset)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Skip tutorial")
        .accessibilityHint("Ends the first conversation with ARIA. You can talk anytime.")
    }

    // MARK: Readiness word

    /// Home owns the ring-field. Chat names the band beside the score.
    private var readinessMark: some View {
        let hasScore = store.health.readiness.hasScore
        let score = store.health.readiness.overall
        return VStack(alignment: .trailing, spacing: 0) {
            Text(ChatTranscriptChrome.HeaderReadiness.word(hasScore: hasScore, score: score))
                .font(HomeType.micro)
                .foregroundStyle(scoreColor)
                .lineLimit(1)
            Text(ChatTranscriptChrome.HeaderReadiness.figure(hasScore: hasScore, score: score))
                .font(HomeType.label)
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)
                .forgeGlanceText()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hasScore
            ? HomeReadiness.voiceOverLabel(score)
            : "Readiness not measured yet")
    }

    private var headerStatusLine: String {
        let first = store.profile.userProfile.name.components(separatedBy: " ").first ?? ""
        let score = store.health.readiness.overall
        // Below Fair (50) is Low. Unmeasured is not low.
        let low = store.health.readiness.hasScore && score < HomeReadinessTokens.Band.fair.minScore
        if first.isEmpty {
            return low ? "Easy day — I’m here" : "Ready when you are"
        }
        if low { return "\(first), let’s keep it easy" }
        if score >= 85 { return "You look ready, \(first)" }
        return "Here for you, \(first)"
    }
}

/// Observable soul. Read per reply — never cached at session start.
final class AriaSoulStore: ObservableObject {
    static let shared = AriaSoulStore()

    @Published private(set) var config: AriaSoul.Config
    private let defaults: UserDefaults
    private static let sharedSoulEncoder = JSONEncoder()
    private static let sharedSoulDecoder = JSONDecoder()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: AriaSoul.storageKey),
           let decoded = try? Self.sharedSoulDecoder.decode(AriaSoul.Config.self, from: data) {
            self.config = decoded
        } else {
            self.config = AriaSoul.Config()
        }
    }

    func setPersonality(_ personality: AriaSoul.Personality) {
        config = AriaSoul.Config(blend: AriaSoul.Blend(
            coach: personality == .coach ? 1 : 0,
            friend: personality == .friend ? 1 : 0,
            drillSergeant: personality == .drillSergeant ? 1 : 0,
            anchor: personality
        ))
        persist()
    }

    /// Learned mix unless the person picked an anchor. Read per reply.
    func liveConfig(experience: String, goals: [String], engagement: Double) -> AriaSoul.Config {
        AriaSoul.Config(
            version: config.version,
            blend: AriaSoul.fuse(
                experience: experience,
                goals: goals,
                engagement: engagement,
                override: config.blend.anchor
            )
        )
    }

    func liveDirective(experience: String, goals: [String], engagement: Double) -> String {
        AriaSoul.directive(liveConfig(experience: experience, goals: goals, engagement: engagement))
    }

    var directive: String { AriaSoul.directive(config) }

    func speak(_ line: String) -> String {
        AriaSoul.speak(line, config: config)
    }

    private func persist() {
        if let data = try? Self.sharedSoulEncoder.encode(config) {
            defaults.set(data, forKey: AriaSoul.storageKey)
        }
    }
}
