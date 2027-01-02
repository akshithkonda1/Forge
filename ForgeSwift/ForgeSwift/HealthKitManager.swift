import Foundation
import HealthKit
import UIKit
import ForgeCore

// MARK: - Health Data Snapshot

struct HealthDataSnapshot: Identifiable {
    let id = UUID()
    let restingHeartRate: Int?
    let activeCalories: Int?
    let steps: Int?
    let sleepHours: Double?
    let hrv: Double?
    let vo2Max: Double?
    let workoutCount: Int?
    let lastWorkoutDate: Date?
    let timestamp: Date = Date()
    
    var hasData: Bool {
        restingHeartRate != nil || activeCalories != nil || steps != nil || sleepHours != nil || hrv != nil || vo2Max != nil
    }
}

// MARK: - Daily Health Stats (Extended for Lifestyle View)

struct DailyHealthStats: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let steps: Int
    let activeCalories: Int
    let basalCalories: Int
    let totalCalories: Int
    let distanceWalkingRunningMeters: Double
    let distanceCyclingMeters: Double
    let distanceSwimmingMeters: Double
    let flightsClimbed: Double
    let exerciseMinutes: Double
    let standMinutes: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double
    let sugar: Double
    let sodium: Double
    let caffeine: Double
    let water: Double // glasses (display). Source of truth is milliliters from HealthKit.
    let sleepHours: Double
    let restingHeartRate: Double
    let walkingHeartRateAverage: Double
    let heartRateRecoveryOneMinute: Double
    let hrv: Double // Heart Rate Variability in ms
    let vo2Max: Double
    let oxygenSaturation: Double
    let respiratoryRate: Double
    let bodyTemperature: Double
    let bloodPressureSystolic: Double
    let bloodPressureDiastolic: Double
    let walkingSpeed: Double
    let runningSpeed: Double
    let cyclingSpeed: Double
    let runningPower: Double
    let cyclingPower: Double
    
    static var `default`: DailyHealthStats {
        DailyHealthStats(
            date: Date(),
            steps: 0,
            activeCalories: 0,
            basalCalories: 0,
            totalCalories: 0,
            distanceWalkingRunningMeters: 0,
            distanceCyclingMeters: 0,
            distanceSwimmingMeters: 0,
            flightsClimbed: 0,
            exerciseMinutes: 0,
            standMinutes: 0,
            protein: 0,
            carbs: 0,
            fat: 0,
            fiber: 0,
            sugar: 0,
            sodium: 0,
            caffeine: 0,
            water: 0,
            sleepHours: 0,
            restingHeartRate: 0,
            walkingHeartRateAverage: 0,
            heartRateRecoveryOneMinute: 0,
            hrv: 0,
            vo2Max: 0,
            oxygenSaturation: 0,
            respiratoryRate: 0,
            bodyTemperature: 0,
            bloodPressureSystolic: 0,
            bloodPressureDiastolic: 0,
            walkingSpeed: 0,
            runningSpeed: 0,
            cyclingSpeed: 0,
            runningPower: 0,
            cyclingPower: 0
        )
    }
}

// MARK: - Weekly Health Trend

struct WeeklyHealthTrend: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let steps: Int
    let activeCalories: Int
    let sleepHours: Double
    let avgHRV: Double
}

struct MindfulDay: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let minutes: Double
}

// MARK: - Cycle Health Summary

struct CycleHealthSummary: Identifiable, Codable {
    var id = UUID()
    let lastPeriodStart: Date?
    let currentCycleDay: Int?
    let periodDaysInLast90: Int
    let lastFlowLevel: String?
    let hasRecentSpotting: Bool
    let hasCycleDeviation: Bool
    let latestOvulationTestResult: String?
    let latestProgesteroneTestResult: String?
    let latestPregnancyTestResult: String?
    let latestBasalBodyTemperature: Double?
    let menopausalState: String?
    let sexualActivityCountLast90Days: Int
    let lastSexualActivityDate: Date?
    let lastSexualActivityProtectionUsed: Bool?
    let isPregnant: Bool
    let isLactating: Bool
    let hasData: Bool
}

// MARK: - Structured Health records (allergies, meds, conditions, shots, labs, procedures)

enum StructuredHealthKind: String, CaseIterable, Codable, Identifiable {
    case allergy, medication, condition, immunization, lab, procedure, vital

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allergy: return "Allergies"
        case .medication: return "Medications"
        case .condition: return "Conditions"
        case .immunization: return "Immunizations"
        case .lab: return "Lab results"
        case .procedure: return "Procedures"
        case .vital: return "Clinical vitals"
        }
    }

    var symbol: String {
        switch self {
        case .allergy: return "exclamationmark.triangle.fill"
        case .medication: return "pills.fill"
        case .condition: return "heart.text.square.fill"
        case .immunization: return "cross.case.fill"
        case .lab: return "testtube.2"
        case .procedure: return "stethoscope"
        case .vital: return "waveform.path.ecg"
        }
    }

    init?(identifier: HKClinicalTypeIdentifier) {
        switch identifier {
        case .allergyRecord: self = .allergy
        case .medicationRecord: self = .medication
        case .conditionRecord: self = .condition
        case .immunizationRecord: self = .immunization
        case .labResultRecord: self = .lab
        case .procedureRecord: self = .procedure
        default:
            if identifier.rawValue == "HKClinicalTypeIdentifierVitalSignRecord" {
                self = .vital
            } else {
                return nil
            }
        }
    }
}

struct StructuredHealthItem: Identifiable, Codable, Hashable {
    let id: String
    let kind: StructuredHealthKind
    let name: String
    let date: Date
    let source: String
}

struct ClinicalRecordsSummary: Identifiable, Codable {
    var id = UUID()
    let items: [StructuredHealthItem]
    let totalRecordCount: Int
    let recordCountsByType: [String: Int]
    let recentRecordNames: [String]
    let connectedSourceNames: [String]
    let hasData: Bool

    static let empty = ClinicalRecordsSummary(
        items: [],
        totalRecordCount: 0,
        recordCountsByType: [:],
        recentRecordNames: [],
        connectedSourceNames: [],
        hasData: false
    )

    func items(for kind: StructuredHealthKind) -> [StructuredHealthItem] {
        items.filter { $0.kind == kind }
    }

    /// Names only, capped so the prompt stays small.
    func ariaDomain(limit: Int = 12) -> ARIAContextPayload.ClinicalDataDomain {
        func names(_ kind: StructuredHealthKind) -> [String] {
            Array(items(for: kind).map(\.name).prefix(limit))
        }
        return ARIAContextPayload.ClinicalDataDomain(
            allergies: names(.allergy),
            medications: names(.medication),
            conditions: names(.condition),
            immunizations: names(.immunization),
            labResults: names(.lab),
            procedures: names(.procedure),
            vitalSigns: names(.vital)
        )
    }

    /// Compact lines for the local trainer path. Not persisted.
    func ariaConstraintLines(limit: Int = 8) -> [String] {
        StructuredHealthKind.allCases.flatMap { kind in
            items(for: kind).prefix(limit).map { "clinical:\(kind.rawValue):\($0.name)" }
        }
    }
}

// MARK: - Meal Log

struct MealLog: Identifiable, Codable {
    var id = UUID()
    let name: String
    let date: Date
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    
    init(name: String, calories: Double, protein: Double, carbs: Double, fat: Double, date: Date = Date()) {
        self.name = name
        self.date = date
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }
}

// MARK: - Hydration samples (HealthKit is the ledger)

struct WaterLog: Identifiable, Equatable {
    let id: UUID
    let date: Date
    let milliliters: Double
    let sourceName: String
    let isForge: Bool
}

struct DailyWaterTotal: Identifiable, Equatable {
    var id: Date { date }
    let date: Date
    let milliliters: Double
}

// MARK: - HealthKit Manager

@MainActor
class HealthKitManager: ObservableObject {
    static let shared = HealthKitManager()
    
    let healthStore = HKHealthStore()
    @Published var isAuthorized = false
    @Published var authorizationErrorMessage: String?
    /// Shown in Settings when the Health permission request itself fails.
    /// The system error goes to ReliabilityLog, not the screen.
    static let healthAccessFailedMessage =
        "Couldn't connect Apple Health. Check Forge's access in Settings › Health › Data Access & Devices."
    /// A failed write to Apple Health the person should hear about. Shown by
    /// `.forgeHealthWriteToast()`; cleared when it's dismissed or times out.
    @Published var healthWriteNotice: HealthWriteNotice?
    var healthWriteGate = HealthWriteFailureGate()
    
    private let authorizationRequestedKey = "HealthKitAuthorizationRequested"
    /// Overlapping live-status probes. A slower older authorization loop
    /// must not publish `isAuthorized` over a newer result.
    private let liveStatusProbes = HealthKitProbeGeneration()
    let expandedAuthorizationRequestedKey = "HealthKitExpandedAuthorizationRequested"
    let clinicalAuthorizationRequestedKey = "HealthKitClinicalAuthorizationRequested"
    
    // Published health data for real-time updates
    @Published var todayStats: DailyHealthStats?
    @Published var weeklyTrends: [WeeklyHealthTrend] = []
    @Published var mindfulTrend: [MindfulDay] = []
    @Published var cycleSummary: CycleHealthSummary?
    @Published var clinicalSummary: ClinicalRecordsSummary?
    
    @Published var loggedMeals: [MealLog] = []
    /// False until the off-main meal load has merged. A persist in that window
    /// must keep meals already on disk.
    var mealsHydrationFinished = false
    /// Serializes meal reads, writes, and stale deletes.
    nonisolated static let mealsStoreQueue = DispatchQueue(label: "forge.health.meals.store")
    /// Test hook. Nil in production. Called after a stale decode decides to
    /// delete and before the delete, so a test can land a newer persist first.
    nonisolated(unsafe) static var mealsBeforeStaleDeleteForTests: (() -> Void)?
    /// Test hook. Nil in production. Called after the meal load starts and
    /// before the loaded meals are merged, so a test can log a meal mid-load.
    static var suspendHydrationForTests: (() async -> Void)?
    /// Today's dietary-water samples, newest first. HealthKit is the ledger —
    /// Forge-authored drinks and Watch/other-app drinks live in the same list.
    @Published var todayWaterLogs: [WaterLog] = []
    @Published var weeklyWaterMilliliters: [DailyWaterTotal] = []
    @Published var todayWaterMilliliters: Double = 0
    /// Joins overlapping hydration refreshes so one water log fetches once.
    let hydrationRefresh = InFlightCoalescer()
    /// Builds the weekly water collection query. Tests replace this to read
    /// the query `fetchWeeklyWater` would run.
    var weeklyWaterQueryFactory: (Date, Calendar) -> HKStatisticsCollectionQuery? = { now, calendar in
        WeeklyWaterQueryFactory.make(now: now, calendar: calendar)
    }

    /// Remembered Test-Ready water so a later empty HealthKit refresh does
    /// not wipe the ForgeCore pack on a simulator.
    var testReadyHydrationMilliliters: Double?

    private var observerQueries: [HKObserverQuery] = []
    var liveHeartRateQuery: HKQuery?
    private var liveRefreshTask: Task<Void, Never>?
    private var isObserving = false
    /// Last Test-Ready pack successfully written. Persisted so Simulator
    /// relaunch does not delete and rewrite HealthKit.
    var installedTestReadySeed: Int? {
        get {
            TestReadyLaunchPolicy.storedSeed(
                .standard,
                key: TestReadyLaunchPolicy.healthKitInstalledSeedKey
            )
        }
        set {
            TestReadyLaunchPolicy.storeSeed(
                newValue,
                defaults: .standard,
                key: TestReadyLaunchPolicy.healthKitInstalledSeedKey
            )
        }
    }
    /// True while a Test-Ready pack is being deleted/rewritten.
    var isReplacingTestReadyPack = false
    /// Why a Test-Ready HealthKit write failed. Nil when the pack is healthy.
    @Published var lastPackWriteError: String?
    var lastTodayStatsAt: Date?
    var lastWeeklyTrendsAt: Date?
    var lastMindfulTrendAt: Date?
    var lastClinicalAt: Date?
    static let statsTTL: TimeInterval = 60
    static let trendTTL: TimeInterval = 180
    static let clinicalTTL: TimeInterval = 600
    let mealsStorageKey = "HealthKitManager.loggedMeals"
    let mealsStorageDateKey = "HealthKitManager.loggedMealsDate"
    static let forgeWaterMetadataKey = "com.forge.hydration"
    /// Marks samples the Test-Ready pack wrote so we can delete and rewrite
    /// them when the day's session seed changes without touching anyone else's data.
    nonisolated static let testReadyPackMetadataKey = "com.forge.testReadyPack"
    nonisolated static let testReadySessionNameKey = "com.forge.sessionName"
    nonisolated static let testReadyIntensityKey = "com.forge.intensity"
    nonisolated static let testReadyVolumeKey = "com.forge.volume"
    
    private var writeTypes: Set<HKSampleType> { HealthKitAuthorizationPlan.writeTypes }

    /// Allergies, meds, conditions, immunizations, labs, procedures, vitals.
    /// Not notes. Not coverage. Those are PHI we will not ingest.
    static var structuredHealthRecordIdentifiers: [HKClinicalTypeIdentifier] {
        HealthKitAuthorizationPlan.structuredClinicalIdentifiers
    }

    private static var structuredHealthRecordTypes: Set<HKObjectType> {
        HealthKitAuthorizationPlan.clinicalReadTypes
    }
    
    private init() {
        // Home observes `shared` on first paint. Meal JSON and today's cache
        // file used to decode here on the main actor. Hydrate publishes on
        // the main actor after the I/O finishes off it.
        // `lastTodayStatsAt` stays nil, so the first fetch still runs.
        Task { @MainActor in
            await self.hydratePersistedStateOffMain()
        }
    }

    /// Decode persisted meals and today's cache off the main actor, then
    /// publish only if a fresher in-memory value has not already landed.
    func hydratePersistedStateOffMain() async {
        let mealsKey = mealsStorageKey
        let dateKey = mealsStorageDateKey
        async let meals = Task.detached(priority: .utility) {
            HealthKitManager.decodePersistedMeals(mealsKey: mealsKey, dateKey: dateKey)
        }.value
        async let stats = HealthTodayCache.loadOffMain()
        if let suspendHydrationForTests = Self.suspendHydrationForTests {
            await suspendHydrationForTests()
        }
        let loadedMeals = await meals
        let loadedStats = await stats
        loggedMeals = Self.mergeMeals(loaded: loadedMeals, loggedDuringHydration: loggedMeals)
        mealsHydrationFinished = true
        persistMeals()
        if todayStats == nil {
            todayStats = loadedStats
        }
    }

    /// Disk meals first, then meals logged while the load was in flight.
    /// The same id is kept once.
    nonisolated static func mergeMeals(loaded: [MealLog], loggedDuringHydration: [MealLog]) -> [MealLog] {
        var seen = Set<UUID>()
        var merged: [MealLog] = []
        for meal in loaded + loggedDuringHydration where seen.insert(meal.id).inserted {
            merged.append(meal)
        }
        return merged
    }

    
    func isHealthDataAvailable() -> Bool {
        return HKHealthStore.isHealthDataAvailable()
    }
    
    /// Publishes `live` only when `generation` is still the latest probe.
    /// A finish that lost the race leaves `isAuthorized` with the newer value.
    private func applyLiveStatus(generation: UInt64, live: Bool) async -> HealthKitProbeFinish {
        let outcome = await liveStatusProbes.finish(generation: generation, value: live)
        if outcome.applied {
            isAuthorized = outcome.published
        }
        return outcome
    }

    func checkAuthorizationStatus() async -> Bool {
        guard isHealthDataAvailable() else {
            isAuthorized = false
            return false
        }

        // Begin before the off-main write probe. Overlapping checks finish
        // out of order; only the generation that is still latest may publish.
        let generation = await liveStatusProbes.begin()
        let canWrite = await canWriteAnyRequestedType()
        // HealthKit hides read authorization. A shown Allow sheet / UserDefaults
        // `HealthKitAuthorizationRequested` is not a grant — Deny and empty
        // reads must stay offline. Write-sharing or a real sample is live.
        // Onboarding READ-only persist is the extra OR: that key is set only
        // after a completed onboarding request, never from finishAuthorizationRequest.
        let onboardingConnected = UserDefaults.standard.bool(
            forKey: HealthKitOnboardingAuthorization.connectedDefaultsKey
        )
        let cachedReadable = HealthKitLiveEvidence.dailyStatsHaveSamples(todayStats)
        // Launch never calls this until after the first frame. A cache
        // hit skips the store probe; otherwise read samples.
        let readable = cachedReadable ? true : await hasReadableHealthEvidence()
        let live = HealthKitOnboardingAuthorization.isLive(
            canWrite: canWrite,
            hasReadableSamples: readable,
            onboardingConnected: onboardingConnected
        )
        let outcome = await applyLiveStatus(generation: generation, live: live)
        guard outcome.applied else { return isAuthorized }
        if outcome.published {
            startBidirectionalSync()
            startCardiacEmergencyObservers()
        } else {
            stopBidirectionalSync()
            Task { await self.upgradeLiveStatusFromHealthEvidence() }
        }
        return isAuthorized
    }

    /// Sample queries stay off the first-frame path. If they later prove
    /// reads are live, flip authorization without another launch skip.
    private func upgradeLiveStatusFromHealthEvidence() async {
        guard isHealthDataAvailable(), !isAuthorized else { return }
        let probed = await hasReadableHealthEvidence()
        guard probed else { return }
        // Generation starts only once samples exist, so a no-sample upgrade
        // does not invalidate a check that is already in flight.
        let generation = await liveStatusProbes.begin()
        let onboardingConnected = UserDefaults.standard.bool(
            forKey: HealthKitOnboardingAuthorization.connectedDefaultsKey
        )
        let canWrite = await canWriteAnyRequestedType()
        let live = HealthKitOnboardingAuthorization.isLive(
            canWrite: canWrite,
            hasReadableSamples: true,
            onboardingConnected: onboardingConnected
        )
        let outcome = await applyLiveStatus(generation: generation, live: live)
        guard outcome.applied, outcome.published else { return }
        startBidirectionalSync()
        startCardiacEmergencyObservers()
    }

    /// True when today's cached stats or a probe snapshot actually has samples.
    func hasReadableHealthEvidence() async -> Bool {
        if HealthKitLiveEvidence.dailyStatsHaveSamples(todayStats) { return true }
        guard isHealthDataAvailable() else { return false }
        let snap = await fetchRecentSnapshot(requireAuthorization: false)
        return snap?.hasData == true
    }

    /// Cheap write-side grant. Does not probe samples or UserDefaults.
    /// The `authorizationStatus(for:)` loop runs off the main actor: each
    /// call is a synchronous XPC round-trip to healthd (up to 13 write
    /// types), and on the main actor it stalls launch — Launch Stability
    /// caught the main thread busy 2.49s in one cold window (PR #571).
    /// `HKHealthStore` is thread-safe, so the loop runs on a detached task.
    func canWriteAnyRequestedType() async -> Bool {
        guard isHealthDataAvailable() else { return false }
        let store = healthStore
        return await HealthKitWriteAuthorizationProbe.readOffMain {
            Self.probeWriteAuthorization(store: store)
        }
    }

    /// iOS will not re-present Allow once a request has finished.
    /// Probes off the main actor, same as `canWriteAnyRequestedType()`.
    func canPresentAuthorizationSheet() async -> Bool {
        guard isHealthDataAvailable() else { return false }
        guard !UserDefaults.standard.bool(forKey: authorizationRequestedKey) else { return false }
        let store = healthStore
        return await HealthKitWriteAuthorizationProbe.readOffMain {
            Self.probeCanPresentSheet(store: store)
        }
    }

    /// Synchronous authorization-status loops. `nonisolated` so they can run
    /// inside `readOffMain`; `HKHealthStore.authorizationStatus(for:)` is
    /// thread-safe. Never call these from the main actor.
    nonisolated private static func probeWriteAuthorization(store: HKHealthStore) -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let raw = HealthKitAuthorizationPlan.writeTypes.map { type in
            store.authorizationStatus(for: type).rawValue
        }
        return HealthKitWriteAuthorizationProbe.canWrite(statusRawValues: raw)
    }

    nonisolated private static func probeCanPresentSheet(store: HKHealthStore) -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let raw = HealthKitAuthorizationPlan.writeTypes.map { type in
            store.authorizationStatus(for: type).rawValue
        }
        return HealthKitWriteAuthorizationProbe.canPresentSheet(statusRawValues: raw)
    }

    func openAppleHealthSharingDestination() {
        if let healthURL = HealthKitLiveEvidence.appleHealthURL {
            UIApplication.shared.open(healthURL, options: [:]) { opened in
                if !opened, let settings = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(settings)
                }
            }
            return
        }
        if let settings = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(settings)
        }
    }
    
    /// First connect, Medicine Allow, and lifestyle opt-in all use this.
    /// Clinical types are omitted when Health Records are unavailable.
    /// iOS 27 Simulator can report Health Records support; the Info.plist
    /// must include `NSHealthClinicalHealthRecordsShareUsageDescription` or
    /// the bulk sheet aborts. Per-object types (vision Rx) never ride it.
    func requestAuthorization() async throws {
        try await requestFullAppleHealthAuthorization()
    }

    /// ARIA onboarding / Apple Health sync: in-app READ-only Allow sheet.
    /// Empty `toShare`. No Health Records. A completed request (no error)
    /// is persisted as connected so onboarding does not bounce to Health
    /// Sharing just because WRITE status is hidden or samples have not
    /// landed yet.
    func requestOnboardingReadAuthorization() async throws {
        guard isHealthDataAvailable() else {
            authorizationErrorMessage = "Health data is not available on this device."
            throw HealthKitError.notAvailable
        }

        let safeRead = HealthKitAuthorizationPlan.sanitizedReadTypes(
            HealthKitAuthorizationPlan.onboardingReadTypes,
            supportsHealthRecords: false
        )
        let safeShare = HealthKitAuthorizationPlan.onboardingShareTypes
        guard !safeRead.isEmpty else {
            authorizationErrorMessage = "Health data is not available on this device."
            throw HealthKitError.notAvailable
        }
        guard safeShare.isEmpty else {
            authorizationErrorMessage = "Health data is not available on this device."
            throw HealthKitError.notAvailable
        }

        try await presentAuthorization(toShare: safeShare, read: safeRead)
        persistOnboardingReadConnected()
    }

    /// Completed onboarding request = connected. Do not probe WRITE status
    /// or samples — READ grant cannot be queried.
    func persistOnboardingReadConnected() {
        UserDefaults.standard.set(true, forKey: authorizationRequestedKey)
        UserDefaults.standard.set(
            true,
            forKey: HealthKitOnboardingAuthorization.connectedDefaultsKey
        )
        authorizationErrorMessage = nil
        isAuthorized = true
        startBidirectionalSync()
        startCardiacEmergencyObservers()
    }

    var canRequestStructuredRecords: Bool {
        isHealthDataAvailable() && healthStore.supportsHealthRecords()
    }

    var hasStructuredRecordsAccess: Bool {
        UserDefaults.standard.bool(forKey: clinicalAuthorizationRequestedKey)
    }

    func requestFullAppleHealthAuthorization() async throws {
        let includeClinical = canRequestStructuredRecords
        try await requestHealthKitAuthorization(
            toShare: writeTypes,
            read: HealthKitAuthorizationPlan.readTypes(includeClinical: includeClinical),
            requestedKey: authorizationRequestedKey
        )
        UserDefaults.standard.set(true, forKey: expandedAuthorizationRequestedKey)
        if includeClinical {
            UserDefaults.standard.set(true, forKey: clinicalAuthorizationRequestedKey)
        }
    }

    /// Extra share types the simulator Health pack needs (sleep, steps, body
    /// temperature). Production onboarding does not ask to write these.
    /// HRV / resting HR are Apple-only and never ride the share set.
    func requestTestReadyPackAuthorization() async throws {
        try await requestHealthKitAuthorization(
            toShare: writeTypes.union(HealthKitAuthorizationPlan.testReadyPackShareTypes),
            read: HealthKitAuthorizationPlan.readTypes(includeClinical: false),
            requestedKey: authorizationRequestedKey
        )
        UserDefaults.standard.set(true, forKey: expandedAuthorizationRequestedKey)
    }

    func requestExpandedLifestyleAuthorization() async throws {
        try await requestFullAppleHealthAuthorization()
    }

    func requestClinicalRecordsAuthorization() async throws {
        guard canRequestStructuredRecords else {
            authorizationErrorMessage = "Health Records aren't available on this device."
            throw HealthKitError.notAvailable
        }
        try await requestFullAppleHealthAuthorization()
    }

    /// Pull Health into Forge the moment Allow succeeds — profile, records, tags.
    func applyConnectedHealthToForge() async {
        if canRequestStructuredRecords {
            lastClinicalAt = nil
            _ = await fetchClinicalRecordsSummary()
        }
        let profile = await fetchUserProfile()
        AriaContextStore.shared.applyMedicationLayer()
        AriaContextStore.shared.applyHealthConnectTags(
            bloodType: profile?.bloodType,
            hasClinical: hasStructuredRecordsAccess,
            clinicalCount: clinicalSummary?.totalRecordCount ?? 0
        )
    }

    private func requestHealthKitAuthorization(
        toShare shareTypes: Set<HKSampleType>,
        read readTypes: Set<HKObjectType>,
        requestedKey: String
    ) async throws {
        guard isHealthDataAvailable() else {
            authorizationErrorMessage = "Health data is not available on this device."
            throw HealthKitError.notAvailable
        }

        let safeRead = HealthKitAuthorizationPlan.sanitizedReadTypes(
            readTypes,
            supportsHealthRecords: healthStore.supportsHealthRecords()
        )
        let safeShare = HealthKitAuthorizationPlan.sanitizedShareTypes(shareTypes)
        guard !safeRead.isEmpty else {
            authorizationErrorMessage = "Health data is not available on this device."
            throw HealthKitError.notAvailable
        }

        do {
            try await presentAuthorization(toShare: safeShare, read: safeRead)
            await finishAuthorizationRequest(requestedKey: requestedKey)
        } catch {
            // Share-type validation can still fail on some simulators. Read-only
            // never hits `_throwIfAuthorizationDisallowedForSharing`.
            if !safeShare.isEmpty {
                do {
                    try await presentAuthorization(toShare: [], read: safeRead)
                    await finishAuthorizationRequest(requestedKey: requestedKey)
                    return
                } catch {
                    authorizationErrorMessage = Self.healthAccessFailedMessage
                    isAuthorized = false
                    ReliabilityLog.noteFailure(.healthKit, .healthAuthorization, error: error)
                    throw error
                }
            }
            authorizationErrorMessage = Self.healthAccessFailedMessage
            isAuthorized = false
            ReliabilityLog.noteFailure(.healthKit, .healthAuthorization, error: error)
            throw error
        }
    }

    /// Remember that the sheet ran. Do not treat that as Connected — evaluate
    /// write status and readable samples the same way as `checkAuthorizationStatus()`.
    private func finishAuthorizationRequest(requestedKey: String) async {
        UserDefaults.standard.set(true, forKey: requestedKey)
        if requestedKey != authorizationRequestedKey {
            UserDefaults.standard.set(true, forKey: authorizationRequestedKey)
        }
        authorizationErrorMessage = nil
        _ = await checkAuthorizationStatus()
    }

    /// Completion-handler form, always from the main actor. The async overlay
    /// can hop onto the cooperative pool; HealthKit then aborts instead of
    /// showing the Allow sheet. Types are sanitized again here so a future
    /// caller cannot put vision Rx or clinical notes on the bulk sheet.
    private func presentAuthorization(
        toShare shareTypes: Set<HKSampleType>,
        read readTypes: Set<HKObjectType>
    ) async throws {
        let safeRead = HealthKitAuthorizationPlan.sanitizedReadTypes(
            readTypes,
            supportsHealthRecords: healthStore.supportsHealthRecords()
        )
        let safeShare = HealthKitAuthorizationPlan.sanitizedShareTypes(shareTypes)
        guard !safeRead.isEmpty else {
            authorizationErrorMessage = "Health data is not available on this device."
            throw HealthKitError.notAvailable
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            healthStore.requestAuthorization(toShare: safeShare, read: safeRead) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// Distinct HealthKit source names this phone has already seen.
    /// Feeds the device shelf so a wearable that writes to Apple Health
    /// (Oura, Garmin, Watch, …) can appear without a catalog update.
    /// ARIA reads those samples on this iPhone. Forge does not scrape vendor accounts.
    func knownHealthSources() async -> [String] {
        guard isHealthDataAvailable() else { return [] }

        let types: [HKSampleType] = [
            HKQuantityType(.heartRate),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.dietaryWater),
            HKCategoryType(.sleepAnalysis),
            HKObjectType.workoutType(),
        ]

        var names = Set<String>()
        for type in types {
            names.formUnion(await sourceNames(for: type))
        }
        return names.sorted()
    }

    private func sourceNames(for sampleType: HKSampleType) async -> Set<String> {
        await withCheckedContinuation { continuation in
            let query = HKSourceQuery(sampleType: sampleType, samplePredicate: nil) { _, sources, _ in
                continuation.resume(returning: Set((sources ?? []).map(\.name)))
            }
            healthStore.execute(query)
        }
    }
    
    // MARK: - Fetch Recent Snapshot
    
    
    
    
    
    
    
    

    
    

    /// Live HealthKit → Forge. Observer queries fire when Apple Health, Watch,
    /// or another app writes a type we also write, then we re-read the ledger.
    func startBidirectionalSync() {
        guard isAuthorized, !isObserving else { return }
        isObserving = true

        for type in Self.bidirectionalSampleTypes {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
                Task { @MainActor in
                    await self?.handleObserverDelivery(error: error, completion: completion)
                }
            }
            healthStore.execute(query)
            observerQueries.append(query)
            healthStore.enableBackgroundDelivery(for: type, frequency: .immediate) { success, deliveryError in
                if let deliveryError {
                    HealthKitObserverGate.recordBackgroundDeliveryFailure(
                        typeIdentifier: type.identifier,
                        error: deliveryError
                    )
                } else if !success {
                    HealthKitObserverGate.recordBackgroundDeliveryFailure(
                        typeIdentifier: type.identifier,
                        error: nil
                    )
                }
            }
        }
    }

    func stopBidirectionalSync() {
        liveRefreshTask?.cancel()
        liveRefreshTask = nil
        for query in observerQueries {
            healthStore.stop(query)
        }
        observerQueries.removeAll()
        if isObserving {
            for type in Self.bidirectionalSampleTypes {
                healthStore.disableBackgroundDelivery(for: type) { _, _ in }
            }
        }
        isObserving = false
    }

    static let bidirectionalSampleTypes: [HKSampleType] = {
        var types: [HKSampleType] = [
            HKQuantityType(.dietaryWater),
            HKQuantityType(.dietaryEnergyConsumed),
            HKQuantityType(.dietaryProtein),
            HKQuantityType(.dietaryCarbohydrates),
            HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned),
            HKCategoryType(.sleepAnalysis),
            HKWorkoutType.workoutType(),
            HKQuantityType(.bodyTemperature),
            HKQuantityType(.appleSleepingWristTemperature),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
        ]
        if let rmssd = HealthKitHRVQuantity.rmssdTypeIfAvailable {
            types.append(rmssd)
        }
        return types
    }()

    private func performLiveRefresh() async {
        await refreshHydration()
        await AriaHealthRiskBridge.evaluateFromHealthKit(
            quietMode: UserDefaults.standard.bool(forKey: "forge.quiet.mode.v1")
        )
        // Sleep is in `bidirectionalSampleTypes` at `.immediate`. The old
        // handler ignored it (hydration + risk only). A delivered sample
        // is the closest thing iPhone gets to live stage — not EEG.
        if let segment = await ForgeHealthQueries.latestSleepSegment(store: healthStore) {
            await SleepAlarmScheduler.considerDeliveredSleep(
                stage: segment.stage,
                sampleEnd: segment.end
            )
        }
    }

    /// Same path the `HKObserverQuery` handler uses. Tess/BH-15: a revert that
    /// calls `completion()` before refresh must fail tests of this method and
    /// of the call site in `startBidirectionalSync`.
    func handleObserverDelivery(
        error: Error?,
        completion: @escaping () -> Void,
        refresh: (() async throws -> Void)? = nil
    ) async {
        await HealthKitObserverGate.run(
            observerError: error,
            work: {
                if let refresh {
                    try await refresh()
                } else {
                    await self.performObserverRefresh()
                }
            },
            completion: completion
        )
    }

    /// Debounced refresh that the observer awaits before calling completion (BH-15).
    /// Cancels then awaits the prior task: a slow refresh can hold observer
    /// completion past the 350ms debounce (watch launch-stability).
    private func performObserverRefresh() async {
        liveRefreshTask?.cancel()
        let task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self.performLiveRefresh()
        }
        liveRefreshTask = task
        _ = await task.result
    }

    
    
    
    
    
    
    
    
    
    
    
    
    
    
    
    
    

    
    nonisolated static func safeClinicalName(_ record: HKClinicalRecord) -> String {
        let name = record.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Untitled record" : name
    }

    nonisolated static func fetchClinicalRecords(type: HKClinicalType, healthStore: HKHealthStore) async -> [HKClinicalRecord] {
        await withCheckedContinuation { continuation in
            let once = ClinicalQueryResumeOnce<[HKClinicalRecord]>()
            let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: type,
                predicate: nil,
                limit: 40,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, _ in
                once.finish((samples as? [HKClinicalRecord]) ?? []) { continuation.resume(returning: $0) }
            }
            healthStore.execute(query)
        }
    }

    // MARK: - Cycle Health
    

    
    
    
    
    
    
    
    

}

struct SleepNightSample {
    let date: String
    let totalHours: Double
    let deepMinutes: Int
    let remMinutes: Int
    let lightMinutes: Int
    let awakeMinutes: Int
    /// Bounds of the asleep stretch. Nil when a night arrived as a bare
    /// duration with no stage samples to bound — some third-party writers do
    /// exactly that.
    var onset: Date? = nil
    var wake: Date? = nil
    /// Clock-order stage bouts. Empty when the night arrived as duration or totals only.
    var segments: [SleepStageSegment] = []
}

// MARK: - Supporting Types

struct UserHealthProfile {
    let age: Int?
    let dateOfBirth: Date?
    let biologicalSex: String?
    let bloodType: String?
    let weightKg: Double?
    let heightCm: Double?
    let bodyMassIndex: Double?
    let leanBodyMassKg: Double?
    let bodyFatPercentage: Double?
    let restingHeartRate: Int?
    let vo2Max: Double?
    let averageHRV: Double?
    let cycleSummary: CycleHealthSummary?
    let clinicalSummary: ClinicalRecordsSummary?
    
    var hasData: Bool {
        age != nil || dateOfBirth != nil || biologicalSex != nil || bloodType != nil || weightKg != nil || heightCm != nil || bodyMassIndex != nil || leanBodyMassKg != nil || bodyFatPercentage != nil || restingHeartRate != nil || vo2Max != nil || averageHRV != nil || cycleSummary?.hasData == true || clinicalSummary?.hasData == true
    }
}

/// HealthKit can invoke a query handler more than once. Resume the
/// continuation exactly once so a fetch or Test-Ready rewrite cannot crash
/// on that path. Shared by HealthKitManager and HealthKitManager+*.
final class ClinicalQueryResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func finish(_ value: T, _ resume: (T) -> Void) {
        lock.lock()
        if done {
            lock.unlock()
            return
        }
        done = true
        lock.unlock()
        resume(value)
    }
}

/// Honest live/Connected evidence. A shown Allow sheet is not enough.
enum HealthKitLiveEvidence {
    static let appleHealthURL = URL(string: "x-apple-health://")
    static let sharingAfterDeny =
        "iOS won't show the Allow sheet again. Open Health → Sharing and turn Forge on, then come back to resync."

    static func isLive(canWrite: Bool, hasReadableSamples: Bool) -> Bool {
        canWrite || hasReadableSamples
    }

    static func dailyStatsHaveSamples(_ stats: DailyHealthStats?) -> Bool {
        guard let stats else { return false }
        return stats.steps > 0
            || stats.activeCalories > 0
            || stats.sleepHours > 0
            || stats.hrv > 0
            || stats.restingHeartRate > 0
            || stats.vo2Max > 0
    }

    static func reconnectAction(isLive: Bool, canPresentSheet: Bool) -> HealthKitReconnectAction {
        if isLive { return .resync }
        if canPresentSheet { return .requestSheet }
        return .openHealthSharing
    }
}

enum HealthKitReconnectAction: Equatable {
    case resync
    case requestSheet
    case openHealthSharing
}

enum HealthKitError: Error, LocalizedError {
    case notAvailable
    case authorizationDenied
    case dataUnavailable
    case saveFailed
    case saveFailedReason(String)

    var errorDescription: String? {
        switch self {
        case .notAvailable:
            return "Health data is not available on this device."
        case .authorizationDenied:
            return "Apple Health access was not granted."
        case .dataUnavailable:
            return "Apple Health had no samples to read."
        case .saveFailed:
            return "Couldn't save this sample to Apple Health."
        case .saveFailedReason(let reason):
            return reason
        }
    }
}
