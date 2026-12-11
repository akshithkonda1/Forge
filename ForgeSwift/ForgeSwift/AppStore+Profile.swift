import SwiftUI
import ForgeCore

extension AppStore {
    var lifestyleTargets: LifestyleTargets {
        LifestyleTargets.resolve(profile: self.profile.userProfile, overrides: self.profile.nutritionPreferences)
    }

    var progressSummary: ProgressSummary? {
        guard !self.health.workoutHistory.isEmpty || !self.health.personalRecords.isEmpty else { return nil }

        let calendar = Calendar.current
        let now = Date()
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let monthlyWorkouts = self.health.workoutHistory.filter { workout in
            guard let date = ForgeDates.parse(workout.date) else { return false }
            return date >= monthStart && date <= now
        }
        let monthlyRecords = self.health.personalRecords.filter { record in
            guard let date = ForgeDates.parse(record.date) else { return false }
            return date >= monthStart && date <= now
        }
        let recoveryDelta = Double(self.health.readiness.recoveryScore - self.health.readiness.sleepQuality)
        let summary = "You completed \(monthlyWorkouts.count) workouts this month with \(monthlyRecords.count) new PRs. \(self.health.readiness.recoveryScore >= self.health.readiness.sleepQuality ? "Today your readiness is at or above your sleep score." : "Today your readiness is below your sleep score.")"

        return ProgressSummary(
            workoutsCompleted: monthlyWorkouts.count,
            newPRCount: monthlyRecords.count,
            recoveryDelta: recoveryDelta,
            summary: summary
        )
    }

    var primaryTrainingInsight: TrainingInsight? {
        guard !self.health.workoutHistory.isEmpty else { return nil }

        switch readinessTrend {
        case .improving:
            return TrainingInsight(
                title: "Readiness Ahead of Sleep",
                observation: "Your readiness is running above your recent sleep-score baseline.",
                recommendation: "This is a good window for progressive overload if soreness is manageable."
            )
        case .declining:
            return TrainingInsight(
                title: "Sleep Needs Attention",
                observation: "Your readiness is trailing your recent sleep-score baseline.",
                recommendation: "Keep intensity controlled and prioritize sleep before the next hard session."
            )
        case .stable:
            return TrainingInsight(
                title: "Consistency Pattern",
                observation: "Your training and sleep signals are holding steady.",
                recommendation: "Maintain the current rhythm and look for small weekly volume increases."
            )
        }
    }

    /// Pushes the same training-pattern read `BehavioralInsightView` already
    /// shows on the Progress tab into ARIA's shared context, so the main chat
    /// can reference it instead of reasoning about the identical numbers from
    /// scratch. Guards against re-pushing the same read every time the tab is
    /// revisited — only a genuinely new insight (trend changed, more history)
    /// is worth another line in `lastInsights`.
    @MainActor
    func shareProgressInsightIfNeeded() {
        guard let insight = primaryTrainingInsight else { return }
        let text = "Progress: \(insight.title) — \(insight.observation) \(insight.recommendation)"
        guard AriaContextStore.shared.context.lastInsights.first != text else { return }
        AriaContextStore.shared.addInsight(text)
    }

    func updateNotificationSettings(_ settings: AppNotificationSettings) {
        self.profile.notificationSettings = settings   // didSet persists + reschedules
    }

    func setBriefNotificationsEnabled(_ isEnabled: Bool) {
        self.profile.briefNotificationsEnabled = isEnabled   // didSet persists + reschedules
    }

    func updateBriefNotificationSchedule(
        morningHour: Int,
        morningMinute: Int,
        eveningHour: Int,
        eveningMinute: Int
    ) {
        let settings = BriefNotificationSettings(
            morningHour: morningHour,
            morningMinute: morningMinute,
            eveningHour: eveningHour,
            eveningMinute: eveningMinute
        )
        ForgePersistence.saveBriefNotificationSettings(settings)
        objectWillChange.send()
        Task { await resyncNotifications(promptIfUndetermined: true) }
    }

    func updateNutritionPreferences(_ preferences: NutritionPreferences) {
        self.profile.nutritionPreferences = preferences   // didSet persists
        publishHomeWidgets()
    }

    func resyncNotifications(promptIfUndetermined: Bool = false) async {
        await ForgeNotificationScheduler.sync(
            settings: self.profile.notificationSettings,
            briefEnabled: self.profile.briefNotificationsEnabled,
            brief: ForgePersistence.loadBriefNotificationSettings(),
            promptIfUndetermined: promptIfUndetermined
        )
    }

    func loadDashboardFromAPI() async {
        self.health.dataLoadState = .loading
        await syncHealthBatchAndDashboard()
        await applyRemoteDailyPlan()
        await refreshCoachInsightsIfNeeded()
        publishHomeWidgets()
        self.health.dataLoadState = .loaded
        objectWillChange.send()
    }

    /// Wipes this phone's account. Returns true only when nothing listed in
    /// `AccountDeletionReport` is still here. Callers must not tell the person
    /// the account is gone when this is false.
    @discardableResult
    func deleteLocalAccount() -> Bool {
        let previousProfileKeys = [profileStorageKey(), Self.profileDefaultsKey]
        let restoreHook = profile.onUserProfileChange
        profile.onUserProfileChange = nil
        cancelProfilePersistence()

        clearChatHistory()
        MedicationPharmacy.wipeSaved()
        PeopleDirectoryStore.forget()
        _ = MessageContextStore.shared.forgetAll()
        MenstrualHealthStore.shared.eraseForAccountDeletion()
        AriaContextStore.shared.eraseForAccountDeletion()
        PartnerCycleSharing.shared.discardRemoteSharing()
        PartnerInviteHandoff.clear()
        PartnerSupportGlanceStore.clear()
        profile.userProfile = emptyProfile
        profile.trainingHabits = TrainingHabits()
        health.workoutHistory = []
        health.personalRecords = []
        health.sleepData = []
        health.readiness = emptyReadiness
        health.dailyMetrics = emptyMetrics
        health.currentStreak = 0
        health.remoteSleepInsight = nil
        health.remoteProgressReview = nil
        removePersistedProfiles(keys: previousProfileKeys)
        ForgeAuthClient.shared.eraseLocalIdentity()
        signOut(persistChat: false)
        let signedOutKey = profileStorageKey()
        removePersistedProfiles(keys: [signedOutKey])
        profile.onUserProfileChange = restoreHook

        let profileLeft = !profile.userProfile.name.isEmpty
            || !profile.userProfile.fitnessGoals.isEmpty
            || !profile.userProfile.connectedDevices.isEmpty
        let healthLeft = !health.workoutHistory.isEmpty
            || !health.sleepData.isEmpty
            || !health.personalRecords.isEmpty
            || health.currentStreak != 0
            || health.dailyMetrics.steps != 0
            || health.dailyMetrics.totalSleep != 0
            || health.remoteSleepInsight != nil
            || health.remoteProgressReview != nil
        let chatLeft = !chat.chatMessages.isEmpty
            || UserDefaults.standard.data(forKey: chatSessionStorageKey()) != nil
            || UserDefaults.standard.data(forKey: Self.chatSessionKey) != nil
        let cycle = MenstrualHealthStore.shared
        let cycleLeft = !cycle.logs.isEmpty || !cycle.supportedPeople.isEmpty
        let persistedLeft = persistedProfileExists(previousProfileKeys[0])
            || persistedProfileExists(previousProfileKeys[1])
            || persistedProfileExists(signedOutKey)
        return AccountDeletionReport.mayReportErased(
            AccountDeletionReport.Residue(
                remoteCiphertextRemains: false,
                profileRemains: profileLeft,
                healthRemains: healthLeft,
                chatRemains: chatLeft,
                cycleRemains: cycleLeft,
                persistedProfileRemains: persistedLeft
            )
        )
    }

    func signOut(persistChat: Bool = true) {
        if persistChat {
            persistChatSession()
        }
        HealthKitManager.shared.stopBidirectionalSync()
        ForgeAuthClient.shared.signOut()
        AriaContextStore.shared.configure(userId: "local-\(UUID().uuidString)")
        self.session.isAuthenticated = false
        self.session.isOnboarded = false
        self.session.authProvider = ""
        self.session.authEmail = ""
        AriaForgePrepHandoff.clearInterviewComplete()
        UserDefaults.standard.set(false, forKey: "forge.auth.session.v1")
        UserDefaults.standard.removeObject(forKey: "forge.auth.provider.v1")
        UserDefaults.standard.removeObject(forKey: "forge.auth.email.v1")
        resetInMemoryChat()
        self.health.lastCloudSyncError = nil
        self.health.lastLifeIngestError = nil
        self.health.isHealthKitPulling = false
        self.health.healthKitLive = false
        self.health.remoteSleepInsight = nil
        self.health.remoteProgressReview = nil
        self.health.metricSources = []
        self.navigation.activeTab = .home
        self.session.onboardingStep = 0
    }

    func exportUserDataJSON() -> String {
        let payload: [String: Any] = [
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "userId": persistenceUserId(),
            "profileName": self.profile.userProfile.name,
            "readiness": self.health.readiness.overall,
            "dailyMetrics": [
                "steps": self.health.dailyMetrics.steps,
                "activeCalories": self.health.dailyMetrics.activeCalories,
                "hrv": self.health.dailyMetrics.hrv,
                "restingHR": self.health.dailyMetrics.restingHR,
                "totalSleepMinutes": self.health.dailyMetrics.totalSleep,
            ],
            "sources": self.health.metricSources,
            "workouts": self.health.workoutHistory.map {
                ["id": $0.id, "date": $0.date, "name": $0.name, "duration": $0.duration]
            },
            "personalRecords": self.health.personalRecords.map {
                ["exercise": $0.exercise, "value": $0.value, "unit": $0.unit, "date": $0.date]
            },
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// Force HealthKit reconnect from Settings / Home offline pill.
    /// After Deny, iOS will not re-show Allow — open Health → Sharing.
    /// Does not wait on `refreshDailyData` before returning — flip status first.
    func reconnectHealthKit() async {
        let hk = HealthKitManager.shared
        // `await` cannot sit on the right of `||` (autoclosure), so evaluate
        // the probe first, preserving the short-circuit: skip the XPC loop
        // entirely when HealthKit is already live.
        let canWrite = self.health.healthKitLive ? true : await hk.canWriteAnyRequestedType()
        let action = HealthKitLiveEvidence.reconnectAction(
            isLive: self.health.healthKitLive || canWrite,
            canPresentSheet: await hk.canPresentAuthorizationSheet()
        )
        switch action {
        case .resync:
            scheduleHealthKitHydrate()
        case .requestSheet:
            do {
                try await hk.requestAuthorization()
                self.health.healthKitLive = hk.isAuthorized
                objectWillChange.send()
                if self.health.healthKitLive {
                    scheduleHealthKitHydrate()
                } else {
                    self.health.lastLifeIngestError = LifeIngestError.skipped(
                        doing: "Couldn't reconnect Apple Health",
                        because: hk.authorizationErrorMessage
                            ?? "the Health permission sheet finished without granting read access"
                    )
                }
            } catch {
                self.health.healthKitLive = false
                self.health.lastLifeIngestError = hk.authorizationErrorMessage
                    ?? LifeIngestError.explain(
                        error,
                        doing: "Couldn't reconnect Apple Health"
                    )
            }
        case .openHealthSharing:
            self.health.healthKitLive = false
            self.health.lastLifeIngestError = HealthKitLiveEvidence.sharingAfterDeny
            hk.openAppleHealthSharingDestination()
        }
        objectWillChange.send()
    }

    /// Hydrate after an honest status flip. Keep Home / You interactive.
    private func scheduleHealthKitHydrate() {
        self.health.isHealthKitPulling = true
        objectWillChange.send()
        Task { @MainActor in
            await HealthKitManager.shared.applyConnectedHealthToForge()
            await refreshDailyData()
            self.health.healthKitLive = await HealthKitManager.shared.checkAuthorizationStatus()
            self.health.isHealthKitPulling = false
            objectWillChange.send()
        }
    }
}
