import Foundation
import HealthKit
import UserNotifications
import ForgeCore

/// HealthKit cardiac observers + the single presenter for an active emergency.
///
/// Quiet mode never suppresses these alerts. Forge never auto-dials 911.
@MainActor
enum AriaCardiacEmergencyCoordinator {

    static let destination = "forge://aria/cardiac"
    static let notificationID = "forge.notif.aria.cardiac.emergency"

    private static var observerQueries: [HKObserverQuery] = []
    private static var anchors: [String: HKQueryAnchor] = [:]
    private static var isObserving = false

    static var cardiacSampleTypes: [HKSampleType] {
        var types: [HKSampleType] = [
            HKCategoryType(.highHeartRateEvent),
            HKCategoryType(.lowHeartRateEvent),
            HKCategoryType(.irregularHeartRhythmEvent),
            HKObjectType.electrocardiogramType(),
        ]
        types.append(HKQuantityType(.atrialFibrillationBurden))
        types.append(HKQuantityType(.oxygenSaturation))
        return types
    }

    static func start(store: AppStore) {
        HealthKitManager.shared.startCardiacEmergencyObservers()
        Task { await refreshFromHealthKit(store: store) }
    }

    static func refreshFromHealthKit(store: AppStore) async {
        let hk = HealthKitManager.shared.healthStore
        for type in cardiacSampleTypes {
            await ingestNewSamples(of: type, store: hk, appStore: store)
        }
    }

    static func handleObserver(type: HKSampleType, store: AppStore) async {
        await ingestNewSamples(of: type, store: HealthKitManager.shared.healthStore, appStore: store)
    }

    static func activate(_ emergency: AriaCardiacEmergency, store: AppStore, presentSheet: Bool = true) {
        let alreadyActive = store.health.activeCardiacEmergency?.id == emergency.id
        store.activateCardiacEmergency(emergency, presentSheet: presentSheet)
        if !alreadyActive {
            Task { await notify(emergency) }
        }
    }

    static func considerWorkoutHistory(
        _ history: [Int],
        ageYears: Int?,
        source: String,
        sessionID: String,
        store: AppStore
    ) {
        guard let emergency = AriaWorkoutCardiacSafety.evaluate(
            history: history,
            ageYears: ageYears,
            source: source,
            sampledAt: Date(),
            sessionID: sessionID
        ) else { return }
        if store.health.activeCardiacEmergency == nil,
           AriaCardiacEmergencyCountdownRunner.shared.state.holdsCountdown(for: emergency.id) {
            return
        }
        activate(emergency, store: store)
    }

    static func resetWorkoutEmergencyLatch() {
        AriaCardiacEmergencyCountdownRunner.shared.resetAfterWorkout()
    }

    static func considerBackendEscalation(
        reasons: [String],
        provenance: AriaVitalProvenance?,
        store: AppStore
    ) {
        let stamp = provenance?.sampledAt ?? Date()
        let facts = provenance ?? AriaVitalProvenance(
            source: "backend-observe",
            sampleCount: 0,
            sampledAt: stamp,
            values: [],
            unit: "event",
            confirmed: true,
            confirmationRule: "Backend emergency monitor confirmed a sustained vitals pattern."
        )
        let emergency = AriaCardiacEmergency(
            id: "backend-\(Int(stamp.timeIntervalSince1970))",
            kind: .backendVitalsEscalation,
            title: "Vitals emergency",
            body: (reasons.isEmpty ? "A confirmed vitals emergency was reported." : reasons.joined(separator: " "))
                + " " + facts.summaryLine,
            honestLimitation: AriaCardiacEmergencyCopy.honestLimitation,
            chatOpener: "A vitals emergency was reported. What should I do?",
            provenance: facts,
            detectedAt: stamp
        )
        activate(emergency, store: store)
    }

    private static func ingestNewSamples(
        of type: HKSampleType,
        store: HKHealthStore,
        appStore: AppStore
    ) async {
        let key = type.identifier
        let anchor = anchors[key]
        let (samples, newAnchor) = await anchoredSamples(type: type, store: store, anchor: anchor)
        if let newAnchor { anchors[key] = newAnchor }
        var seen = loadSeen()
        for sample in samples {
            guard let event = event(from: sample) else { continue }
            var seenSet = Set(seen)
            guard AriaCardiacDeduper.shouldAccept(uuid: event.uuid, seen: seenSet) else {
                continue
            }
            guard let emergency = AriaCardiacEmergencyEvaluator.evaluate(event) else { continue }
            AriaCardiacDeduper.remember(event.uuid, seen: &seen)
            seenSet.insert(event.uuid)
            activate(emergency, store: appStore)
        }
        saveSeen(seen)
        if type == HKQuantityType(.oxygenSaturation) {
            await considerRecentOxygen(store: store, appStore: appStore)
        }
    }

    private static var recentSpO2: [(value: Double, at: Date, uuid: String)] = []

    private static func considerRecentOxygen(store: HKHealthStore, appStore: AppStore) async {
        let samples = await recentOxygenSamples(store: store)
        recentSpO2 = []
        for sample in samples {
            let fraction = sample.quantity.doubleValue(for: .percent())
            let normalized = fraction > 1.5 ? fraction / 100.0 : fraction
            let uuid = sample.uuid.uuidString
            if recentSpO2.contains(where: { $0.uuid == uuid }) { continue }
            recentSpO2.append((normalized, sample.endDate, uuid))
        }
        let window = Array(recentSpO2.suffix(AriaCardiacEmergencyEvaluator.rawSustainedCount))
        guard window.count >= AriaCardiacEmergencyEvaluator.rawSustainedCount else { return }
        guard let latest = window.last else { return }
        var seen = loadSeen()
        guard AriaCardiacDeduper.shouldAccept(uuid: latest.uuid, seen: Set(seen)) else { return }
        let emergency = AriaCardiacEmergencyEvaluator.evaluateRawWindow(
            kind: .sustainedLowSpO2,
            values: window.map(\.value),
            sampledAt: latest.at,
            source: "healthkit-spo2",
            unit: "fraction",
            uuid: latest.uuid
        )
        if let emergency {
            for sample in window {
                AriaCardiacDeduper.remember(sample.uuid, seen: &seen)
            }
            saveSeen(seen)
            activate(emergency, store: appStore)
        }
    }

    private static func recentOxygenSamples(store: HKHealthStore) async -> [HKQuantitySample] {
        await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKQuantityType(.oxygenSaturation),
                predicate: HKQuery.predicateForSamples(
                    withStart: Date().addingTimeInterval(-AriaCardiacFreshness.liveMaxAge),
                    end: nil
                ),
                limit: 8,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: true)]
            ) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(query)
        }
    }

    private static func event(from sample: HKSample) -> AriaCardiacEvent? {
        let source = sample.sourceRevision.source.name
        if let category = sample as? HKCategorySample {
            let kind: AriaCardiacEventKind?
            switch category.categoryType.identifier {
            case HKCategoryTypeIdentifier.highHeartRateEvent.rawValue:
                kind = .highHeartRateEvent
            case HKCategoryTypeIdentifier.lowHeartRateEvent.rawValue:
                kind = .lowHeartRateEvent
            case HKCategoryTypeIdentifier.irregularHeartRhythmEvent.rawValue:
                kind = .irregularHeartRhythmEvent
            default:
                kind = nil
            }
            guard let kind else { return nil }
            return AriaCardiacEvent(
                uuid: category.uuid.uuidString,
                kind: kind,
                sampledAt: category.endDate,
                source: source,
                sampleCount: 1
            )
        }
        if let quantity = sample as? HKQuantitySample,
           quantity.quantityType == HKQuantityType(.oxygenSaturation) {
            return nil
        }
        if let ecg = sample as? HKElectrocardiogram {
            let classification = String(describing: ecg.classification)
            guard AriaCardiacEventKind.isEscalatingECGClassification(classification) else { return nil }
            let kind: AriaCardiacEventKind = .atrialFibrillation
            var values: [Double] = []
            if let hr = ecg.averageHeartRate {
                values = [hr.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))]
            }
            return AriaCardiacEvent(
                uuid: ecg.uuid.uuidString,
                kind: kind,
                sampledAt: ecg.endDate,
                source: source,
                heartRateBPM: values.first,
                ecgClassification: classification,
                sampleCount: 1,
                values: values
            )
        }
        return nil
    }

    private static func anchoredSamples(
        type: HKSampleType,
        store: HKHealthStore,
        anchor: HKQueryAnchor?
    ) async -> ([HKSample], HKQueryAnchor?) {
        await withCheckedContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: type,
                predicate: HKQuery.predicateForSamples(
                    withStart: Date().addingTimeInterval(-AriaCardiacFreshness.watchEventMaxAge),
                    end: nil
                ),
                anchor: anchor,
                limit: HKObjectQueryNoLimit
            ) { _, added, _, newAnchor, _ in
                continuation.resume(returning: (added ?? [], newAnchor))
            }
            store.execute(query)
        }
    }

    private static func notify(_ emergency: AriaCardiacEmergency) async {
        let granted = await ForgeNotificationScheduler.requestAuthorizationIfNeeded(
            promptIfUndetermined: false
        )
        guard granted else { return }
        let last = UserDefaults.standard.object(
            forKey: AriaCardiacDeduper.cooldownKeyPrefix + emergency.kind.rawValue
        ) as? Date
        guard AriaCardiacDeduper.shouldRenotify(lastNotified: last) else { return }
        let content = UNMutableNotificationContent()
        content.title = emergency.title
        content.body = emergency.body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.userInfo = ["destination": destination]
        let request = UNNotificationRequest(
            identifier: notificationID,
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
        UserDefaults.standard.set(
            Date(),
            forKey: AriaCardiacDeduper.cooldownKeyPrefix + emergency.kind.rawValue
        )
    }

    private static func loadSeen() -> [String] {
        UserDefaults.standard.stringArray(forKey: AriaCardiacDeduper.seenKey) ?? []
    }

    private static func saveSeen(_ seen: [String]) {
        UserDefaults.standard.set(seen, forKey: AriaCardiacDeduper.seenKey)
    }
}

extension HealthKitManager {
    func startCardiacEmergencyObservers() {
        AriaCardiacEmergencyCoordinator.startObserversIfNeeded(healthStore: healthStore)
    }
}

extension AriaCardiacEmergencyCoordinator {
    static func startObserversIfNeeded(healthStore: HKHealthStore) {
        guard !isObserving else { return }
        isObserving = true
        for type in cardiacSampleTypes {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                Task { @MainActor in
                    await HealthKitObserverGate.run(
                        observerError: error,
                        work: {
                            if let store = AppStore.cardiacEmergencyHost {
                                await handleObserver(type: type, store: store)
                            }
                        },
                        completion: completion
                    )
                }
            }
            healthStore.execute(query)
            observerQueries.append(query)
            healthStore.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        }
    }
}
