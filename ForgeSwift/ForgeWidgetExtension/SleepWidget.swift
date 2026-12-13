import SwiftUI
import WidgetKit
import ForgeCore

struct SleepWidgetView: View {
    var entry: HomeWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var snap: HomeWidgetSnapshot { entry.snapshot }

    var body: some View {
        switch family {
        case .accessoryCircular:
            VStack(spacing: 1) {
                Image(systemName: "moon.stars.fill")
                    .font(.caption)
                Text(circularText)
                    .font(ForgeFont.sans(.caption2, weight: .bold))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.sleep(snap))
        case .accessoryRectangular, .accessoryInline:
            HStack(spacing: 6) {
                Image(systemName: "moon.stars.fill")
                Text(lockScreenLine)
                    .font(.caption.weight(.semibold))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.sleep(snap))
        default:
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
                WidgetChrome.eyebrow("Sleep", color: ForgePalette.aurora)
                if HomeWidgetSleepDisplay.hasHoursToShow(snap.sleepHours) {
                    HStack(alignment: .firstTextBaseline, spacing: ForgeDS.Spacing.xs) {
                        Text(HomeWidgetSleepDisplay.hoursText(snap, style: .number))
                            .font(ForgeType.Compact.metric)
                            .foregroundStyle(ForgePalette.textPrimary)
                        Text("hours")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ForgePalette.textSecondary)
                    }
                } else {
                    WidgetChrome.empty(HomeWidgetSleepDisplay.emptyCopy)
                }
                if let score = snap.sleepScore {
                    Text("Score \(score) · \(HomeWidgetSleepDisplay.estimateLabel)")
                        .font(ForgeType.Compact.caption)
                        .foregroundStyle(ForgePalette.aurora)
                }
                if let debtNeed = HomeWidgetSleepDisplay.debtNeedLine(snap), family != .systemSmall {
                    Text(debtNeed)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ForgePalette.textSecondary)
                        .lineLimit(1)
                } else if let stretch = HomeWidgetSleepDisplay.shortStretchText(snap.shortStretchHours) {
                    Text(stretch)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ForgePalette.textSecondary)
                        .lineLimit(1)
                }
                if let action = HomeWidgetSleepDisplay.tonightActionLine(snap), family != .systemSmall {
                    Text(action)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ForgePalette.aurora)
                        .lineLimit(2)
                }
                if let energy = HomeWidgetSleepDisplay.energyGlanceLine(snap), family != .systemSmall {
                    Text(energy)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ForgePalette.textSecondary)
                } else if HomeWidgetSleepDisplay.hasHoursToShow(snap.sleepHours),
                          let window = snap.sleepWindowTitle, family != .systemSmall {
                    Text(window)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ForgePalette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(ForgeDS.Spacing.lg)
        }
    }

    private var circularText: String {
        if let stretch = snap.shortStretchHours, stretch > 0.05 {
            return String(format: "%.1fh", stretch)
        }
        return HomeWidgetSleepDisplay.hoursText(snap, style: .circular)
    }

    private var lockScreenLine: String {
        if let action = HomeWidgetSleepDisplay.tonightActionLine(snap) {
            return action
        }
        if let debtNeed = HomeWidgetSleepDisplay.debtNeedLine(snap) {
            return debtNeed
        }
        if let energy = HomeWidgetSleepDisplay.energyGlanceLine(snap) {
            return energy
        }
        return HomeWidgetSleepDisplay.hoursText(snap, style: .lastNight)
    }
}

struct SleepWidget: Widget {
    let kind = "SleepWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HomeWidgetProvider()) { entry in
            SleepWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetChrome.background(accent: ForgePalette.aurora)
                }
                .widgetURL(ForgeWidgetLink.sleep)
        }
        .configurationDisplayName("Sleep")
        .description("Last night, short stretch, need, and the energy window you are in.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
        .contentMarginsDisabled()
    }
}
