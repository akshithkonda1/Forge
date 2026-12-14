import SwiftUI
import PhotosUI
import UIKit
import ForgeCore

/// An ARIA sentence inside a card: a small ARIA mark plus the note in body
/// type, in Home's inner well. Sentences wrap, they never truncate.
private struct SleepAriaNote: View {
    let text: String
    var tint: Color = .textTertiary

    var body: some View {
        HStack(alignment: .top, spacing: FDS.Spacing.sm) {
            Image(systemName: "text.bubble")
                .font(.system(size: FDS.Icon.xs, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            Spacer(minLength: 0)
        }
        .forgeWell()
        .accessibilityElement(children: .combine)
    }
}

struct SleepMorningSummaryCard: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService

    private var summary: SleepMorningSummary {
        let last = SleepData.lastNight(in: store.health.sleepData)
        let durations = Array(store.health.sleepData.map(\.totalHours).reversed())
        let estimated = CircadianRhythm.sleepNeedHours(fromAsleepHours: durations)
        let stretch = CircadianRhythm.sleepDebtHours(asleepHours: durations, need: estimated)
        let need = SleepNeedParts.make(
            estimatedBaseline: estimated,
            overrideBaseline: SleepNeedBaselineStore.load() ?? hkService.userProfile.sleepNeedBaselineHours,
            debtHours: stretch
        )
        let coach = SleepBedtimeCoach.make(
            from: store.health.sleepData,
            lowEnergyDay: store.health.readiness.overall < 60
        )
        return SleepMorningSummary.make(
            lastNightHours: last?.totalHours,
            lastNightAwakeMinutes: Double(last?.awakeMinutes ?? 0),
            scoredNightCount: store.health.sleepData.count,
            bedtimeLabel: last == nil ? nil : coach.bedtimeLabel,
            need: need
        )
    }

    var body: some View {
        let card = summary
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("This morning", meta: card.calibration.caption, metaColor: .steel)
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .firstTextBaseline) {
                Text(card.hoursLabel)
                    .font(HomeType.metric)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                    .forgeSingleLine()
                    .layoutPriority(1)
                Text("asleep")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                Spacer(minLength: 0)
                if let score = card.visibleScore {
                    VStack(alignment: .trailing, spacing: ForgeLayout.labelValueGap) {
                        Text("\(score)")
                            .font(HomeType.metric)
                            .foregroundStyle(Color.steel)
                            .monospacedDigit()
                            .forgeSingleLine()
                        Text("score")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Sleep score \(score) of 100. Fifty percent time asleep versus need, thirty percent bedtime consistency, twenty percent interruptions.")
                }
            }
            Text(card.contextLine)
                .font(HomeType.body)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
            Text(card.nextStep)
                .font(HomeType.status)
                .foregroundStyle(Color.ember)
                .forgeWrapping()
            if card.calibration.isReady, let parts = card.published?.parts {
                ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                    ForEach(parts, id: \.name) { part in
                        VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                            Text("\(part.weight)%")
                                .font(HomeType.micro)
                                .foregroundStyle(Color.textTertiary)
                            Text("\(part.value)")
                                .font(HomeType.body)
                                .foregroundStyle(Color.textPrimary)
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("\(part.name), weight \(part.weight) percent, \(part.value)")
                    }
                }
            }
            Text(card.need.whyLines.joined(separator: " · "))
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
        .forgeContentCard(tint: .ember)
        .accessibilityElement(children: .combine)
    }
}

struct SleepFeelingCheckIn: View {
    @EnvironmentObject var store: AppStore
    @State private var picked: SleepFeeling?

    private var dateKey: String? { SleepData.lastNight(in: store.health.sleepData)?.date }

    private var stretchHours: Double {
        let asleep = Array(store.health.sleepData.map(\.totalHours).reversed())
        guard !asleep.isEmpty else { return 0 }
        let need = CircadianRhythm.sleepNeedHours(fromAsleepHours: asleep)
        let byDate = SleepDebtMeter.uniquedNightsByDate(store.health.sleepData.map { ($0.date, $0.totalHours) })
        return SleepDebtMeter.make(
            nightsByDate: byDate,
            needHours: need,
            asleepHoursOldestFirst: asleep
        ).stretchHours
    }

    private func decision(for feeling: SleepFeeling) -> SleepTonightDecision {
        SleepTonightDecision.current(
            feeling: feeling,
            shortStretchHours: stretchHours,
            lowEnergyDay: store.health.readiness.overall < 60
        )
    }

    var body: some View {
        if let dateKey {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader("How did you feel?")
                ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                    ForEach(SleepFeeling.allCases, id: \.self) { feeling in
                        Button {
                            ForgeHaptics.play(.selection)
                            SleepFeelingStore.save(feeling, on: dateKey)
                            picked = feeling
                            store.publishHomeWidgets()
                        } label: {
                            Text(feeling.label)
                                .font(HomeType.body)
                                .foregroundStyle(picked == feeling ? Color.white : Color.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ForgeUX.minTap)
                                .background((picked == feeling ? Color.steel : Color.white).opacity(picked == feeling ? 0.9 : 0.06))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(feeling.label)
                        .accessibilityAddTraits(picked == feeling ? .isSelected : [])
                    }
                }
                if let picked {
                    let receipt = decision(for: picked)
                    Text(receipt.receiptLine)
                        .font(HomeType.body)
                        .foregroundStyle(Color.ember)
                        .forgeWrapping()
                        .accessibilityLabel(receipt.receiptLine)
                    Text("ARIA holds this plan tonight — one move, not a tip list.")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                    if receipt.softerWake {
                        Text("Wake softens tonight · \(receipt.dockPayoffHint)")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .forgeWrapping()
                    }
                    Button {
                        store.openChat(with: receipt.ariaLine, voice: false)
                    } label: {
                        HStack(spacing: ForgeLayout.rowGap) {
                            ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.22)
                                .accessibilityHidden(true)
                            Text("Ask ARIA to lock tonight")
                                .font(HomeType.status)
                                .foregroundStyle(Color.textPrimary)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: FDS.Icon.xs, weight: .semibold))
                                .foregroundStyle(Color.textTertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: ForgeUX.minTap)
                        .forgeWell()
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens chat with ARIA holding tonight's plan")
                }
            }
            .forgeContentCard(tint: .steel)
            .onAppear { picked = SleepFeelingStore.feeling(on: dateKey) }
        }
    }
}

/// A quiet fact, not a score to protect — same framing `HomeWinCard` uses for
/// the workout streak. No badge, no glow, no tap that leads nowhere.
struct SleepStreakCard: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService

    private var streak: Int { hkService.computeGoodSleepStreak(from: store.health.sleepData) }

    var body: some View {
        if streak > 0 {
            ForgeListRow(
                icon: "moon.fill",
                iconColor: .steel,
                title: "\(streak) night\(streak == 1 ? "" : "s") of good sleep in a row",
                subtitle: "A quiet fact, not a score to protect."
            )
            .forgeContentCard(tint: .steel)
        }
    }
}

/// Tonight's bedtime, straight from the same circadian model
/// `EnergyScheduleCard` already draws its chart from — plus one lazy ARIA
/// sentence explaining why, since the number alone is already live there.
struct AISleepPredictionCard: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService

    private var schedule: EnergySchedule? { EnergySchedule.make(from: store.health.sleepData) }

    var body: some View {
        if let schedule {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader("Tonight's Bedtime", tint: .steel)
                bedtimeLead(schedule)
                noteText(schedule)
            }
            .forgeContentCard(tint: .steel)
            .task {
                await hkService.refreshBedtimeNote(store: store, schedule: schedule)
                if store.health.remoteSleepInsight == nil {
                    await store.refreshCoachInsightsIfNeeded()
                }
            }
        }
    }

    private func bedtimeLead(_ schedule: EnergySchedule) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text(EnergySchedule.clockLabel(schedule.phase.onsetHour))
                .font(HomeType.metric)
                .foregroundStyle(Color.steel)
                .monospacedDigit()
                .forgeSingleLine()
                .contentTransition(.numericText())
            Text("Dim lights by \(EnergySchedule.clockLabel(schedule.melatoninHour))")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func noteText(_ schedule: EnergySchedule) -> some View {
        if let note = store.health.remoteSleepInsight {
            noteSentence(note, color: .textSecondary)
        } else if let note = hkService.aiBedtimeNote {
            noteSentence(note, color: .textSecondary)
        } else {
            noteSentence(schedule.debtHeadline, color: .textTertiary)
        }
    }

    private func noteSentence(_ text: String, color: Color) -> some View {
        Text(text)
            .font(HomeType.body)
            .foregroundStyle(color)
            .forgeWrapping()
    }
}

/// Room-photo environment check. The photo stays on this iPhone.
/// `HealthKitSleepService.analyzeSleepEnvironment` reads it locally and does
/// not upload it. The server route refuses a photo with 451.
struct AISleepEnvironmentView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickedPreview: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Sleep Environment", tint: .steel) {
                if hkService.isAnalyzingEnvironment {
                    ProgressView().controlSize(.mini)
                }
            }

            if let preview = pickedPreview {
                Image(uiImage: preview)
                    .resizable().scaledToFill()
                    .frame(height: 120).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous))
                    .accessibilityIgnoresInvertColors()
                    .accessibilityLabel("Photo of your room")
            }

            statusBody

            PhotosPicker(selection: $pickerItem, matching: .images) {
                pickerLabel
            }
        }
        .forgeContentCard(tint: .steel)
        .onChange(of: pickerItem) { _, item in
            Task {
                guard let item, let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { return }
                pickedPreview = image
                hkService.environmentAssessment = nil
                await hkService.analyzeSleepEnvironment(image: image)
            }
        }
    }

    @ViewBuilder
    private var statusBody: some View {
        if hkService.isAnalyzingEnvironment {
            ForgeSkeletonWell(message: "Looking at the room…", minHeight: 56)
        } else if let error = hkService.environmentCheckError {
            HStack(alignment: .top, spacing: FDS.Spacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.warning)
                    .accessibilityHidden(true)
                Text(error)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                Spacer(minLength: 0)
            }
            .forgeWell()
            .accessibilityElement(children: .combine)
        } else if let assessment = hkService.environmentAssessment {
            SleepAriaNote(text: assessment, tint: .steel)
        } else {
            Text(SleepLifestyleCopy.environmentHint)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }

    private var pickerLabel: some View {
        HStack(spacing: FDS.Spacing.sm) {
            Image(systemName: "camera.fill")
                .font(.system(size: ForgeUX.icon, weight: .semibold))
                .accessibilityHidden(true)
            Text(pickedPreview == nil ? "Show ARIA the room" : "Try another photo")
                .font(HomeType.label)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
        }
        .foregroundStyle(Color.steel)
        .frame(maxWidth: .infinity)
        .frame(minHeight: ForgeUX.minTap)
        .padding(.horizontal, FDS.Spacing.lg)
        .background(Color.steel.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                .stroke(Color.steel.opacity(0.28), lineWidth: ForgeUX.hairline)
        )
    }
}

struct AIPersonalizedGoalsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService

    var goals: [AdaptiveSleepGoal] {
        hkService.computeAdaptiveGoals(from: store.health.sleepData)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Sleep Goals", tint: .steel)
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(goals) { g in
                    goalRow(g)
                }
            }
            if let note = hkService.aiGoalsNote {
                SleepAriaNote(text: note)
            }
        }
        .forgeContentCard(tint: .steel)
        .task { await hkService.refreshGoalsNote(store: store, goals: goals) }
    }

    private func goalRow(_ g: AdaptiveSleepGoal) -> some View {
        let met = g.current >= g.target
        let fraction = g.current / max(0.01, g.target)
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeMetricRow(
                label: g.title,
                value: String(format: "%.1f / %.1f", g.current, g.target),
                unit: g.unit,
                tint: met ? Color.vitality : Color.steel
            )
            ForgeProgressBar(fraction: fraction, tint: met ? Color.vitality : Color.steel)
        }
        .accessibilityElement(children: .combine)
    }
}

struct AISmartRecommendationsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService

    var recs: [SleepRecommendation] {
        hkService.chronotypeRecommendations(debt: hkService.computeSleepDebt(from: store.health.sleepData))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Smart Recommendations", tint: .steel)
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(recs) { rec in
                    recommendationRow(rec)
                }
            }
            if let note = hkService.aiRecommendationsNote {
                SleepAriaNote(text: note, tint: .steel)
            }
        }
        .forgeContentCard(tint: .steel)
        .task {
            let debt = hkService.computeSleepDebt(from: store.health.sleepData)
            await hkService.refreshRecommendationsNote(store: store, debt: debt)
        }
    }

    private func recommendationRow(_ rec: SleepRecommendation) -> some View {
        let priorityColor: Color = rec.priority == "High" ? Color.steel : Color.amber
        return HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: rec.icon, tint: .steel)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(rec.title)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                Text(rec.description)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                ForgeChip(label: rec.priority, energy: priorityColor, selected: true)
                    .accessibilityLabel("\(rec.priority) priority")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
