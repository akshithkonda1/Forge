import WidgetKit
import SwiftUI
import ForgeCore
import ActivityKit

// MARK: - CycleFertileWindowLiveActivity
//
// Lock Screen banner + Dynamic Island for cycle fertile window tracking.
// Active during fertileWindow and ovulation phases; shows phase, day,
// fertile score, and ovulation countdown. Only runs in a Discretion Mode
// that allows it, and the cycle details are `.privacySensitive()` so iOS
// hides them while the phone is locked.

struct CycleFertileWindowLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CycleLiveActivityAttributes.self) { context in
            LockScreenCycleView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Forge Cycle", systemImage: CycleSurfacePolicy.phaseIcon(state.phase))
                        .font(ForgeFont.sans(13, weight: .semibold))
                        .foregroundStyle(Color.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let day = state.dayInCycle {
                        Text("Day \(day)")
                            .font(ForgeFont.sans(15, weight: .bold))
                            .foregroundStyle(.white)
                            .privacySensitive()
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: ForgeDS.Spacing.md) {
                        if state.isActiveFertileWindow {
                            Label("Fertile window open", systemImage: "waveform.path.ecg")
                                .font(ForgeFont.sans(12))
                                .foregroundStyle(Color.orange)
                        }
                        if let score = state.fertileScore {
                            Text("Fertile Score: \(score)/100")
                                .font(ForgeFont.sans(12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .privacySensitive()
                }
            } compactLeading: {
                Image(systemName: CycleSurfacePolicy.phaseIcon(state.phase))
                    .foregroundStyle(Color.orange)
            } compactTrailing: {
                Group {
                    if let days = state.daysUntilOvulation {
                        Text("\(days)d")
                            .font(ForgeFont.sans(12, weight: .semibold))
                    } else if state.isActiveFertileWindow {
                        Text("Fertile")
                            .font(ForgeFont.sans(12, weight: .semibold))
                            .foregroundStyle(Color.orange)
                    }
                }
                .privacySensitive()
            } minimal: {
                Image(systemName: CycleSurfacePolicy.phaseIcon(state.phase))
                    .foregroundStyle(Color.orange)
            }
        }
    }
}

private struct LockScreenCycleView: View {
    let state: CycleLiveActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: CycleSurfacePolicy.phaseIcon(state.phase))
                .font(.system(size: ForgeDS.Icon.xl, weight: .semibold))
                .foregroundStyle(Color.orange)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: ForgeDS.Spacing.xxs) {
                Text(CycleSurfacePolicy.phaseLabel(state.phase))
                    .font(ForgeFont.sans(14, weight: .semibold))
                    .foregroundStyle(.white)
                if state.isActiveFertileWindow {
                    Text("Fertile window open")
                        .font(ForgeFont.sans(12))
                        .foregroundStyle(Color.orange.opacity(0.9))
                } else if let days = state.daysUntilOvulation {
                    Text("Ovulation in ~\(days) day\(days == 1 ? "" : "s")")
                        .font(ForgeFont.sans(12))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }

            Spacer()

            if let day = state.dayInCycle {
                VStack(alignment: .trailing, spacing: ForgeDS.Spacing.xxs) {
                    Text("Day \(day)")
                        .font(ForgeFont.sans(22, weight: .bold))
                        .foregroundStyle(.white)
                    if let score = state.fertileScore {
                        Text("\(score)/100")
                            .font(ForgeFont.sans(12, weight: .medium))
                            .foregroundStyle(Color.orange)
                    }
                }
            }
        }
        .padding(14)
        .privacySensitive()
        .accessibilityElement(children: .combine)
    }
}
