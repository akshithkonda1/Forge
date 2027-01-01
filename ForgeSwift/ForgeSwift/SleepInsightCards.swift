import SwiftUI
import PhotosUI
import UIKit
import ForgeCore

/// An ARIA sentence inside a card: a calm ARIA Nest mark plus the note in body
/// type, in Home's inner well. Sentences wrap, they never truncate.
private struct SleepAriaNote: View {
    let text: String
    var tint: Color = .steel
    var mood: ARIAMood = .focused

    var body: some View {
        HStack(alignment: .top, spacing: FDS.Spacing.sm) {
            ARIAIdentityMark(state: .idle, mood: mood, size: 18, amplitude: 0.22)
                .padding(.top, 2)
                .accessibilityHidden(true)
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            Spacer(minLength: 0)
        }
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("ARIA note: \(text)")
    }
}

/// Transparent 2-day learning & multi-source ingestion card.
/// Shows calm calibration progress across Apple Health, connected wearables,
/// and phone check-ins on Days 0–1, then transitions to a sleek Prediction Ready
/// status once 2 nights have been ingested.
struct SleepLearningCalibrationCard: View {
    var compact: Bool = false
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService
    @State private var isSyncing = false

    private var learning: SleepLearningStatus {
        store.sleepSurface.learning
    }

    private var accent: Color {
        learning.isPredictionReady ? .vitality : .steel
    }

    var body: some View {
        if compact && learning.isPredictionReady {
            compactReadyStrip
        } else {
            fullCard
        }
    }

    private var compactReadyStrip: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: "checkmark.seal.fill", tint: .vitality)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(learning.badgeLabel)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                Text(learning.learningDetail)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard(tint: .vitality, padding: ForgeLayout.compactCardPadding)
        .accessibilityElement(children: .combine)
    }

    private var fullCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(
                "SLEEP CALIBRATION",
                meta: learning.badgeLabel,
                metaColor: accent,
                tint: accent
            )

            Text(learning.learningHeadline)
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                ForgeProgressBar(fraction: learning.learningProgress, tint: accent, height: 6)
                HStack {
                    stepPill(title: "Day 1", reached: learning.daysIngested >= 1)
                    Spacer()
                    stepPill(title: "Day \(learning.requiredCalibrationDays)", reached: learning.daysIngested >= learning.requiredCalibrationDays)
                    Spacer()
                    stepPill(title: "Prediction Ready", reached: learning.isPredictionReady)
                }
            }

            Text(learning.learningDetail)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()

            if !learning.ingestedSources.isEmpty {
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Ingesting from")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                    ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap) {
                        ForEach(learning.ingestedSources, id: \.self) { source in
                            ForgeChip(label: source, energy: accent, selected: learning.isPredictionReady)
                        }
                    }
                }
            }

            if !learning.isPredictionReady {
                ForgeSecondaryButton(
                    title: store.health.healthKitLive ? "Sync sleep sources" : "Connect Apple Health",
                    icon: store.health.healthKitLive ? "arrow.triangle.2.circlepath" : "heart.text.square.fill",
                    accent: .steel,
                    isLoading: isSyncing
                ) {
                    Task {
                        isSyncing = true
                        if !store.health.healthKitLive {
                            await store.reconnectHealthKit()
                        }
                        await hkService.refreshFromAppleHealth(into: store, force: true)
                        hkService.refreshLearningStatus(from: store)
                        isSyncing = false
                    }
                }
                .accessibilityHint("Refreshes sleep nights from Apple Health and connected devices")
            }
        }
        .forgeContentCard(tint: accent)
        .accessibilityElement(children: .contain)
    }

    private func stepPill(title: String, reached: Bool) -> some View {
        HStack(spacing: FDS.Spacing.xxs) {
            Image(systemName: reached ? "checkmark.circle.fill" : "circle")
                .forgeIconFont(FDS.Icon.xxs, weight: .semibold)
                .foregroundStyle(reached ? accent : Color.textTertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(reached ? Color.textPrimary : Color.textTertiary)
                .monospacedDigit()
        }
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
                            .foregroundStyle(HomeReadiness.color(score))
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

            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                Image(systemName: "moon.stars.fill")
                    .forgeIconFont(FDS.Icon.xs, weight: .semibold)
                    .foregroundStyle(Color.ember)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                Text(card.nextStep)
                    .font(HomeType.status)
                    .foregroundStyle(Color.ember)
                    .forgeWrapping()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeWell()

            if card.calibration.isReady, let parts = card.published?.parts {
                ForgeStatGrid(columns: 3) {
                    ForEach(parts, id: \.name) { part in
                        scorePartTile(name: shortPartTitle(part.name), fullName: part.name, weight: part.weight, value: part.value)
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

    private func shortPartTitle(_ name: String) -> String {
        if name.localizedCaseInsensitiveContains("asleep") { return "Duration" }
        if name.localizedCaseInsensitiveContains("consistency") { return "Timing" }
        if name.localizedCaseInsensitiveContains("interruption") { return "Continuity" }
        return name
    }

    private func scorePartTile(name: String, fullName: String, weight: String, value: Int) -> some View {
        let tint = HomeReadiness.color(value)
        return VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.xs) {
                Text(name)
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(ForgeLayout.labelMinScale)
                Spacer(minLength: 0)
                Text("\(weight)%")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .monospacedDigit()
            }
            Text("\(value)")
                .font(FDS.TypeScale.Dynamic.headline)
                .foregroundStyle(Color.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
            ForgeProgressBar(fraction: Double(value) / 100.0, tint: tint, height: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(fullName), weight \(weight) percent, score \(value)")
    }
}

struct SleepFeelingCheckIn: View {
    @EnvironmentObject var store: AppStore
    @State private var picked: SleepFeeling?

    private var dateKey: String? { SleepData.lastNight(in: store.health.sleepData)?.date }

    private func icon(for feeling: SleepFeeling) -> String {
        switch feeling {
        case .rested: return "sun.max.fill"
        case .ok: return "minus.circle.fill"
        case .groggy: return "cloud.fog.fill"
        }
    }

    private func decision(for feeling: SleepFeeling) -> SleepTonightDecision {
        SleepTonightDecision.from(store: store, overrideFeeling: feeling)
    }

    var body: some View {
        if let dateKey {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader(title: "How did you feel?") {
                    if let label = picked?.label {
                        ForgeCardMeta(text: label, color: .steel)
                    }
                }
                ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                    ForEach(SleepFeeling.allCases, id: \.self) { feeling in
                        let isSelected = picked == feeling
                        Button {
                            ForgeHaptics.play(.selection)
                            SleepFeelingStore.save(feeling, on: dateKey)
                            picked = feeling
                            store.publishHomeWidgets()
                        } label: {
                            HStack(spacing: FDS.Spacing.xs) {
                                Image(systemName: icon(for: feeling))
                                    .forgeIconFont(FDS.Icon.xs, weight: .semibold)
                                    .foregroundStyle(isSelected ? Color.steel : Color.textTertiary)
                                    .accessibilityHidden(true)
                                Text(feeling.label)
                                    .font(HomeType.label)
                                    .foregroundStyle(isSelected ? Color.textPrimary : Color.textSecondary)
                                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                            }
                            .padding(.horizontal, FDS.Spacing.sm)
                            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
                            .background(isSelected ? Color.steel.opacity(0.18) : Color.wellFill)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(
                                    isSelected ? Color.steel.opacity(0.45) : Color.wellBorder,
                                    lineWidth: ForgeUX.hairline
                                )
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(ForgePressStyle(scale: 0.97))
                        .forgeAnimation(ForgeMotion.snappy, value: picked)
                        .accessibilityLabel(feeling.label)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                if let picked {
                    let receipt = decision(for: picked)
                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        Text(receipt.receiptLine)
                            .font(HomeType.status)
                            .foregroundStyle(Color.ember)
                            .forgeWrapping()
                        Text("ARIA holds this plan tonight — one move, not a tip list.")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .forgeWrapping()
                        if receipt.softerWake {
                            Text("Wake softens tonight · \(receipt.dockPayoffHint)")
                                .font(HomeType.micro)
                                .foregroundStyle(Color.steel)
                                .forgeWrapping()
                        }
                    }
                    Button {
                        store.openChat(with: receipt.ariaLine, voice: false)
                    } label: {
                        HStack(spacing: ForgeLayout.rowGap) {
                            ARIAIdentityMark(state: .idle, mood: .energized, size: 20, amplitude: 0.22, showsPresence: true)
                                .accessibilityHidden(true)
                            Text("Ask ARIA to lock tonight")
                                .font(HomeType.status)
                                .foregroundStyle(Color.textPrimary)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .forgeIconFont(FDS.Icon.xs, weight: .semibold)
                                .foregroundStyle(Color.textTertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: ForgeUX.minTap)
                        .forgeWell()
                    }
                    .buttonStyle(ForgePressStyle())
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
    private var learning: SleepLearningStatus { store.sleepSurface.learning }

    var body: some View {
        if !learning.isPredictionReady {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader("Tonight's Bedtime", meta: learning.badgeLabel, metaColor: .steel, tint: .steel)
                Text("Calibrating your bedtime window")
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(learning.learningDetail)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            .forgeContentCard(tint: .steel)
            .accessibilityElement(children: .combine)
        } else if let schedule {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader("Tonight's Bedtime", meta: "Dim \(EnergySchedule.clockLabel(schedule.melatoninHour))", metaColor: .steel, tint: .steel)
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
                .font(HomeType.heroScore)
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
            SleepAriaNote(text: note, tint: .steel, mood: .calm)
        } else if let note = hkService.aiBedtimeNote {
            SleepAriaNote(text: note, tint: .steel, mood: .calm)
        } else {
            Text(schedule.debtHeadline)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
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
                } else if pickedPreview != nil {
                    ForgeTextLink(title: "Clear", accent: .steel) {
                        pickedPreview = nil
                        pickerItem = nil
                        hkService.environmentAssessment = nil
                        hkService.environmentCheckError = nil
                    }
                    .accessibilityHint("Clears the room photo")
                }
            }

            if let preview = pickedPreview {
                Image(uiImage: preview)
                    .resizable().scaledToFill()
                    .frame(height: 120).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                            .strokeBorder(Color.borderHairline, lineWidth: ForgeUX.hairline)
                    )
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
                      let image = await Task.detached(priority: .userInitiated, operation: { UIImage(data: data) }).value else { return }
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
                    .forgeIconFont(FDS.Icon.xs, weight: .semibold)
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
            SleepAriaNote(text: assessment, tint: .steel, mood: .calm)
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
                .forgeIconFont(ForgeUX.icon, weight: .semibold)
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
        if !goals.isEmpty {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader("Sleep Goals", meta: "\(goals.filter { $0.current >= $0.target }.count)/\(goals.count) met", metaColor: .steel, tint: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    ForEach(goals) { g in
                        goalRow(g)
                    }
                }
                if let note = hkService.aiGoalsNote {
                    SleepAriaNote(text: note, tint: .steel, mood: .focused)
                }
            }
            .forgeContentCard(tint: .steel)
            .task { await hkService.refreshGoalsNote(store: store, goals: goals) }
        }
    }

    private func formattedGoalValue(_ g: AdaptiveSleepGoal) -> String {
        if g.unit == "hrs" {
            return "\(EnergySchedule.durationLabel(g.current)) / \(EnergySchedule.durationLabel(g.target))"
        }
        return "\(g.current.forgeRoundedInt) / \(g.target.forgeRoundedInt)"
    }

    private func goalRow(_ g: AdaptiveSleepGoal) -> some View {
        let met = g.current >= g.target
        let fraction = g.current / max(0.01, g.target)
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeMetricRow(
                label: g.title,
                value: formattedGoalValue(g),
                unit: g.unit == "hrs" ? nil : (g.unit.isEmpty ? nil : g.unit),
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
                SleepAriaNote(text: note, tint: .steel, mood: .focused)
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

// MARK: - Guided Mindfulness & Wind-Down Breathing

/// Guided breathwork card for Sleep Day & Tonight tabs, built on ForgeCore's
/// `PracticeType` and `BreathingPattern` and writing completed sessions to
/// Apple Health (`HKCategoryTypeIdentifier.mindfulSession`).
struct SleepMindfulnessCard: View {
    enum Mode {
        case day
        case tonight
    }

    let mode: Mode
    var onOpenSounds: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var health = HealthKitManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 136
    private let player = SleepWindDownPlayer.shared

    @State private var selectedPractice: PracticeType
    @State private var selectedDuration: TimeInterval
    @State private var sessionStartDate: Date?
    @State private var remainingSeconds: Int = 0
    @State private var lastPhaseKind: BreathPhaseKind?
    @State private var completionNote: String?

    init(mode: Mode, onOpenSounds: (() -> Void)? = nil) {
        self.mode = mode
        self.onOpenSounds = onOpenSounds
        let initial: PracticeType = mode == .tonight ? .windDown : .physiologicalSigh
        _selectedPractice = State(initialValue: initial)
        _selectedDuration = State(initialValue: initial.defaultDuration)
    }

    private var isRunning: Bool { sessionStartDate != nil }

    private var practices: [PracticeType] {
        switch mode {
        case .tonight:
            return [.windDown, .physiologicalSigh, .bodyScan, .boxBreathing]
        case .day:
            return [.physiologicalSigh, .morningGrounding, .focusReset, .stressRelease]
        }
    }

    private var pairedSounds: [PremiumSoundTrack] {
        Array(SoundLibraryCatalog.recommendedTracks(for: selectedPractice).prefix(4))
    }

    private var practiceChoices: [ForgeSegmentOption<PracticeType>] {
        practices.map { ForgeSegmentOption(value: $0, title: shortPracticeTitle($0)) }
    }

    private var durationChoices: [ForgeSegmentOption<TimeInterval>] {
        selectedPractice.offeredDurations.map { seconds in
            ForgeSegmentOption(value: seconds, title: durationLabel(seconds))
        }
    }

    private var todayMindfulMinutes: Int {
        let cal = Calendar.current
        let total = health.mindfulTrend
            .filter { cal.isDateInToday($0.date) }
            .reduce(0.0) { $0 + $1.minutes }
        return max(0, total.forgeRoundedInt)
    }

    private var weekMindfulMinutes: Int {
        let total = health.mindfulTrend.reduce(0.0) { $0 + $1.minutes }
        return max(0, total.forgeRoundedInt)
    }

    private var trendMeta: String {
        if weekMindfulMinutes > 0 {
            return "\(todayMindfulMinutes)m today · \(weekMindfulMinutes)m wk"
        }
        return cadenceSummary(selectedPractice)
    }

    private var ariaGuidance: String {
        switch selectedPractice {
        case .windDown:
            return "Longer exhales tell your nervous system the day is done — calm preparation before sleep."
        case .physiologicalSigh:
            return "Two quick inhales through the nose and one slow exhale — the fastest way to settle a busy day."
        case .bodyScan:
            return "Slow breath while letting shoulders, jaw, and hands soften from head to toe."
        case .boxBreathing:
            return "Even four-count breathing to steady attention and quiet late-day noise."
        case .morningGrounding:
            return "Three grounded minutes to arrive in the morning before reaching for the feed."
        case .focusReset:
            return "Steady breaths with a gentle exhale to clear mental friction without drowsiness."
        case .stressRelease:
            return "Unhurried 4-in, 8-out breathing to let accumulated tension drop."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(
                mode == .tonight ? "WIND-DOWN BREATH" : "MINDFUL RESET",
                meta: trendMeta,
                metaColor: .steel,
                tint: .steel
            )

            ForgeSegmentedControl(
                practiceChoices,
                selection: $selectedPractice,
                accent: selectedPractice.accentColor,
                bleed: ForgeLayout.cardPadding
            )
            .disabled(isRunning)
            .opacity(isRunning ? ForgeDS.disabledOpacity : 1)
            .onChange(of: selectedPractice) { _, next in
                completionNote = nil
                if !next.offeredDurations.contains(selectedDuration) {
                    selectedDuration = next.defaultDuration
                }
            }

            if !isRunning {
                ForgeSegmentedControl(
                    durationChoices,
                    selection: $selectedDuration,
                    accent: selectedPractice.accentColor,
                    bleed: ForgeLayout.cardPadding
                )
            }

            breathOrbSection

            mindfulnessSoundStrip

            SleepAriaNote(
                text: ariaGuidance,
                tint: selectedPractice.accentColor,
                mood: mode == .tonight ? .calm : .focused
            )

            if let completionNote {
                HStack(spacing: FDS.Spacing.sm) {
                    Image(systemName: "checkmark.circle.fill")
                        .forgeIconFont(FDS.Icon.xs, weight: .semibold)
                        .foregroundStyle(Color.vitality)
                        .accessibilityHidden(true)
                    Text(completionNote)
                        .font(HomeType.label)
                        .foregroundStyle(Color.vitality)
                        .forgeWrapping()
                }
                .accessibilityElement(children: .combine)
            }

            ForgeSecondaryButton(
                title: isRunning ? "End session" : "Begin \(selectedPractice.displayName.lowercased())",
                icon: isRunning ? "stop.fill" : "play.fill",
                accent: isRunning ? ForgeProgressChrome.emberSteel : selectedPractice.accentColor
            ) {
                if isRunning {
                    finishSession(completed: false)
                } else {
                    startSession()
                }
            }
        }
        .forgeContentCard(tint: .steel)
        .task {
            if health.isAuthorized && health.mindfulTrend.isEmpty {
                await health.fetchMindfulTrend()
            }
            if mode == .day && !isRunning {
                let hour = Calendar.current.component(.hour, from: Date())
                if hour < 11 {
                    selectedPractice = .morningGrounding
                } else if store.health.readiness.overall < 60 {
                    selectedPractice = .stressRelease
                }
                selectedDuration = selectedPractice.defaultDuration
            }
        }
        .task(id: sessionStartDate) {
            guard let start = sessionStartDate else { return }
            while !Task.isCancelled && sessionStartDate == start {
                let elapsed = Date().timeIntervalSince(start)
                let left = max(0, Int(ceil(selectedDuration - elapsed)))
                if left != remainingSeconds {
                    remainingSeconds = left
                }
                let activePhase = selectedPractice.pattern.phase(at: max(0, elapsed)).phase.kind
                if activePhase != lastPhaseKind {
                    if lastPhaseKind != nil {
                        ForgeHaptics.play(.selection)
                    }
                    lastPhaseKind = activePhase
                }
                if elapsed >= selectedDuration {
                    finishSession(completed: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        .onDisappear {
            if isRunning {
                finishSession(completed: false)
            }
        }
    }

    private var breathOrbSection: some View {
        let size = ForgeLayout.scaledCap(ringSize, base: 136, maxGrowth: 1.25)
        let accent = selectedPractice.accentColor
        let paused = !isRunning || reduceMotion || scenePhase != .active

        return TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: paused)) { context in
            let elapsed = sessionStartDate.map { max(0, context.date.timeIntervalSince($0)) } ?? 0
            let step = selectedPractice.pattern.phase(at: elapsed)
            let scale: CGFloat = {
                guard isRunning, !reduceMotion else { return 0.72 }
                switch step.phase.kind {
                case .inhale:
                    return 0.60 + 0.34 * CGFloat(smoothstep(step.progress))
                case .quickInhale:
                    return 0.94 + 0.06 * CGFloat(smoothstep(step.progress))
                case .holdIn:
                    return 1.0
                case .exhale:
                    return 1.0 - 0.40 * CGFloat(smoothstep(step.progress))
                case .holdOut, .rest:
                    return 0.60
                }
            }()
            let outerProgress: CGFloat = isRunning
                ? CGFloat(min(1, max(0, elapsed / max(1, selectedDuration))))
                : 0

            VStack(spacing: ForgeLayout.rowGap) {
                ZStack {
                    Circle()
                        .stroke(Color.trackFill, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    Circle()
                        .trim(from: 0, to: outerProgress)
                        .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Circle()
                        .fill(accent.opacity(isRunning ? 0.18 : 0.09))
                        .overlay(
                            Circle().strokeBorder(accent.opacity(isRunning ? 0.42 : 0.20), lineWidth: ForgeUX.hairline)
                        )
                        .frame(width: size * 0.78 * scale, height: size * 0.78 * scale)

                    VStack(spacing: ForgeLayout.labelValueGap) {
                        Text(isRunning ? clockString(remainingSeconds) : clockString(selectedDuration.forgeTruncatedInt))
                            .font(HomeType.metric)
                            .foregroundStyle(Color.textPrimary)
                            .monospacedDigit()
                            .forgeGlanceText()
                            .contentTransition(.numericText())
                        Text(isRunning ? step.phase.kind.instruction : cadenceSummary(selectedPractice))
                            .font(HomeType.micro)
                            .foregroundStyle(isRunning ? accent : Color.textTertiary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, FDS.Spacing.md)
                }
                .frame(width: size, height: size)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    isRunning
                        ? "\(selectedPractice.displayName), \(step.phase.kind.instruction), \(remainingSeconds) seconds remaining"
                        : "\(selectedPractice.displayName), \(durationLabel(selectedDuration)), \(cadenceSummary(selectedPractice))"
                )
            }
            .padding(.vertical, FDS.Spacing.xs)
        }
    }

    private var mindfulnessSoundStrip: some View {
        let timerMinutes = max(5, Int((selectedDuration / 60.0).rounded(.up)))
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            HStack(alignment: .firstTextBaseline) {
                Text("PAIR MINDFULNESS SOUND")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .tracking(0.8)
                Spacer(minLength: FDS.Spacing.xs)
                if let onOpenSounds {
                    ForgeTextLink(title: "All sounds", accent: .steel, action: onOpenSounds)
                        .accessibilityHint("Opens the Sleep and Mindfulness sound library")
                }
            }
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForEach(pairedSounds) { track in
                    let active = player.isTrackActive(track)
                    ForgeChipButton(
                        label: track.title,
                        icon: active ? "waveform" : track.icon,
                        energy: track.tint,
                        selected: active
                    ) {
                        player.toggleTrack(track, minutes: timerMinutes)
                    }
                    .accessibilityLabel("\(active ? "Stop" : "Play") \(track.title)")
                    .accessibilityHint(track.subtitle)
                }
            }
        }
    }

    private func startSession() {
        ForgeHaptics.play(.press)
        completionNote = nil
        lastPhaseKind = selectedPractice.pattern.phases.first?.kind
        remainingSeconds = selectedDuration.forgeTruncatedInt
        sessionStartDate = Date()
    }

    private func finishSession(completed: Bool) {
        guard let start = sessionStartDate else { return }
        let elapsed = max(0, Date().timeIntervalSince(start))
        sessionStartDate = nil
        lastPhaseKind = nil
        remainingSeconds = 0

        guard completed || elapsed >= 30 else { return }
        let loggedMinutes = max(1, Int((elapsed / 60.0).rounded(.up)))
        ForgeHaptics.play(.success)
        if health.isAuthorized {
            completionNote = "Logged \(loggedMinutes) min to Apple Health"
            Task {
                try? await health.logMindfulSession(minutes: Double(loggedMinutes))
                await health.fetchMindfulTrend()
            }
        } else {
            completionNote = "Completed \(loggedMinutes) min session"
        }
    }

    private func smoothstep(_ t: Double) -> Double {
        let clamped = min(1, max(0, t))
        return clamped * clamped * (3 - 2 * clamped)
    }

    private func shortPracticeTitle(_ practice: PracticeType) -> String {
        switch practice {
        case .physiologicalSigh: return "Sigh"
        case .boxBreathing: return "Box"
        case .focusReset: return "Focus"
        case .bodyScan: return "Body Scan"
        case .windDown: return "Wind-Down"
        case .morningGrounding: return "Ground"
        case .stressRelease: return "Unwind"
        }
    }

    private func durationLabel(_ seconds: TimeInterval) -> String {
        seconds < 120 ? "\(seconds.forgeTruncatedInt)s" : "\((seconds / 60).forgeTruncatedInt)m"
    }

    private func clockString(_ seconds: Int) -> String {
        String(format: "%d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
    }

    private func cadenceSummary(_ practice: PracticeType) -> String {
        practice.pattern.phases.map { phase in
            let sec = phase.duration == floor(phase.duration)
                ? "\(phase.duration.forgeTruncatedInt)s"
                : String(format: "%.1fs", phase.duration)
            switch phase.kind {
            case .inhale: return "\(sec) in"
            case .quickInhale: return "\(sec) sip"
            case .holdIn: return "\(sec) hold"
            case .exhale: return "\(sec) out"
            case .holdOut, .rest: return "\(sec) rest"
            }
        }.joined(separator: " · ")
    }
}
