import Foundation
import Combine
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
final class AppStore: ObservableObject {

    // MARK: - Domain stores

    // State lives in these @Observable stores (AppDomainStores.swift). Each
    // view now re-renders only for the properties it reads, instead of on
    // every change to any of them.
    let session = SessionStore()
    let profile = ProfileStore()
    let health = HealthDataStore()
    let workout = WorkoutStore()
    let chat = ChatStore()
    let navigation = NavigationStore()

    // MARK: - Forwarded state

    // The old names, forwarded to the stores. Call sites now use the stores
    // directly; these are deprecated so the compiler lists any that remain,
    // and they go once that list is empty.

    // SessionStore
    @available(*, deprecated, message: "Use session.isOnboarded")
    var isOnboarded: Bool { get { session.isOnboarded } set { session.isOnboarded = newValue } }
    @available(*, deprecated, message: "Use session.onboardingStep")
    var onboardingStep: Int { get { session.onboardingStep } set { session.onboardingStep = newValue } }
    @available(*, deprecated, message: "Use session.isAuthenticated")
    var isAuthenticated: Bool { get { session.isAuthenticated } set { session.isAuthenticated = newValue } }
    @available(*, deprecated, message: "Use session.authProvider")
    var authProvider: String { get { session.authProvider } set { session.authProvider = newValue } }
    @available(*, deprecated, message: "Use session.authEmail")
    var authEmail: String { get { session.authEmail } set { session.authEmail = newValue } }
    @available(*, deprecated, message: "Use session.hasMetAria")
    var hasMetAria: Bool { get { session.hasMetAria } set { session.hasMetAria = newValue } }
    @available(*, deprecated, message: "Use session.showAriaMeetOnLaunch")
    var showAriaMeetOnLaunch: Bool { get { session.showAriaMeetOnLaunch } set { session.showAriaMeetOnLaunch = newValue } }
    @available(*, deprecated, message: "Use session.hasCompletedAriaUseOnboarding")
    var hasCompletedAriaUseOnboarding: Bool { get { session.hasCompletedAriaUseOnboarding } set { session.hasCompletedAriaUseOnboarding = newValue } }
    @available(*, deprecated, message: "Use session.isInAriaFirstBond")
    var isInAriaFirstBond: Bool { get { session.isInAriaFirstBond } set { session.isInAriaFirstBond = newValue } }
    @available(*, deprecated, message: "Use session.mosaicTutorial")
    var mosaicTutorial: ForgeTutorial.State { get { session.mosaicTutorial } set { session.mosaicTutorial = newValue } }

    // ProfileStore
    @available(*, deprecated, message: "Use profile.userProfile")
    var userProfile: UserProfile { get { profile.userProfile } set { profile.userProfile = newValue } }
    @available(*, deprecated, message: "Use profile.trainingHabits")
    var trainingHabits: TrainingHabits { get { profile.trainingHabits } set { profile.trainingHabits = newValue } }
    @available(*, deprecated, message: "Use profile.quietMode")
    var quietMode: Bool { get { profile.quietMode } set { profile.quietMode = newValue } }
    @available(*, deprecated, message: "Use profile.metabolicHealthEnabled")
    var metabolicHealthEnabled: Bool { get { profile.metabolicHealthEnabled } set { profile.metabolicHealthEnabled = newValue } }
    @available(*, deprecated, message: "Use profile.notificationSettings")
    var notificationSettings: AppNotificationSettings { get { profile.notificationSettings } set { profile.notificationSettings = newValue } }
    @available(*, deprecated, message: "Use profile.briefNotificationsEnabled")
    var briefNotificationsEnabled: Bool { get { profile.briefNotificationsEnabled } set { profile.briefNotificationsEnabled = newValue } }
    @available(*, deprecated, message: "Use profile.nutritionPreferences")
    var nutritionPreferences: NutritionPreferences { get { profile.nutritionPreferences } set { profile.nutritionPreferences = newValue } }

    // HealthDataStore
    @available(*, deprecated, message: "Use health.readiness")
    var readiness: ReadinessData { get { health.readiness } set { health.readiness = newValue } }
    @available(*, deprecated, message: "Use health.dailyMetrics")
    var dailyMetrics: DailyMetrics { get { health.dailyMetrics } set { health.dailyMetrics = newValue } }
    @available(*, deprecated, message: "Use health.sleepData")
    var sleepData: [SleepData] { get { health.sleepData } set { health.sleepData = newValue } }
    @available(*, deprecated, message: "Use health.workoutHistory")
    var workoutHistory: [WorkoutHistory] { get { health.workoutHistory } set { health.workoutHistory = newValue } }
    @available(*, deprecated, message: "Use health.personalRecords")
    var personalRecords: [PersonalRecord] { get { health.personalRecords } set { health.personalRecords = newValue } }
    @available(*, deprecated, message: "Use health.dataLoadState")
    var dataLoadState: DataLoadState { get { health.dataLoadState } set { health.dataLoadState = newValue } }
    @available(*, deprecated, message: "Use health.currentStreak")
    var currentStreak: Int { get { health.currentStreak } set { health.currentStreak = newValue } }
    @available(*, deprecated, message: "Use health.healthKitLive")
    var healthKitLive: Bool { get { health.healthKitLive } set { health.healthKitLive = newValue } }
    @available(*, deprecated, message: "Use health.isHealthKitPulling")
    var isHealthKitPulling: Bool { get { health.isHealthKitPulling } set { health.isHealthKitPulling = newValue } }
    @available(*, deprecated, message: "Use health.lastMetricsRefresh")
    var lastMetricsRefresh: Date? { get { health.lastMetricsRefresh } set { health.lastMetricsRefresh = newValue } }
    @available(*, deprecated, message: "Use health.usingTestReadyHealthPack")
    var usingTestReadyHealthPack: Bool { get { health.usingTestReadyHealthPack } set { health.usingTestReadyHealthPack = newValue } }
    @available(*, deprecated, message: "Use health.metricSources")
    var metricSources: [String] { get { health.metricSources } set { health.metricSources = newValue } }
    @available(*, deprecated, message: "Use health.lastCloudSyncError")
    var lastCloudSyncError: String? { get { health.lastCloudSyncError } set { health.lastCloudSyncError = newValue } }
    @available(*, deprecated, message: "Use health.lastLifeIngestError")
    var lastLifeIngestError: String? { get { health.lastLifeIngestError } set { health.lastLifeIngestError = newValue } }
    @available(*, deprecated, message: "Use health.lastCloudSyncAt")
    var lastCloudSyncAt: Date? { get { health.lastCloudSyncAt } set { health.lastCloudSyncAt = newValue } }
    @available(*, deprecated, message: "Use health.remoteSleepInsight")
    var remoteSleepInsight: String? { get { health.remoteSleepInsight } set { health.remoteSleepInsight = newValue } }
    @available(*, deprecated, message: "Use health.remoteProgressReview")
    var remoteProgressReview: String? { get { health.remoteProgressReview } set { health.remoteProgressReview = newValue } }

    // WorkoutStore
    @available(*, deprecated, message: "Use workout.todayWorkout")
    var todayWorkout: WorkoutPlan? { get { workout.todayWorkout } set { workout.todayWorkout = newValue } }
    @available(*, deprecated, message: "Use workout.isWorkoutActive")
    var isWorkoutActive: Bool { get { workout.isWorkoutActive } set { workout.isWorkoutActive = newValue } }
    @available(*, deprecated, message: "Use workout.currentExerciseIndex")
    var currentExerciseIndex: Int { get { workout.currentExerciseIndex } set { workout.currentExerciseIndex = newValue } }
    @available(*, deprecated, message: "Use workout.currentSet")
    var currentSet: Int { get { workout.currentSet } set { workout.currentSet = newValue } }
    @available(*, deprecated, message: "Use workout.pendingShowHow")
    var pendingShowHow: ExerciseDefinition? { get { workout.pendingShowHow } set { workout.pendingShowHow = newValue } }

    // ChatStore
    @available(*, deprecated, message: "Use chat.chatMessages")
    var chatMessages: [ChatMessage] { get { chat.chatMessages } set { chat.chatMessages = newValue } }
    @available(*, deprecated, message: "Use chat.isGeneratingResponse")
    var isGeneratingResponse: Bool { get { chat.isGeneratingResponse } set { chat.isGeneratingResponse = newValue } }
    @available(*, deprecated, message: "Use chat.durableMemoryAnchors")
    var durableMemoryAnchors: [String] { get { chat.durableMemoryAnchors } set { chat.durableMemoryAnchors = newValue } }
    @available(*, deprecated, message: "Use chat.chatXP")
    var chatXP: Int { get { chat.chatXP } set { chat.chatXP = newValue } }
    @available(*, deprecated, message: "Use chat.chatLevel")
    var chatLevel: Int { get { chat.chatLevel } set { chat.chatLevel = newValue } }
    @available(*, deprecated, message: "Use chat.streamingMessageId")
    var streamingMessageId: String? { get { chat.streamingMessageId } set { chat.streamingMessageId = newValue } }
    @available(*, deprecated, message: "Use chat.streamingVisibleCount")
    var streamingVisibleCount: Int { get { chat.streamingVisibleCount } set { chat.streamingVisibleCount = newValue } }
    @available(*, deprecated, message: "Use chat.pinnedCoachAgent")
    var pinnedCoachAgent: AriaCoachAgent? { get { chat.pinnedCoachAgent } set { chat.pinnedCoachAgent = newValue } }
    @available(*, deprecated, message: "Use chat.lastRoutedCoachAgent")
    var lastRoutedCoachAgent: AriaCoachAgent { get { chat.lastRoutedCoachAgent } set { chat.lastRoutedCoachAgent = newValue } }
    @available(*, deprecated, message: "Use chat.lastCoachWorkers")
    var lastCoachWorkers: [AriaCoachWorker] { get { chat.lastCoachWorkers } set { chat.lastCoachWorkers = newValue } }
    @available(*, deprecated, message: "Use chat.ariaVoiceMode")
    var ariaVoiceMode: Bool { get { chat.ariaVoiceMode } set { chat.ariaVoiceMode = newValue } }
    @available(*, deprecated, message: "Use chat.ariaVoiceLaunch")
    var ariaVoiceLaunch: Bool { get { chat.ariaVoiceLaunch } set { chat.ariaVoiceLaunch = newValue } }
    @available(*, deprecated, message: "Use chat.ariaPendingChatPrompt")
    var ariaPendingChatPrompt: String? { get { chat.ariaPendingChatPrompt } set { chat.ariaPendingChatPrompt = newValue } }
    @available(*, deprecated, message: "Use chat.pendingIntimacySession")
    var pendingIntimacySession: IntimacyChatSession? { get { chat.pendingIntimacySession } set { chat.pendingIntimacySession = newValue } }
    @available(*, deprecated, message: "Use chat.lastSuggestedActions")
    var lastSuggestedActions: [String] { get { chat.lastSuggestedActions } set { chat.lastSuggestedActions = newValue } }
    @available(*, deprecated, message: "Use chat.ariaSafetySession")
    var ariaSafetySession: AriaSafetySession? { get { chat.ariaSafetySession } set { chat.ariaSafetySession = newValue } }
    @available(*, deprecated, message: "Use chat.showContextInspector")
    var showContextInspector: Bool { get { chat.showContextInspector } set { chat.showContextInspector = newValue } }
    @available(*, deprecated, message: "Use chat.aiModelAvailable")
    var aiModelAvailable: Bool { get { chat.aiModelAvailable } set { chat.aiModelAvailable = newValue } }

    // NavigationStore
    @available(*, deprecated, message: "Use navigation.activeTab")
    var activeTab: TabItem { get { navigation.activeTab } set { navigation.activeTab = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingProfileSubTab")
    var pendingProfileSubTab: String? { get { navigation.pendingProfileSubTab } set { navigation.pendingProfileSubTab = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingCycleHealthOpen")
    var pendingCycleHealthOpen: Bool { get { navigation.pendingCycleHealthOpen } set { navigation.pendingCycleHealthOpen = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingCyclePane")
    var pendingCyclePane: String? { get { navigation.pendingCyclePane } set { navigation.pendingCyclePane = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingCycleSharingOpen")
    var pendingCycleSharingOpen: Bool { get { navigation.pendingCycleSharingOpen } set { navigation.pendingCycleSharingOpen = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingLifestyleSegment")
    var pendingLifestyleSegment: String? { get { navigation.pendingLifestyleSegment } set { navigation.pendingLifestyleSegment = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingHydrationOpen")
    var pendingHydrationOpen: Bool { get { navigation.pendingHydrationOpen } set { navigation.pendingHydrationOpen = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingSleepTab")
    var pendingSleepTab: String? { get { navigation.pendingSleepTab } set { navigation.pendingSleepTab = newValue } }
    @available(*, deprecated, message: "Use navigation.pendingClinicalOpen")
    var pendingClinicalOpen: Bool { get { navigation.pendingClinicalOpen } set { navigation.pendingClinicalOpen = newValue } }
















    /// Reads the persisted toggle without touching the AppStore singleton —
    /// LifestyleViewModel is a separate singleton and calls this directly.
    static func isMetabolicHealthEnabled() -> Bool {
        if UserDefaults.standard.object(forKey: AppStore.metabolicHealthKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: AppStore.metabolicHealthKey)
    }




    // ARIA bridge
    /// The open triage question's reply topic. The next chat turn answers it.
    var pendingTriageTopic: String? = nil
    /// Relationship check-in to post once escalation is achieved.
    var pendingSafetyCheckIn: String? = nil
    /// Last slim HealthKit → AppStore hydrate for a Dummy / local ARIA turn.
    var lastAriaTurnHydrate: Date? = nil


    func meetAria() {
        session.hasMetAria = true
        session.showAriaMeetOnLaunch = false
    }

    var ariaFirstBondBeat: AriaFirstBond.Beat = .opening
    var ariaFirstBondForceReplay: Bool = false

    func completeAriaUseOnboarding() {
        session.isInAriaFirstBond = false
        session.hasCompletedAriaUseOnboarding = true
    }

    func replayAriaUseOnboarding() {
        session.hasCompletedAriaUseOnboarding = false
        ariaFirstBondForceReplay = true
        navigation.activeTab = .chat
        startAriaFirstBondIfNeeded()
    }

    private var tutorialBeatAppearedAt: Date = Date()

    static func loadMosaicTutorial() -> ForgeTutorial.State {
        guard let data = UserDefaults.standard.data(forKey: ForgeTutorial.storageKey),
              let state = try? JSONDecoder().decode(ForgeTutorial.State.self, from: data) else {
            return ForgeTutorial.start(hasRealMosaicData: false)
        }
        return state
    }

    func persistMosaicTutorial() {
        if let data = try? JSONEncoder().encode(session.mosaicTutorial) {
            UserDefaults.standard.set(data, forKey: ForgeTutorial.storageKey)
        }
    }

    func recordTutorial(_ gesture: ForgeTutorial.Gesture) {
        guard session.isOnboarded else { return }
        let latency = Date().timeIntervalSince(tutorialBeatAppearedAt)
        let outcome = ForgeTutorial.apply(state: session.mosaicTutorial, gesture: gesture, latency: latency)
        session.mosaicTutorial = outcome.state
        persistMosaicTutorial()
        if outcome.rewarded, gesture == .askedAria {
            let picture = healthPotentialPicture()
            openChat(with: picture.howYoureDoing, voice: false)
        }
    }

    func noteTutorialBeatAppeared() {
        tutorialBeatAppearedAt = Date()
        if session.mosaicTutorial.beat != .done {
            Task { @MainActor in
                let wait = ForgeTutorial.hesitateSeconds(for: session.mosaicTutorial.opening)
                try? await Task.sleep(for: .seconds(wait))
                guard session.mosaicTutorial.beat != .done else { return }
                let waited = Date().timeIntervalSince(tutorialBeatAppearedAt)
                if waited >= wait - 0.05 {
                    recordTutorial(.hesitated)
                }
            }
        }
    }

    func replayMosaicTutorial() {
        session.mosaicTutorial = ForgeTutorial.start(
            hasRealMosaicData: hasRealMosaicData,
            experience: profile.userProfile.experienceLevel.rawValue,
            goals: profile.userProfile.fitnessGoals.map(\.rawValue),
            ariaPaused: session.mosaicTutorial.ariaPaused
        )
        persistMosaicTutorial()
        navigation.activeTab = .home
    }

    var hasRealMosaicData: Bool {
        health.dailyMetrics.totalSleep > 0 || health.dailyMetrics.steps > 0 || !health.sleepData.isEmpty
    }

    func healthPotentialPicture() -> ForgeHealthPotential.Picture {
        ForgeHealthPotential.picture(from: healthPotentialHistory())
    }

    func healthPotentialHistory() -> ForgeHealthPotential.History {
        let nights = health.sleepData.map(\.totalHours)
        return ForgeHealthPotential.History(
            name: profile.userProfile.name,
            sleepHours: nights,
            steps: health.dailyMetrics.steps > 0 ? [Double(health.dailyMetrics.steps)] : [],
            workoutsThisWeek: weeklyWorkoutFrequency,
            workoutGoal: 3,
            habitsDone: 0,
            habitsGoal: 3,
            weightKg: profile.userProfile.weight,
            heightCm: profile.userProfile.height
        )
    }
    

    /// What Health said about last night and this person's normal — overnight
    /// HRV, resting HR, staged sleep, 60-day personal baselines. Read with the
    /// same `ForgeHealthQueries.readinessContext` the Watch uses, so Home and
    /// the wrist compute one number with one formula.
    var readinessHealthContext = ReadinessHealthContext()
    
    
    // MARK: - Private Properties
    
    var responseGenerator: TrainerResponseGenerator
    private var cancellables = Set<AnyCancellable>()
    
    // MARK: - Initialization
    
    init() {
        // First frame always gets the rule-based generator. Evaluating
        // `SystemLanguageModel.default` in FoundationModelsResponseGenerator
        // can trap or stall launch; probe it after paint, never in init.
        self.responseGenerator = RuleBasedResponseGenerator()
        self.chat.aiModelAvailable = false
        // Store side effects that need AppStore (see AppDomainStores.swift).
        profile.onUserProfileChange = { [weak self] in self?.persistUserProfile() }
        profile.onNotificationPreferencesChange = { [weak self] in
            guard let self else { return }
            Task { await self.resyncNotifications(promptIfUndetermined: true) }
        }
        AriaForgePrep.markProcessStart()
        AriaForgePrep.bindLeftoverStore(self)
        
        AriaContextStore.shared.configure()
        AriaPersonRegistry.shared.bootstrapFromPartnerSettingsIfNeeded()

        // Restore persisted onboarding so a returning user skips setup entirely.
        restoreOnboardingState()

        // Training habits restore synchronously too — the suggestion box needs
        // to know this person's patterns before the first Train question.
        restoreTrainingHabits()

        // Chat JSON is decoded after the first frame. Home is the launch tab,
        // so a deferred transcript cannot flash mock chat. Tests still restore
        // synchronously so cases that write history see it immediately.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            restoreChatHistory()
        }

        // Real nights, history, and today's session come from Apple Health + this
        // person's profile — never demo sleep or "Upper Body Power".
        // The test host constructs AppStore per case. A delayed refresh would
        // republish the grounding hub (and, outside XCTest, the Test-Ready
        // pack) on top of values the test just wrote.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }
        // Leftover / wedged prep paints AriaForgePrep on the first SwiftUI
        // commit. Fail-open is leftoverFailOpen from process start so the
        // 60s launch watchdog still sees the handoff with real margin.
        if !session.isOnboarded, AriaForgePrepHandoff.isInterviewComplete {
            AriaForgePrep.armLeftoverTimeout(store: self)
        }
        Task { @MainActor in
            await LaunchFirstFrame.afterPaint()
            #if canImport(FoundationModels) && !targetEnvironment(simulator)
            let foundationModelsGenerator = FoundationModelsResponseGenerator()
            if foundationModelsGenerator.isAvailable {
                self.chat.aiModelAvailable = true
                self.responseGenerator = foundationModelsGenerator
            }
            #endif
            // Leftover ingest is started from resumePrep after AriaForgePrep
            // has painted. Starting it here after one yield blocked the
            // main thread before first layout — screenshots stalled and
            // the first commit stayed Color.background #09090B.
            if self.needsForgePrep { return }
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                self.restoreChatHistory()
            }
            if !self.session.isOnboarded { return }
            await self.refreshDailyData()
            // Never prompt for notifications at launch. Returning users who
            // already granted can reschedule; fresh installs wait for onboarding.
            if self.session.isOnboarded {
                await self.resyncNotifications()
            }
        }
    }

    /// Moves ARIA onto Apple's on-device model once it is ready. On a first
    /// launch it can still be downloading, so this runs again whenever the app
    /// comes back to the foreground instead of waiting for a relaunch.
    func refreshOnDeviceModel() {
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        if !chat.aiModelAvailable {
            let foundationModelsGenerator = FoundationModelsResponseGenerator()
            if foundationModelsGenerator.isAvailable {
                chat.aiModelAvailable = true
                responseGenerator = foundationModelsGenerator
            }
        }
        #endif
        LocalTestingOrchestrator.shared.refreshOnDeviceModel()
    }

    func configureAfterHarnessSamples() {
        AriaContextStore.shared.configure()
        AriaPersonRegistry.shared.bootstrapFromPartnerSettingsIfNeeded()
        restoreOnboardingState()
        restoreTrainingHabits()
    }

    // MARK: - Chat Persistence & Momentum

    /// Versioned single-document session: transcript + XP/level + durable anchors.
    /// Survives app restarts without mock flash; migrates from legacy v1/v2 keys.
    static let chatSessionKey = "forge.chat.session.v3"
    static let chatHistoryKeyLegacyV2 = "forge.chat.history.v2"
    static let chatHistoryKeyLegacyV1 = "forge.chat.history.v1"
    static let chatXPKey = "forge.chat.xp.v1"
    static let chatLevelKey = "forge.chat.level.v1"
    static let durableMemoryKey = "forge.chat.durable_memory.v1"
    static let trainingHabitsKey = "forge.training.habits.v1"

    func persistenceUserId() -> String {
        let id = AriaContextStore.shared.context.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.isEmpty { return id }
        if !session.authEmail.isEmpty { return session.authEmail.lowercased() }
        return "local"
    }

    func chatSessionStorageKey() -> String {
        let userId = persistenceUserId()
        if userId == "local" { return Self.chatSessionKey }
        return "\(Self.chatSessionKey).\(userId)"
    }

    func profileStorageKey() -> String {
        let userId = persistenceUserId()
        if userId == "local" { return Self.profileDefaultsKey }
        return "\(Self.profileDefaultsKey).\(userId)"
    }

    var streamingRevealTask: Task<Void, Never>?
    private     var persistProfileTask: Task<Void, Never>?
    /// Serializes overlapping refreshDailyData() so the empty-profile launch
    /// fetch and the post-interview prep fetch cannot clobber each other.
    var refreshDailyDataTail: Task<Void, Never>?
    /// 30-day HealthKit history, cloud dashboard, and deferred Test-Ready
    /// HealthKit pack write. Home does not wait on this.
    var backgroundLifeHydrateTask: Task<Void, Never>?
    /// Pack applied in memory; written to HealthKit after Home is interactive.
    var pendingTestReadyHealthPack: FakeHealthPack?
    /// Home + Lifestyle share one PredictiveCoach.picture. Phase A fingerprint
    /// (readiness / sleep / habits) plus #419's steps / plan signature.
    var cachedPredictiveCoachPicture: PredictiveCoach.Picture?
    var cachedPredictiveCoachPictureKey: PredictiveCoachPictureKey?
    var cachedPredictiveCoachKey: String? { cachedPredictiveCoachPictureKey?.signature }

    static let onboardedDefaultsKey = "forge.onboarding.completed"
    static let profileDefaultsKey = "forge.user.profile.v1"
    static let authDefaultsKey = "forge.auth.session.v1"
    static let authProviderKey = "forge.auth.provider.v1"
    static let authEmailKey = "forge.auth.email.v1"
    static let ariaMeetKey = "forge.aria.meet.v1"
    static let metabolicHealthKey = "forge.metabolic.health.enabled.v1"

    /// `forge.user.profile.v1` is one of `SecureStoreMigration.sensitiveKeys`, so
    /// the unscoped key gets swept into the Keychain on every launch the same way
    /// `forge.sleep.userProfile` does — read/write it anywhere but here and the
    /// same reset/plaintext-leak cycle comes back. The per-user suffixed variant
    /// (`profileStorageKey()` once someone is signed in) is never in that static
    /// list — migration runs in `ForgeSwiftApp.init()`, before any session exists
    /// to know a user id — so `loadUserProfile(forKey:)` below migrates it the
    /// moment the real scoped key is known, instead of leaving it in `UserDefaults`
    /// indefinitely.
    private static let secureStore: SecureStore = KeychainStore()

    private func persistUserProfile() {
        persistProfileTask?.cancel()
        let snapshot = profile.userProfile
        let key = profileStorageKey()
        persistProfileTask = Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            try? Self.secureStore.setValue(snapshot, forKey: key)
        }
    }


    // MARK: - Training Habits Persistence

    // Writes happen in `ProfileStore.trainingHabits`.
    private func restoreTrainingHabits() {
        guard let data = UserDefaults.standard.data(forKey: Self.trainingHabitsKey),
              let habits = try? JSONDecoder().decode(TrainingHabits.self, from: data)
        else { return }
        profile.trainingHabits = habits
    }

    /// Reads a profile from the Keychain, migrating a plaintext `UserDefaults`
    /// copy under the same key in place the first time that key is read — the
    /// one-off counterpart to `SecureStoreMigration.run` for keys it can't see.
    static func loadUserProfile(forKey key: String) -> UserProfile? {
        if let saved = try? secureStore.value(UserProfile.self, forKey: key) {
            return saved
        }
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(UserProfile.self, from: data) else {
            return nil
        }
        try? secureStore.setValue(saved, forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        return saved
    }

    // MARK: - Onboarding → ARIA handoff

    var needsForgePrep: Bool {
        AriaForgePrepHandoff.needsPrep(isOnboarded: session.isOnboarded, isAuthenticated: session.isAuthenticated)
    }

    /// Same switch `ContentView` uses after first paint. Leftover fail-open
    /// without a session must stay on auth, never Home.
    enum LaunchRootDestination: Equatable {
        case authWelcome
        case onboarding
        case home
    }

    var launchRootDestination: LaunchRootDestination {
        if !session.isAuthenticated { return .authWelcome }
        if !session.isOnboarded { return .onboarding }
        return .home
    }

    func markOnboardingInterviewComplete() {
        AriaForgePrepHandoff.markInterviewComplete()
    }

    func finishForgePrep() {
        // Leftover timeout may fire with no session (auth restore lagged).
        // Clear the prep hang so the launch gate is not stuck; do not mark
        // onboarded and skip sign-in.
        if session.isAuthenticated {
            session.isOnboarded = true
            UserDefaults.standard.set(true, forKey: Self.onboardedDefaultsKey)
        }
        AriaForgePrepHandoff.flushHandoff(onboarded: session.isAuthenticated)
        if session.isAuthenticated {
            refreshTutorialOpeningFromProfile()
            // HealthKit ingest is @MainActor. Do not start it on this hop —
            // leftover fail-open must publish isOnboarded first, and leftover
            // resume must not pin the 3s sample windows (prep_wedge 2.86s).
            Task { @MainActor in
                await Task.yield()
                AriaForgePrep.startLeftoverIngest(into: self)
            }
        }
    }

    /// First-launch tutorial uses the onboarding experience/goal signal so
    /// ARIA's opening is already personalized on the first beat.
    func refreshTutorialOpeningFromProfile() {
        guard !session.mosaicTutorial.isComplete else { return }
        let opening = ForgeTutorial.Opening.resolve(
            experience: profile.userProfile.experienceLevel.rawValue,
            goals: profile.userProfile.fitnessGoals.map(\.rawValue) + profile.userProfile.fitnessGoals.map(\.label)
        )
        session.mosaicTutorial.opening = opening
        persistMosaicTutorial()
    }
    
}

extension AppStore {
    /// Keep both health and calendar reasons when they fail in the same launch.
    func recordLifeIngestError(_ message: String?) {
        health.lastLifeIngestError = LifeIngestError.combine(existing: health.lastLifeIngestError, incoming: message)
    }

    /// Calculate weekly workout frequency
    var weeklyWorkoutFrequency: Int {
        let calendar = Calendar.current
        let now = Date()
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now)!
        
        return health.workoutHistory.filter { history in
            guard let date = ISO8601DateFormatter().date(from: history.date) else { return false }
            return date >= weekAgo && date <= now
        }.count
    }
    
    /// Get readiness trend (improving, declining, stable)
    enum ReadinessTrend {
        case improving, stable, declining
    }
    
    var readinessTrend: ReadinessTrend {
        // Compare current readiness with 7-day average
        let recentScores = health.sleepData.prefix(7).map { $0.score }
        guard !recentScores.isEmpty else { return .stable }
        
        let average = Double(recentScores.reduce(0, +)) / Double(recentScores.count)
        let difference = Double(health.readiness.overall) - average
        
        if difference > 5 {
            return .improving
        } else if difference < -5 {
            return .declining
        } else {
            return .stable
        }
    }
    
    /// Check if user should train today based on readiness
    var shouldTrainToday: Bool {
        health.readiness.overall >= 50
    }
    
    /// Get recommended intensity for today
    var recommendedIntensity: WorkoutIntensity {
        if health.readiness.overall >= AriaPlanEngine.peakFloor {
            return .high
        } else if health.readiness.overall >= AriaPlanEngine.solidFloor {
            return .moderate
        } else {
            return .low
        }
    }
}
