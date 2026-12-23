import WidgetKit
import SwiftUI
import ForgeCore
import ActivityKit

// MARK: - SleepEnergyLiveActivity
//
// Short stretch / sleep need / energy glance on Lock Screen + Dynamic Island.
// Copy stays lifestyle (“short stretch”, “need”, window title) — never recovery.

struct SleepEnergyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SleepLiveActivityAttributes.self) { context in
            LockScreenSleepEnergyView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Sleep", systemImage: "moon.stars.fill")
                        .font(ForgeFont.sans(13, weight: .semibold))
                        .foregroundStyle(ForgePalette.aurora)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let stretch = HomeWidgetSleepDisplay.shortStretchText(state.shortStretchHours) {
                        Text(stretch)
                            .font(ForgeFont.sans(13, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                    } else if let need = HomeWidgetSleepDisplay.needText(state.sleepNeedHours) {
                        Text(need)
                            .font(ForgeFont.sans(13, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        ForgeNestBadgeView(size: 13)
                        if let need = HomeWidgetSleepDisplay.needText(state.sleepNeedHours) {
                            Text(need)
                                .font(ForgeFont.sans(12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if let energy = state.energyWindowTitle, !energy.isEmpty {
                            Text(energy)
                                .font(ForgeFont.sans(12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }
            } compactLeading: {
                Image(systemName: "moon.stars.fill")
                    .foregroundStyle(ForgePalette.aurora)
            } compactTrailing: {
                Text(compactTrailing(state))
                    .font(ForgeFont.sans(12, weight: .semibold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
            } minimal: {
                Image(systemName: "moon.stars.fill")
                    .foregroundStyle(ForgePalette.aurora)
            }
        }
    }

    private func compactTrailing(_ state: SleepLiveActivityAttributes.ContentState) -> String {
        if let stretch = HomeWidgetSleepDisplay.shortStretchText(state.shortStretchHours) {
            return stretch.replacingOccurrences(of: " short stretch", with: "")
        }
        if let need = HomeWidgetSleepDisplay.needText(state.sleepNeedHours) {
            return need
        }
        return state.energyWindowTitle ?? "Sleep"
    }
}

private struct LockScreenSleepEnergyView: View {
    let state: SleepLiveActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: ForgeDS.Spacing.md) {
            ZStack {
                Circle()
                    .fill(ForgePalette.aurora.opacity(0.18))
                    .frame(width: 38, height: 38)
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: ForgeDS.Icon.md, weight: .semibold))
                    .foregroundStyle(ForgePalette.aurora)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    ForgeNestBadgeView(size: 13)
                    Text(title)
                        .font(ForgeFont.sans(14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                Text(subtitle)
                    .font(ForgeFont.sans(12))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(subtitle)")
    }

    private var title: String {
        HomeWidgetSleepDisplay.debtNeedLine(
            HomeWidgetSnapshot(
                sleepNeedHours: state.sleepNeedHours,
                shortStretchHours: state.shortStretchHours
            )
        ) ?? "Sleep glance"
    }

    private var subtitle: String {
        if let action = state.tonightNextAction?.trimmingCharacters(in: .whitespacesAndNewlines),
           !action.isEmpty {
            return action
        }
        if let energy = state.energyWindowTitle, !energy.isEmpty {
            return energy
        }
        if let wind = state.tonightWindDown {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            return "Wind down ~\(formatter.string(from: wind))"
        }
        return "Energy first. Night second."
    }
}
