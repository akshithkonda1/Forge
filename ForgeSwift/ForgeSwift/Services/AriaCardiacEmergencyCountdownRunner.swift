import AudioToolbox
import Foundation
import UIKit
import ForgeCore

/// iPhone 30-second cardiac check-in. Strong repeating haptics, cancel, and
/// tap-to-call 911. iOS still asks the person to confirm the call.
@MainActor
final class AriaCardiacEmergencyCountdownRunner {
    static let shared = AriaCardiacEmergencyCountdownRunner()

    private(set) var state = AriaCardiacCountdownState()
    private var task: Task<Void, Never>?
    private let feedback = UINotificationFeedbackGenerator()
    var openTel911: () -> Void = { AriaSafetyDialer.dial("911") }

    func start(for emergency: AriaCardiacEmergency, store: AppStore) {
        if state.holdsCountdown(for: emergency.id) { return }
        task?.cancel()
        let started = AriaCardiacEmergencyCountdown.start(emergencyID: emergency.id)
        state = started.state
        store.health.cardiacCountdownRemaining = started.state.remainingSeconds
        playStrongHaptic()
        task = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                let tick = AriaCardiacEmergencyCountdown.tick(self.state)
                self.state = tick.state
                store.health.cardiacCountdownRemaining = tick.state.remainingSeconds
                if tick.shouldPlayHaptic {
                    self.playStrongHaptic()
                }
                if tick.shouldStopHaptics, tick.state.phase == .cancelled {
                    return
                }
                if tick.unresponsiveCountdownExpired {
                    self.expire(store: store)
                    return
                }
            }
        }
    }

    private var releaseLatchWhenAcknowledged = false

    func resetAfterWorkout() {
        if state.phase == .cancelled || state.phase == .idle {
            task?.cancel()
            task = nil
            state = AriaCardiacCountdownState()
            releaseLatchWhenAcknowledged = false
            return
        }
        // Workout ended while the alert is still counting or expired. Keep the
        // current check-in, then drop the latch once the person acknowledges.
        releaseLatchWhenAcknowledged = true
    }

    func cancel(store: AppStore, notifyWatch: Bool = true) {
        task?.cancel()
        task = nil
        let cancelled = AriaCardiacEmergencyCountdown.cancel(state)
        state = cancelled.state
        store.health.cardiacCountdownRemaining = cancelled.state.remainingSeconds
        if notifyWatch, let id = cancelled.state.emergencyID {
            WorkoutActivityCoordinator.shared.sendCardiacCountdownEvent(
                AriaCardiacCountdownLinkEvent(
                    emergencyID: id,
                    kind: AriaCardiacCountdownLinkEvent.cancelKind,
                    remainingSeconds: cancelled.state.remainingSeconds
                ),
                expired: false
            )
        }
        if releaseLatchWhenAcknowledged {
            state = AriaCardiacCountdownState()
            releaseLatchWhenAcknowledged = false
        }
    }

    func handleRemoteCancel(store: AppStore, emergencyID: String) {
        guard store.health.activeCardiacEmergency?.id == emergencyID
            || state.emergencyID == emergencyID else { return }
        cancel(store: store, notifyWatch: false)
        store.acknowledgeCardiacEmergency(notifyWatch: false)
    }

    func handleRemoteExpiry(store: AppStore, emergency: AriaCardiacEmergency?, emergencyID: String? = nil) {
        let id = emergencyID ?? emergency?.id
        guard let id, store.health.activeCardiacEmergency?.id == id || emergency?.id == id else { return }
        if state.phase == .cancelled || state.phase == .expired, state.emergencyID == id { return }
        if let emergency {
            store.activateCardiacEmergency(emergency, presentSheet: true, startCountdown: false)
        } else {
            store.health.cardiacEmergencySheetPresented = store.health.activeCardiacEmergency != nil
        }
        store.health.unacknowledgedCardiacEscalation = true
        task?.cancel()
        expire(store: store, notifyWatch: false, emergencyID: id)
    }

    /// `emergencyID` matters when the Watch's countdown expired and this iPhone
    /// never started one: without it the latch holds nothing, and the next
    /// activation would count down, and open the dialer, a second time.
    private func expire(store: AppStore, notifyWatch: Bool = true, emergencyID: String? = nil) {
        task = nil
        // Remote expiry can arrive before this phone ever started the
        // countdown. Keep the emergency id so a later activate cannot open a
        // second 30-second check-in for the same alert.
        state = AriaCardiacCountdownState(
            phase: .expired,
            remainingSeconds: 0,
            emergencyID: emergencyID ?? state.emergencyID,
            startedAt: state.startedAt
        )
        store.health.cardiacCountdownRemaining = 0
        store.health.unacknowledgedCardiacEscalation = true
        store.health.cardiacEmergencySheetPresented = store.health.activeCardiacEmergency != nil
        openTel911()
        if notifyWatch, let id = state.emergencyID {
            WorkoutActivityCoordinator.shared.sendCardiacCountdownEvent(
                AriaCardiacCountdownLinkEvent(
                    emergencyID: id,
                    kind: AriaCardiacCountdownLinkEvent.expiredKind,
                    remainingSeconds: 0
                ),
                expired: true
            )
        }
    }

    private func playStrongHaptic() {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        feedback.notificationOccurred(.error)
        feedback.prepare()
    }
}
