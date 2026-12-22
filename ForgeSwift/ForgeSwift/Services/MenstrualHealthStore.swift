import Foundation
import Combine
import HealthKit
import ActivityKit
import ForgeCore

/// Persists cycle logs, syncs HealthKit menstrual signals, exposes engine snapshot.
/// Also holds **people you support** (partner, daughter, family) — never written
/// to the user's HealthKit and never written to iCloud.
@MainActor
final class MenstrualHealthStore: ObservableObject {
    static let shared = MenstrualHealthStore()

    @Published var settings: MenstrualTrackingSettings
    @Published var logs: [CycleDayLog]
    @Published var snapshot: MenstrualCycleSnapshot
    /// Bumped by `installSnapshot`. Deferred side effects write only while
    /// they still own this generation.
    var cyclePublishGeneration: UInt64 = 0

    /// Every person this user supports. First-class — partner and daughter
    /// are separate rows, not a costume on one slot.
    @Published var supportedPeople: [SupportedPerson]
    @Published var selectedPersonId: String?
    @Published var personSnapshots: [String: MenstrualCycleSnapshot]
    @Published var personBriefs: [String: PartnerSupportBrief]

    /// Selected person, mirrored so existing UI and ARIA call sites keep working.
    @Published private(set) var partnerSettings: PartnerCycleSettings
    @Published private(set) var partnerLogs: [CycleDayLog]
    @Published private(set) var partnerSnapshot: MenstrualCycleSnapshot
    @Published private(set) var partnerSupportBrief: PartnerSupportBrief?

    @Published var lastSyncAt: Date?
    @Published var isSyncing = false
    @Published var accuracyReport: CycleAccuracyReport = .empty
    @Published var predictionFeedback: [CyclePredictionFeedback] = []
    /// Frozen forecasts scored on actual starts (honest MAE).
    @Published var forecastArchive: [CycleForecastRecord] = []
    @Published var lastEvaluation: CycleDataEvaluation = .empty
    @Published var lastAriaBrief: CycleAriaAnalyst.Brief?
    /// Calibrated predictive forecast from `POST /cycle/predict` with deterministic on-device fallback.
    @Published var predictiveForecast: CyclePredictiveForecast?
    @Published var isLoadingForecast = false
    var forecastRefreshTask: Task<Void, Never>?
    @Published var lastTeachingMessage: String?
    /// Last live next-period median we advertised (cache; archive is source of truth).
    @Published var lastAdvertisedNextPeriodMedian: String?
    /// Short toast after model auto-corrects (cleared by UI).
    @Published var lastModelUpdateMessage: String?
    /// Period-end feedback history + continuously learned coaching preferences.
    @Published var periodEndFeedbacks: [PeriodEndFeedback] = []
    @Published var coachingPreferences: PeriodCoachingPreferences = .neutral
    /// Pending episode metadata after logPeriodEnd — UI presents feedback sheet.
    @Published var pendingPeriodEndEpisode: PeriodEpisode?

    /// Keychain-wrapped archive. Live state + rolling 12-month clinician boxes.
    var cycleVault: CycleVault
    @Published var vaultSaveError: String?
    @Published var cycleUnlockedThisSession: Bool = false
    var vaultPersistTask: Task<Void, Never>?
    var lastWrittenVaultState: CycleVaultLiveState?
    /// HealthKit physiology for the current process. Not written to the vault.
    var physiologySamples: [CyclePhysiologySample] = []

    /// On-device workout scaling. Off until the owner shares cycle with ARIA.
    var trainingSnapshot: MenstrualCycleSnapshot? {
        guard settings.enabled, settings.shareWithAria, snapshot.trackingEnabled else { return nil }
        return snapshot
    }
    var lastReadinessHRV: Int?
    var lastBaselineHRV: Int?
    var lastRestingHR: Int?

    /// ~24 months of daily logs.
    static let maxRetainedLogs = 800

    // MARK: - Persistence surface
    //
    // Everything from here to `persistCoachingPrefs` is internal rather than
    // private, and that is a language constraint rather than a preference:
    // `private` in Swift means "this file", and the store's behaviour no longer
    // lives in one file. Swift has no access level between `private` and
    // module-wide, so splitting a class across files necessarily widens whatever
    // its parts share. Nothing outside this store should call any of it.
    let defaults = UserDefaults.standard
    let settingsKey = "forge.menstrual.settings.v1"
    let logsKey = "forge.menstrual.logs.v1"
    let partnerSettingsKey = "forge.menstrual.partner.settings.v1"
    let partnerLogsKey = "forge.menstrual.partner.logs.v1"
    let peopleKey = "forge.menstrual.people.v2"
    let selectedPersonKey = "forge.menstrual.selectedPerson.v2"
    let feedbackKey = "forge.menstrual.prediction.feedback.v1"
    let forecastKey = "forge.menstrual.forecast.archive.v1"
    let advertisedKey = "forge.menstrual.advertised.next.v1"
    let quietSyncKey = "forge.menstrual.quiet.sync.at"
    let flowAnchorKey = "forge.menstrual.hk.flow.anchor.v1"
    let periodEndFeedbackKey = "forge.menstrual.period.end.feedback.v1"
    let coachingPrefsKey = "forge.menstrual.coaching.prefs.v1"
    let cycleRelevantKey = "forge.menstrual.surface.relevant.v1"
    /// Stops a wipe from being immediately overwritten by the tester seed.
    let testReadySeededKey = "forge.menstrual.testReady.seeded.v1"
    let testReadyCycleSeedKey = "forge.menstrual.testReady.seed.v1"
    let testReadyWipeBlockKey = "forge.menstrual.testReady.wipeBlock.v1"

    private init() {
        settings = .default
        logs = []
        supportedPeople = []
        selectedPersonId = nil
        partnerSettings = .default
        partnerLogs = []
        personSnapshots = [:]
        personBriefs = [:]
        snapshot = .empty
        partnerSnapshot = .empty
        partnerSupportBrief = nil
        cycleVault = Self.makeVault()
        vaultSaveError = nil
        loadFromVaultOrLegacy()
        recompute()
        recomputePartner()
    }

    // MARK: Settings

    func persistSettings() { persistVault() }

    func persistLogs() { persistVault() }

    func persistPeople() { persistVault() }

    func persistSelectedPerson() {
        persistVault()
    }

    func persistFeedback() { persistVault() }

    func persistForecasts() { persistVault() }

    func persistPeriodEndFeedback() { persistVault() }

    func persistCoachingPrefs() { persistVault() }

    // MARK: - Dual View & Personalization

    /// Active viewing mode for women / cycle owners (`.aiPowered` vs `.clinical`).
    var personalViewMode: CyclePersonalViewMode {
        get { settings.personalViewMode }
        set { setPersonalViewMode(newValue) }
    }

    func setPersonalViewMode(_ mode: CyclePersonalViewMode) {
        guard settings.personalViewMode != mode else { return }
        var s = settings
        s.personalViewMode = mode
        settings = s
        persistSettings()
    }

    /// Owner's personal focus priority for Cycle Health greetings & highlights.
    var personalFocus: CyclePersonalFocus {
        get { settings.personalFocus }
        set { setPersonalFocus(newValue) }
    }

    func setPersonalFocus(_ focus: CyclePersonalFocus) {
        guard settings.personalFocus != focus else { return }
        var s = settings
        s.personalFocus = focus
        settings = s
        persistSettings()
    }

    func setPersonalGreetingName(_ name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
        guard settings.personalGreetingName != normalized else { return }
        var s = settings
        s.personalGreetingName = normalized
        settings = s
        persistSettings()
    }

    func isSectionVisible(_ section: CyclePersonalSection) -> Bool {
        settings.isSectionVisible(section)
    }

    var visibleSections: [CyclePersonalSection] {
        settings.visibleSections
    }

    func setSection(_ section: CyclePersonalSection, visible: Bool) {
        var s = settings
        if visible {
            s.hiddenSections.remove(section)
        } else {
            s.hiddenSections.insert(section)
        }
        guard s.hiddenSections != settings.hiddenSections else { return }
        settings = s
        persistSettings()
    }

    func toggleSection(_ section: CyclePersonalSection) {
        setSection(section, visible: !isSectionVisible(section))
    }

    func resetVisibleSections() {
        guard !settings.hiddenSections.isEmpty else { return }
        var s = settings
        s.hiddenSections = []
        settings = s
        persistSettings()
    }

    // MARK: - Access Role & Strict Partner-Shared Privacy Boundary

    /// True when this user accesses Cycle Health strictly in supporter / partner mode
    /// (male or non-cycling profile without personal cycle tracking enabled).
    ///
    /// Supporter-only users MUST NEVER see unshared personal logs or predictions —
    /// only explicitly shared `PartnerCycleDigest` data when she shares it.
    func isPartnerOnlySupporter(for profile: UserProfile) -> Bool {
        !settings.enabled
            && profile.gender != .female
            && profile.biologicalSex?.cycleAutoEnabled != true
    }

    /// Resolved access role for Cycle Health UI presentation.
    func accessRole(for profile: UserProfile) -> CycleAccessRole {
        isPartnerOnlySupporter(for: profile) ? .supporter : .personal
    }

    /// True only when personal cycle tracking is enabled and the user is not in
    /// supporter-only mode.
    func canViewPersonalCycleData(for profile: UserProfile) -> Bool {
        settings.enabled && !isPartnerOnlySupporter(for: profile)
    }

    /// Active (non-paused) digests explicitly shared with this user by a partner/owner.
    var activeSharedPartnerDigests: [PartnerCycleSharing.ReceivedDigest] {
        PartnerCycleSharing.shared.receivedDigests.filter { $0.digest.phase != .unknown }
    }

    /// True ONLY when at least one partner has explicitly shared a live (non-paused) digest.
    var hasSharedPartnerDigest: Bool {
        !activeSharedPartnerDigests.isEmpty
    }

    /// Strict read-only state for what a male / supporter user may view on the Cycle Health
    /// page. Reads ONLY from `PartnerCycleSharing.shared.receivedDigests` — never from
    /// unshared local logs or predictions.
    var partnerSharedAccessState: PartnerSharedAccessState {
        partnerSharedAccessState(selectedOwnerID: nil)
    }

    func partnerSharedAccessState(selectedOwnerID: String?) -> PartnerSharedAccessState {
        let received = PartnerCycleSharing.shared.receivedDigests
        guard !received.isEmpty else { return .waitingForShare }

        let target: PartnerCycleSharing.ReceivedDigest = {
            if let ownerID = selectedOwnerID,
               let match = received.first(where: { $0.id == ownerID }) {
                return match
            }
            if let active = received.first(where: { $0.digest.phase != .unknown }) {
                return active
            }
            return received[0]
        }()

        if target.digest.phase == .unknown {
            return .sharingPaused(ownerName: target.ownerName)
        }
        return .shared(
            id: target.id,
            ownerName: target.ownerName,
            role: target.role,
            digest: target.digest,
            ariaPartnerGuidance: CycleAriaAnalyst.partnerGuidance(for: target.digest)
        )
    }

    /// Account deletion. Removes logs, people you support, and the encrypted vault.
    func eraseForAccountDeletion() {
        forecastRefreshTask?.cancel()
        forecastRefreshTask = nil
        predictiveForecast = nil
        isLoadingForecast = false
        supportedPeople = []
        selectedPersonId = nil
        partnerLogs = []
        partnerSettings = .default
        wipeSelfCycleData(includingSettings: true)
        wipeVaultArchives()
        clearLegacyUserDefaults()
        syncSelectedProjection()
    }

    func syncSelectedProjection() {
        if let person = selectedPerson {
            partnerSettings = person.settings
            partnerLogs = person.logs
            partnerSnapshot = personSnapshots[person.id] ?? .empty
            partnerSupportBrief = personBriefs[person.id]
        } else {
            partnerSettings = .default
            partnerLogs = []
            partnerSnapshot = .empty
            partnerSupportBrief = nil
        }
    }

    static func loadPeople(
        defaults: UserDefaults,
        peopleKey: String,
        selectedPersonKey: String,
        partnerSettingsKey: String,
        partnerLogsKey: String
    ) -> (people: [SupportedPerson], selectedId: String?) {
        if let data = defaults.data(forKey: peopleKey),
           let decoded = try? JSONDecoder().decode([SupportedPerson].self, from: data),
           !decoded.isEmpty {
            let selected = defaults.string(forKey: selectedPersonKey)
            let valid = selected.flatMap { id in decoded.contains(where: { $0.id == id }) ? id : nil }
            return (decoded, valid ?? decoded[0].id)
        }

        var v1Settings = PartnerCycleSettings.default
        var v1Logs: [CycleDayLog] = []
        if let data = defaults.data(forKey: partnerSettingsKey),
           let s = try? JSONDecoder().decode(PartnerCycleSettings.self, from: data) {
            v1Settings = s
        }
        if let data = defaults.data(forKey: partnerLogsKey),
           let l = try? JSONDecoder().decode([CycleDayLog].self, from: data) {
            v1Logs = l
        }
        let hasLegacy = v1Settings.enabled
            || v1Settings.consentAcknowledged
            || !v1Settings.partnerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !v1Logs.isEmpty
            || v1Settings.relationshipLabel != "partner"
        guard hasLegacy else { return ([], nil) }
        let person = SupportedPerson.make(settings: v1Settings, logs: v1Logs)
        return ([person], person.id)
    }
}

// MARK: - HealthKit DTO

struct MenstrualHealthKitBundle {
    var flowSamples: [(date: Date, flow: MenstrualFlowLevel, updatedAt: Date)]
    var bbtSamples: [(date: Date, celsius: Double)]
    var ovulationTests: [(date: Date, result: OvulationTestResult)]
    var mucusSamples: [(date: Date, quality: CervicalMucusQuality)]
    /// Day keys whose menstrual-flow samples Health reported deleted since the last anchor.
    var deletedFlowDayKeys: Set<String> = []
    /// When false, merge must not infer deletions from a missing sample
    /// (Health unavailable, unauthorized, or the query failed).
    var sampleQuerySucceeded: Bool = true
    var newFlowAnchor: HKQueryAnchor? = nil
}
