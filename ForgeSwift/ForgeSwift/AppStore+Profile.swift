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
        let summary = "You completed \(monthlyWorkouts.count) workouts this month with \(monthlyRecords.count) new PRs. Recovery is \(self.health.readiness.recoveryScore >= self.health.readiness.sleepQuality ? "trending up" : "asking for more attention")."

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
                title: "Recovery Trend Improving",
                observation: "Your readiness is running above your recent sleep-score baseline.",
                recommendation: "This is a good window for progressive overload if soreness is manageable."
            )
        case .declining:
            return TrainingInsight(
                title: "Recovery Needs Attention",
                observation: "Your readiness is trailing your recent sleep-score baseline.",
                recommendation: "Keep intensity controlled and prioritize sleep before the next hard session."
            )
        case .stable:
            return TrainingInsight(
                title: "Consistency Pattern",
                observation: "Your training and recovery signals are holding steady.",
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

    func deleteLocalAccount() {
        MedicationPharmacy.wipeSaved()
        PeopleDirectoryStore.forget()
        self.profile.userProfile = emptyProfile
        // Erase this account's ARIA transcript, XP and durable anchors while
        // the storage key still names the account. signOut() re-keys to a
        // fresh local id, and it used to save the transcript first, so
        // signing back in to the same account brought the whole chat back.
        clearChatHistory()
        // Then ARIA's memory: context, insights, context-memory file and
        // knowledge notes. After the chat clear, because erasing resets the
        // ARIA user id that the chat storage key is built from.
        AriaContextStore.shared.eraseMemory()
        // And the living profile: the who-you-are persona, the interview
        // flag and the QoL snapshot that quotes the persona.
        QualityOfLifeLivingStore.eraseLivingProfile()
        // And ARIA's companion settings, back to their defaults: memory and
        // folder switches, living-profile switch, tone, check-ins,
        // talkativeness and server voice.
        AriaCompanionPreferencesStore.erase()
        signOut(keepingChat: false)
        // Then everything else Forge keeps on this iPhone: every setting,
        // Keychain item and file, scheduled notifications and web caches.
        // Only the kept context-file copy and the voice-model download stay.
        // The next launch sweeps again before any store loads, so nothing
        // still held in memory can show or save back what was erased; until
        // then Forge shows only the close-and-reopen screen.
        ForgeLocalData.eraseEverything()
        self.session.restartNotice = .erased
    }

    /// `keepingChat`: an ordinary sign-out saves the transcript under this
    /// account so it is there on the next sign-in. Delete passes false so
    /// nothing is written back after `clearChatHistory()`.
    func signOut(keepingChat: Bool = true) {
        if keepingChat {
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
        let action = HealthKitLiveEvidence.reconnectAction(
            isLive: self.health.healthKitLive || hk.canWriteAnyRequestedType,
            canPresentSheet: hk.canPresentAuthorizationSheet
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
