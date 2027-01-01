import Foundation
import ForgeCore

/// ARIA cycle analyst: Understand → Evaluate → Teach.
/// Engine owns numbers; ARIA coaches, critiques data quality, and may teach
/// healthy sex / partner-help literacy — never claims Forge itself is birth control.
@MainActor
enum CycleAriaAnalyst {

    struct Brief: Equatable {
        var understood: String
        var evaluationGrade: CycleQualityGrade
        var evaluationPoints: [String]
        var teaching: String
        var actions: [String]
        /// Optional lifestyle sexual-health education (not app-as-contraception).
        var sexualHealthLifestyleNote: String?
        var disclaimer: String
        var privacyLine: String
        var source: String // local | aria
    }

    static let lifestyleDisclaimer =
        "Lifestyle coaching — not medical diagnosis. Forge timing estimates are not themselves birth control."

    static let privacyLine = ForgePrivacyCopy.healthStaysOnDevice

    /// Local (offline) three-mode brief — always available.
    static func localBrief(
        evaluation: CycleDataEvaluation,
        snapshot: MenstrualCycleSnapshot,
        lastAction: String? = nil,
        isPartner: Bool = false
    ) -> Brief {
        let points = evaluation.issues.map(\.lifestyleCopy)
        let sexual: String? = {
            // Lifestyle education only — product review allows recommending materials.
            if snapshot.stage == .postPeriod {
                return "Bleed is over. Iron and hydration are worth a thought over the next few days, and training capacity usually rebuilds fast from here."
            }
            if snapshot.phase == .fertileWindow || snapshot.phase == .ovulation {
                return "If you want closeness this week, ask ARIA about comfort, safe sex, and positions — phase labels are not a contraceptive."
            }
            if snapshot.phase == .menstruation {
                return "Period week: rest, heat, and optional closeness. Ask ARIA about period sex and how a partner can help without turning it into a quiz."
            }
            return nil
        }()

        let teach = evaluation.teachingSummary
            + (snapshot.accuracyMAE.map { mae in
                " Personal timing MAE: \(String(format: "%.1f", mae)) days over \(snapshot.accuracySampleCount) confirms."
            } ?? "")

        return Brief(
            understood: evaluation.understoodSummary,
            evaluationGrade: evaluation.qualityGrade,
            evaluationPoints: points.isEmpty
                ? [evaluation.userFacingSummary]
                : Array(points.prefix(3)),
            teaching: teach,
            actions: evaluation.recommendedActions,
            sexualHealthLifestyleNote: isPartner ? nil : sexual,
            disclaimer: lifestyleDisclaimer,
            privacyLine: privacyLine,
            source: "local"
        )
    }

    /// Build redacted AI context (numbers from engine + evaluator only).
    static func makeContext(
        snapshot: MenstrualCycleSnapshot,
        evaluation: CycleDataEvaluation,
        settings: MenstrualTrackingSettings,
        lastAction: String?,
        isPartner: Bool,
        preferLighterTraining: Bool = false,
        recoveryBias: Double = 0.35
    ) -> CycleAIContext {
        let rx = CycleGoalCoach.prescribe(
            goal: settings.lifestyleGoal,
            phaseRaw: snapshot.phase.rawValue,
            isBleeding: snapshot.isCurrentlyBleeding || snapshot.stage == .period,
            periodFinishedRecently: snapshot.stage == .postPeriod,
            preferLighterTraining: preferLighterTraining,
            recoveryBias: recoveryBias,
            highAccuracy: settings.highAccuracyMode,
            periodStyle: settings.periodTrainingStyle
        )
        return CycleAIContext(
            phase: snapshot.phase.rawValue,
            stage: snapshot.stage.rawValue,
            periodEndConfirmed: snapshot.periodEndConfirmed,
            daysSincePeriodEnd: snapshot.daysSincePeriodEnd,
            daysUntilNextPeriod: snapshot.daysUntilNextPeriod,
            dayInCycle: snapshot.dayInCycle,
            cycleLengthMedian: snapshot.cycleLengthMedian,
            cycleLengthMAD: snapshot.cycleLengthMAD,
            nextMedian: snapshot.nextPeriod?.medianDayKey,
            nextEarliest: snapshot.nextPeriod?.earliestDayKey,
            nextLatest: snapshot.nextPeriod?.latestDayKey,
            ovulationMethod: snapshot.ovulationMethod,
            confidence: snapshot.confidence,
            periodTimingConfidence: snapshot.periodTimingConfidence,
            ovulationConfidence: snapshot.ovulationConfidence,
            accuracyMAE: snapshot.accuracyMAE,
            accuracySampleCount: snapshot.accuracySampleCount,
            qualityGrade: evaluation.qualityGrade.rawValue,
            issues: evaluation.issues.map(\.rawValue),
            highAccuracyMode: settings.highAccuracyMode,
            hormonal: settings.usesHormonalContraception,
            irregular: snapshot.irregularityFlag,
            lastUserAction: lastAction,
            isPartner: isPartner,
            lifestyleGoal: settings.lifestyleGoal.rawValue,
            trainingHeadline: isPartner ? nil : rx.headline,
            periodTrainingStyle: settings.periodTrainingStyle.rawValue
        )
    }

    /// System prompt fragment for chat / future Bedrock calls.
    static var systemDirective: String {
        """
        \(CyclePrivacy.ariaDirective)

        You are ARIA, a lifestyle coach (not a clinician). For cycle data you must:
        1) UNDERSTAND what the user logged or asked.
        2) EVALUATE data quality using provided issues/grade — never invent MAE, dates, or windows.
        3) TEACH next steps for sharper personal timing and training readiness.

        Numbers in context are ground truth from Forge’s local engine — do not change them.

        You MAY recommend lifestyle sexual-health education and contraception *materials/options*
        (e.g. discuss condom use, discussing methods with a clinician, reputable education resources)
        when relevant to the user’s life plans. You must clearly say Forge cycle tracking itself
        is NOT a contraceptive method and is not a substitute for clinician-guided birth control.

        Never diagnose conditions. If symptoms sound severe or frightening, gently suggest professional care.
        """
    }

    /// Chat prompt for full three-mode brief (user opens “Ask ARIA”).
    static func chatPrompt(
        context: CycleAIContext,
        evaluation: CycleDataEvaluation
    ) -> String {
        """
        Cycle coaching request. Respond in three short sections: Understood / Evaluation / Teaching.
        Use only these facts (do not invent numbers):
        phase=\(context.phase), stage=\(context.stage),
        periodFinishedConfirmed=\(context.periodEndConfirmed),
        daysSincePeriodEnd=\(context.daysSincePeriodEnd.map(String.init) ?? "n/a"),
        daysUntilNextPeriod=\(context.daysUntilNextPeriod.map(String.init) ?? "n/a"),
        day=\(context.dayInCycle.map(String.init) ?? "nil"),
        medianCycle=\(String(format: "%.1f", context.cycleLengthMedian)),
        MAD=\(String(format: "%.1f", context.cycleLengthMAD)),
        nextWindow=\(context.nextEarliest ?? "—")…\(context.nextMedian ?? "—")…\(context.nextLatest ?? "—"),
        ovuMethod=\(context.ovulationMethod ?? "none"),
        conf=\(String(format: "%.2f", context.confidence)),
        periodConf=\(String(format: "%.2f", context.periodTimingConfidence)),
        ovuConf=\(String(format: "%.2f", context.ovulationConfidence)),
        MAE=\(context.accuracyMAE.map { String(format: "%.1f" , $0) } ?? "n/a") over \(context.accuracySampleCount),
        quality=\(context.qualityGrade), issues=\(context.issues.joined(separator: ",")),
        lastAction=\(context.lastUserAction ?? "none"), partner=\(context.isPartner),
        lifestyleGoal=\(context.lifestyleGoal), training=\(context.trainingHeadline ?? "n/a"),
        periodStyle=\(context.periodTrainingStyle).

        If they have a running or training goal, translate phase into volume (miles/sets) and a return-to-normal plan using periodStyle while bleeding. Never treat Forge as contraception.

        Local evaluation summary: \(evaluation.userFacingSummary)
        Teaching seed: \(evaluation.teachingSummary)

        If stage is postPeriod, do NOT give period-day advice. The bleed is over: acknowledge it,
        then coach the rebuild — energy, training progression, and what is coming next.
        If they ask about closeness, coach healthy sex, safe sex, positions, and partner help.
        Never present Forge as contraception. End with a one-line lifestyle disclaimer.
        """
    }

    /// Post-feedback science-lite teaching (deterministic).
    static func teachingAfterFeedback(
        errorDays: Int?,
        evaluation: CycleDataEvaluation,
        snapshot: MenstrualCycleSnapshot
    ) -> String {
        var lines: [String] = [evaluation.understoodSummary]
        if let e = errorDays {
            if abs(e) <= 1 {
                lines.append("Your last forecast was tight (±\(abs(e))d). Personal timing is stabilizing — useful for planning training load.")
            } else if e > 0 {
                lines.append("Actual start was \(e)d later than the mid-window. We applied bias correction so future estimates don’t keep landing early. This personalizes the forecast — it is not a medical finding.")
            } else {
                lines.append("Period arrived \(abs(e))d earlier than the mid-estimate. Model shifted earlier and keeps a range — single days are rarely perfect.")
            }
        }
        lines.append(evaluation.teachingSummary)
        if snapshot.phase == .fertileWindow || snapshot.phase == .ovulation {
            lines.append("Lifestyle note: closeness is invited, never assumed from a phase label. Forge is not a contraceptive.")
        }
        return lines.joined(separator: " ")
    }

    // MARK: - Predictive Modeling Bridge (/cycle/predict)

    /// Build a stateless request payload for `POST /cycle/predict` from local engine
    /// state and recent logs/biometrics.
    static func makePredictRequest(
        snapshot: MenstrualCycleSnapshot,
        settings: MenstrualTrackingSettings,
        logs: [CycleDayLog],
        readinessHRV: Int? = nil,
        baselineHRV: Int? = nil,
        restingHR: Int? = nil,
        physiology: [CyclePhysiologySample] = []
    ) -> CyclePredictRequest {
        let asOfKey = snapshot.asOfDayKey.count == 10 ? snapshot.asOfDayKey : CycleDayKey.key()
        let episodes = MenstrualCycleEngine.buildPeriodEpisodes(from: logs)

        let cycleLengths: [Double] = {
            if !snapshot.recentCycleLengths.isEmpty {
                return Array(snapshot.recentCycleLengths.suffix(24)).map(Double.init)
            }
            guard episodes.count >= 2 else { return [] }
            var derived: [Double] = []
            for idx in 1..<episodes.count {
                if let span = CycleDayKey.daysBetween(episodes[idx - 1].startDayKey, episodes[idx].startDayKey),
                   (15...60).contains(span) {
                    derived.append(Double(span))
                }
            }
            return Array(derived.suffix(24))
        }()

        let bleedDurations: [Double] = Array(
            episodes
                .map { Double(max(1, min(14, $0.dayCount))) }
                .suffix(24)
        )

        let recentLogs = logs.filter { log in
            guard let delta = CycleDayKey.daysBetween(log.dayKey, asOfKey) else { return false }
            return (0...3).contains(delta)
        }.sorted { $0.dayKey < $1.dayKey }

        var seenSymptoms: Set<String> = []
        var symptoms: [String] = []
        var moods: [String] = []
        for log in recentLogs {
            for sym in log.symptoms {
                if seenSymptoms.insert(sym.rawValue).inserted {
                    symptoms.append(sym.rawValue)
                }
                switch sym {
                case .moodLow:
                    if !moods.contains("low") { moods.append("low") }
                case .moodHigh:
                    if !moods.contains("high") { moods.append("high") }
                case .anxietyHigh:
                    if !moods.contains("anxious") { moods.append("anxious") }
                default:
                    break
                }
            }
        }

        let rhrDelta: Double? = {
            let rhrValues = physiology.compactMap(\.restingHeartRate).filter { $0.isFinite && $0 > 30 && $0 < 130 }
            guard rhrValues.count >= 3 else { return nil }
            let sorted = rhrValues.sorted()
            let median = sorted[sorted.count / 2]
            let latest = restingHR.map(Double.init) ?? rhrValues.last
            guard let latest, latest > 30, latest < 130 else { return nil }
            return ((latest - median) * 10).rounded() / 10
        }()

        let hrvDeltaPct: Double? = {
            if let hrv = readinessHRV, let base = baselineHRV, hrv > 0, base > 0 {
                let pct = ((Double(hrv) - Double(base)) / Double(base)) * 100.0
                return (pct * 10).rounded() / 10
            }
            let hrvValues = physiology.compactMap(\.hrvMilliseconds).filter { $0.isFinite && $0 > 5 }
            guard hrvValues.count >= 3, let latest = hrvValues.last else { return nil }
            let sorted = hrvValues.sorted()
            let median = sorted[sorted.count / 2]
            guard median > 0 else { return nil }
            let pct = ((latest - median) / median) * 100.0
            return (pct * 10).rounded() / 10
        }()

        let tempDeltaC: Double? = {
            if let latestWrist = physiology.compactMap(\.wristTemperatureDeltaC).last, latestWrist.isFinite {
                return (latestWrist * 100).rounded() / 100
            }
            let bbtValues = logs.compactMap(\.bbtCelsius).filter { $0.isFinite && $0 > 34.0 && $0 < 40.5 }
            guard bbtValues.count >= 4, let latest = recentLogs.compactMap(\.bbtCelsius).last else { return nil }
            let baselinePool = Array(bbtValues.dropLast()).sorted()
            let baseline = baselinePool[baselinePool.count / 2]
            return ((latest - baseline) * 100).rounded() / 100
        }()

        let biometrics: CyclePredictBiometrics? =
            (rhrDelta != nil || hrvDeltaPct != nil || tempDeltaC != nil)
            ? CyclePredictBiometrics(
                restingHrDeltaBpm: rhrDelta,
                hrvDeltaPct: hrvDeltaPct,
                tempDeltaC: tempDeltaC
            )
            : nil

        let validDay = snapshot.dayInCycle.flatMap { (1...180).contains($0) ? $0 : nil }
        let validAnchor = snapshot.lastPeriodStartDayKey.flatMap { $0.count == 10 ? $0 : nil }

        return CyclePredictRequest(
            audience: "personal",
            cycleLengths: cycleLengths.isEmpty ? nil : cycleLengths,
            bleedDurations: bleedDurations.isEmpty ? nil : bleedDurations,
            dayInCycle: validDay,
            lastPeriodStart: validAnchor,
            asOfDate: asOfKey,
            symptoms: symptoms.isEmpty ? nil : Array(symptoms.prefix(20)),
            moods: moods.isEmpty ? nil : Array(moods.prefix(10)),
            biometrics: biometrics,
            ovulationTest: recentLogs.compactMap { $0.ovulationTest?.rawValue }.last,
            mucusQuality: recentLogs.compactMap { $0.mucus?.rawValue }.last,
            isBleeding: snapshot.isCurrentlyBleeding,
            hormonalContraception: settings.usesHormonalContraception,
            newestFirst: false
        )
    }

    /// Deterministic on-device fallback forecast so Simplified AI-Powered View and
    /// Full Clinical View render smoothly offline, unauthenticated, or when ARIA
    /// cloud sharing is off.
    static func localPredictiveForecast(
        snapshot: MenstrualCycleSnapshot,
        settings: MenstrualTrackingSettings,
        logs: [CycleDayLog],
        readinessHRV: Int? = nil,
        baselineHRV: Int? = nil,
        restingHR: Int? = nil,
        physiology: [CyclePhysiologySample] = []
    ) -> CyclePredictiveForecast {
        let req = makePredictRequest(
            snapshot: snapshot,
            settings: settings,
            logs: logs,
            readinessHRV: readinessHRV,
            baselineHRV: baselineHRV,
            restingHR: restingHR,
            physiology: physiology
        )
        let nCycles = max(snapshot.cyclesObserved, req.cycleLengths?.count ?? 0)
        let predictedLength = ((max(18.0, min(55.0, snapshot.cycleLengthMedian)) * 10).rounded()) / 10
        let predictedBleed = ((max(2.0, min(10.0, snapshot.periodLengthMedian)) * 10).rounded()) / 10
        let madSigma = max(0.8, 1.4826 * snapshot.cycleLengthMAD)
        let ciDays: Double = {
            if nCycles == 0 { return 5.0 }
            if nCycles == 1 { return 4.0 }
            return ((min(8.0, max(1.2, madSigma * 1.35)) * 10).rounded()) / 10
        }()

        let abstained = nCycles < 2 || snapshot.irregularityFlag
        let abstentionReason: String? = {
            if nCycles == 0 { return "no_cycle_history" }
            if nCycles == 1 { return "insufficient_cycle_history" }
            if snapshot.irregularityFlag { return "high_cycle_variability" }
            return nil
        }()

        let confidenceScore: Double = {
            if abstained {
                return nCycles == 1 ? 0.35 : (snapshot.irregularityFlag ? 0.30 : 0.20)
            }
            return ((min(0.92, max(0.42, snapshot.confidence)) * 100).rounded()) / 100
        }()

        let confidenceTier: String = {
            if abstained || confidenceScore < 0.45 { return "low" }
            if confidenceScore >= 0.75 && ciDays <= 2.2 { return "high" }
            return "medium"
        }()

        let anchor = snapshot.lastPeriodStartDayKey
        let earliestDay = max(15, Int(floor(predictedLength - ciDays)) + 1)
        let likelyDay = predictedLength.forgeRoundedInt + 1
        let latestDay = Int(ceil(predictedLength + ciDays)) + 1
        let dayInCycle = snapshot.dayInCycle

        let earliestDate = snapshot.nextPeriod?.earliestDayKey
            ?? anchor.flatMap { CycleDayKey.addDays($0, earliestDay - 1) }
        let likelyDate = snapshot.nextPeriod?.medianDayKey
            ?? anchor.flatMap { CycleDayKey.addDays($0, likelyDay - 1) }
        let latestDate = snapshot.nextPeriod?.latestDayKey
            ?? anchor.flatMap { CycleDayKey.addDays($0, latestDay - 1) }

        let earliestRem = dayInCycle.map { earliestDay - $0 }
        let likelyRem = snapshot.daysUntilNextPeriod ?? dayInCycle.map { likelyDay - $0 }
        let latestRem = dayInCycle.map { latestDay - $0 }
        let isOverdue = dayInCycle.map { $0 > latestDay || ($0 > likelyDay && !abstained) } ?? false

        let nextWindow = CyclePredictedPeriodWindow(
            earliestDay: earliestDay,
            likelyDay: likelyDay,
            latestDay: latestDay,
            earliestDaysRemaining: earliestRem,
            likelyDaysRemaining: likelyRem,
            latestDaysRemaining: latestRem,
            earliestDate: earliestDate,
            likelyDate: likelyDate,
            latestDate: latestDate,
            isOverdue: isOverdue
        )

        let suppressFertile = settings.usesHormonalContraception
            || settings.condition.suppressesFertileWindow
            || settings.lifeStage != .cycling

        let ovuDay: Int? = suppressFertile ? nil : (
            snapshot.ovulationDayInCycle
                ?? max(predictedBleed.forgeRoundedInt + 2, predictedLength.forgeRoundedInt - settings.effectiveLutealDays)
        )
        let ovuUncertainty: Double? = ovuDay == nil ? nil : ((min(5.0, max(1.0, ciDays * 0.75 + 0.6)) * 10).rounded()) / 10
        let ovuConf = suppressFertile ? 0.0 : ((min(0.92, max(0.20, snapshot.ovulationConfidence > 0 ? snapshot.ovulationConfidence : confidenceScore * 0.82)) * 100).rounded()) / 100
        let ovuMethod = suppressFertile ? "suppressed_hormonal" : (snapshot.ovulationMethod ?? (abstained ? "baseline_estimate" : "local_calendar_calibrated"))

        let fertileWindow: CyclePredictedFertileWindow? = {
            guard !suppressFertile, let peak = ovuDay else { return nil }
            let start = snapshot.fertileStartDayInCycle ?? max(predictedBleed.forgeRoundedInt + 1, peak - 5)
            let end = snapshot.fertileEndDayInCycle ?? min(predictedLength.forgeRoundedInt - 1, peak + 1)
            return CyclePredictedFertileWindow(
                startDay: start,
                peakDay: peak,
                endDay: max(start, end),
                startDate: anchor.flatMap { CycleDayKey.addDays($0, start - 1) },
                peakDate: snapshot.nextOvulationDayKey ?? anchor.flatMap { CycleDayKey.addDays($0, peak - 1) },
                endDate: anchor.flatMap { CycleDayKey.addDays($0, max(start, end) - 1) },
                uncertaintyDays: ovuUncertainty ?? 2.0,
                confidence: ovuConf,
                method: ovuMethod
            )
        }()

        let ovulationEstimate: CyclePredictedOvulationEstimate? = {
            guard !suppressFertile, let peak = ovuDay else { return nil }
            return CyclePredictedOvulationEstimate(
                day: peak,
                date: fertileWindow?.peakDate,
                confidence: ovuConf,
                uncertaintyDays: ovuUncertainty,
                method: ovuMethod
            )
        }()

        let phaseProgress: Double = {
            guard let day = dayInCycle else { return snapshot.isCurrentlyBleeding ? 0.25 : 0.0 }
            let bleedEnd = max(1, predictedBleed.forgeRoundedInt)
            let cycleLen = max(15, predictedLength.forgeRoundedInt)
            switch snapshot.phase {
            case .menstruation:
                return min(1.0, max(0.0, Double(day) / Double(bleedEnd)))
            case .follicular:
                let end = max(bleedEnd + 2, (fertileWindow?.startDay ?? (cycleLen / 2)))
                return min(1.0, max(0.0, Double(day - bleedEnd) / Double(max(1, end - bleedEnd))))
            case .fertileWindow:
                let start = fertileWindow?.startDay ?? max(bleedEnd + 1, (cycleLen / 2) - 4)
                let end = fertileWindow?.endDay ?? (start + 5)
                return min(1.0, max(0.0, Double(day - start + 1) / Double(max(1, end - start + 1))))
            case .ovulation:
                return 0.6
            case .luteal:
                let start = (fertileWindow?.endDay ?? (cycleLen / 2))
                return min(1.0, max(0.0, Double(day - start) / Double(max(1, cycleLen - start))))
            case .unknown:
                return 0.0
            }
        }()

        let signals = localExpectedSignals(
            phase: snapshot.phase,
            phaseProgress: phaseProgress,
            biometrics: req.biometrics
        )

        var biometricsUsed: [String] = []
        if req.biometrics?.restingHrDeltaBpm != nil { biometricsUsed.append("resting_hr_delta") }
        if req.biometrics?.hrvDeltaPct != nil { biometricsUsed.append("hrv_delta") }
        if req.biometrics?.tempDeltaC != nil { biometricsUsed.append("temp_delta") }
        if req.ovulationTest != nil { biometricsUsed.append("ovulation_test") }
        if req.mucusQuality != nil { biometricsUsed.append("cervical_mucus") }

        let clinical = localClinicalExplanation(
            snapshot: snapshot,
            predictedLength: predictedLength,
            ciDays: ciDays,
            nCycles: nCycles,
            abstained: abstained,
            ovulationEstimate: ovulationEstimate,
            suppressFertile: suppressFertile,
            biometrics: req.biometrics
        )
        let simple = localSimpleExplanation(
            phase: snapshot.phase,
            phaseProgress: phaseProgress,
            dayInCycle: dayInCycle,
            likelyDaysRemaining: likelyRem,
            abstained: abstained,
            isOverdue: isOverdue,
            hormonal: settings.usesHormonalContraception
        )
        let partnerLine = partnerGuidance(
            phase: {
                switch snapshot.phase {
                case .menstruation: return .bleeding
                case .follicular, .fertileWindow, .ovulation: return .rebuilding
                case .luteal: return .winding
                case .unknown: return .unknown
                }
            }(),
            energy: {
                switch snapshot.phase {
                case .menstruation, .luteal: return snapshot.recommendRecoveryBias ? .low : .steady
                case .follicular, .fertileWindow, .ovulation: return .high
                case .unknown: return .steady
                }
            }()
        )

        return CyclePredictiveForecast(
            schemaVersion: 1,
            source: "local_fallback",
            firm: !abstained,
            abstained: abstained,
            abstentionReason: abstentionReason,
            method: abstained ? (nCycles == 1 ? "single_cycle_shrinkage" : "population_baseline") : "on_device_robust_median",
            nCycles: nCycles,
            confidence: confidenceTier,
            confidenceScore: confidenceScore,
            irregularityFlag: snapshot.irregularityFlag,
            regimeShift: false,
            predictedCycleLength: predictedLength,
            cycleLengthCIDays: ciDays,
            cycleLengthRange: [
                ((max(15.0, predictedLength - ciDays) * 10).rounded()) / 10,
                ((min(60.0, predictedLength + ciDays) * 10).rounded()) / 10
            ],
            predictedBleedDuration: predictedBleed,
            dayInCycle: dayInCycle,
            currentPhase: snapshot.phase.rawValue,
            phaseProgress: (phaseProgress * 100).rounded() / 100,
            nextPeriodWindow: nextWindow,
            fertileWindow: fertileWindow,
            ovulationEstimate: ovulationEstimate,
            ovulationEstimateDay: ovuDay,
            expectedSymptomSignals: signals,
            biometricSignalsUsed: biometricsUsed,
            ariaClinicalExplanation: clinical,
            ariaSimpleExplanation: simple,
            ariaPartnerGuidance: partnerLine,
            disclaimer: CyclePredictiveForecast.defaultDisclaimer
        )
    }

    /// Strictly redacted partner coaching headline derived ONLY from a `PartnerCycleDigest`.
    /// Never reads `MenstrualCycleSnapshot`, flow, symptoms, ovulation, or exact dates.
    static func partnerGuidance(for digest: PartnerCycleDigest) -> String {
        partnerGuidance(phase: digest.phase, energy: digest.energy)
    }

    private static func partnerGuidance(
        phase: PartnerCycleDigest.SupportPhase,
        energy: PartnerCycleDigest.EnergyBand
    ) -> String {
        switch (phase, energy) {
        case (.bleeding, .low):
            return "Lower-energy days right now — warm meals, fewer logistics on their plate, and a quiet evening usually land well."
        case (.bleeding, .steady):
            return "Keep plans flexible and check in warmly — small acts of practical support go a long way right now."
        case (.bleeding, .high):
            return "Keep plans flexible and follow their lead — ask what sounds good rather than guessing."
        case (.rebuilding, .high):
            return "Momentum is usually stronger in this stretch — a great time for shared activities, walks, or plans you have been meaning to make."
        case (.rebuilding, .steady):
            return "Steady, rebuilding days — good window for normal routines, active plans, and easy quality time together."
        case (.rebuilding, .low):
            return "Energy may still be ramping up — keep plans light and supportive, and leave room to rest."
        case (.winding, .low):
            return "Winding-down stretch with lower reserves — extra patience, earlier nights, and taking a chore off their list can really help."
        case (.winding, .steady):
            return "A calmer wind-down stretch — steady encouragement, comfort food, and unhurried evenings tend to land best."
        case (.winding, .high):
            return "Transitioning toward a quieter stretch — enjoy the energy while keeping the rest of the week uncluttered."
        case (.notBleeding, _):
            return "Everyday support and checking in naturally is plenty right now."
        case (.unknown, .low):
            return "Still learning their rhythm — check in gently and offer practical help without making it a quiz."
        case (.unknown, .steady):
            return "Still learning their rhythm — a simple check-in and steady support are always welcome."
        case (.unknown, .high):
            return "Still learning their rhythm — match their pace and stay open to whatever sounds good today."
        }
    }

    private static func localExpectedSignals(
        phase: MenstrualPhase,
        phaseProgress: Double,
        biometrics: CyclePredictBiometrics?
    ) -> [CycleExpectedSymptomSignal] {
        let autonomicStrain = (biometrics?.hrvDeltaPct ?? 0) <= -6.0
            || (biometrics?.restingHrDeltaBpm ?? 0) >= 2.0
        let tempUp = (biometrics?.tempDeltaC ?? 0) >= 0.20

        switch phase {
        case .menstruation:
            return [
                CycleExpectedSymptomSignal(
                    signal: "energy_dip",
                    label: "Energy dip",
                    likelihood: phaseProgress < 0.6 ? "elevated" : "moderate",
                    direction: "down",
                    rationale: "Estradiol and progesterone are at cycle lows early in menstruation, favoring auto-regulated pacing."
                ),
                CycleExpectedSymptomSignal(
                    signal: "cramp_sensitivity",
                    label: "Cramp & comfort sensitivity",
                    likelihood: phaseProgress < 0.65 ? "elevated" : "moderate",
                    direction: "up",
                    rationale: "Early bleed prostaglandin signaling can raise abdominal or lower-back tension."
                ),
                CycleExpectedSymptomSignal(
                    signal: "hydration_need",
                    label: "Hydration & iron focus",
                    likelihood: "elevated",
                    direction: "up",
                    rationale: "Fluid balance and iron-rich meals support circulation and stamina as bleeding tapers."
                )
            ]
        case .follicular:
            return [
                CycleExpectedSymptomSignal(
                    signal: "strength_window",
                    label: "Training readiness window",
                    likelihood: autonomicStrain ? "moderate" : "elevated",
                    direction: "up",
                    rationale: "Rising estradiol after bleeding often supports progressive overload, skill work, and sharper focus."
                ),
                CycleExpectedSymptomSignal(
                    signal: "hrv_shift",
                    label: "Autonomic steadiness",
                    likelihood: "moderate",
                    direction: autonomicStrain ? "down" : "up",
                    rationale: autonomicStrain
                        ? "Current resting HR/HRV looks slightly taxed despite the follicular window; match intensity to today's readiness."
                        : "Resting cardiovascular load typically stays steadier during the follicular phase."
                )
            ]
        case .fertileWindow, .ovulation:
            var list = [
                CycleExpectedSymptomSignal(
                    signal: "strength_window",
                    label: "Peak energy & drive",
                    likelihood: "elevated",
                    direction: "up",
                    rationale: "Estrogen peaks around mid-cycle, often pairing with stronger motivation and output."
                ),
                CycleExpectedSymptomSignal(
                    signal: "hydration_need",
                    label: "Warm-up & hydration focus",
                    likelihood: "moderate",
                    direction: "up",
                    rationale: "Higher intensity output rewards thorough joint warm-ups and steady electrolytes."
                )
            ]
            if tempUp {
                list.append(CycleExpectedSymptomSignal(
                    signal: "temp_elevation",
                    label: "Post-ovulatory temperature rise",
                    likelihood: "elevated",
                    direction: "up",
                    rationale: "An upward temperature shift aligns with rising progesterone right after ovulation."
                ))
            }
            return list
        case .luteal:
            let late = phaseProgress >= 0.65
            var list = [
                CycleExpectedSymptomSignal(
                    signal: "hrv_shift",
                    label: "HRV dip & RHR elevation",
                    likelihood: (late || autonomicStrain) ? "elevated" : "moderate",
                    direction: "down",
                    rationale: "Progesterone nudges resting heart rate slightly upward and can tighten HRV relative to follicular days."
                ),
                CycleExpectedSymptomSignal(
                    signal: "sleep_sensitivity",
                    label: "Sleep & heat sensitivity",
                    likelihood: (late || tempUp) ? "elevated" : "moderate",
                    direction: "up",
                    rationale: "Higher luteal core temperature can make sleep feel lighter; a cooler room and earlier wind-down help."
                )
            ]
            if late {
                list.append(CycleExpectedSymptomSignal(
                    signal: "energy_dip",
                    label: "Late-luteal energy dip",
                    likelihood: "moderate",
                    direction: "down",
                    rationale: "Tapering hormones near period start can increase fatigue and favor steadier pacing."
                ))
            }
            return list
        case .unknown:
            return [
                CycleExpectedSymptomSignal(
                    signal: "energy_dip",
                    label: "Baseline rhythm calibration",
                    likelihood: "low",
                    direction: "variable",
                    rationale: "Log period start days across at least two cycles so ARIA can personalize phase-specific signals."
                )
            ]
        }
    }

    private static func localClinicalExplanation(
        snapshot: MenstrualCycleSnapshot,
        predictedLength: Double,
        ciDays: Double,
        nCycles: Int,
        abstained: Bool,
        ovulationEstimate: CyclePredictedOvulationEstimate?,
        suppressFertile: Bool,
        biometrics: CyclePredictBiometrics?
    ) -> String {
        var parts: [String] = []
        if abstained {
            parts.append("On-device baseline estimate is \(String(format: "%.1f", predictedLength)) ± \(String(format: "%.1f", ciDays)) days across \(nCycles) completed cycle\(nCycles == 1 ? "" : "s") (low confidence until more personal history stabilizes).")
        } else {
            parts.append("On-device robust median model across \(nCycles) completed cycles projects a \(String(format: "%.1f", predictedLength)) ± \(String(format: "%.1f", ciDays)) day cycle.")
        }
        if let day = snapshot.dayInCycle {
            parts.append("Cycle Day \(day) maps to \(snapshot.phase.label.lowercased()).")
        }
        if !suppressFertile, let ovu = ovulationEstimate {
            let band = ovu.uncertaintyDays.map { String(format: "±%.1fd", $0) } ?? "±2.0d"
            parts.append("Ovulation is estimated near Day \(ovu.day) (\(band), \(ovu.method.replacingOccurrences(of: "_", with: " "))).")
        }
        var bioNotes: [String] = []
        if let t = biometrics?.tempDeltaC { bioNotes.append(String(format: "temperature %+.2f°C", t)) }
        if let r = biometrics?.restingHrDeltaBpm { bioNotes.append(String(format: "resting HR %+.1f bpm", r)) }
        if let h = biometrics?.hrvDeltaPct { bioNotes.append(String(format: "HRV %+.1f%%", h)) }
        if !bioNotes.isEmpty {
            parts.append("Observed physiological telemetry (\(bioNotes.joined(separator: ", "))) was integrated.")
        }
        parts.append(CyclePredictiveForecast.defaultDisclaimer)
        return parts.joined(separator: " ")
    }

    private static func localSimpleExplanation(
        phase: MenstrualPhase,
        phaseProgress: Double,
        dayInCycle: Int?,
        likelyDaysRemaining: Int?,
        abstained: Bool,
        isOverdue: Bool,
        hormonal: Bool
    ) -> String {
        var body: String
        switch phase {
        case .menstruation:
            body = "Your body is in its period phase right now, when hormones are at their lowest and energy can feel quieter. Pace workouts by feel, stay hydrated, and lean into warmth or extra rest."
        case .follicular:
            body = "You are in your follicular rebuild — rising estrogen often brings steadier energy, clearer focus, and easier bounce-back between workouts."
        case .fertileWindow:
            body = "You are moving into your higher-energy mid-cycle stretch as estrogen builds toward its peak. Keep hydration and warm-ups steady while enjoying the momentum."
        case .ovulation:
            body = "You are right around mid-cycle peak, when energy and focus often feel strongest. Warm up thoroughly and keep sleep consistent as your body prepares to shift gears."
        case .luteal:
            if isOverdue {
                body = "You are slightly past your usual cycle window — small shifts from sleep, travel, or stress are common. Log Day 1 whenever bleeding begins so ARIA can recalibrate."
            } else if phaseProgress >= 0.65 {
                let soon = likelyDaysRemaining.flatMap { $0 > 0 ? "Your next period is likely about \($0) days away. " : nil } ?? ""
                body = "You are in the home stretch of your luteal phase. \(soon)Sleep can feel lighter and energy may dip, so a cooler bedroom, steady meals, and extra rest buffer usually feel best."
            } else {
                body = "You are in your luteal phase, where progesterone shifts your body toward a calmer, warmer pace. Steady aerobic work, quality technique, and an earlier wind-down pay off most right now."
            }
        case .unknown:
            body = "Log your last period start date and ARIA will translate your daily phase, energy rhythm, and next steps into plain language."
        }

        if abstained {
            body += " I am still learning your personal pattern — logging at least two full cycles will noticeably sharpen your forecast."
        } else if let day = dayInCycle, let rem = likelyDaysRemaining, rem > 0, phase != .luteal, phase != .unknown {
            body += " Today is Day \(day), with your next period window likely about \(rem) days out."
        }
        if hormonal {
            body += " Since hormonal contraception is on, I focus on your bleed and energy rhythm rather than ovulation timing."
        }
        return body
    }
}
