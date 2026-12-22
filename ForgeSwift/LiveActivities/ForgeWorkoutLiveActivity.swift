import WidgetKit
import SwiftUI
import ForgeCore

// MARK: - ForgeWorkoutLiveActivity (ForgeWidgetExtension target only)
//
// Lock-screen banner + Dynamic Island for a workout running on the
// watch. Forge palette on black, zone color as the live accent, calm
// copy. Tapping opens the iOS app (full review lives in WorkoutView).

struct ForgeWorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ForgeWorkoutActivityAttributes.self) { context in
            LockScreenWorkoutView(state: context.state.live)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let live = context.state.live
            let accent = zoneColor(live)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: ForgeDS.Spacing.xs) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.22))
                                .frame(width: 24, height: 24)
                            Image(systemName: live.workoutType.symbolName)
                                .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        Text(live.workoutType.displayName)
                            .font(ForgeFont.sans(13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: ForgeDS.Spacing.xs) {
                        if let zone = live.zoneNumber {
                            Text("Z\(zone)")
                                .font(ForgeFont.sans(11, weight: .bold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accent.opacity(0.2)))
                        }
                        Text(live.elapsedLabel)
                            .font(ForgeFont.sans(15, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
                        HStack(spacing: ForgeDS.Spacing.sm) {
                            if let bpm = live.heartRate {
                                Label("\(Int(bpm))", systemImage: "heart.fill")
                                    .font(ForgeFont.sans(12, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(accent)
                                    .contentTransition(.numericText())
                            }
                            if let exercise = live.currentExerciseName {
                                Text(exercise)
                                    .font(ForgeFont.sans(12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            HStack(spacing: 4) {
                                ForgeNestBadgeView(size: 12)
                                Text("Watch")
                                    .font(ForgeFont.sans(10, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        WorkoutZoneStrip(activeZone: live.zoneNumber)

                        if let setIdx = live.currentSetIndex, let totalSets = live.totalSetsInExercise, totalSets > 0 {
                            Gauge(value: Double(min(setIdx + 1, totalSets)), in: 0...Double(totalSets)) {
                                EmptyView()
                            }
                            .gaugeStyle(.linearCapacity)
                            .tint(accent)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: live.workoutType.symbolName)
                    .foregroundStyle(accent)
            } compactTrailing: {
                Text(live.elapsedLabel)
                    .font(ForgeFont.sans(12, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            } minimal: {
                Image(systemName: live.workoutType.symbolName)
                    .foregroundStyle(accent)
            }
        }
    }

    private func zoneColor(_ live: WorkoutLiveState) -> Color {
        guard let zone = live.zoneNumber else { return live.workoutType.accentColor }
        return ForgeHRZones.zone(number: zone).color
    }
}

private struct WorkoutZoneStrip: View {
    let activeZone: Int?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { number in
                let zone = ForgeHRZones.zone(number: number)
                let isActive = activeZone == number
                Capsule()
                    .fill(zone.color.opacity(isActive ? 1.0 : 0.25))
                    .frame(height: isActive ? 5 : 3.5)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LockScreenWorkoutView: View {
    let state: WorkoutLiveState

    private var accent: Color {
        guard let zone = state.zoneNumber else { return state.workoutType.accentColor }
        return ForgeHRZones.zone(number: zone).color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            HStack(spacing: ForgeDS.Spacing.md) {
                ZStack {
                    Circle()
                        .stroke(accent.opacity(0.28), lineWidth: 3)
                    Circle()
                        .fill(accent.opacity(0.16))
                    Image(systemName: state.workoutType.symbolName)
                        .font(.system(size: ForgeDS.Icon.md, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        ForgeNestBadgeView(size: 13)
                        Text(title)
                            .font(ForgeFont.sans(14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    Text(subtitle)
                        .font(ForgeFont.sans(12))
                        .foregroundStyle(.white.opacity(0.74))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(state.elapsedLabel)
                        .font(ForgeFont.sans(22, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    if let bpm = state.heartRate {
                        Label("\(Int(bpm))", systemImage: "heart.fill")
                            .font(ForgeFont.sans(12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                            .contentTransition(.numericText())
                    }
                }
            }

            WorkoutZoneStrip(activeZone: state.zoneNumber)

            if let setIdx = state.currentSetIndex, let totalSets = state.totalSetsInExercise, totalSets > 0 {
                Gauge(value: Double(min(setIdx + 1, totalSets)), in: 0...Double(totalSets)) {
                    EmptyView()
                }
                .gaugeStyle(.linearCapacity)
                .tint(accent)
            }
        }
        .padding(14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var title: String {
        switch state.phase {
        case .paused:  return "\(state.workoutType.displayName) · Paused"
        case .resting: return "\(state.workoutType.displayName) · Resting"
        default:       return "\(state.workoutType.displayName) on Watch"
        }
    }

    private var subtitle: String {
        if let exercise = state.currentExerciseName,
           let setIndex = state.currentSetIndex,
           let totalSets = state.totalSetsInExercise {
            return "\(exercise) · set \(setIndex + 1)/\(totalSets)"
        }
        if let zone = state.zoneNumber {
            return "Zone \(zone) · steady as you like"
        }
        return "Live from your wrist"
    }

    private var accessibilityText: String {
        var parts = ["\(state.workoutType.displayName) workout, \(state.elapsedLabel) elapsed"]
        if let bpm = state.heartRate { parts.append("heart rate \(Int(bpm))") }
        if state.phase == .paused { parts.append("paused") }
        return parts.joined(separator: ", ")
    }
}
