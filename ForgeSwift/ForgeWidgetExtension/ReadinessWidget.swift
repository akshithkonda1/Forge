import SwiftUI
import WidgetKit
import ForgeCore

struct ReadinessWidgetView: View {
    var entry: HomeWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var score: Int { entry.snapshot.readiness }
    private var band: ReadinessBand { ReadinessBand(score: score) }
    private var hasScore: Bool { entry.snapshot.hasReadiness }
    private var scoreText: String { hasScore ? "\(score)" : "—" }
    /// Not measured is steel, not the Low red.
    private var tint: Color { hasScore ? band.color : ForgePalette.steel }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(score), in: 0...100) {
                Image(systemName: "bolt.heart.fill")
            } currentValueLabel: {
                Text(scoreText)
                    .font(ForgeFont.sans(.caption, weight: .bold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.readiness(entry.snapshot))
        case .accessoryRectangular, .accessoryInline:
            HStack(spacing: 6) {
                Image(systemName: "bolt.heart.fill")
                Text(hasScore ? "\(score) · \(band.label)" : "Readiness —")
                    .font(.caption.weight(.semibold))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.readiness(entry.snapshot))
        default:
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
                WidgetChrome.eyebrow("Readiness", color: tint)
                HStack(alignment: .firstTextBaseline, spacing: ForgeDS.Spacing.xs) {
                    Text(scoreText)
                        .font(ForgeFont.sans(42, weight: .bold))
                        .foregroundStyle(ForgePalette.textPrimary)
                        .contentTransition(.numericText())
                    if hasScore {
                        Text(band.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(band.color)
                    }
                }
                Text(hasScore ? band.supportiveDescriptor : "Open Forge after you wake to see today's score.")
                    .font(ForgeFont.sans(.caption2))
                    .foregroundStyle(ForgePalette.textSecondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(ForgeDS.Spacing.lg)
        }
    }
}

struct ReadinessWidget: Widget {
    let kind = "ReadinessWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HomeWidgetProvider()) { entry in
            ReadinessWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetChrome.background(accent: entry.snapshot.hasReadiness
                        ? ReadinessBand(score: entry.snapshot.readiness).color
                        : ForgePalette.steel)
                }
                .widgetURL(ForgeWidgetLink.readiness)
        }
        .configurationDisplayName("Readiness")
        .description("Today's readiness score on your Home Screen or Lock Screen.")
        .supportedFamilies([
            .systemSmall,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
        .contentMarginsDisabled()
    }
}
