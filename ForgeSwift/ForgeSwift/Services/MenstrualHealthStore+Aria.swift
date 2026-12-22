import Foundation
import Combine
import HealthKit
import ActivityKit
import ForgeCore

extension MenstrualHealthStore {

    func pushAriaTags() {
        if settings.enabled, settings.shareWithAria {
            AriaContextStore.shared.applyCycleSnapshot(snapshot)
            AriaContextStore.shared.applyPeriodCoachingPreferences(coachingPreferences)
        } else {
            AriaContextStore.shared.clearCycleTags()
        }
        let ariaPeople: [(SupportedPerson, MenstrualCycleSnapshot)] = consentedPeople.compactMap { person in
            guard person.settings.shareWithAria else { return nil }
            return (person, personSnapshots[person.id] ?? .empty)
        }
        AriaContextStore.shared.applySupportedPeople(ariaPeople)
    }

    // MARK: Persist

    /// Refresh evaluation + local ARIA brief after a user action label.
    func refreshAnalyst(lastAction: String? = nil, isPartner: Bool = false) {
        let snap = isPartner ? partnerSnapshot : snapshot
        let set = isPartner
            ? MenstrualTrackingSettings(
                enabled: partnerSettings.enabled,
                shareWithAria: partnerSettings.shareWithAria,
                averageCycleOverride: partnerSettings.averageCycleOverride,
                averagePeriodOverride: partnerSettings.averagePeriodOverride,
                typicalLutealDays: partnerSettings.typicalLutealDays,
                usesHormonalContraception: partnerSettings.usesHormonalContraception,
                notes: partnerSettings.notes,
                highAccuracyMode: false,
                confirmedPeriodEndDayKey: partnerSettings.confirmedPeriodEndDayKey
            )
            : settings
        let logSet = isPartner ? partnerLogs : logs
        let eval = CycleDataEvaluator.evaluate(
            snapshot: snap,
            settings: set,
            logs: logSet,
            feedback: isPartner ? [] : predictionFeedback,
            lastAction: lastAction,
            isPartner: isPartner
        )
        lastEvaluation = eval
        lastAriaBrief = CycleAriaAnalyst.localBrief(
            evaluation: eval,
            snapshot: snap,
            lastAction: lastAction,
            isPartner: isPartner
        )
    }

    func ariaChatPromptForCycle(isPartner: Bool = false) -> String? {
        if isPartner {
            if case .shared(_, let ownerName, let role, let digest, let guidance) = partnerSharedAccessState {
                return """
                Partner support coaching request for \(ownerName) (\(role.label)). \
                Use ONLY these redacted digest facts — do not ask for or invent fertility, ovulation, flow, or symptom details: \
                supportPhase=\(digest.phase.rawValue), energy=\(digest.energy.rawValue), \
                extraThoughtfulnessHelps=\(digest.extraThoughtfulnessHelps), \
                periodFinished=\(digest.periodFinished). \
                Guidance seed: \(guidance) \
                Give two warm, practical ways to show up today. End with a one-line lifestyle disclaimer.
                """
            }
            guard partnerSettings.shareWithAria,
                  partnerSettings.enabled,
                  partnerSettings.consentAcknowledged else { return nil }
            let ctx = CycleAriaAnalyst.makeContext(
                snapshot: partnerSnapshot,
                evaluation: lastEvaluation,
                settings: settings,
                lastAction: nil,
                isPartner: true,
                preferLighterTraining: coachingPreferences.preferLighterTraining,
                recoveryBias: coachingPreferences.recoveryBias
            )
            return CycleAriaAnalyst.chatPrompt(context: ctx, evaluation: lastEvaluation)
        }
        guard settings.shareWithAria else { return nil }
        let ctx = CycleAriaAnalyst.makeContext(
            snapshot: snapshot,
            evaluation: lastEvaluation,
            settings: settings,
            lastAction: nil,
            isPartner: false,
            preferLighterTraining: coachingPreferences.preferLighterTraining,
            recoveryBias: coachingPreferences.recoveryBias
        )
        return CycleAriaAnalyst.chatPrompt(context: ctx, evaluation: lastEvaluation)
    }

    /// Refresh `predictiveForecast` using the calibrated Python `POST /cycle/predict`
    /// endpoint (when ARIA sharing is on and the device is online/authenticated),
    /// with an immediate deterministic on-device fallback so UI never blocks or blanks.
    func refreshPredictiveForecast() async {
        guard settings.enabled, snapshot.trackingEnabled else {
            forecastRefreshTask?.cancel()
            forecastRefreshTask = nil
            predictiveForecast = nil
            isLoadingForecast = false
            return
        }

        let local = CycleAriaAnalyst.localPredictiveForecast(
            snapshot: snapshot,
            settings: settings,
            logs: logs,
            readinessHRV: lastReadinessHRV,
            baselineHRV: lastBaselineHRV,
            restingHR: lastRestingHR,
            physiology: physiologySamples
        )
        predictiveForecast = local

        guard settings.shareWithAria else {
            isLoadingForecast = false
            return
        }

        let generation = cyclePublishGeneration
        let request = CycleAriaAnalyst.makePredictRequest(
            snapshot: snapshot,
            settings: settings,
            logs: logs,
            readinessHRV: lastReadinessHRV,
            baselineHRV: lastBaselineHRV,
            restingHR: lastRestingHR,
            physiology: physiologySamples
        )
        isLoadingForecast = true
        let remote = await AriaService.shared.predictCycleRhythm(request)
        guard generation == cyclePublishGeneration, settings.enabled else {
            isLoadingForecast = false
            return
        }
        if let remote {
            predictiveForecast = remote
        }
        isLoadingForecast = false
    }

    /// Warm, personalized Cycle Health greeting tailored to the owner's name,
    /// time of day, and personal focus priority.
    func personalGreeting(for profile: UserProfile, now: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        let prefix: String
        switch hour {
        case 5..<12:  prefix = "Good morning"
        case 12..<17: prefix = "Good afternoon"
        default:      prefix = "Good evening"
        }
        let chosenName = settings.personalGreetingName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackFirst = profile.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
            .first
            .map(String.init)
        let name = (chosenName?.isEmpty == false) ? chosenName : fallbackFirst
        if let name, !name.isEmpty {
            return "\(prefix), \(name)"
        }
        return prefix
    }

    var trainingPrescription: CycleTrainingPrescription {
        CycleGoalCoach.prescribe(
            goal: settings.lifestyleGoal,
            phaseRaw: snapshot.phase.rawValue,
            isBleeding: snapshot.isCurrentlyBleeding || snapshot.stage == .period,
            periodFinishedRecently: snapshot.stage == .postPeriod,
            preferLighterTraining: coachingPreferences.preferLighterTraining,
            recoveryBias: coachingPreferences.recoveryBias,
            highAccuracy: settings.highAccuracyMode,
            periodStyle: settings.periodTrainingStyle
        )
    }
}
