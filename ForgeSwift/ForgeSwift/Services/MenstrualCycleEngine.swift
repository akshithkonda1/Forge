import Foundation
import ForgeCore

/// Multi-signal menstrual cycle inference.
///
/// Accuracy strategy (lifestyle coaching — **not** contraception or medical diagnosis):
/// 1. Cluster flow days → period episodes
/// 2. Personal cycle length = robust median of inter-start intervals (outlier-clipped)
/// 3. Ovulation hierarchy: LH surge → BBT biphasic shift (3-over-6) → peak fertile mucus →
///    fallback `cycleLength − lutealLength`
/// 4. Phases from real boundaries, not a fixed 28-day cookie-cutter alone
/// 5. Next period = distribution from recent cycle lengths (median ± MAD band)
/// 6. Confidence from data density, regularity, and corroborating signals
enum MenstrualCycleEngine {

    static let disclaimer = """
    Cycle insights are lifestyle estimates for training, readiness, and personal timing. \
    They are not medical diagnosis or a fertility treatment. Forge’s tracker is not itself \
    a contraceptive method — ARIA may discuss sexual-health and contraception materials as \
    lifestyle education; use clinician-approved methods for pregnancy prevention. \
    Always verify health decisions with a qualified professional.

    \(CyclePrivacy.shortPromise)
    """

    // MARK: Public

    static func evaluate(
        logs: [CycleDayLog],
        settings: MenstrualTrackingSettings,
        asOf: Date = Date(),
        recentHRV: Int? = nil,
        baselineHRV: Int? = nil,
        restingHR: Int? = nil,
        physiology: [CyclePhysiologySample] = []
    ) -> MenstrualCycleSnapshot {
        let dayKey = CycleDayKey.key(for: asOf)
        guard settings.enabled else {
            var s = MenstrualCycleSnapshot.empty
            s.asOfDayKey = dayKey
            s.disclaimer = disclaimer
            s.lifeStage = settings.lifeStage
            return s
        }

        if settings.lifeStage != .cycling {
            return lifeStageSnapshot(
                logs: logs.sorted { $0.dayKey < $1.dayKey },
                settings: settings,
                asOfDayKey: dayKey,
                physiology: physiology
            )
        }

        let sorted = logs.sorted { $0.dayKey < $1.dayKey }
        let episodes = buildPeriodEpisodes(from: sorted)
        let plausibleRange = settings.condition.plausibleCycleLengthRange
        let cycleLengths = interStartLengths(episodes, plausibleRange: plausibleRange)
        let periodLengths = episodes.map(\.dayCount)

        let lutealDays = settings.effectiveLutealDays
        let medianCycle = settings.averageCycleOverride.map(Double.init)
            ?? recencyWeightedMedian(
                cycleLengths.map(Double.init),
                fallback: 28,
                plausibleRange: plausibleRange
            )
        let madCycle = medianAbsoluteDeviation(cycleLengths.map(Double.init), center: medianCycle)
        // A bleed is 3–7 days. Clamping here keeps the "how long is my period" model and
        // the "am I still bleeding" model from ever disagreeing.
        let medianPeriod = Double(
            CycleBiology.clampPeriodDays(
                Int((settings.averagePeriodOverride.map(Double.init)
                    ?? robustMedian(periodLengths.map(Double.init), fallback: Double(CycleBiology.defaultPeriodDays))
                ).rounded())
            )
        )

        let lastStart = episodes.last?.startDayKey
        let dayInCycle: Int? = {
            guard let lastStart,
                  let delta = CycleDayKey.daysBetween(lastStart, dayKey) else { return nil }
            return max(1, delta + 1)
        }()

        // MARK: Period lifecycle
        //
        // A confirmed end belongs to the *current* episode only. If the user has since
        // started a new period, the old confirmation is stale and must be ignored — that
        // is what previously let a finished flag suppress a genuinely active bleed.
        let confirmedEnd: String? = {
            guard let confirmed = settings.confirmedPeriodEndDayKey, let lastStart else { return nil }
            guard let offset = CycleDayKey.daysBetween(lastStart, confirmed), offset >= 0 else { return nil }
            // Also ignore a confirmation that is somehow in the future.
            guard let fromToday = CycleDayKey.daysBetween(confirmed, dayKey), fromToday >= 0 else { return nil }
            return confirmed
        }()
        let periodEndConfirmed = confirmedEnd != nil

        // The last logged bleeding day only means the bleed *ended* if something was
        // logged afterwards saying it had stopped. Absence of a log is not evidence:
        // someone mid-period is bleeding, not doing data entry, and treating a missed
        // day as an ending is what made a period collapse to however many days the
        // user remembered to tap.
        let observedEnd: String? = {
            guard let episodeEnd = episodes.last?.endDayKey else { return nil }
            let stoppedAfterwards = sorted.contains { $0.dayKey > episodeEnd && !$0.flow.isBleeding }
            return stoppedAfterwards ? episodeEnd : nil
        }()

        // Otherwise project the end from the length this person's periods actually run
        // — already learned above as `medianPeriod` and clamped to 3–7 days. This is
        // the wire that was missing: the median existed but only ever fed the *next*
        // period's prediction and the "~4d" readout, never the bleed happening now.
        let projectedEnd: String? = lastStart.flatMap {
            CycleDayKey.addDays($0, CycleBiology.clampPeriodDays(medianPeriod.forgeRoundedInt) - 1)
        }

        // Effective end of this bleed, in descending order of how much we know.
        let currentPeriodEnd: String? = confirmedEnd ?? observedEnd ?? projectedEnd
        let periodEndSource: CycleBiology.PeriodEndSource? = {
            if confirmedEnd != nil { return .confirmed }
            if observedEnd != nil { return .observed }
            if projectedEnd != nil { return .projected }
            return nil
        }()
        let currentPeriodDayCount: Int? = {
            guard let lastStart, let end = currentPeriodEnd,
                  let span = CycleDayKey.daysBetween(lastStart, end) else { return nil }
            return max(1, span + 1)
        }()
        let daysSincePeriodEnd: Int? = currentPeriodEnd
            .flatMap { CycleDayKey.daysBetween($0, dayKey) }
            .flatMap { $0 >= 0 ? $0 : nil }

        let phys = readPhysiology(
            samples: physiology,
            periodStart: lastStart,
            asOfDayKey: dayKey
        )
        let decision = decideOvulation(
            logs: sorted,
            lastPeriodStart: lastStart,
            cycleLength: medianCycle,
            lutealDays: lutealDays,
            asOfDayKey: dayKey,
            phys: phys
        )
        let ovulation = decision.estimate
        let picture = decision.picture

        // Today's own log — never a stale earlier day. Falling back to "the most recent
        // log at or before today" used to report bleeding (and force the menstruation
        // phase) for the rest of the cycle after the last logged bleed day.
        let todayLog = sorted.last(where: { $0.dayKey == dayKey })
        // Recent context is still useful for symptom-driven recovery bias, but it must
        // not drive the bleeding flag.
        let recentLog = todayLog ?? sorted.last(where: { $0.dayKey <= dayKey })
        // Spans the *resolved* period (which now runs to the projected end when logging
        // stopped), not just the logged days. Day keys are `yyyy-MM-dd`, so lexical
        // ordering is chronological — the same assumption the surrounding code makes.
        let insideOpenEpisode: Bool = {
            guard let lastStart, let end = currentPeriodEnd else { return false }
            return lastStart <= dayKey && dayKey <= end
        }()
        // A confirmed end is final and takes effect immediately. Tapping "Period finished"
        // has to change what the app says today — waiting for the median bleed length to
        // elapse is precisely the behaviour that made the confirmation feel ignored.
        // Only a *new* period start reopens bleeding (which clears the confirmation).
        let bleedIsOver = periodEndConfirmed && (daysSincePeriodEnd ?? -1) >= 0
        let bleedingToday = !bleedIsOver && (todayLog?.flow.isBleeding == true || insideOpenEpisode)

        // Perimenopause: ovulation/fertile labelling is unreliable, so it must not leak
        // through the phase either — otherwise the Live Activity, watch complication and
        // ARIA context all announce a fertile window the rest of the UI suppresses.
        let suppressFertile = settings.condition.suppressesFertileWindow
        let fertileStartDay = suppressFertile
            ? nil
            : ovulation.map { max(1, $0.dayInCycle - CycleBiology.fertileDaysBeforeOvulation) }
        let fertileEndDay = suppressFertile
            ? nil
            : ovulation.map { $0.dayInCycle + CycleBiology.fertileDaysAfterOvulation }
        let phase = resolvePhase(
            dayInCycle: dayInCycle,
            periodLength: medianPeriod,
            // The fix for "I said my period finished but the app still says I'm
            // menstruating": a confirmed end ends the menstruation phase outright, and
            // an unconfirmed one is bounded by the *actual* logged bleed, not the median.
            bleedIsOver: bleedIsOver,
            confirmedPeriodDays: currentPeriodDayCount,
            ovulationDay: suppressFertile ? nil : ovulation?.dayInCycle,
            fertileStart: fertileStartDay,
            fertileEnd: fertileEndDay,
            bleedingToday: bleedingToday,
            hormonal: settings.usesHormonalContraception,
            suppressFertileLabels: suppressFertile
        )

        let ensemble = ensembleCycleLength(
            lengths: cycleLengths,
            recencyMedian: medianCycle,
            ovulation: ovulation,
            lutealDays: lutealDays,
            dayInCycle: dayInCycle,
            plausibleRange: plausibleRange
        )

        let nextPeriod = predictNextPeriod(
            lastStart: lastStart,
            lengths: cycleLengths,
            median: ensemble.median,
            mad: madCycle + Double(max(0, settings.overdueWidenDays)) + ensemble.extraSpread + phys.extraSpread,
            calibrationOffsetDays: settings.calibrationOffsetDays
        )

        let nextOvuKey: String? = {
            guard let lastStart, let ovuDay = ovulation?.dayInCycle else { return nil }
            if let dic = dayInCycle, dic > ovuDay {
                let nextStart = nextPeriod?.medianDayKey ?? CycleDayKey.addDays(lastStart, medianCycle.forgeRoundedInt)
                guard let ns = nextStart else { return nil }
                return CycleDayKey.addDays(ns, ovuDay - 1)
            }
            return CycleDayKey.addDays(lastStart, ovuDay - 1)
        }()

        // Conditions like PCOS and perimenopause inherently produce irregular cycles —
        // use a much wider threshold so the flag only fires for truly unexpected variance.
        let irregularThreshold: Double = settings.condition.suppressesIrregularityFlag ? 10 : 4
        let irregularRangeThreshold = settings.condition.suppressesIrregularityFlag ? 18 : 10
        let irregular = madCycle >= irregularThreshold
            || (cycleLengths.count >= 3 && (cycleLengths.max()! - cycleLengths.min()!) >= irregularRangeThreshold)
        let hasLH = ovulation?.method == "lh_surge"
        let hasBBT = ovulation?.method == "bbt_shift"

        let periodConf = computePeriodTimingConfidence(
            cyclesObserved: cycleLengths.count,
            mad: madCycle,
            hormonal: settings.usesHormonalContraception,
            calibrated: abs(settings.calibrationOffsetDays) > 0.2,
            overdue: settings.overdueWidenDays > 0
        )
        let ovuConf = ovulation?.confidence
            ?? (settings.usesHormonalContraception ? 0.2 : 0.35)
        let confidence = min(0.95, 0.55 * periodConf + 0.45 * ovuConf)

        let dataQuality: String = {
            if cycleLengths.count >= 6 && periodConf >= 0.75 && (hasLH || hasBBT) { return "high" }
            if cycleLengths.count >= 6 && periodConf >= 0.7 { return "high" }
            if cycleLengths.count >= 3 && periodConf >= 0.5 { return "good" }
            if cycleLengths.count >= 1 { return "learning" }
            if !sorted.isEmpty { return "partial" }
            return "no_data"
        }()

        var recoveryBias = phase == .menstruation
            || phase == .luteal && (dayInCycle ?? 0) >= Int(medianCycle - 4)
            || (recentLog?.symptoms.contains(.cramps) == true)
            || (recentLog?.symptoms.contains(.fatigue) == true)
            // Logged pain is a first-class recovery signal, not decoration.
            || ((todayLog?.painScale ?? 0) >= 5)

        var insights = buildInsights(
            phase: phase,
            dayInCycle: dayInCycle,
            medianCycle: medianCycle,
            mad: madCycle,
            ovulation: ovulation,
            irregular: irregular,
            cycles: cycleLengths.count,
            hormonal: settings.usesHormonalContraception,
            condition: settings.condition
        )
        insights.insert(
            "Timing method: \(ensemble.summary). Windows use robust personal history — not a single false-precision day.",
            at: 0
        )

        if let hrv = recentHRV, let base = baselineHRV, base > 0, phase == .luteal {
            let dip = Double(base - hrv) / Double(base)
            if dip >= 0.12 {
                insights.append("HRV is ~\(Int(dip * 100))% under your baseline — common in late luteal; don't over-read it as a simple readiness slump.")
            }
        }
        if let rhr = restingHR, phase == .luteal, rhr >= 65 {
            insights.append("Resting HR often ticks up in luteal. Pair with how you feel before adding load.")
        }
        if !picture.insight.isEmpty {
            insights.append(picture.insight)
        }
        let patterns = symptomPatterns(logs: sorted)
        let lateLutealDay = phase == .luteal && (dayInCycle ?? 0) >= Int(medianCycle - 4)
        let painPattern = patterns.contains { pattern in
            ["cramps", "fatigue", "pelvicPain"].contains(pattern.symptom)
                && pattern.hits >= 3
                && (pattern.window == "late luteal" || pattern.window == "menstruation")
        }
        if painPattern && (phase == .menstruation || bleedingToday || lateLutealDay) {
            recoveryBias = true
        }

        // Reuse suppressFertile from phase resolution above (already computed once).
        let fertileStart = fertileStartDay
        let fertileEnd = fertileEndDay
        let fertileScore = suppressFertile ? nil : computeFertileScore(
            dayInCycle: dayInCycle,
            ovulationDay: ovulation?.dayInCycle,
            fertileStart: fertileStart,
            fertileEnd: fertileEnd,
            ovulationConfidence: ovuConf,
            ovulationMethod: ovulation?.method,
            hormonal: settings.usesHormonalContraception,
            cyclesObserved: cycleLengths.count,
            mad: madCycle
        )
        if let fertileScore, fertileScore >= 70, !suppressFertile {
            insights.append(
                "Fertile Score \(fertileScore)/100 — multi-signal confidence that you are in or near the fertile window (lifestyle timing, not contraception)."
            )
        }

        let stage = resolveStage(
            phase: phase,
            bleedingToday: bleedingToday,
            dayInCycle: dayInCycle,
            fertileStart: fertileStart,
            fertileEnd: fertileEnd,
            ovulationDay: suppressFertile ? nil : ovulation?.dayInCycle,
            suppressFertile: suppressFertile,
            hormonal: settings.usesHormonalContraception
        )
        let daysUntilNextPeriod: Int? = nextPeriod.flatMap {
            CycleDayKey.daysBetween(dayKey, $0.medianDayKey)
        }
        let fertileStartKey = fertileStart.flatMap { day in
            lastStart.flatMap { CycleDayKey.addDays($0, day - 1) }
        }
        let fertileEndKey = fertileEnd.flatMap { day in
            lastStart.flatMap { CycleDayKey.addDays($0, day - 1) }
        }
        let stageNarrative = narrative(
            stage: stage,
            periodDayCount: currentPeriodDayCount,
            daysSincePeriodEnd: daysSincePeriodEnd,
            periodEndConfirmed: periodEndConfirmed,
            daysUntilNextPeriod: daysUntilNextPeriod,
            fertileStartKey: fertileStartKey,
            fertileEndKey: fertileEndKey,
            dayInCycle: dayInCycle
        )

        return MenstrualCycleSnapshot(
            asOfDayKey: dayKey,
            trackingEnabled: true,
            phase: phase,
            dayInCycle: dayInCycle,
            cycleLengthMedian: medianCycle,
            cycleLengthMAD: madCycle,
            periodLengthMedian: medianPeriod,
            cyclesObserved: cycleLengths.count,
            ovulationDayInCycle: suppressFertile ? nil : ovulation?.dayInCycle,
            ovulationMethod: suppressFertile ? nil : ovulation?.method,
            fertileStartDayInCycle: fertileStart,
            fertileEndDayInCycle: fertileEnd,
            nextPeriod: nextPeriod,
            nextOvulationDayKey: suppressFertile ? nil : nextOvuKey,
            confidence: confidence,
            dataQuality: dataQuality,
            recommendRecoveryBias: recoveryBias,
            trainingNote: phase.trainingBias,
            readinessNote: readinessNote(for: phase, recoveryBias: recoveryBias),
            insights: insights,
            disclaimer: disclaimer,
            lastPeriodStartDayKey: lastStart,
            isCurrentlyBleeding: bleedingToday,
            irregularityFlag: irregular,
            accuracyMAE: nil,
            accuracySampleCount: 0,
            accuracyGrade: "learning",
            calibrationOffsetDays: settings.calibrationOffsetDays,
            periodTimingConfidence: periodConf,
            ovulationConfidence: ovuConf,
            learnedLutealDays: settings.learnedLutealDays,
            predictionMethodSummary: ensemble.summary,
            cycleGoal: nil,
            twwDaysElapsed: nil,
            condition: settings.condition == .none ? nil : settings.condition,
            fertileScore: fertileScore,
            stage: stage,
            periodEndConfirmed: periodEndConfirmed,
            daysSincePeriodEnd: daysSincePeriodEnd,
            currentPeriodDayCount: currentPeriodDayCount,
            currentPeriodEndDayKey: currentPeriodEnd,
            periodEndSource: periodEndSource,
            stageNarrative: stageNarrative,
            daysUntilNextPeriod: daysUntilNextPeriod,
            lifeStage: settings.lifeStage,
            periodTrainingStyle: settings.periodTrainingStyle,
            physiologySignal: picture.physiologySignal,
            physiologyNights: phys.nights,
            combinedStreamThick: picture.combinedStreamThick,
            physiologyPullsLoad: picture.pullsLoad,
            symptomPatterns: patterns,
            physiologyLine: phys.insight ?? "",
            recentCycleLengths: Array(cycleLengths.suffix(12))
        )
    }

    // MARK: Fertile Score (0…100)

    /// Multi-signal fertile-window confidence for UI, Live Activity, and ARIA.
    /// Lifestyle timing aid only — never presented as contraception.
    static func computeFertileScore(
        dayInCycle: Int?,
        ovulationDay: Int?,
        fertileStart: Int?,
        fertileEnd: Int?,
        ovulationConfidence: Double,
        ovulationMethod: String?,
        hormonal: Bool,
        cyclesObserved: Int,
        mad: Double
    ) -> Int? {
        guard !hormonal else { return nil }
        guard let dayInCycle, let ovulationDay else { return nil }

        let start = fertileStart ?? max(1, ovulationDay - 5)
        let end = fertileEnd ?? (ovulationDay + 1)

        // Distance from peak ovulation day: peak = 1.0, linear falloff outside window to 0.
        let distance = abs(dayInCycle - ovulationDay)
        let windowHalf = max(1, max(ovulationDay - start, end - ovulationDay))
        let proximity: Double
        if dayInCycle >= start && dayInCycle <= end {
            proximity = max(0.35, 1.0 - (Double(distance) / Double(windowHalf + 1)) * 0.55)
        } else if distance <= 3 {
            proximity = max(0.08, 0.32 - Double(distance - windowHalf) * 0.08)
        } else {
            proximity = 0.04
        }

        let methodBoost: Double = {
            switch ovulationMethod {
            case "lh_surge": return 1.0
            case "bbt_shift": return 0.88
            case "wrist_temperature": return 0.8
            case "skin_temperature": return 0.68
            case "peak_mucus", "mucus": return 0.72
            default: return 0.55
            }
        }()

        let historyBoost = min(1.0, 0.55 + 0.08 * Double(min(cyclesObserved, 6)))
        let regularity = mad <= 2 ? 1.0 : mad <= 4 ? 0.9 : mad <= 7 ? 0.75 : 0.55
        let conf = max(0.15, min(1.0, ovulationConfidence))

        let raw = 100.0 * proximity * methodBoost * historyBoost * regularity * (0.55 + 0.45 * conf)
        return Int(max(0, min(100, raw.rounded())))
    }

    // MARK: Episodes

    static func buildPeriodEpisodes(from logs: [CycleDayLog]) -> [PeriodEpisode] {
        // Prefer true bleeding clusters; spotting-only runs are weaker episode anchors.
        let bleedingDays = logs.filter { $0.flow.isBleeding }.map(\.dayKey).sorted()
        guard !bleedingDays.isEmpty else { return [] }

        var episodes: [PeriodEpisode] = []
        var run: [String] = [bleedingDays[0]]

        for i in 1..<bleedingDays.count {
            let prev = bleedingDays[i - 1]
            let cur = bleedingDays[i]
            let gap = CycleDayKey.daysBetween(prev, cur) ?? 99
            if gap <= 2 {
                run.append(cur)
            } else {
                if let ep = makeEpisodeIfValid(run, logs: logs) {
                    episodes.append(ep)
                }
                run = [cur]
            }
        }
        if let ep = makeEpisodeIfValid(run, logs: logs) {
            episodes.append(ep)
        }
        return episodes
    }

    /// Spotting-only isolated days don't open a new cycle; need light+ or multi-day bleed.
    private static func makeEpisodeIfValid(_ days: [String], logs: [CycleDayLog]) -> PeriodEpisode? {
        // Defensive: every force-unwrap below assumes a non-empty `days`.
        // The flow guards imply this, but state it explicitly so a future
        // caller change can't introduce a crash.
        guard !days.isEmpty else { return nil }
        let flows = days.compactMap { d in logs.first(where: { $0.dayKey == d })?.flow }
        let peak = flows.max(by: { $0.sortWeight < $1.sortWeight }) ?? .unspecified
        let hasRealFlow = flows.contains { $0 == .light || $0 == .medium || $0 == .heavy }
        let multiDaySpotting = days.count >= 2 && flows.contains(where: { $0.isBleeding })
        guard hasRealFlow || multiDaySpotting else { return nil }

        // The episode starts on the first bleeding day in the run, including
        // spotting that sits against real flow. Promoting the first medium/heavy
        // day dropped that spotting day and shifted the cycle start.
        // dayCount is logged days only — a missed log in the middle is not a
        // bleeding day we invented.
        let ordered = days.sorted()
        let start = ordered[0]
        let end = ordered[ordered.count - 1]
        let count = ordered.count
        return PeriodEpisode(
            id: start,
            startDayKey: start,
            endDayKey: end,
            peakFlow: peak,
            dayCount: max(1, count)
        )
    }

    private static func interStartLengths(
        _ episodes: [PeriodEpisode],
        plausibleRange: ClosedRange<Int> = 18...45
    ) -> [Int] {
        guard episodes.count >= 2 else { return [] }
        var lengths: [Int] = []
        for i in 1..<episodes.count {
            if let d = CycleDayKey.daysBetween(episodes[i - 1].startDayKey, episodes[i].startDayKey),
               plausibleRange.contains(d) {
                lengths.append(d)
            }
        }
        return lengths
    }

    // MARK: Ovulation

    private struct OvulationEstimate {
        var dayInCycle: Int
        var method: String
        var confidence: Double
    }

    private struct OvulationDecision {
        var estimate: OvulationEstimate?
        var picture: CycleMergedPicture
    }

    /// Every source becomes a vote. `CyclePictureMerger` is the only place that
    /// picks the day, so a thin stream cannot override a thicker one.
    private static func decideOvulation(
        logs: [CycleDayLog],
        lastPeriodStart: String?,
        cycleLength: Double,
        lutealDays: Int,
        asOfDayKey: String,
        phys: PhysRead
    ) -> OvulationDecision {
        var votes: [CycleSourceVote] = []
        let cycleLogs = lastPeriodStart.map { start in
            logs.filter { $0.dayKey >= start && $0.dayKey <= asOfDayKey }
        } ?? []
        let maxOvulationDay = max(21, cycleLength.forgeRoundedInt + 7)
        func clampDay(_ day: Int) -> Int { max(6, min(maxOvulationDay, day)) }

        if logs.contains(where: { $0.flow.isBleeding }) {
            votes.append(CycleSourceVote(kind: "flow", confidence: 0.8, thick: true, placesDay: false))
        }
        let spottingDays = logs.filter { $0.flow == .spotting }.count
        if spottingDays > 0 {
            votes.append(CycleSourceVote(
                kind: "spotting",
                confidence: spottingDays >= 2 ? 0.6 : 0.3,
                thick: spottingDays >= 2,
                placesDay: false
            ))
        }
        if logs.contains(where: { !$0.symptoms.isEmpty }) {
            let thickSymptoms = symptomPatterns(logs: logs).contains { $0.hits >= 3 }
            votes.append(CycleSourceVote(kind: "symptoms", confidence: thickSymptoms ? 0.7 : 0.35, thick: thickSymptoms, placesDay: false))
        }
        if phys.nights > 0 || logs.contains(where: { $0.source == "healthkit" }) {
            let nights = phys.nights
            votes.append(CycleSourceVote(
                kind: "healthkit",
                confidence: nights >= 6 ? 0.7 : 0.3,
                thick: nights >= 6,
                placesDay: false
            ))
        }

        if let start = lastPeriodStart,
           let lh = firstPositiveOfLatestLHRun(in: cycleLogs, periodStart: start, asOfDayKey: asOfDayKey),
           let day = CycleDayKey.daysBetween(start, lh.dayKey) {
            votes.append(CycleSourceVote(kind: "lh_surge", dayInCycle: clampDay(day + 2), confidence: 0.9, thick: true, placesDay: true))
        }
        if let start = lastPeriodStart, let bbtDay = detectBBTShift(cycleLogs: cycleLogs, start: start) {
            votes.append(CycleSourceVote(kind: "bbt_shift", dayInCycle: clampDay(bbtDay), confidence: 0.8, thick: true, placesDay: true))
        }
        if let wrist = phys.wrist {
            votes.append(CycleSourceVote(kind: wrist.method, dayInCycle: clampDay(wrist.dayInCycle), confidence: wrist.confidence, thick: true, placesDay: true))
        } else if phys.signal == "thin" {
            votes.append(CycleSourceVote(kind: "wrist_temperature", confidence: 0.2, thick: false, placesDay: false))
        }
        if let skin = phys.skin {
            votes.append(CycleSourceVote(kind: skin.method, dayInCycle: clampDay(skin.dayInCycle), confidence: skin.confidence, thick: true, placesDay: true))
        }
        if let start = lastPeriodStart,
           let mucusDay = cycleLogs
            .filter({ ($0.mucus?.fertilityScore ?? 0) >= 4 })
            .max(by: { ($0.mucus?.fertilityScore ?? 0) < ($1.mucus?.fertilityScore ?? 0) }),
           let day = CycleDayKey.daysBetween(start, mucusDay.dayKey) {
            votes.append(CycleSourceVote(kind: "peak_mucus", dayInCycle: clampDay(day + 1), confidence: 0.65, thick: true, placesDay: true))
        }
        if phys.signal == "heart" || phys.pullsLoad {
            votes.append(CycleSourceVote(kind: "resting_heart_rate", confidence: 0.7, thick: true, placesDay: false, pullsLoad: phys.pullsLoad))
            votes.append(CycleSourceVote(kind: "hrv", confidence: 0.7, thick: true, placesDay: false, pullsLoad: phys.pullsLoad))
        }

        if lastPeriodStart != nil {
            let calc = max(10, min(cycleLength.forgeRoundedInt - max(10, min(16, lutealDays)), cycleLength.forgeRoundedInt - 10))
            votes.append(CycleSourceVote(kind: "calendar_minus_luteal", dayInCycle: calc, confidence: 0.45, thick: false, placesDay: true))
        } else {
            let fallback = max(10, cycleLength.forgeRoundedInt - lutealDays)
            votes.append(CycleSourceVote(kind: "population_fallback", dayInCycle: fallback, confidence: 0.25, thick: false, placesDay: true))
        }

        let picture = CyclePictureMerger.merge(votes)
        let estimate = picture.ovulationDay.map {
            OvulationEstimate(dayInCycle: $0, method: picture.method, confidence: picture.confidence)
        }
        return OvulationDecision(estimate: estimate, picture: picture)
    }

    /// First positive OPK day in the latest consecutive run of positives.
    /// Isolated earlier positives are ignored once a newer run starts.
    static func firstPositiveOfLatestLHRun(
        in logs: [CycleDayLog],
        periodStart: String,
        asOfDayKey: String
    ) -> CycleDayLog? {
        let positives = logs
            .filter { $0.dayKey >= periodStart && $0.dayKey <= asOfDayKey }
            .filter { $0.ovulationTest?.indicatesNearOvulation == true }
            .sorted { $0.dayKey < $1.dayKey }
        guard let last = positives.last else { return nil }
        var runStart = last
        for prior in positives.dropLast().reversed() {
            let gap = CycleDayKey.daysBetween(prior.dayKey, runStart.dayKey) ?? 99
            if gap == 1 {
                runStart = prior
            } else {
                break
            }
        }
        return runStart
    }

    /// Classic fertility-awareness: 3 consecutive temps higher than prior 6 coverline.
    /// Readings must sit on consecutive calendar days (at most one missing day
    /// between adjacent samples). A multi-day hole is not a biphasic shift.
    static func detectBBTShift(cycleLogs: [CycleDayLog], start: String) -> Int? {
        let series: [(day: Int, t: Double)] = cycleLogs.compactMap { log in
            guard let t = log.bbtCelsius, t > 35.0, t < 38.5,
                  let d = CycleDayKey.daysBetween(start, log.dayKey) else { return nil }
            return (d + 1, t)
        }.sorted { $0.day < $1.day }

        guard series.count >= 9 else { return nil }

        for i in 6..<(series.count - 2) {
            let window = Array(series[(i - 6)..<(i + 3)])
            guard areCalendarConsecutive(window.map(\.day), maxGap: 1) else { continue }
            let cover = window.prefix(6).map(\.t)
            let coverMax = cover.max() ?? 0
            let rise = window.suffix(3)
            // Shift if all 3 exceed coverline max by ≥0.1°C (slightly relaxed for wrist-adjacent noise)
            if rise.allSatisfy({ $0.t >= coverMax + 0.10 }), let firstRise = rise.first {
                // Ovulation typically day before sustained rise
                return max(1, firstRise.day - 1)
            }
        }
        return nil
    }

    /// Adjacent cycle-day numbers differ by 1 or 2 (a single skipped calendar day).
    static func areCalendarConsecutive(_ days: [Int], maxGap: Int) -> Bool {
        guard days.count >= 2 else { return true }
        for i in 1..<days.count {
            let step = days[i] - days[i - 1]
            if step < 1 || step > maxGap + 1 { return false }
        }
        return true
    }

    // MARK: Phase

    private static func resolvePhase(
        dayInCycle: Int?,
        periodLength: Double,
        bleedIsOver: Bool = false,
        confirmedPeriodDays: Int? = nil,
        ovulationDay: Int?,
        fertileStart: Int?,
        fertileEnd: Int?,
        bleedingToday: Bool,
        hormonal: Bool,
        suppressFertileLabels: Bool = false
    ) -> MenstrualPhase {
        if bleedingToday { return .menstruation }
        guard let day = dayInCycle else { return .unknown }

        // A confirmed finish ends the menstruation phase immediately. While it is still
        // running, the personal median covers days the user simply hasn't logged yet —
        // but it can never claim a *shorter* bleed than what has actually been recorded.
        let bleedDays = max(
            confirmedPeriodDays ?? 0,
            CycleBiology.clampPeriodDays(periodLength.forgeRoundedInt)
        )
        if !bleedIsOver, day <= bleedDays { return .menstruation }

        if hormonal {
            // Hormonal contraception: phases are less meaningful — keep simple bleed vs non-bleed.
            return .follicular
        }

        if suppressFertileLabels {
            // Perimenopause: never claim a fertile window or ovulation day. Report the
            // broad pre/post half of the cycle instead of an unfounded mid-cycle label.
            return day <= bleedDays + 9 ? .follicular : .luteal
        }

        if let ovu = ovulationDay {
            if day == ovu { return .ovulation }
            if let fs = fertileStart, let fe = fertileEnd, day >= fs, day <= fe {
                return day == ovu ? .ovulation : .fertileWindow
            }
            if day < (fertileStart ?? ovu - 5) { return .follicular }
            if day > (fertileEnd ?? ovu + 1) { return .luteal }
        }

        // `estimateOvulation` always returns a day once a period start exists, so a
        // period-anchored cycle never reaches here. Stay unknown rather than stamp
        // a fixed 28-day cookie-cutter (day ≤ 11 follicular / ≤ 16 fertile).
        return .unknown
    }

    // MARK: Cycle stage

    /// The lifecycle position, which is what the UI and partner coaching actually key
    /// off. `MenstrualPhase` alone could not express "the bleed is over" — it only had
    /// `.menstruation` versus everything else.
    private static func resolveStage(
        phase: MenstrualPhase,
        bleedingToday: Bool,
        dayInCycle: Int?,
        fertileStart: Int?,
        fertileEnd: Int?,
        ovulationDay: Int?,
        suppressFertile: Bool,
        hormonal: Bool
    ) -> CycleStage {
        if bleedingToday { return .period }
        guard let day = dayInCycle else { return .unknown }
        if phase == .menstruation { return .period }
        if phase == .unknown { return .unknown }

        // With fertile labelling suppressed (perimenopause) or ovulation suppressed
        // (hormonal contraception) there is no honest fertile stage to report.
        if suppressFertile || hormonal {
            return phase == .luteal ? .premenstrual : .postPeriod
        }

        if let ovulationDay, day == ovulationDay { return .ovulation }
        if let fertileStart, let fertileEnd, day >= fertileStart, day <= fertileEnd { return .fertile }
        if let fertileStart, day < fertileStart { return .postPeriod }
        return .premenstrual
    }

    /// One honest sentence describing where the cycle is. Shared by the UI, the partner
    /// brief and ARIA so all three tell the same story.
    private static func narrative(
        stage: CycleStage,
        periodDayCount: Int?,
        daysSincePeriodEnd: Int?,
        periodEndConfirmed: Bool,
        daysUntilNextPeriod: Int?,
        fertileStartKey: String?,
        fertileEndKey: String?,
        dayInCycle: Int?
    ) -> String {
        func window() -> String? {
            guard let s = fertileStartKey, let e = fertileEndKey else { return nil }
            return "\(CycleDayKey.shortDisplay(s))–\(CycleDayKey.shortDisplay(e))"
        }
        func nextPeriodClause() -> String {
            guard let days = daysUntilNextPeriod else { return "" }
            if days < 0 { return " Next period is \(-days) day\(days == -1 ? "" : "s") past the mid-estimate." }
            if days == 0 { return " Next period is estimated for today." }
            if days == 1 { return " Next period is estimated for tomorrow." }
            return " Next period is about \(days) days out."
        }

        switch stage {
        case .period:
            if let day = dayInCycle {
                return "Day \(day) of your period.\(nextPeriodClause())"
            }
            return "On your period."
        case .postPeriod:
            let lengthClause = periodDayCount.map { " Your period ran \($0) day\($0 == 1 ? "" : "s")." } ?? ""
            let sinceClause: String = {
                guard let since = daysSincePeriodEnd else { return "" }
                if since == 0 { return " It finished today." }
                if since == 1 { return " It finished yesterday." }
                return " It finished \(since) days ago."
            }()
            let confirmClause = periodEndConfirmed ? "" : " (Tap Period finished to confirm.)"
            let fertileClause = window().map { " Fertile window opens around \($0)." } ?? ""
            return "Period over — back to your normal rhythm.\(lengthClause)\(sinceClause)\(fertileClause)\(confirmClause)"
        case .fertile:
            let w = window().map { " Window: \($0)." } ?? ""
            return "Fertile window is open.\(w)\(nextPeriodClause())"
        case .ovulation:
            return "Estimated ovulation day.\(nextPeriodClause())"
        case .premenstrual:
            return "Post-ovulation stretch before your next period.\(nextPeriodClause())"
        case .unknown:
            return ""
        }
    }

    // MARK: Prediction

    private static func predictNextPeriod(
        lastStart: String?,
        lengths: [Int],
        median: Double,
        mad: Double,
        calibrationOffsetDays: Double = 0
    ) -> CyclePredictionRange? {
        guard let lastStart else { return nil }
        let med = (median + calibrationOffsetDays).forgeRoundedInt
        let spread = max(1, Int(ceil(mad * 1.5)))
        var low = med - spread
        var high = med + spread
        if lengths.count >= 4 {
            let sorted = lengths.sorted()
            let cal = calibrationOffsetDays.forgeRoundedInt
            low = sorted[max(0, sorted.count / 10)] + cal
            high = sorted[min(sorted.count - 1, (sorted.count * 9) / 10)] + cal
        }
        // Ensure window contains median
        low = min(low, med - 1)
        high = max(high, med + 1)
        guard let earliest = CycleDayKey.addDays(lastStart, low),
              let medianKey = CycleDayKey.addDays(lastStart, med),
              let latest = CycleDayKey.addDays(lastStart, high) else { return nil }
        return CyclePredictionRange(earliestDayKey: earliest, medianDayKey: medianKey, latestDayKey: latest)
    }

    // MARK: Recency + ensemble

    /// Exponential recency weights (half-life ~4 cycles).
    private static func recencyWeightedMedian(
        _ values: [Double],
        fallback: Double,
        plausibleRange: ClosedRange<Int> = 18...45
    ) -> Double {
        guard !values.isEmpty else { return fallback }
        if values.count == 1 { return values[0] }
        let lo = Double(plausibleRange.lowerBound)
        let hi = Double(plausibleRange.upperBound)
        let clipped = values.map { min(hi, max(lo, $0)) }
        // Weighted percentile-50 via duplicate expansion of recent samples
        var expanded: [Double] = []
        for (i, v) in clipped.enumerated() {
            let age = clipped.count - 1 - i
            let w = max(1, (pow(0.5, Double(age) / 4.0) * 8).forgeRoundedInt)
            expanded.append(contentsOf: Array(repeating: v, count: w))
        }
        return robustMedian(expanded, fallback: fallback)
    }

    private struct EnsembleResult {
        var median: Double
        var extraSpread: Double
        var summary: String
    }

    private static func ensembleCycleLength(
        lengths: [Int],
        recencyMedian: Double,
        ovulation: OvulationEstimate?,
        lutealDays: Int,
        dayInCycle: Int?,
        plausibleRange: ClosedRange<Int> = 18...45
    ) -> EnsembleResult {
        var candidates: [Double] = [recencyMedian]
        var parts = ["recency-weighted median"]

        if let last = lengths.last {
            candidates.append(Double(last))
            parts.append("last cycle")
        }
        if lengths.count >= 3 {
            candidates.append(robustMedian(lengths.map(Double.init), fallback: recencyMedian))
            parts.append("robust median")
        }
        // High-signal: if ovulation observed this cycle and we're still pre-period, project luteal end
        if let ovu = ovulation,
           ovu.method == "lh_surge" || ovu.method == "bbt_shift"
            || ovu.method == "wrist_temperature" || ovu.method == "skin_temperature",
           let dic = dayInCycle, dic >= ovu.dayInCycle {
            let projected = Double(ovu.dayInCycle + lutealDays - 1)
            if plausibleRange.contains(Int(projected)) {
                candidates.append(projected)
                parts.append("ovu+\(lutealDays)d luteal")
            }
        }

        let blend = robustMedian(candidates, fallback: recencyMedian)
        let spreadExtra = candidates.count >= 3
            ? medianAbsoluteDeviation(candidates, center: blend) * 0.35
            : 0
        return EnsembleResult(
            median: blend,
            extraSpread: spreadExtra,
            summary: parts.joined(separator: " · ")
        )
    }

    private static func computePeriodTimingConfidence(
        cyclesObserved: Int,
        mad: Double,
        hormonal: Bool,
        calibrated: Bool,
        overdue: Bool
    ) -> Double {
        var c = 0.18
        c += min(0.4, Double(cyclesObserved) * 0.07)
        if mad <= 1.5 { c += 0.18 }
        else if mad <= 3 { c += 0.1 }
        else if mad >= 6 { c -= 0.12 }
        if calibrated { c += 0.05 }
        if overdue { c -= 0.12 }
        if hormonal { c = min(c, 0.5) }
        return max(0.05, min(0.95, c))
    }

    // MARK: Stats

    private static func robustMedian(_ values: [Double], fallback: Double) -> Double {
        guard !values.isEmpty else { return fallback }
        let s = values.sorted()
        // Trim extreme 10% each side when n≥6
        let trimmed: [Double]
        if s.count >= 6 {
            let k = max(1, s.count / 10)
            trimmed = Array(s[k..<(s.count - k)])
        } else {
            trimmed = s
        }
        let m = trimmed.count / 2
        if trimmed.count % 2 == 0 {
            return (trimmed[m - 1] + trimmed[m]) / 2
        }
        return trimmed[m]
    }

    private static func medianAbsoluteDeviation(_ values: [Double], center: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let devs = values.map { abs($0 - center) }.sorted()
        let m = devs.count / 2
        if devs.count % 2 == 0 {
            return (devs[m - 1] + devs[m]) / 2
        }
        return devs[m]
    }

    private static func readinessNote(for phase: MenstrualPhase, recoveryBias: Bool) -> String {
        switch phase {
        case .menstruation:
            return "Period days: interpret fatigue with compassion — readiness dips can be hormonal, not laziness."
        case .luteal:
            return recoveryBias
                ? "Late luteal: expect slightly lower HRV / higher RHR for some people. Bias quality over max intent."
                : "Luteal: keep standards high but leave a rep in the tank if readiness markers are soft."
        case .follicular, .fertileWindow, .ovulation:
            return "Often a resilient window — still respect readiness and pain signals."
        case .unknown:
            return "Not enough cycle signal yet — biometrics lead."
        }
    }

    private static func buildInsights(
        phase: MenstrualPhase,
        dayInCycle: Int?,
        medianCycle: Double,
        mad: Double,
        ovulation: OvulationEstimate?,
        irregular: Bool,
        cycles: Int,
        hormonal: Bool,
        condition: CycleCondition = .none
    ) -> [String] {
        var lines: [String] = []
        if let day = dayInCycle {
            lines.append("Day \(day) of an estimated \(medianCycle.forgeRoundedInt)-day cycle.")
        }
        if let ovu = ovulation, !condition.suppressesFertileWindow {
            lines.append("Ovulation estimate: day \(ovu.dayInCycle) (\(ovu.method.replacingOccurrences(of: "_", with: " "))).")
        }
        if cycles >= 3 {
            lines.append("Personal cycle median from \(cycles) observed cycles (±\(String(format: "%.1f", mad)) days MAD).")
        } else if cycles == 0 {
            lines.append("Log period starts to personalize length — accuracy climbs after 2–3 cycles.")
        }
        if irregular {
            lines.append("Variability is elevated — predictions show a wider window on purpose.")
        }
        switch condition {
        case .pcos:
            lines.append("PCOS mode: long and variable cycles are counted as real history, not thrown out as errors, and the irregularity flag stays quiet unless variance is extreme.")
        case .perimenopause:
            lines.append("Perimenopause mode: fertile-window and ovulation labels are withheld because they are not reliable here — period timing stays a range, not a date.")
        case .endometriosis:
            lines.append("Endometriosis mode: pain and pelvic symptoms are weighted into readiness guidance. Pain that disrupts daily life is worth raising with a clinician.")
        case .thyroid:
            lines.append("Thyroid mode: BBT baselines shift with thyroid status and medication timing — take temperature before any morning dose.")
        case .other, .none:
            break
        }
        if hormonal {
            lines.append("Hormonal contraception noted: phase labels are simplified; bleed vs non-bleed drives coaching.")
        }
        lines.append(phase.trainingBias)
        return lines
    }

    // MARK: Physiology

    private struct PhysRead {
        var wrist: OvulationEstimate?
        var skin: OvulationEstimate?
        var signal: String
        var nights: Int
        var pullsLoad: Bool
        var extraSpread: Double
        var insight: String?
    }

    /// Wrist and skin temperature can place ovulation only when the series is thick
    /// enough for a 3-over-6 rise. Heart rate and HRV never place ovulation. A short
    /// series is marked thin and widens the period window instead of inventing a day.
    private static func readPhysiology(
        samples: [CyclePhysiologySample],
        periodStart: String?,
        asOfDayKey: String
    ) -> PhysRead {
        let nights = samples.filter { $0.hasAnySignal && $0.dayKey <= asOfDayKey }
        let empty = PhysRead(wrist: nil, skin: nil, signal: "none", nights: 0, pullsLoad: false, extraSpread: 0, insight: nil)
        guard !nights.isEmpty else { return empty }

        let wristSeries = temperatureSeries(nights, periodStart: periodStart) { $0.wristTemperatureDeltaC }
        let skinAbsolute = temperatureSeries(nights, periodStart: periodStart) { sample in
            guard let t = sample.bodyTemperatureC, t > 35.0, t < 38.5 else { return nil }
            return t
        }
        let skinSeries = deltasFromEarlyBaseline(skinAbsolute)

        let wristShift = wristSeries.count >= 9 ? detectTemperatureShift(series: wristSeries) : nil
        let skinShift = skinSeries.count >= 9 ? detectTemperatureShift(series: skinSeries) : nil
        let wristNights = nights.filter { $0.wristTemperatureDeltaC != nil }.count
        let skinNights = nights.filter { $0.bodyTemperatureC != nil }.count
        let heart = heartLoad(nights)

        let wristEstimate: OvulationEstimate? = wristShift.map { day in
            let confidence = wristNights >= 10 ? 0.70 : 0.62
            return OvulationEstimate(dayInCycle: day, method: "wrist_temperature", confidence: confidence)
        }
        let skinEstimate: OvulationEstimate? = skinShift.map { day in
            OvulationEstimate(dayInCycle: day, method: "skin_temperature", confidence: 0.60)
        }

        let signal: String
        if wristEstimate != nil {
            signal = "wrist_temperature"
        } else if skinEstimate != nil {
            signal = "skin_temperature"
        } else if heart.thick {
            signal = "heart"
        } else {
            signal = "thin"
        }

        let insight: String
        switch signal {
        case "wrist_temperature":
            insight = "Your sleeping wrist temperature rose and stayed up, so we're using it. It's a softer clue than a morning temperature or an ovulation test, and it is not birth control."
        case "skin_temperature":
            insight = "Your skin temperature rose and stayed up, so we're using it, with less confidence than a morning temperature. It is not birth control."
        case "heart":
            insight = "Your resting heart rate or HRV has shifted, so we'll ease today. That shift does not pick an ovulation day."
        default:
            insight = "Health doesn't have enough nights from the devices you already use. A morning temperature or an ovulation test is what would move this window."
        }

        return PhysRead(
            wrist: wristEstimate,
            skin: skinEstimate,
            signal: signal,
            nights: Set(nights.map(\.dayKey)).count,
            pullsLoad: heart.pulls,
            extraSpread: signal == "thin" ? 1 : 0,
            insight: insight
        )
    }

    private static func temperatureSeries(
        _ samples: [CyclePhysiologySample],
        periodStart: String?,
        value: (CyclePhysiologySample) -> Double?
    ) -> [(day: Int, delta: Double)] {
        guard let periodStart else { return [] }
        return samples.compactMap { sample in
            guard let reading = value(sample), reading > -2, reading < 42,
                  let offset = CycleDayKey.daysBetween(periodStart, sample.dayKey) else { return nil }
            return (offset + 1, reading)
        }.sorted { $0.day < $1.day }
    }

    /// Subtract the median of the earliest readings so an absolute thermometer can use the same rise test.
    private static func deltasFromEarlyBaseline(_ series: [(day: Int, delta: Double)]) -> [(day: Int, delta: Double)] {
        guard series.count >= 9 else { return [] }
        let base = series.prefix(6).map(\.delta).sorted()
        let median = base[base.count / 2]
        return series.map { ($0.day, $0.delta - median) }
    }

    /// 3 consecutive readings at least 0.10°C above the prior 6. Same shape as the BBT test.
    static func detectTemperatureShift(series: [(day: Int, delta: Double)]) -> Int? {
        guard series.count >= 9 else { return nil }
        for i in 6..<(series.count - 2) {
            let window = Array(series[(i - 6)..<(i + 3)])
            guard areCalendarConsecutive(window.map(\.day), maxGap: 1) else { continue }
            let coverMax = window.prefix(6).map(\.delta).max() ?? 0
            let rise = window.suffix(3)
            if rise.allSatisfy({ $0.delta >= coverMax + 0.10 }), let firstRise = rise.first {
                return max(1, firstRise.day - 1)
            }
        }
        return nil
    }

    private static func heartLoad(_ samples: [CyclePhysiologySample]) -> (thick: Bool, pulls: Bool) {
        let rhr = samples.compactMap { sample -> (String, Double)? in
            guard let value = sample.restingHeartRate, value > 30, value < 220 else { return nil }
            return (sample.dayKey, value)
        }.sorted { $0.0 < $1.0 }
        let hrv = samples.compactMap { sample -> (String, Double)? in
            guard let value = sample.hrvMilliseconds, value > 0, value < 400 else { return nil }
            return (sample.dayKey, value)
        }.sorted { $0.0 < $1.0 }
        let rhrUp = sustainedRise(rhr.map(\.1), minimumDelta: 4)
        let hrvDown = sustainedDrop(hrv.map(\.1), ratio: 0.88)
        let thick = rhr.count >= 6 || hrv.count >= 6
        return (thick, thick && (rhrUp || hrvDown))
    }

    /// Recent 3 readings sit at least `minimumDelta` above the earlier ones. Needs 6 points.
    private static func sustainedRise(_ values: [Double], minimumDelta: Double) -> Bool {
        guard values.count >= 6 else { return false }
        let earlier = values.dropLast(3)
        let recent = values.suffix(3)
        let base = earlier.reduce(0, +) / Double(earlier.count)
        let now = recent.reduce(0, +) / Double(recent.count)
        return now >= base + minimumDelta
    }

    private static func sustainedDrop(_ values: [Double], ratio: Double) -> Bool {
        guard values.count >= 6 else { return false }
        let earlier = values.dropLast(3)
        let recent = values.suffix(3)
        let base = earlier.reduce(0, +) / Double(earlier.count)
        guard base > 0 else { return false }
        let now = recent.reduce(0, +) / Double(recent.count)
        return now <= base * ratio
    }

    // MARK: Symptom patterns

    /// Clusters a symptom across the last few completed late-luteal windows.
    /// A window is the five days before the next period start. Needs at least
    /// three windows and three hits before it is worth showing.
    static func symptomPatterns(logs: [CycleDayLog], limit: Int = 5) -> [CycleSymptomPattern] {
        let episodes = buildPeriodEpisodes(from: logs)
        guard episodes.count >= 2 else { return [] }
        var windows: [(start: String, end: String)] = []
        for index in 0..<(episodes.count - 1) {
            let next = episodes[index + 1].startDayKey
            guard let span = CycleDayKey.daysBetween(episodes[index].startDayKey, next), span >= 18,
                  let lateEnd = CycleDayKey.addDays(next, -1),
                  let lateStart = CycleDayKey.addDays(next, -5) else { continue }
            windows.append((lateStart, lateEnd))
        }
        let recent = Array(windows.suffix(max(1, limit)))
        guard recent.count >= 3 else { return [] }
        var patterns: [CycleSymptomPattern] = []
        for symptom in CycleSymptom.allCases {
            let hits = recent.filter { window in
                logs.contains { log in
                    log.dayKey >= window.start && log.dayKey <= window.end && log.symptoms.contains(symptom)
                }
            }.count
            guard hits >= 3 else { continue }
            patterns.append(CycleSymptomPattern(
                symptom: symptom.rawValue,
                window: "late luteal",
                hits: hits,
                windows: recent.count,
                line: "\(symptom.label) in \(hits) of the last \(recent.count) late-luteal windows.",
                spoken: CycleVoice.patternAside(
                    label: symptom.label,
                    hits: hits,
                    windows: recent.count,
                    duringPeriod: false
                )
            ))
        }
        let completed = episodes.dropLast()
        let bleedWindows = Array(completed.suffix(max(1, limit)))
        if bleedWindows.count >= 3 {
            for symptom in CycleSymptom.allCases {
                let hits = bleedWindows.filter { episode in
                    logs.contains { log in
                        log.dayKey >= episode.startDayKey && log.dayKey <= episode.endDayKey
                            && log.symptoms.contains(symptom)
                    }
                }.count
                guard hits >= 3 else { continue }
                patterns.append(CycleSymptomPattern(
                    symptom: symptom.rawValue,
                    window: "menstruation",
                    hits: hits,
                    windows: bleedWindows.count,
                    line: "\(symptom.label) in \(hits) of the last \(bleedWindows.count) periods.",
                    spoken: CycleVoice.patternAside(
                        label: symptom.label,
                        hits: hits,
                        windows: bleedWindows.count,
                        duringPeriod: true
                    )
                ))
            }
        }
        return patterns.sorted { $0.hits > $1.hits }
    }

    // MARK: Life stage

    /// Pregnancy, postpartum, and menopause are tracking states. They do not
    /// produce a fertile window, a due date, or a birth-control claim.
    private static func lifeStageSnapshot(
        logs: [CycleDayLog],
        settings: MenstrualTrackingSettings,
        asOfDayKey: String,
        physiology: [CyclePhysiologySample]
    ) -> MenstrualCycleSnapshot {
        let today = logs.last { $0.dayKey == asOfDayKey }
        let bleeding = today?.flow.isBleeding == true
        let phys = readPhysiology(samples: physiology, periodStart: nil, asOfDayKey: asOfDayKey)
        var insights = [settings.lifeStage.trackingNote]
        if let physLine = phys.insight, phys.signal == "thin" || phys.signal == "heart" {
            insights.append(physLine)
        }
        let patterns = symptomPatterns(logs: logs)
        let pain = (today?.painScale ?? 0) >= 5
            || today?.symptoms.contains(.cramps) == true
            || today?.symptoms.contains(.fatigue) == true
        let bias = settings.lifeStage == .pregnant || (settings.lifeStage == .postpartum && bleeding) || pain
        var snap = MenstrualCycleSnapshot.empty
        snap.asOfDayKey = asOfDayKey
        snap.trackingEnabled = true
        snap.phase = bleeding ? .menstruation : .unknown
        snap.confidence = 0.4
        snap.dataQuality = "life_stage"
        snap.recommendRecoveryBias = bias
        snap.trainingNote = settings.lifeStage.trackingNote
        snap.readinessNote = "Readiness leads. This tracking state is not medical advice."
        snap.insights = insights
        snap.disclaimer = disclaimer
        snap.isCurrentlyBleeding = bleeding
        snap.periodTimingConfidence = 0.2
        snap.ovulationConfidence = 0
        snap.predictionMethodSummary = settings.lifeStage.label
        snap.condition = settings.condition == .none ? nil : settings.condition
        snap.lifeStage = settings.lifeStage
        snap.periodTrainingStyle = settings.periodTrainingStyle
        snap.physiologySignal = phys.nights == 0 ? "none" : (phys.signal == "wrist_temperature" || phys.signal == "skin_temperature" ? "thin" : phys.signal)
        snap.physiologyNights = phys.nights
        snap.physiologyPullsLoad = phys.pullsLoad
        snap.physiologyLine = phys.insight ?? ""
        snap.symptomPatterns = patterns
        snap.stageNarrative = settings.lifeStage.trackingNote
        return snap
    }

    // MARK: ARIA / plan helpers

    /// Intensity multiplier for plan engine (1.0 = neutral). Coaching bias only.
    static func intensityMultiplier(for snapshot: MenstrualCycleSnapshot) -> Double {
        guard snapshot.trackingEnabled else { return 1.0 }
        switch snapshot.phase {
        case .menstruation:
            return snapshot.recommendRecoveryBias ? 0.75 : 0.85
        case .luteal:
            return snapshot.recommendRecoveryBias ? 0.85 : 0.92
        case .follicular:
            return 1.05
        case .fertileWindow, .ovulation:
            return 1.08
        case .unknown:
            return 1.0
        }
    }

    /// Soft readiness adjustment: luteal/period fatigue is partly expected.
    static func readinessInterpretationBonus(for snapshot: MenstrualCycleSnapshot) -> Int {
        guard snapshot.trackingEnabled else { return 0 }
        switch snapshot.phase {
        case .menstruation: return 3
        case .luteal where snapshot.recommendRecoveryBias: return 4
        case .luteal: return 2
        default: return 0
        }
    }

    /// What the workout builder should actually apply. Upward load requires a
    /// confident read. A thin physiology stream, a calendar guess, or a
    /// population fallback cannot make the session harder.
    static func coachingScale(for snapshot: MenstrualCycleSnapshot) -> CycleCoachingScale {
        guard snapshot.trackingEnabled else { return .neutral }
        let raw = intensityMultiplier(for: snapshot)
        let method = snapshot.ovulationMethod ?? ""
        let strong = method.contains("lh_surge") || method.contains("bbt_shift") || method.contains("peak_mucus")
        let guess = method.isEmpty
            || method == "none"
            || method.contains("population_fallback")
            || method.contains("calendar_minus_luteal")
        let thin = snapshot.physiologySignal == "thin"
        var intensity = raw
        var capped = false

        switch snapshot.lifeStage {
        case .pregnant:
            intensity = min(intensity, 0.85)
            capped = raw > 0.85
        case .postpartum, .menopause, .noPeriodExpected:
            if intensity > 1 {
                capped = true
                intensity = 1
            }
        case .cycling:
            let blockBoost = !snapshot.combinedStreamThick || (!strong && (
                snapshot.confidence < CyclePhaseCoachingDirective.lowConfidenceCeiling || guess || thin
            ))
            if blockBoost && intensity > 1 {
                capped = true
                intensity = 1
            }
            if snapshot.ovulationMethod == "wrist_temperature" {
                intensity = min(intensity, 1.03)
            } else if snapshot.ovulationMethod == "skin_temperature" {
                intensity = min(intensity, 1.02)
            }
        }

        if snapshot.isCurrentlyBleeding {
            switch snapshot.periodTrainingStyle {
            case .pause: intensity = min(intensity, 0.75)
            case .easy: intensity = min(intensity, 0.82)
            case .reduce: intensity = min(intensity, 0.88)
            case .maintain: break
            }
        }

        if snapshot.physiologyPullsLoad && snapshot.physiologySignal != "thin" {
            intensity = min(intensity, 0.92)
        }

        let volume: Double
        if intensity <= 0.78 {
            volume = 0.75
        } else if intensity <= 0.90 {
            volume = 0.85
        } else if intensity >= 1.04 {
            volume = intensity
        } else {
            volume = 1
        }

        let note = CycleVoice.boardNote(
            lifeStage: snapshot.lifeStage,
            capped: capped,
            volume: volume
        )

        return CycleCoachingScale(
            intensityMultiplier: intensity,
            volumeMultiplier: volume,
            cappedForLowConfidence: capped,
            boardNote: note
        )
    }
}

struct CycleCoachingScale: Equatable {
    var intensityMultiplier: Double
    var volumeMultiplier: Double
    var cappedForLowConfidence: Bool
    var boardNote: String

    func scaledCount(_ count: Int) -> Int {
        guard abs(volumeMultiplier - 1) > 0.02 else { return max(1, count) }
        return max(1, (Double(count) * volumeMultiplier).forgeRoundedInt)
    }

    static let neutral = CycleCoachingScale(
        intensityMultiplier: 1,
        volumeMultiplier: 1,
        cappedForLowConfidence: false,
        boardNote: ""
    )
}
