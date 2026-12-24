import SwiftUI
import ForgeCore

/// A skippable warm-up before the first set: one easy move at a time, with a
/// quiet countdown. Skip is always one tap. Nothing here gates the session.
struct WarmUpView: View {
    let moves: [WarmUpPlan.Move]
    /// Called when the person is ready, whether they did the moves or skipped.
    var onStart: () -> Void

    @AppStorage(WarmUpPreference.key) private var skipWarmUps = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var remaining: Int
    @State private var finished = false

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(moves: [WarmUpPlan.Move], onStart: @escaping () -> Void) {
        self.moves = moves
        self.onStart = onStart
        _remaining = State(initialValue: moves.first?.seconds ?? 0)
    }

    private var move: WarmUpPlan.Move? {
        moves.indices.contains(index) ? moves[index] : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack {
                Text(finished ? "All warm" : "Warm up · \(min(index + 1, moves.count)) of \(moves.count)")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .monospacedDigit()
                Spacer()
                Button("Skip warm-up") { onStart() }
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                    .accessibilityHint("Starts your session now.")
            }

            Spacer(minLength: 0)

            if finished {
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Nicely done.")
                        .font(HomeType.greeting)
                        .foregroundStyle(Color.textPrimary)
                    Text("You're warm. Start whenever you're ready.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
            } else if let move {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    Image(systemName: move.systemImage)
                        .font(.system(size: FDS.Icon.xl, weight: .semibold))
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
                }
                .accessibilityElement(children: .combine)
            }

            Spacer(minLength: 0)

            Toggle(isOn: $skipWarmUps) {
                Text("Don't show warm-ups again")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
            }
            .tint(.ember)
            .frame(minHeight: ForgeUX.minTap)

            if finished {
                ForgePrimaryButton(title: "Start session", icon: "play.fill") { onStart() }
            } else {
                ForgeSecondaryButton(title: "Next move", icon: "forward.fill", accent: .steel) { advance() }
            }
        }
        .padding(.horizontal, HomeMetrics.inset)
        .padding(.vertical, FDS.Spacing.lg)
        .forgeScreenBackground(accent: .ember)
        .onReceive(tick) { _ in
            guard !finished else { return }
            if remaining > 1 {
                remaining -= 1
            } else {
                advance()
            }
        }
    }

    private func advance() {
        ForgeHaptics.play(.selection)
        if index + 1 < moves.count {
            index += 1
            remaining = moves[index].seconds
        } else {
            finished = true
            ForgeHaptics.play(.success)
        }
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
