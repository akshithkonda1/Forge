import SwiftUI
import WidgetKit
import ForgeCore

struct TodayWidgetView: View {
    var entry: HomeWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var snap: HomeWidgetSnapshot { entry.snapshot }

    var body: some View {
        if family == .systemLarge {
            large
        } else {
            medium
        }
    }

    private var readinessTint: Color {
        snap.hasReadiness ? ReadinessBand(score: snap.readiness).color : ForgePalette.steel
    }

    private var band: ReadinessBand {
        ReadinessBand(score: snap.readiness)
    }

    private var medium: some View {
        HStack(spacing: ForgeDS.Spacing.md) {
            VStack(spacing: ForgeDS.Spacing.xs) {
                readinessDial(size: 74, stroke: 6, fontSize: 24)
                Text(snap.hasReadiness ? band.label : "No score")
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(readinessTint)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.readiness(snap))

            VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
                WidgetChrome.eyebrow("Today", color: readinessTint)

                HStack(spacing: ForgeDS.Spacing.xs) {
                    insetMetric(
                        title: "Sleep",
                        value: HomeWidgetSleepDisplay.hoursText(snap, style: .compact),
                        tint: ForgePalette.aurora
                    )
                    insetMetric(
                        title: "Water",
                        value: "\(Int((snap.hydrationFraction * 100).rounded()))%",
                        tint: ForgePalette.steel
                    )
                }

                if let rec = snap.topRecommendation {
                    Text(rec)
                        .font(ForgeFont.sans(11))
                        .foregroundStyle(ForgePalette.textSecondary)
                        .lineLimit(2)
                } else if let workout = snap.workoutName {
                    Label(workout, systemImage: "dumbbell.fill")
                        .font(ForgeFont.sans(11, weight: .semibold))
                        .foregroundStyle(ForgePalette.ember)
                        .lineLimit(1)
                }
            }
        }
        .padding(ForgeDS.Spacing.lg)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
            HStack {
                WidgetChrome.eyebrow("Today", color: readinessTint)
                Text(entry.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(ForgePalette.textTertiary)
            }

            HStack(spacing: ForgeDS.Spacing.md) {
                readinessDial(size: 86, stroke: 7, fontSize: 30)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(WidgetSpokenSummary.readiness(snap))

                VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
                    Text(snap.hasReadiness ? band.label : "Readiness")
                        .font(ForgeFont.sans(17, weight: .semibold))
                        .foregroundStyle(readinessTint)
                    Text(snap.hasReadiness ? band.supportiveDescriptor : "Open Forge after you wake to see today's signal.")
                        .font(ForgeFont.sans(12))
                        .foregroundStyle(ForgePalette.textSecondary)
                        .lineLimit(3)
                }
            }

            HStack(spacing: ForgeDS.Spacing.sm) {
                pillarTile(
                    icon: "moon.stars.fill",
                    tint: ForgePalette.aurora,
                    title: "Sleep",
                    value: HomeWidgetSleepDisplay.hoursText(snap, style: .compact),
                    detail: HomeWidgetSleepDisplay.hasHoursToShow(snap.sleepHours) ? snap.sleepWindowTitle : nil
                )
                pillarTile(
                    icon: "drop.fill",
                    tint: ForgePalette.steel,
                    title: "Water",
                    value: "\(Int((snap.hydrationFraction * 100).rounded()))%",
                    detail: "\(Int(snap.hydrationMl.rounded())) ml"
                )
                if let phase = snap.cyclePhase {
                    pillarTile(
                        icon: "circle.hexagonpath.fill",
                        tint: ForgePalette.aurora,
                        title: "Cycle",
                        value: phase.capitalized,
                        detail: snap.cycleDay.map { "Day \($0)" }
                    )
                } else if let workout = snap.workoutName {
                    pillarTile(
                        icon: "dumbbell.fill",
                        tint: ForgePalette.ember,
                        title: "Session",
                        value: workout,
                        detail: nil
                    )
                }
            }

            if let rec = snap.topRecommendation {
                HStack(alignment: .top, spacing: ForgeDS.Spacing.sm) {
                    ForgeNestBadgeView(size: 16)
                        .padding(.top, 2)
                    Text(rec)
                        .font(ForgeFont.sans(12))
                        .foregroundStyle(ForgePalette.textPrimary)
                        .lineLimit(3)
                }
                .padding(ForgeDS.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                        .fill(ForgePalette.surfaceElevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                                .stroke(ForgePalette.ember.opacity(0.28), lineWidth: 0.75)
                        )
                )
            }

            Spacer(minLength: 0)
        }
        .padding(ForgeDS.Spacing.lg)
    }

    private func readinessDial(size: CGFloat, stroke: CGFloat, fontSize: CGFloat) -> some View {
        let fraction = snap.hasReadiness ? CGFloat(min(100, max(0, snap.readiness))) / 100 : 0
        return ZStack {
            Circle()
                .stroke(readinessTint.opacity(0.18), lineWidth: stroke)
            if snap.hasReadiness {
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(readinessTint, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text(snap.hasReadiness ? "\(snap.readiness)" : "—")
                .font(ForgeFont.sans(fontSize, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(ForgePalette.textPrimary)
                .contentTransition(.numericText())
        }
        .frame(width: size, height: size)
    }

    private func insetMetric(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(ForgeFont.sans(9, weight: .bold))
                .foregroundStyle(ForgePalette.textTertiary)
            Text(value)
                .font(ForgeFont.sans(15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, ForgeDS.Spacing.sm)
        .padding(.vertical, ForgeDS.Spacing.xs + 2)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.sm, style: .continuous)
                .fill(ForgePalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.sm, style: .continuous)
                        .stroke(tint.opacity(0.24), lineWidth: 0.5)
                )
        )
        .accessibilityElement(children: .combine)
    }

    private func pillarTile(icon: String, tint: Color, title: String, value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title.uppercased())
                    .font(ForgeFont.sans(9, weight: .bold))
                    .foregroundStyle(ForgePalette.textTertiary)
            }
            Text(value)
                .font(ForgeFont.sans(13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ForgePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let detail {
                Text(detail)
                    .font(ForgeFont.sans(10))
                    .foregroundStyle(ForgePalette.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ForgeDS.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                .fill(ForgePalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                        .stroke(tint.opacity(0.22), lineWidth: 0.5)
                )
        )
    }
}

struct TodayWidget: Widget {
    let kind = "TodayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HomeWidgetProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetChrome.background(
                        accent: entry.snapshot.hasReadiness
                            ? ReadinessBand(score: entry.snapshot.readiness).color
                            : ForgePalette.ember
                    )
                }
                .widgetURL(ForgeWidgetLink.today)
        }
        .configurationDisplayName("Forge Today")
        .description("Readiness, sleep, water and today's note — one glance.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
