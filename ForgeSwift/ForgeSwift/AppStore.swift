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

    /// JSON encode + UserDefaults write for the tutorial. The onboarding
    /// handoff calls this on the same main-thread turn as interview
    /// `onDisappear` → `SpeechManager.cancel()`. Keep the snapshot, move
    /// the encode and the write off the main thread. A serial queue keeps
    /// older snapshots from landing after newer ones.
    /// A kill before this queue runs drops only the latest snapshot. The
    /// in-memory state is what the session uses; the next launch reloads
    /// the previous write. That loss is accepted — a scene-phase flush
    /// would wait on this queue on the main thread.
    private static let mosaicTutorialPersistQueue = DispatchQueue(
        label: "com.forge.mosaic-tutorial.persist",
        qos: .utility
    )

    func persistMosaicTutorial() {
        let state = session.mosaicTutorial
        Self.mosaicTutorialPersistQueue.async {
            guard let data = try? JSONEncoder().encode(state) else { return }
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
    /// Bumps when a baseline picture is scheduled so a slower pass cannot
    /// overwrite a newer one. The math itself runs off the main thread.
    var baselineRefreshGeneration = 0
    
    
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
    /// False from `finishForgePrep` until leftover ingest (including
    /// `refreshDailyData`) has finished. Chat waits on this before the
    /// weekly sheet, so the sheet is not built inside the handoff.
    var prepHandoffSettled = true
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

    /// Drops a profile write that is still waiting. Account deletion calls this
    /// before clearing the key, so the delayed snapshot cannot put the old
    /// profile back after the wipe.
    func cancelProfilePersistence() {
        persistProfileTask?.cancel()
        persistProfileTask = nil
    }

    func removePersistedProfiles(keys: [String]) {
        for key in keys {
            try? Self.secureStore.remove(key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func persistedProfileExists(_ key: String) -> Bool {
        if let data = try? Self.secureStore.data(forKey: key), !data.isEmpty {
            return true
        }
        return UserDefaults.standard.data(forKey: key) != nil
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
            // The weekly sheet waits until this flag flips back, after the
            // ingest task — not on a fixed timer.
            prepHandoffSettled = false
            Task { @MainActor in
                defer { self.prepHandoffSettled = true }
                await Task.yield()
                AriaForgePrep.startLeftoverIngest(into: self)
                await AriaForgePrep.awaitLeftoverIngest()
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
            guard let date = WorkoutHistoryDate.parse(history.date, calendar: calendar) else { return false }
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
