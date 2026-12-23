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
                    .monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.readiness(entry.snapshot))
        case .accessoryRectangular, .accessoryInline:
            HStack(spacing: 6) {
                Image(systemName: "bolt.heart.fill")
                Text(hasScore ? "\(score) · \(band.label)" : "Readiness —")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.readiness(entry.snapshot))
        default:
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
                WidgetChrome.eyebrow("Readiness", color: tint)

                Spacer(minLength: 0)

                HStack(spacing: ForgeDS.Spacing.sm) {
                    ZStack {
                        Circle()
                            .stroke(tint.opacity(0.2), lineWidth: 6)
                        if hasScore {
                            Circle()
                                .trim(from: 0, to: CGFloat(min(100, max(0, score))) / 100)
                                .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        Text(scoreText)
                            .font(ForgeFont.sans(22, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(ForgePalette.textPrimary)
                            .contentTransition(.numericText())
                    }
                    .frame(width: 62, height: 62)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(hasScore ? band.label : "Pending")
                            .font(ForgeFont.sans(14, weight: .semibold))
                            .foregroundStyle(tint)
                        Text(hasScore ? band.supportiveDescriptor : "Open Forge to score today.")
                            .font(ForgeFont.sans(10.5))
                            .foregroundStyle(ForgePalette.textSecondary)
                            .lineLimit(3)
                    }
                }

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
