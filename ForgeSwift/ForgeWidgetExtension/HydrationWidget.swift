import SwiftUI
import WidgetKit
import AppIntents
import ForgeCore

struct HydrationWidgetView: View {
    var entry: HomeWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var snap: HomeWidgetSnapshot { entry.snapshot }
    private var tint: Color { ForgePalette.steel }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: snap.hydrationFraction) {
                Image(systemName: "drop.fill")
            } currentValueLabel: {
                Text("\(Int((snap.hydrationFraction * 100).rounded()))")
                    .font(ForgeFont.sans(.caption2, weight: .bold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.hydration(snap))
        case .accessoryRectangular, .accessoryInline:
            HStack(spacing: 6) {
                Image(systemName: "drop.fill")
                Text("\(Int(snap.hydrationMl.rounded())) ml")
                    .font(.caption.weight(.semibold))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetSpokenSummary.hydration(snap))
        case .systemMedium:
            medium
        default:
            small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
            HStack {
                WidgetChrome.eyebrow("Hydration", color: tint)
                ZStack {
                    Circle()
                        .stroke(tint.opacity(0.22), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: snap.hydrationFraction)
                        .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "drop.fill")
                        .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 24, height: 24)
            }

            Text(format(snap.hydrationMl))
                .font(ForgeFont.sans(26, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(ForgePalette.textPrimary)
                .contentTransition(.numericText())
            Text("of \(format(snap.hydrationTargetMl))")
                .font(ForgeFont.sans(.caption2))
                .foregroundStyle(ForgePalette.textSecondary)

            Spacer(minLength: 0)

            Button(intent: LogWaterGlassIntent()) {
                Label("Log glass", systemImage: "plus")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)
        }
        .padding(ForgeDS.Spacing.lg)
    }

    private var medium: some View {
        HStack(spacing: ForgeDS.Spacing.lg) {
            VStack(alignment: .leading, spacing: 6) {
                WidgetChrome.eyebrow("Hydration", color: tint)
                Text(format(snap.hydrationMl))
                    .font(ForgeFont.sans(32, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(ForgePalette.textPrimary)
                    .contentTransition(.numericText())
                Text("of \(format(snap.hydrationTargetMl)) · \(Int((snap.hydrationFraction * 100).rounded()))%")
                    .font(ForgeFont.sans(.caption))
                    .monospacedDigit()
                    .foregroundStyle(ForgePalette.textSecondary)
                Gauge(value: snap.hydrationFraction) { EmptyView() }
                    .gaugeStyle(.linearCapacity)
                    .tint(tint)
                Spacer(minLength: 0)
            }

            ZStack {
                Circle()
                    .stroke(tint.opacity(0.2), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: snap.hydrationFraction)
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))

                Button(intent: LogWaterGlassIntent()) {
                    VStack(spacing: 2) {
                        Image(systemName: "plus")
                            .font(.headline.weight(.bold))
                        Text("Glass")
                            .font(.caption2.weight(.semibold))
                    }
                    .frame(width: 60, height: 60)
                    .background(Circle().fill(tint.opacity(0.2)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(tint)
                .accessibilityLabel("Log a glass")
            }
            .frame(width: 78, height: 78)
        }
        .padding(ForgeDS.Spacing.lg)
    }

    private func format(_ ml: Double) -> String {
        ml >= 1_000 ? String(format: "%.2f L", ml / 1_000) : "\(Int(ml.rounded())) ml"
    }
}

struct HydrationWidget: Widget {
    let kind = "HydrationWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HomeWidgetProvider()) { entry in
            HydrationWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetChrome.background(accent: ForgePalette.steel)
                }
                .widgetURL(ForgeWidgetLink.hydration)
        }
        .configurationDisplayName("Hydration")
        .description("Today's water against your need. Log a glass — Forge opens so Apple Health stays in sync.")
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
