import SwiftUI
import ForgeCore

// ============================================================
// MARK: - Tomorrow's Readiness Forecast Card
// ============================================================

/// Tomorrow morning, tonight. Home (At Home) and Lifestyle share this plate
/// so the forecast is one world-class surface — not a stub in either place.
///
/// Lifestyle coach only: posture and drivers, never a diagnosis.
struct ReadinessForecastCard: View {
    @EnvironmentObject var store: AppStore
    var compact: Bool = false

    private var picture: PredictiveCoach.Picture {
        store.predictiveCoachPicture()
    }

    var body: some View {
        let forecast = picture.forecast
        let budgets = picture.budgets
        let energy = postureColor(forecast.posture)
        VStack(alignment: .leading, spacing: compact ? 12 : 14) {
            ForgeCardHeader(title: "TOMORROW'S READINESS", tint: ForgeProgressChrome.plate) {
                confidencePill(forecast.confidence)
            }

            HStack(spacing: compact ? FDS.Spacing.md : FDS.Spacing.lg) {
                ForgeProgressRing(
                    progress: forecast.confidence == .low ? 0 : forecast.predictedScore,
                    energy: energy,
                    size: compact ? ForgeProgressChrome.compactRingSize : 108,
                    stroke: compact ? ForgeProgressChrome.compactStroke : 7
                ) {
                    VStack(spacing: 0) {
                        Text(forecast.confidence == .low ? "—" : "\(forecast.predictedScore)")
                            .font(compact ? HomeType.metric : HomeType.heroScore)
                            .foregroundColor(.textPrimary)
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                        Text("TOMORROW")
                            .font(FDS.TypeScale.Dynamic.caption)
                            .foregroundColor(ForgeProgressChrome.plate)
                            .tracking(0.8)
                            .forgeGlanceText()
                    }
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(forecastScoreLabel(forecast))
                VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                    Text(postureTitle(forecast.posture))
                        .font(HomeType.status)
                        .foregroundColor(.textPrimary)
                    Text(forecast.recommendation)
                        .font(HomeType.body)
                        .foregroundColor(.textTertiary)
                        .lineLimit(compact ? 2 : 3)
                    Text(budgets.headline)
                        .font(FDS.TypeScale.Dynamic.caption)
                        .foregroundStyle(energy)
                    if !compact {
                        Text(budgets.coachingLine)
                            .font(HomeType.body)
                            .foregroundColor(.textSecondary)
                            .lineLimit(3)
                    }
                }
            }

            if !forecast.drivers.isEmpty {
                Divider().background(Color.white.opacity(0.08))
                VStack(spacing: FDS.Spacing.md) {
                    ForEach(forecast.drivers.prefix(compact ? 2 : 3)) { driver in
                        driverRow(driver)
                    }
                }
            }

            if let orchestrated = store.health.orchestratedPredictions,
               orchestrated.agreesWithPredictiveCoach(
                predictedScore: forecast.predictedScore,
                posture: forecast.posture.rawValue
               ),
               !compact {
                let neuralOn = orchestrated.neuralGate?.active == true
                VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                    HStack {
                        Text(orchestratedShadowLabel(orchestrated, neuralOn: neuralOn))
                            .font(HomeType.micro)
                            .foregroundColor(neuralOn && orchestrated.shadowComparison?.promoted != false ? .vitality : .steel)
                            .tracking(0.8)
                        Spacer()
                        Text("\(orchestrated.modelsActive.count) models · \(Int((orchestrated.overallConfidence * 100).rounded()))%")
                            .font(HomeType.micro)
                            .monospacedDigit()
                            .foregroundColor(.textTertiary)
                    }
                    Text(orchestrated.homePriorityAction)
                        .font(HomeType.body)
                        .foregroundColor(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .forgeWell()
            }

            Button {
                store.openChat(with: HomeInsightFlow.tomorrowPrompt(picture: picture), voice: false)
            } label: {
                HStack(spacing: FDS.Spacing.sm) {
                    ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.24)
                        .accessibilityHidden(true)
                    Text("Ask ARIA about tomorrow")
                        .font(FDS.TypeScale.Dynamic.caption)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                }
                .foregroundStyle(ForgeProgressChrome.plate)
                .padding(.vertical, FDS.Spacing.md)
                .padding(.horizontal, FDS.Spacing.lg)
                .background(ForgeProgressChrome.plate.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md))
            }
            .buttonStyle(.plain)
        }
        .forgeContentCard(padding: compact ? ForgeLayout.compactCardPadding : ForgeLayout.cardPadding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(forecastScoreLabel(forecast)) \(forecast.recommendation) \(budgets.headline). \(budgets.coachingLine)")
    }

    private func orchestratedShadowLabel(
        _ orchestrated: PredictiveOrchestrationResponse,
        neuralOn: Bool
    ) -> String {
        if orchestrated.shadowComparison?.promoted == false {
            return "ARIA · BASELINE"
        }
        return neuralOn ? "ARIA · NEURAL + LOGIC" : "ARIA · LOGIC ENGINE"
    }

    private func forecastScoreLabel(_ forecast: ReadinessForecastEngine.Forecast) -> String {
        if forecast.confidence == .low {
            return "Tomorrow's readiness is still an early signal, not a firm score."
        }
        return "Tomorrow's readiness forecast: \(forecast.predictedScore) out of 100."
    }

    private func confidencePill(_ confidence: ReadinessForecastEngine.Confidence) -> some View {
        let (label, color): (String, Color) = switch confidence {
        case .high: ("High confidence", Color.success)
        case .medium: ("Medium confidence", Color.warning)
        case .low: ("Early signal", Color.textTertiary)
        }
        return Text(label.uppercased())
            .font(FDS.TypeScale.Dynamic.caption)
            .foregroundStyle(color)
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.xs)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }

    private func postureTitle(_ posture: ReadinessForecastEngine.Posture) -> String {
        switch posture {
        case .push: return "Green light"
        case .steady: return "Steady as planned"
        case .protect: return "Keep tomorrow light"
        case .rest: return "A lighter win tomorrow"
        }
    }

    private func postureColor(_ posture: ReadinessForecastEngine.Posture) -> Color {
        switch posture {
        case .push: return .success
        case .steady: return ForgeProgressChrome.plate
        case .protect: return Color(hex: HomeReadinessTokens.Band.good.hex)
        case .rest: return ForgeProgressChrome.miss
        }
    }

    private func driverRow(_ driver: ReadinessForecastEngine.Driver) -> some View {
        HStack(spacing: FDS.Spacing.md) {
            ZStack {
                Circle()
                    .fill((driver.impact < 0 ? ForgeProgressChrome.miss : Color.success).opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: driver.icon)
                    .font(.system(size: FDS.Icon.sm, weight: .semibold))
                    .foregroundStyle(driver.impact < 0 ? ForgeProgressChrome.miss : Color.success)
            }
            VStack(alignment: .leading, spacing: FDS.Spacing.xxs) {
                Text(driver.title)
                    .font(FDS.TypeScale.Dynamic.caption)
                    .foregroundColor(.textPrimary)
                Text(driver.detail)
                    .font(FDS.TypeScale.Dynamic.caption)
                    .foregroundColor(.textTertiary)
            }
            Spacer()
            Text(driver.impact > 0 ? "+\(driver.impact)" : "\(driver.impact)")
                .font(FDS.TypeScale.Dynamic.caption)
                .foregroundStyle(driver.impact < 0 ? ForgeProgressChrome.miss : Color.success)
                .monospacedDigit()
        }
    }
}
