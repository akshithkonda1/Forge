import SwiftUI
import ForgeCore

/// One morning card on Home: the day's call, 1–3 actions, a short reason.
struct HomeMorningCard: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var patterns = AriaPersonalPatternStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var actionsAppeared = false

    private var card: AriaMorningCardBuilder.Card {
        patterns.lastCard ?? AriaMorningCardBuilder.build(
            .init(
                numbers: .init(
                    sleepHours: SleepData.lastNight(in: store.health.sleepData)?.totalHours,
                    readiness: store.health.readiness.hasScore ? store.health.readiness.overall : nil
                ),
                gymLabel: AriaPersonalPatternStore.gymLabel(store.profile.userProfile.trainingEquipment),
                hasLifeSignal: store.hasMeaningfulLifeSignal
            )
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 16, amplitude: 0.20)
                    .environment(\.forgeMinimalAnimation, true)
                    .accessibilityHidden(true)
                ForgeCardHeader("Today", meta: AriaPersonalPatternStore.gymLabel(store.profile.userProfile.trainingEquipment))
            }

            if card.empty {
                ForgeEmptyStateCard(
                    icon: "sun.haze",
                    title: card.call,
                    message: card.reason
                )
            } else {
                Text(card.call)
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                    ForEach(Array(card.actions.enumerated()), id: \.offset) { index, line in
                        let place = SurfaceTalk.morningPlace(for: line)
                        let shown = actionsAppeared || reduceMotion
                        Button {
                            ForgeHaptics.play(.selection)
                            store.openSurface(place, ask: line)
                        } label: {
                            HStack(alignment: .center, spacing: FDS.Spacing.sm) {
                                Text("\(index + 1)")
                                    .font(HomeType.micro)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.paper)
                                    .frame(width: 22, height: 22)
                                    .background(
                                        Circle().fill(
                                            LinearGradient(
                                                colors: [Color.ember, Color.amber],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                    )
                                    .shadow(color: Color.ember.opacity(0.35), radius: 4, x: 0, y: 1)
                                Text(line)
                                    .font(HomeType.body)
                                    .foregroundStyle(Color.textPrimary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: FDS.Spacing.sm)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                                    .foregroundStyle(Color.textMuted)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, FDS.Spacing.sm)
                            .padding(.vertical, FDS.Spacing.xs)
                            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                                    .fill(Color.wellFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                                    .stroke(Color.wellBorder, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ForgePressStyle(scale: 0.985))
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown ? 0 : 8)
                        .animation(reduceMotion ? nil : ForgeMotion.gentle.delay(0.06 * Double(index)), value: actionsAppeared)
                        .accessibilityLabel("Action \(index + 1), \(line)")
                        .accessibilityHint(morningHint(place))
                    }
                }
                .onAppear {
                    guard !actionsAppeared else { return }
                    actionsAppeared = true
                }

                Text(card.reason)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !card.patternLine.isEmpty {
                    Text(card.patternLine)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !card.ruleLine.isEmpty {
                    Text(card.ruleLine)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    private func morningHint(_ place: SurfaceTalk.Place) -> String {
        switch place {
        case .sleep: return "Opens Sleep"
        case .train: return "Opens today's session"
        case .water: return "Opens water"
        case .move: return "Opens Progress"
        case .habits: return "Opens habits"
        case .chat: return "Asks ARIA about this"
        }
    }
}
