import WidgetKit
import SwiftUI
import ForgeCore

// MARK: - SleepQualityComplication
//
// Last night, honestly and kindly: quality ring + duration. Deep-links to
// Home's sleep glance (SleepSummaryView takes over in Phase 4).

struct SleepQualityComplication: Widget {
    let kind = "SleepQualityComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotProvider()) { entry in
            SleepQualityComplicationView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(URL(string: "forgewatch://sleep"))
        }
        .configurationDisplayName("Sleep Quality")
        .description("Last night's rest and what it gives you today.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

private struct SleepQualityComplicationView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var quality: Int? {
        entry.snapshot?.sleepQualityScore.flatMap { (0...100).contains($0) ? $0 : nil }
    }
    private var durationText: String? {
        guard let raw = entry.snapshot?.sleepMinutes,
              raw.isFinite,
              raw >= 0,
              raw <= 24 * 60
        else { return nil }
        let minutes = raw >= Double(Int.max) ? Int.max : Int(raw.rounded())
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            circular
        case .accessoryCorner:
            corner
        case .accessoryRectangular:
            rectangular
        default:
            inline
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let quality {
                Gauge(value: Double(quality), in: 0...100) {
                    Image(systemName: "bed.double.fill")
                } currentValueLabel: {
                    Text("\(quality)")
                        .font(ForgeFont.sans(17, weight: .bold))
                }
                .gaugeStyle(.accessoryCircular)
                .tint(ForgePalette.indigo)
                .widgetAccentable()
            } else {
                Image(systemName: "bed.double.fill")
                    .font(.system(size: ForgeDS.Icon.md))
            }
        }
        .accessibilityLabel(accessibilityText)
    }

    private var corner: some View {
        Image(systemName: "bed.double.fill")
            .font(.system(size: ForgeDS.Icon.lg, weight: .semibold))
            .foregroundStyle(ForgePalette.indigo)
            .widgetAccentable()
            .widgetLabel {
                Text(cornerLabel)
            }
            .accessibilityLabel(accessibilityText)
    }

    private var cornerLabel: String {
        switch (durationText, quality) {
        case let (duration?, quality?): return "\(duration) · \(quality)"
        case let (duration?, nil):      return duration
        default:                        return HomeWidgetSleepDisplay.emptyCopy
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.xxs) {
            HStack(spacing: ForgeDS.Spacing.xs) {
                Image(systemName: "bed.double.fill")
                    .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(ForgePalette.indigo)
                    .widgetAccentable()
                Text(durationText.map { "Slept \($0)" } ?? "Sleep")
                    .font(ForgeFont.sans(13, weight: .semibold))
                if let quality {
                    Text("· \(quality)")
                        .font(ForgeFont.sans(13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            Text(subtitle)
                .font(ForgeFont.sans(11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(accessibilityText)
    }

    private var subtitle: String {
        if let snap = entry.snapshot {
            let glance = HomeWidgetSnapshot(
                sleepWindowTitle: snap.sleepWindowTitle,
                sleepNeedHours: snap.sleepNeedHours,
                shortStretchHours: snap.shortStretchHours
            )
            if let debtNeed = HomeWidgetSleepDisplay.debtNeedLine(glance) {
                if let energy = HomeWidgetSleepDisplay.energyGlanceLine(glance) {
                    return "\(debtNeed) · \(energy)"
                }
                return debtNeed
            }
            if let energy = HomeWidgetSleepDisplay.energyGlanceLine(glance) {
                return energy
            }
        }
        // Evening: pivot to tonight's plan once a wind-down is predicted.
        if let windDown = entry.snapshot?.tonightWindDown, windDown > entry.date {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            return "Tonight: wind down ~\(formatter.string(from: windDown))"
        }
        guard let quality else { return HomeWidgetSleepDisplay.emptyCopy }
        switch quality {
        case 80...: return "Solid recharge — it's fueling today's readiness."
        case 60..<80: return "A decent night. Today can still be a good one."
        default: return "A short night, not a lost day — pace kindly."
        }
    }

    private var inline: some View {
        Text(cornerLabel == HomeWidgetSleepDisplay.emptyCopy ? HomeWidgetSleepDisplay.emptyCopy : "Sleep \(cornerLabel)")
            .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let durationText, let quality else {
            return HomeWidgetSleepDisplay.emptyCopy
        }
        return "Slept \(durationText), quality \(quality) out of 100. \(subtitle)"
    }
}
