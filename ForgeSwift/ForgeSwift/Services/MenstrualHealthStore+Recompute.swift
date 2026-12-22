import Foundation
import Combine
import HealthKit
import ActivityKit
import ForgeCore

struct CycleRefreshComputation {
    var snapshot: MenstrualCycleSnapshot
    var report: CycleAccuracyReport
    /// HRV inputs this snapshot was scored with. `installSnapshot` keeps the
    /// non-nil ones, so a later `recompute()` (a log edit, a physiology
    /// refresh) scores with them instead of none.
    var readinessHRV: Int? = nil
    var baselineHRV: Int? = nil
    var restingHR: Int? = nil
}

extension MenstrualHealthStore {

    /// Engine + accuracy report. No store writes, so the daily refresh can
    /// run it off the main actor.
    nonisolated static func makeSnapshot(
        logs: [CycleDayLog],
        settings: MenstrualTrackingSettings,
        feedback: [CyclePredictionFeedback],
        readinessHRV: Int? = nil,
        baselineHRV: Int? = nil,
        restingHR: Int? = nil,
        physiology: [CyclePhysiologySample] = []
    ) -> CycleRefreshComputation {
        var snap = MenstrualCycleEngine.evaluate(
            logs: logs,
            settings: settings,
            recentHRV: readinessHRV,
            baselineHRV: baselineHRV,
            restingHR: restingHR,
            physiology: physiology
        )
        let report = CycleAccuracyReport.compute(
            from: feedback,
            calibrationOffset: settings.calibrationOffsetDays
        )
        snap.accuracyMAE = report.maeDays
        snap.accuracySampleCount = report.sampleCount
        snap.accuracyGrade = report.gradeLabel
        snap.calibrationOffsetDays = settings.calibrationOffsetDays
        if report.sampleCount > 0, let mae = report.maeDays {
            snap.insights.insert(
                "Personal timing MAE: \(String(format: "%.1f", mae)) days over \(report.sampleCount) confirms (\(report.gradeLabel.replacingOccurrences(of: "_", with: " "))).",
                at: 0
            )
        }
        snap.cycleGoal = settings.cycleGoal
        snap.extraCareRequested = settings.extraCareIsActive(asOf: snap.asOfDayKey)
        if snap.phase == .luteal,
           let dayInCycle = snap.dayInCycle,
           let ovulationDay = snap.ovulationDayInCycle,
           snap.ovulationMethod != nil {
            let elapsed = dayInCycle - ovulationDay
            if elapsed > 0 && elapsed <= 14 {
                snap.twwDaysElapsed = elapsed
            }
        }
        return CycleRefreshComputation(
            snapshot: snap,
            report: report,
            readinessHRV: readinessHRV,
            baselineHRV: baselineHRV,
            restingHR: restingHR
        )
    }

    func recompute(readinessHRV: Int? = nil, baselineHRV: Int? = nil, restingHR: Int? = nil) {
        if readinessHRV != nil { lastReadinessHRV = readinessHRV }
        if baselineHRV != nil { lastBaselineHRV = baselineHRV }
        if restingHR != nil { lastRestingHR = restingHR }
        let made = Self.makeSnapshot(
            logs: logs,
            settings: settings,
            feedback: predictionFeedback,
            readinessHRV: lastReadinessHRV,
            baselineHRV: lastBaselineHRV,
            restingHR: lastRestingHR,
            physiology: physiologySamples
        )
        // Defer @Published mutations to avoid publishing during a view update.
        Task { @MainActor in
            await self.publishMadeSnapshot(made)
        }
    }

    /// Store the engine snapshot before any deferred side effects. The home
    /// widget reads `snapshot` as soon as the daily refresh returns.
    /// Returns the generation those side effects must still own.
    @discardableResult
    func installSnapshot(_ made: CycleRefreshComputation) -> UInt64 {
        cyclePublishGeneration &+= 1
        if made.readinessHRV != nil { lastReadinessHRV = made.readinessHRV }
        if made.baselineHRV != nil { lastBaselineHRV = made.baselineHRV }
        if made.restingHR != nil { lastRestingHR = made.restingHR }
        accuracyReport = made.report
        snapshot = made.snapshot
        return cyclePublishGeneration
    }

    func publishMadeSnapshot(_ made: CycleRefreshComputation) async {
        let generation = installSnapshot(made)
        await publishCycleSideEffects(made, generation: generation)
    }

    /// Notifications, partner digest, Watch, and Live Activity. Does not
    /// write `snapshot` or `accuracyReport`. A newer `installSnapshot` makes
    /// this return without those writes.
    func publishCycleSideEffects(_ made: CycleRefreshComputation, generation: UInt64) async {
        guard generation == cyclePublishGeneration else { return }
        let snap = made.snapshot
        archiveOpenForecastIfNeeded(from: snap)
            lastEvaluation = CycleDataEvaluator.evaluate(
                snapshot: snap,
                settings: settings,
                logs: logs,
                feedback: predictionFeedback
            )
            lastAriaBrief = CycleAriaAnalyst.localBrief(
                evaluation: lastEvaluation,
                snapshot: snap
            )
            if snap.trackingEnabled {
                predictiveForecast = CycleAriaAnalyst.localPredictiveForecast(
                    snapshot: snap,
                    settings: settings,
                    logs: logs,
                    readinessHRV: lastReadinessHRV,
                    baselineHRV: lastBaselineHRV,
                    restingHR: lastRestingHR,
                    physiology: physiologySamples
                )
                forecastRefreshTask?.cancel()
                if settings.shareWithAria {
                    let expectedGeneration = generation
                    forecastRefreshTask = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(120))
                        guard !Task.isCancelled,
                              let self,
                              self.cyclePublishGeneration == expectedGeneration else { return }
                        await self.refreshPredictiveForecast()
                    }
                } else {
                    forecastRefreshTask = nil
                    isLoadingForecast = false
                }
            } else {
                forecastRefreshTask?.cancel()
                forecastRefreshTask = nil
                predictiveForecast = nil
                isLoadingForecast = false
            }
            // Remember what we currently advertise so the next real start can score us.
            if let median = snap.nextPeriod?.medianDayKey {
                lastAdvertisedNextPeriodMedian = median
            }
            let cycleSettings = settings
            let cycleSnapshot = snapshot
            Task {
                await ForgeNotificationScheduler.syncCycleNotifications(
                    settings: cycleSettings,
                    snapshot: cycleSnapshot
                )
            }

            // Keep anyone the user shares with current. This is the only place
            // the shared digest is refreshed, and it is deliberately here rather
            // than at invite time: publishing once when the invite is created
            // leaves a supporter reading a snapshot frozen at the moment they
            // were invited, for as long as the share lasts.
            //
            // `publishIfChanged` no-ops when nobody has been invited and when the
            // redacted digest has not moved, so the cost on the common path — a
            // recompute that changes nothing a supporter can see — is one
            // equality check.
            await PartnerCycleSharing.shared.publishIfChanged(supporterDigest)
            guard generation == cyclePublishGeneration else { return }

            // Sync cycle data to WatchSnapshot (drives complications + lockscreen widget).
            if snap.trackingEnabled {
                let until: Int? = {
                    guard let nextPeriod = snap.nextPeriod,
                          let nextDate = CycleDayKey.date(from: nextPeriod.medianDayKey) else { return nil }
                    return Calendar.current.dateComponents([.day], from: Date(), to: nextDate).day
                }()
                let fields = CycleDiscretionPolicy.watchFields(
                    mode: settings.discretionMode,
                    phaseRaw: snap.phase.rawValue,
                    dayInCycle: snap.dayInCycle,
                    daysUntilNext: until
                )
                let published = CycleSurfacePolicy.watchPublish(
                    trackingEnabled: true,
                    discretion: settings.discretionMode.rawValue,
                    lifeStage: settings.lifeStage.rawValue,
                    physiologySignal: snap.physiologySignal,
                    streamThick: snap.combinedStreamThick
                )
                WatchSnapshotStore.update(reloadWidgets: false) { ws in
                    ws.cyclePhase = fields.phase
                    ws.cycleDayInCycle = fields.dayInCycle
                    ws.cycleNextPeriodDaysAway = fields.daysUntilNext
                    ws.cycleDiscretion = settings.discretionMode.rawValue
                    ws.cycleLockSafeLine = fields.lockLine
                    ws.cycleLifeStage = published.lifeStage
                    ws.cyclePhysiologySignal = published.physiologySignal
                    ws.cycleStreamThick = published.streamThick
                }
            } else {
                let published = CycleSurfacePolicy.watchPublish(
                    trackingEnabled: false,
                    discretion: settings.discretionMode.rawValue,
                    lifeStage: settings.lifeStage.rawValue,
                    physiologySignal: snap.physiologySignal,
                    streamThick: snap.combinedStreamThick
                )
                WatchSnapshotStore.update(reloadWidgets: false) { ws in
                    ws.cyclePhase = nil
                    ws.cycleDayInCycle = nil
                    ws.cycleNextPeriodDaysAway = nil
                    ws.cycleDiscretion = CycleDiscretionMode.stealth.rawValue
                    ws.cycleLockSafeLine = nil
                    ws.cycleLifeStage = published.lifeStage
                    ws.cyclePhysiologySignal = published.physiologySignal
                    ws.cycleStreamThick = published.streamThick
                    if published.clearPendingBleed {
                        ws.pendingBleedFlow = nil
                        ws.pendingBleedSymptom = nil
                        ws.pendingBleedDayKey = nil
                    }
                }
            }

            // Manage cycle Live Activity for the fertile window (ActivityContent API —
            // matches WorkoutActivityCoordinator; avoids deprecated contentState:).
            if #available(iOS 16.2, *) {
                let allowLive = CycleSurfacePolicy.allowsLiveActivity(
                    discretion: settings.discretionMode.rawValue,
                    lifeStage: settings.lifeStage.rawValue,
                    phase: snap.phase.rawValue
                )
                if snap.trackingEnabled && allowLive {
                    let state = CycleLiveActivityAttributes.ContentState(
                        phase: snap.phase.rawValue,
                        dayInCycle: snap.dayInCycle,
                        fertileScore: snap.fertileScore,
                        daysUntilOvulation: {
                            guard let day = snap.dayInCycle, let ovu = snap.ovulationDayInCycle else { return nil }
                            return max(0, ovu - day)
                        }(),
                        isActiveFertileWindow: true,
                        isCurrentlyBleeding: snap.isCurrentlyBleeding
                    )
                    let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(6 * 3600))
                    if let existing = Activity<CycleLiveActivityAttributes>.activities.first {
                        await existing.update(content)
                    } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                        _ = try? Activity.request(
                            attributes: CycleLiveActivityAttributes(),
                            content: content
                        )
                    }
                } else {
                    for activity in Activity<CycleLiveActivityAttributes>.activities {
                        let final = ActivityContent(state: activity.content.state, staleDate: Date())
                        await activity.end(final, dismissalPolicy: .immediate)
                    }
                }
            }
    }

    /// Freeze one open forecast per anchor period start (honest MAE source).
    private func archiveOpenForecastIfNeeded(from snap: MenstrualCycleSnapshot) {
        guard let next = snap.nextPeriod,
              let anchor = snap.lastPeriodStartDayKey else { return }
        // Update cache
        lastAdvertisedNextPeriodMedian = next.medianDayKey

        if let idx = forecastArchive.firstIndex(where: { $0.anchorPeriodStartDayKey == anchor && $0.isOpen }) {
            // Refresh open forecast with latest engine view (same cycle)
            var rec = forecastArchive[idx]
            rec.predictedMedianDayKey = next.medianDayKey
            rec.earliestDayKey = next.earliestDayKey
            rec.latestDayKey = next.latestDayKey
            rec.cycleLengthUsed = snap.cycleLengthMedian
            rec.calibrationOffsetUsed = settings.calibrationOffsetDays
            rec.confidence = snap.periodTimingConfidence
            rec.methodSummary = snap.predictionMethodSummary
            rec.asOfDayKey = snap.asOfDayKey
            forecastArchive[idx] = rec
        } else if !forecastArchive.contains(where: { $0.anchorPeriodStartDayKey == anchor }) {
            let rec = CycleForecastRecord(
                id: UUID().uuidString,
                asOfDayKey: snap.asOfDayKey,
                anchorPeriodStartDayKey: anchor,
                predictedMedianDayKey: next.medianDayKey,
                earliestDayKey: next.earliestDayKey,
                latestDayKey: next.latestDayKey,
                cycleLengthUsed: snap.cycleLengthMedian,
                calibrationOffsetUsed: settings.calibrationOffsetDays,
                confidence: snap.periodTimingConfidence,
                methodSummary: snap.predictionMethodSummary,
                createdAt: Date()
            )
            forecastArchive.append(rec)
        }
        if forecastArchive.count > 36 {
            forecastArchive = Array(forecastArchive.suffix(36))
        }
        persistForecasts()
    }

    /// Score actual start against the correct archived forecast; adaptive calibration.
    func recordPredictionFeedbackIfNeeded(actualStartDayKey: String) {
        if predictionFeedback.contains(where: { $0.actualStartDayKey == actualStartDayKey }) {
            return
        }

        // Prefer open forecast whose window is nearest to this actual start.
        let open = forecastArchive.filter(\.isOpen)
        let predicted: String
        var forecastId: String?
        if let best = open.min(by: { a, b in
            abs((CycleDayKey.daysBetween(a.predictedMedianDayKey, actualStartDayKey) ?? 99))
                < abs((CycleDayKey.daysBetween(b.predictedMedianDayKey, actualStartDayKey) ?? 99))
        }), let err0 = CycleDayKey.daysBetween(best.predictedMedianDayKey, actualStartDayKey), abs(err0) <= 21 {
            predicted = best.predictedMedianDayKey
            forecastId = best.id
        } else if let fallback = lastAdvertisedNextPeriodMedian ?? snapshot.nextPeriod?.medianDayKey {
            predicted = fallback
        } else {
            return
        }

        guard let err = CycleDayKey.daysBetween(predicted, actualStartDayKey), abs(err) <= 21 else { return }

        let entry = CyclePredictionFeedback(
            predictedMedianDayKey: predicted,
            actualStartDayKey: actualStartDayKey,
            errorDays: err,
            recordedAt: Date()
        )
        predictionFeedback.append(entry)
        if predictionFeedback.count > 24 {
            predictionFeedback = Array(predictionFeedback.suffix(24))
        }
        persistFeedback()

        if let fid = forecastId, let idx = forecastArchive.firstIndex(where: { $0.id == fid }) {
            forecastArchive[idx].scoredActualStartDayKey = actualStartDayKey
            forecastArchive[idx].scoredErrorDays = err
            persistForecasts()
        }

        // Adaptive EMA: stronger alpha when last 3 errors share a sign.
        let recent = predictionFeedback.suffix(3).map(\.errorDays)
        let sameSign = recent.count >= 3
            && (recent.allSatisfy { $0 > 0 } || recent.allSatisfy { $0 < 0 })
        let alpha = sameSign ? 0.5 : 0.35
        let newOffset = settings.calibrationOffsetDays * (1 - alpha) + Double(err) * alpha

        // Learn luteal when prior cycle had high-signal ovulation
        maybeLearnLuteal(actualStartDayKey: actualStartDayKey)

        // Direct settings mutate without nested recompute storm
        var s = settings
        s.calibrationOffsetDays = max(-5, min(5, newOffset))
        s.overdueWidenDays = 0
        settings = s
        persistSettings()

        lastModelUpdateMessage = "Model updated · last error \(err >= 0 ? "+" : "")\(ForgePlural.count(err, "day"))"
        let eval = CycleDataEvaluator.evaluate(
            snapshot: snapshot,
            settings: settings,
            logs: logs,
            feedback: predictionFeedback,
            lastAction: "period_start_confirmed"
        )
        lastEvaluation = eval
        lastTeachingMessage = CycleAriaAnalyst.teachingAfterFeedback(
            errorDays: err,
            evaluation: eval,
            snapshot: snapshot
        )
        lastAriaBrief = CycleAriaAnalyst.localBrief(
            evaluation: eval,
            snapshot: snapshot,
            lastAction: "period_start_confirmed"
        )
    }

    /// Update learned luteal from LH/BBT-tagged prior ovulation when next start arrives.
    private func maybeLearnLuteal(actualStartDayKey: String) {
        guard let method = snapshot.ovulationMethod,
              method == "lh_surge" || method == "bbt_shift",
              let ovuDay = snapshot.ovulationDayInCycle,
              let lastStart = snapshot.lastPeriodStartDayKey,
              let ovuKey = CycleDayKey.addDays(lastStart, ovuDay - 1),
              let luteal = CycleDayKey.daysBetween(ovuKey, actualStartDayKey),
              luteal >= 10, luteal <= 16
        else { return }

        let prior = settings.learnedLutealDays ?? Double(settings.typicalLutealDays)
        let blended = prior * 0.6 + Double(luteal) * 0.4
        settings.learnedLutealDays = blended
        persistSettings()
    }

    func refresh(from store: AppStore) {
        recompute(
            readinessHRV: store.health.dailyMetrics.hrv,
            baselineHRV: max(store.health.dailyMetrics.hrv, 40),
            restingHR: store.health.dailyMetrics.restingHR
        )
        recomputePartner()
        pushAriaTags()
        Task { await refreshPhysiologyFromHealth() }
    }

    /// Pulls wrist temperature, skin or body temperature, resting heart rate, and HRV
    /// already in Health, from whichever device wrote them. The samples stay in
    /// memory. They are not written into the vault. Forge does not add its own sensor.
    func refreshPhysiologyFromHealth() async {
        guard settings.enabled else { return }
        let samples = await ForgeHealthQueries.recentCyclePhysiology(
            store: HealthKitManager.shared.healthStore
        )
        physiologySamples = samples
        recompute(
            readinessHRV: lastReadinessHRV,
            baselineHRV: lastBaselineHRV,
            restingHR: lastRestingHR
        )
    }

    // MARK: HealthKit
}
