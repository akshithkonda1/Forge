import Foundation
import ForgeCore

extension AppStore {
    /// Host used by HealthKit observers that cannot capture AppStore at query setup.
    static weak var cardiacEmergencyHost: AppStore?

    var hasActiveCardiacEmergency: Bool {
        health.activeCardiacEmergency != nil
    }

    func activateCardiacEmergency(
        _ emergency: AriaCardiacEmergency,
        presentSheet: Bool = true,
        startCountdown: Bool = true
    ) {
        let alreadyActive = health.activeCardiacEmergency?.id == emergency.id
        health.activeCardiacEmergency = emergency
        health.cardiacEmergencySheetPresented = presentSheet
        let decision = AriaCardiacEmergencyEvaluator.safetyDecision(
            for: emergency,
            relationshipLevel: AriaContextStore.shared.context.relationshipLevel
        )
        chat.ariaSafetySession = decision.safety
        chat.lastSuggestedActions = decision.suggestedActions
        if startCountdown {
            AriaCardiacEmergencyCountdownRunner.shared.start(for: emergency, store: self)
            if !alreadyActive {
                WorkoutActivityCoordinator.shared.sendCardiacEmergencyToWatch(emergency)
            }
        }
        objectWillChange.send()
    }

    func acknowledgeCardiacEmergency(notifyWatch: Bool = true) {
        AriaCardiacEmergencyCountdownRunner.shared.cancel(store: self, notifyWatch: notifyWatch)
        health.activeCardiacEmergency = nil
        health.cardiacEmergencySheetPresented = false
        health.unacknowledgedCardiacEscalation = false
        if chat.ariaSafetySession?.topic == "cardiac" {
            chat.ariaSafetySession = nil
        }
        objectWillChange.send()
    }

    func handleCardiacEmergencyResponse(_ response: AriaResponse) {
        let action = (response.clientAction ?? "").lowercased()
        let escalate = response.wantsEscalation == true
            || action == "trigger_emergency_sos"
            || response.guidanceBand == AriaSafetyBand.emergency
        guard escalate else { return }
        if let emergency = health.activeCardiacEmergency {
            health.cardiacEmergencySheetPresented = true
            chat.ariaSafetySession = response.safety ?? AriaCardiacEmergencyEvaluator.safetyDecision(for: emergency).safety
            return
        }
        let provenance = response.emergencyProvenance ?? AriaVitalProvenance(
            source: "aria-chat",
            sampleCount: 0,
            sampledAt: Date(),
            values: [],
            unit: "event",
            confirmed: true,
            confirmationRule: "ARIA safety triage requested emergency escalation."
        )
        let emergency = AriaCardiacEmergency(
            id: "aria-\(Int(Date().timeIntervalSince1970))",
            kind: .backendVitalsEscalation,
            title: "Emergency help",
            body: response.message,
            honestLimitation: AriaCardiacEmergencyCopy.honestLimitation,
            chatOpener: response.message,
            provenance: provenance,
            detectedAt: Date()
        )
        activateCardiacEmergency(emergency)
    }
}
