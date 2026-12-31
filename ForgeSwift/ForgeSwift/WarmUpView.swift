import SwiftUI
import ForgeCore

/// A skippable warm-up before the first set: one easy move at a time, with a
/// quiet countdown. Skip is always one tap. Nothing here gates the session.
struct WarmUpView: View {
    /// What this screen is for: the same one-move-at-a-time flow serves the
    /// warm-up before a session and the cooldown after it.
    struct Style {
        var heading = "Warm up"
        var skipTitle = "Skip warm-up"
        var skipHint = "Starts your session now."
        var doneTitle = "All warm"
        var doneBody = "You're warm. Start whenever you're ready."
        var finishTitle = "Start session"
        var finishIcon = "play.fill"
        /// The warm-up can be turned off for good; a cooldown has no such switch.
        var offersToTurnOff = true

        static let warmUp = Style()
        static let cooldown = Style(
            heading: "Cool down",
            skipTitle: "Skip cooldown",
            skipHint: "Closes the cooldown and returns to your summary.",
            doneTitle: "All done",
            doneBody: "That's the session, finished well. Drink some water.",
            finishTitle: "Done",
            finishIcon: "checkmark",
            offersToTurnOff: false
        )
    }

    let moves: [WarmUpPlan.Move]
    var style: Style = .warmUp
    /// Called when the person is ready, whether they did the moves or skipped.
    var onStart: () -> Void

    @AppStorage(WarmUpPreference.key) private var skipWarmUps = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var session: WarmUpSession

    init(moves: [WarmUpPlan.Move], style: Style = .warmUp, onStart: @escaping () -> Void) {
        self.moves = moves
        self.style = style
        self.onStart = onStart
        _session = State(initialValue: WarmUpSession(moves: moves))
    }

    private var finished: Bool { session.isFinished }
    private var move: WarmUpPlan.Move? { session.current }
    private var remaining: Int { session.remaining }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack {
                Text(finished ? style.doneTitle : "\(style.heading) · \(session.position) of \(moves.count)")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .monospacedDigit()
                Spacer()
                Button(style.skipTitle) { onStart() }
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                    .accessibilityHint(style.skipHint)
            }

            Spacer(minLength: 0)

            if finished {
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Nicely done.")
                        .font(HomeType.greeting)
                        .foregroundStyle(Color.textPrimary)
                    Text(style.doneBody)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
            } else if let move {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    Image(systemName: move.systemImage)
                        .forgeIconFont(FDS.Icon.xl, weight: .semibold)
                        .foregroundStyle(Color.ember)
                        .accessibilityHidden(true)
                    Text(move.title)
                        .font(HomeType.greeting)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                        .accessibilityAddTraits(.isHeader)
                    Text(move.detail)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    Text("\(remaining) s")
                        .font(HomeType.metric)
                        .foregroundStyle(Color.textPrimary)
                        .monospacedDigit()
                        .accessibilityLabel("\(remaining) seconds left")
                        // Marked as live so VoiceOver does not re-read the move every second.
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }

            Spacer(minLength: 0)

            if style.offersToTurnOff {
                Toggle(isOn: $skipWarmUps) {
                    Text("Don't show warm-ups again")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                }
                .tint(.ember)
                .frame(minHeight: ForgeUX.minTap)
            }

            if finished {
                ForgePrimaryButton(title: style.finishTitle, icon: style.finishIcon) { onStart() }
            } else {
                ForgeSecondaryButton(title: "Next move", icon: "forward.fill", accent: .steel) { advance() }
            }
        }
        .padding(.horizontal, HomeMetrics.inset)
        .padding(.vertical, FDS.Spacing.lg)
        // A full-screen cover on iPad would stretch the move and its buttons edge
        // to edge; keep them in a readable column, with the background still full.
        .forgeReadableWidth()
        .forgeScreenBackground(accent: .ember)
        // One loop for the life of the screen. A timer publisher built in the
        // initializer would restart whenever the parent rebuilt this view.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, !finished else { continue }
                tickOnce()
            }
        }
    }

    private func tickOnce() {
        let change = session.tick()
        if change == .movedOn { ForgeHaptics.play(.selection) }
        if change == .finished { ForgeHaptics.play(.success) }
    }

    private func advance() {
        let change = session.next()
        if change == .movedOn { ForgeHaptics.play(.selection) }
        if change == .finished { ForgeHaptics.play(.success) }
    }
}

enum WarmUpPreference {
    static let key = "forge.warmup.skip"

    /// Warm-up areas for today's plan, from the muscles its exercises train.
    static func areas(for plan: WorkoutPlan) -> [WarmUpPlan.Area] {
        plan.exercises
            .compactMap { ExerciseLibrary.definition(for: $0) }
            .flatMap(\.primary)
            .map(area(for:))
    }

    static func area(for muscle: TargetMuscle) -> WarmUpPlan.Area {
        switch muscle {
        case .chest: return .chest
        case .frontDelts, .sideDelts, .rearDelts, .traps: return .shoulders
        case .upperBack, .lats, .lowerBack: return .back
        case .biceps, .triceps, .forearms: return .arms
        case .adductors, .abductors, .hipFlexors: return .hips
        case .quads, .hamstrings, .glutes, .calves: return .legs
        case .abs, .obliques: return .core
        case .fullBody, .cardio: return .cardio
        }
    }
}
