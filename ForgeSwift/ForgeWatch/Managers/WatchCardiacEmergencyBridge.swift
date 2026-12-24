import Foundation
import HealthKit
import UserNotifications
import WatchKit
import ForgeCore

/// Watch-side cardiac observers, 30-second haptic check-in, and workout safety.
/// Quiet mode does not apply. Forge never silently auto-dials 911.
@MainActor
enum WatchCardiacEmergencyBridge {
    private static var observerQueries: [HKObserverQuery] = []
    private static var isObserving = false
    private static var seen: [String] = UserDefaults.standard.stringArray(forKey: AriaCardiacDeduper.seenKey) ?? []
    private static var countdownTask: Task<Void, Never>?

    static var cardiacSampleTypes: [HKSampleType] {
        [
            HKCategoryType(.highHeartRateEvent),
            HKCategoryType(.lowHeartRateEvent),
            HKCategoryType(.irregularHeartRhythmEvent),
            HKObjectType.electrocardiogramType(),
            HKQuantityType(.oxygenSaturation),
        ]
    }

    static func startObservers(store: HKHealthStore) {
        guard !isObserving else { return }
        isObserving = true
        for type in cardiacSampleTypes {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                Task { @MainActor in
                    await HealthKitObserverGate.run(
                        observerError: error,
                        work: { await refresh(store: store) },
                        completion: completion
                    )
                }
            }
            store.execute(query)
            observerQueries.append(query)
            store.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        }
        Task { await refresh(store: store) }
    }

    static func ageYears() -> Int? {
        let store = HKHealthStore()
        guard let components = try? store.dateOfBirthComponents(),
              let birth = Calendar.current.date(from: components) else { return nil }
        return Calendar.current.dateComponents([.year], from: birth, to: Date()).year
    }

    static func considerWorkoutHistory(
        _ history: [Int],
        ageYears: Int?,
        sampledAt: Date,
        sessionID: String
    ) {
        guard let emergency = AriaWorkoutCardiacSafety.evaluate(
            history: history,
            ageYears: ageYears,
            source: "watch-workout",
            sampledAt: sampledAt,
            sessionID: sessionID
        ) else { return }
        if WatchCardiacEmergencyStore.shared.active == nil,
           WatchCardiacEmergencyStore.shared.countdown.holdsCountdown(for: emergency.id) {
            return
        }
        present(emergency)
    }

    static func refresh(store: HKHealthStore) async {
        for type in cardiacSampleTypes {
            let samples = await recentSamples(type: type, store: store)
            for sample in samples {
                guard let event = event(from: sample) else { continue }
                guard AriaCardiacDeduper.shouldAccept(uuid: event.uuid, seen: Set(seen)) else {
                    continue
                }
                guard let emergency = AriaCardiacEmergencyEvaluator.evaluate(event) else { continue }
                AriaCardiacDeduper.remember(event.uuid, seen: &seen)
                UserDefaults.standard.set(seen, forKey: AriaCardiacDeduper.seenKey)
                present(emergency)
            }
        }
        await considerRecentOxygen(store: store)
    }

    private static var recentSpO2: [(value: Double, at: Date, uuid: String)] = []

    private static func considerRecentOxygen(store: HKHealthStore) async {
        let samples = await recentSamples(
            type: HKQuantityType(.oxygenSaturation),
            store: store,
            maxAge: AriaCardiacFreshness.liveMaxAge
        )
        recentSpO2 = []
        for sample in samples.reversed() {
            guard let quantity = sample as? HKQuantitySample else { continue }
            guard AriaCardiacFreshness.isFresh(quantity.endDate, maxAge: AriaCardiacFreshness.liveMaxAge) else {
                continue
            }
            let raw = quantity.quantity.doubleValue(for: .percent())
            let fraction = raw > 1.5 ? raw / 100.0 : raw
            let uuid = quantity.uuid.uuidString
            if recentSpO2.contains(where: { $0.uuid == uuid }) { continue }
            recentSpO2.append((fraction, quantity.endDate, uuid))
        }
        let window = Array(recentSpO2.suffix(AriaCardiacEmergencyEvaluator.rawSustainedCount))
        guard window.count >= AriaCardiacEmergencyEvaluator.rawSustainedCount, let latest = window.last else { return }
        guard AriaCardiacDeduper.shouldAccept(uuid: latest.uuid, seen: Set(seen)) else { return }
        if let emergency = AriaCardiacEmergencyEvaluator.evaluateRawWindow(
            kind: .sustainedLowSpO2,
            values: window.map(\.value),
            sampledAt: latest.at,
            source: "watch-spo2",
            unit: "fraction",
            uuid: latest.uuid
        ) {
            for sample in window {
                AriaCardiacDeduper.remember(sample.uuid, seen: &seen)
            }
            UserDefaults.standard.set(seen, forKey: AriaCardiacDeduper.seenKey)
            present(emergency)
        }
    }

    static func present(_ emergency: AriaCardiacEmergency) {
        let alreadyActive = WatchCardiacEmergencyStore.shared.active?.id == emergency.id
        WatchCardiacEmergencyStore.shared.active = emergency
        if !alreadyActive {
            Task { await notify(emergency) }
        }
        if !alreadyActive || !PhoneLinkService.shared.hasDeliveredCardiacEmergency(emergency.id) {
            PhoneLinkService.shared.sendCardiacEmergency(emergency)
        }
        startCountdown(for: emergency)
    }

    private static var releaseLatchWhenAcknowledged = false

    static func resetAfterWorkout() {
        let phase = WatchCardiacEmergencyStore.shared.countdown.phase
        if phase == .cancelled || phase == .idle {
            countdownTask?.cancel()
            countdownTask = nil
            WatchCardiacEmergencyStore.shared.countdown = AriaCardiacCountdownState()
            releaseLatchWhenAcknowledged = false
            return
        }
        releaseLatchWhenAcknowledged = true
    }

    static func startCountdown(for emergency: AriaCardiacEmergency) {
        if WatchCardiacEmergencyStore.shared.countdown.holdsCountdown(for: emergency.id) {
            return
        }
        countdownTask?.cancel()
        let started = AriaCardiacEmergencyCountdown.start(emergencyID: emergency.id)
        WatchCardiacEmergencyStore.shared.countdown = started.state
        playStrongHaptic(toggle: false)
        countdownTask = Task { @MainActor in
            var hapticToggle = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                let tick = AriaCardiacEmergencyCountdown.tick(WatchCardiacEmergencyStore.shared.countdown)
                WatchCardiacEmergencyStore.shared.countdown = tick.state
                if tick.shouldPlayHaptic {
                    hapticToggle.toggle()
                    playStrongHaptic(toggle: hapticToggle)
                }
                if tick.shouldStopHaptics {
                    return
                }
                if tick.unresponsiveCountdownExpired {
                    expireCountdown()
                    return
                }
            }
        }
    }

    static func cancelCountdown(notifyPhone: Bool = true) {
        countdownTask?.cancel()
        countdownTask = nil
        let cancelled = AriaCardiacEmergencyCountdown.cancel(WatchCardiacEmergencyStore.shared.countdown)
        WatchCardiacEmergencyStore.shared.countdown = cancelled.state
        WatchCardiacEmergencyStore.shared.active = nil
        if notifyPhone, let id = cancelled.state.emergencyID {
            PhoneLinkService.shared.sendCardiacCountdownEvent(
                AriaCardiacCountdownLinkEvent(
                    emergencyID: id,
                    kind: AriaCardiacCountdownLinkEvent.cancelKind,
                    remainingSeconds: cancelled.state.remainingSeconds
                ),
                expired: false
            )
        }
        if releaseLatchWhenAcknowledged {
            WatchCardiacEmergencyStore.shared.countdown = AriaCardiacCountdownState()
            releaseLatchWhenAcknowledged = false
        }
    }

    static func handleRemoteCancel(emergencyID: String) {
        guard WatchCardiacEmergencyStore.shared.active?.id == emergencyID
            || WatchCardiacEmergencyStore.shared.countdown.emergencyID == emergencyID else {
            return
        }
        cancelCountdown(notifyPhone: false)
    }

    static func handleRemoteExpiry(emergencyID: String) {
        guard WatchCardiacEmergencyStore.shared.active?.id == emergencyID else { return }
        let phase = WatchCardiacEmergencyStore.shared.countdown.phase
        if phase == .cancelled || phase == .expired { return }
        countdownTask?.cancel()
        countdownTask = nil
        var state = WatchCardiacEmergencyStore.shared.countdown
        state.phase = .expired
        state.remainingSeconds = 0
        state.emergencyID = emergencyID
        WatchCardiacEmergencyStore.shared.countdown = state
        WatchCardiacEmergencyStore.shared.unacknowledgedEscalation = true
        dial911()
    }

    static func dial911() {
        guard let url = URL(string: "tel:911") else { return }
        WKApplication.shared().openSystemURL(url)
    }

    private static func expireCountdown() {
        countdownTask = nil
        dial911()
        if let emergency = WatchCardiacEmergencyStore.shared.active {
            PhoneLinkService.shared.sendCardiacCountdownEvent(
                AriaCardiacCountdownLinkEvent(
                    emergencyID: emergency.id,
                    kind: AriaCardiacCountdownLinkEvent.expiredKind,
                    remainingSeconds: 0
                ),
                expired: true
            )
            PhoneLinkService.shared.sendCardiacEmergency(emergency)
        }
        WatchCardiacEmergencyStore.shared.unacknowledgedEscalation = true
    }

    private static func playStrongHaptic(toggle: Bool) {
        WKInterfaceDevice.current().play(toggle ? .failure : .notification)
    }

    private static func notify(_ emergency: AriaCardiacEmergency) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        } else if settings.authorizationStatus == .denied {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = emergency.title
        content.body = emergency.body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let request = UNNotificationRequest(
            identifier: "forge.watch.cardiac.emergency",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
        UserDefaults.standard.set(
            Date(),
            forKey: AriaCardiacDeduper.cooldownKeyPrefix + emergency.kind.rawValue
        )
    }

    private static func recentSamples(
        type: HKSampleType,
        store: HKHealthStore,
        maxAge: TimeInterval = AriaCardiacFreshness.watchEventMaxAge
    ) async -> [HKSample] {
        await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: HKQuery.predicateForSamples(
                    withStart: Date().addingTimeInterval(-maxAge),
                    end: nil
                ),
                limit: 8,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            ) { _, samples, _ in
                continuation.resume(returning: samples ?? [])
            }
            store.execute(query)
        }
    }

    private static func event(from sample: HKSample) -> AriaCardiacEvent? {
        let source = sample.sourceRevision.source.name
        if let category = sample as? HKCategorySample {
            let kind: AriaCardiacEventKind?
            switch category.categoryType.identifier {
            case HKCategoryTypeIdentifier.highHeartRateEvent.rawValue: kind = .highHeartRateEvent
            case HKCategoryTypeIdentifier.lowHeartRateEvent.rawValue: kind = .lowHeartRateEvent
            case HKCategoryTypeIdentifier.irregularHeartRhythmEvent.rawValue: kind = .irregularHeartRhythmEvent
            default: kind = nil
            }
            guard let kind else { return nil }
            return AriaCardiacEvent(
                uuid: category.uuid.uuidString,
                kind: kind,
                sampledAt: category.endDate,
                source: source
            )
        }
        if let ecg = sample as? HKElectrocardiogram {
            let classification = String(describing: ecg.classification)
            guard AriaCardiacEventKind.isEscalatingECGClassification(classification) else { return nil }
            return AriaCardiacEvent(
                uuid: ecg.uuid.uuidString,
                kind: .atrialFibrillation,
                sampledAt: ecg.endDate,
                source: source,
                ecgClassification: classification
            )
        }
        return nil
    }
}

@MainActor
@Observable
final class WatchCardiacEmergencyStore {
    static let shared = WatchCardiacEmergencyStore()
    var active: AriaCardiacEmergency?
    var countdown = AriaCardiacCountdownState()
    var unacknowledgedEscalation = false
}
