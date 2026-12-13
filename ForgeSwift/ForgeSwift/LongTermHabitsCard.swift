import SwiftUI
import ForgeCore

/// Lifetime → Long-term habits: six months of sleep, training and protein,
/// one row each with a month-by-month strip and one sentence. A month with no
/// data shows an empty slot, not a zero bar.
struct LongTermHabitsCard: View {
    let trends: [LongTermTrend]?

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Long-term habits", meta: "Last 6 months")
            if let trends {
                VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    ForEach(trends) { trend in
                        LongTermTrendRow(trend: trend)
                    }
                }
            } else {
                HStack(spacing: ForgeLayout.rowGap) {
                    ProgressView().controlSize(.small)
                    Text("Reading six months of Apple Health…")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard()
    }
}

private struct LongTermTrendRow: View {
    let trend: LongTermTrend

    @ScaledMetric(relativeTo: .caption) private var stripHeight: CGFloat = 36

    private var tint: Color {
        switch trend.direction {
        case .up: return .vitality
        case .down: return ForgeProgressChrome.miss
        case .steady, .unknown: return .steel
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: trend.metric.icon, tint: tint)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Text(trend.metric.title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                    Text(trend.sentence)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .layoutPriority(1)
            }
            monthStrip
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(trend.metric.title). \(trend.sentence)")
    }

    /// Six bars, oldest to newest; this month is the solid one.
    private var monthStrip: some View {
        let peak = trend.months.compactMap(\.value).max() ?? 0
        return HStack(alignment: .bottom, spacing: FDS.Spacing.sm) {
            ForEach(Array(trend.months.enumerated()), id: \.offset) { index, month in
                let isThisMonth = index == trend.months.count - 1
                VStack(spacing: FDS.Spacing.xs) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                        if let value = month.value, peak > 0 {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(tint.opacity(isThisMonth ? 1 : 0.45))
                                .frame(height: max(stripHeight * value / peak, 3))
                        }
                    }
                    .frame(height: stripHeight)
                    Text(month.start.formatted(.dateTime.month(.narrow)))
                        .font(HomeType.micro)
                        .foregroundStyle(isThisMonth ? Color.textSecondary : Color.textTertiary)
                        .forgeSingleLine()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
