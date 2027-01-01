import SwiftUI
import ForgeCore

/// Display rules for the Night flagship. Duration-only nights stay duration-only:
/// no invented stages, efficiency, or hypnogram. Missing clocks and scores read as "—".
enum SleepNightReading {
    static let missing = "—"

    static func durationLabel(_ night: SleepData?) -> String {
        guard let night, night.totalHours > 0, night.totalHours.isFinite else { return missing }
        return EnergySchedule.durationLabel(night.totalHours)
    }

    static func clock(_ date: Date?) -> String {
        guard let date else { return missing }
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func efficiencyLabel(_ night: SleepData) -> String {
        night.hasStages ? "\(night.efficiencyPercent)%" : missing
    }

    static func scoreLabel(night: SleepData, scoredNights: Int) -> String {
        guard scoredNights >= SleepCalibrationState.readyNights else { return missing }
        return "\(night.score)"
    }

    static func stageMinutesLabel(_ minutes: Int, hasStages: Bool) -> String {
        hasStages ? "\(max(0, minutes))m" : missing
    }

    /// True hypnogram only when HealthKit (or a seeded night) kept the bouts
    /// and the night has onset and wake to place them.
    static func showsTimeline(_ night: SleepData) -> Bool {
        night.hasStages && !night.segments.isEmpty && night.onset != nil && night.wake != nil
    }

    /// Share of time, never a fake bout order. Used when stages exist as totals only.
    static func showsShareRibbon(_ night: SleepData) -> Bool {
        night.hasStages && night.segments.isEmpty
    }

    static func sentence(night: SleepData?, scoredNights: Int, needHours: Double) -> String {
        guard let night, night.totalHours > 0 else {
            return "No night on file since yesterday. Last night lands here once it syncs."
        }
        if !night.hasStages {
            return "Last night is on file as time asleep. Stages were not recorded, so the chart stays blank."
        }
        if scoredNights < SleepCalibrationState.readyNights {
            return "Last night is on file. A score waits until \(SleepCalibrationState.readyNights) nights land."
        }
        if needHours > 0, night.totalHours + 0.4 < needHours {
            return "A shorter night than your usual need. Keep today easy and give tonight a real chance."
        }
        return "You covered last night. The chart is the order the stages arrived, as estimates."
    }

    static func voiceOver(night: SleepData, scoredNights: Int) -> String {
        var parts = [
            "Last night, \(durationLabel(night)) asleep",
            "from \(clock(night.onset)) to \(clock(night.wake))",
        ]
        if showsTimeline(night) {
            parts.append("Stage timeline from sleep onset to wake. Stages are estimates.")
        } else if showsShareRibbon(night) {
            parts.append(SleepStageRibbon.voiceOver(
                deep: night.deepMinutes,
                rem: night.remMinutes,
                light: night.lightMinutes,
                awake: night.awakeMinutes
            ))
        } else {
            parts.append("Sleep stages not recorded.")
        }
        parts.append("Efficiency \(efficiencyLabel(night)). Score \(scoreLabel(night: night, scoredNights: scoredNights)).")
        return parts.joined(separator: ". ")
    }
}

/// Stage colors already used on Sleep. Awake stays miss steel, never red.
enum SleepNightStageColor {
    static let deep = Color.steel
    static let rem = Color.aurora
    static let light = SleepPalette.lightStage
    static let awake = ForgeProgressChrome.miss

    static func color(for stage: SleepStage) -> Color {
        switch stage {
        case .deep: return deep
        case .rem: return rem
        case .core: return light
        case .awake: return awake
        }
    }

    static func lane(for stage: SleepStage) -> Int {
        switch stage {
        case .awake: return 0
        case .rem: return 1
        case .core: return 2
        case .deep: return 3
        }
    }
}

/// Last night as the Night tab's one focal card: duration, onset to wake,
/// and a timeline when the bouts exist.
struct SleepNightFlagship: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService

    private var night: SleepData? { SleepData.lastNight(in: store.health.sleepData) }

    private var scoredNights: Int { store.health.sleepData.count }

    private var needHours: Double {
        hkService.estimatedSleepNeed(from: store.health.sleepData)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Last night")
            if let night {
                nightContent(night)
            } else {
                emptyContent
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private func nightContent(_ night: SleepData) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
                Text(SleepNightReading.durationLabel(night))
                    .font(HomeType.heroScore)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                    .forgeSingleLine()
                    .layoutPriority(1)
                Text("asleep")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
            }

            Text("\(SleepNightReading.clock(night.onset))  →  \(SleepNightReading.clock(night.wake))")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .monospacedDigit()
                .forgeWrapping()

            if SleepNightReading.showsTimeline(night) {
                SleepNightTimeline(night: night)
                Text("Stages are estimates, drawn from onset to wake.")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            } else if SleepNightReading.showsShareRibbon(night) {
                SleepHypnogram(night: night, height: 72)
                Text("Share of the night, not the order it happened.")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            } else {
                Text("Sleep stages not recorded")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            Text(SleepNightReading.sentence(
                night: night,
                scoredNights: scoredNights,
                needHours: needHours
            ))
            .font(HomeType.status)
            .foregroundStyle(Color.textPrimary)
            .forgeWrapping()

            supportingStats(night)
            SleepNightStageStats(night: night)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SleepNightReading.voiceOver(night: night, scoredNights: scoredNights))
    }

    private func supportingStats(_ night: SleepData) -> some View {
        ForgeStatGrid(columns: 4) {
            ForgeStatTile(
                label: "Onset",
                value: SleepNightReading.clock(night.onset),
                energy: .steel,
                icon: "moon.fill"
            )
            ForgeStatTile(
                label: "Wake",
                value: SleepNightReading.clock(night.wake),
                energy: .steel,
                icon: "sunrise.fill"
            )
            ForgeStatTile(
                label: "Efficiency",
                value: SleepNightReading.efficiencyLabel(night),
                energy: .steel,
                icon: "circle.fill"
            )
            ForgeStatTile(
                label: scoredNights >= SleepCalibrationState.readyNights ? "Score" : "Score",
                value: SleepNightReading.scoreLabel(night: night, scoredNights: scoredNights),
                energy: scoredNights >= SleepCalibrationState.readyNights
                    ? HomeReadiness.color(night.score)
                    : .steel,
                icon: "circle.fill"
            )
        }
    }

    private var emptyContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Text(SleepNightReading.missing)
                .font(HomeType.heroScore)
                .foregroundStyle(Color.textPrimary)
            ForgeEmptyNote(
                title: "No night on file",
                message: store.sleepSurface.lastNightEmptyMessage.isEmpty
                    ? "No night recorded since yesterday. Last night will land here once it syncs."
                    : store.sleepSurface.lastNightEmptyMessage,
                systemImage: "moon.zzz.fill",
                tint: .steel
            )
            ForgeStatGrid(columns: 4) {
                ForgeStatTile(label: "Onset", value: SleepNightReading.missing, energy: .steel, icon: "moon.fill")
                ForgeStatTile(label: "Wake", value: SleepNightReading.missing, energy: .steel, icon: "sunrise.fill")
                ForgeStatTile(label: "Efficiency", value: SleepNightReading.missing, energy: .steel, icon: "circle.fill")
                ForgeStatTile(label: "Score", value: SleepNightReading.missing, energy: .steel, icon: "circle.fill")
            }
        }
    }
}

/// Apple Health–style stage lanes from onset to wake. Drawn only from real bouts.
struct SleepNightTimeline: View {
    let night: SleepData
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var height: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 112 : 88
    }

    var body: some View {
        let onset = night.onset ?? night.segments.first?.start
        let wake = night.wake ?? night.segments.last?.end
        GeometryReader { geo in
            let span = max(1, (wake ?? Date()).timeIntervalSince(onset ?? Date()))
            let laneH = max(8, (geo.size.height - FDS.Spacing.sm * 2 - 6) / 4)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                    .fill(Color.wellFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                            .strokeBorder(Color.wellBorder, lineWidth: ForgeUX.hairline)
                    )
                if let onset {
                    ForEach(Array(night.segments.enumerated()), id: \.offset) { _, segment in
                        let startX = CGFloat(max(0, segment.start.timeIntervalSince(onset) / span)) * (geo.size.width - FDS.Spacing.sm * 2)
                        let width = max(2, CGFloat(max(0, segment.end.timeIntervalSince(segment.start) / span)) * (geo.size.width - FDS.Spacing.sm * 2))
                        let lane = SleepNightStageColor.lane(for: segment.stage)
                        RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous)
                            .fill(SleepNightStageColor.color(for: segment.stage))
                            .frame(width: width, height: laneH)
                            .offset(
                                x: FDS.Spacing.sm + startX,
                                y: FDS.Spacing.sm + CGFloat(lane) * (laneH + 2)
                            )
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Stage minutes under the flagship. Duration-only nights show "—" in every cell.
struct SleepNightStageStats: View {
    let night: SleepData?

    var body: some View {
        let hasStages = night?.hasStages == true
        ForgeStatGrid(columns: 4) {
            ForgeStatTile(
                label: "Deep",
                value: SleepNightReading.stageMinutesLabel(night?.deepMinutes ?? 0, hasStages: hasStages),
                energy: SleepNightStageColor.deep,
                icon: "circle.fill"
            )
            ForgeStatTile(
                label: "REM",
                value: SleepNightReading.stageMinutesLabel(night?.remMinutes ?? 0, hasStages: hasStages),
                energy: SleepNightStageColor.rem,
                icon: "circle.fill"
            )
            ForgeStatTile(
                label: "Light",
                value: SleepNightReading.stageMinutesLabel(night?.lightMinutes ?? 0, hasStages: hasStages),
                energy: SleepNightStageColor.light,
                icon: "circle.fill"
            )
            ForgeStatTile(
                label: "Awake",
                value: SleepNightReading.stageMinutesLabel(night?.awakeMinutes ?? 0, hasStages: hasStages),
                energy: SleepNightStageColor.awake,
                icon: "circle.fill"
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(stageVoiceOver)
    }

    private var stageVoiceOver: String {
        guard let night, night.hasStages else {
            return "Deep —, REM —, Light —, Awake —."
        }
        return "Deep \(night.deepMinutes) minutes, REM \(night.remMinutes), Light \(night.lightMinutes), Awake \(night.awakeMinutes)."
    }
}

/// Named chapter lead, same anatomy as Home: eyebrow, then a stronger lead line.
struct SleepChapterHeader: View {
    let eyebrow: String
    let lead: String

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            Text(eyebrow)
                .forgeSectionLabel()
            Text(lead)
                .font(HomeType.chapterLead)
                .foregroundStyle(Color.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, FDS.Spacing.sm)
    }
}
