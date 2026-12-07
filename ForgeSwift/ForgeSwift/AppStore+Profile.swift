import SwiftUI
import ForgeCore

extension AppStore {
    var lifestyleTargets: LifestyleTargets {
        LifestyleTargets.resolve(profile: userProfile, overrides: nutritionPreferences)
    }

    var progressSummary: ProgressSummary? {
        guard !workoutHistory.isEmpty || !personalRecords.isEmpty else { return nil }

        let calendar = Calendar.current
        let now = Date()
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let monthlyWorkouts = workoutHistory.filter { workout in
            guard let date = ForgeDates.parse(workout.date) else { return false }
            return date >= monthStart && date <= now
        }
        let monthlyRecords = personalRecords.filter { record in
            guard let date = ForgeDates.parse(record.date) else { return false }
            return date >= monthStart && date <= now
        }
        let recoveryDelta = Double(readiness.recoveryScore - readiness.sleepQuality)
        let summary = "You completed \(monthlyWorkouts.count) workouts this month with \(monthlyRecords.count) new PRs. Recovery is \(readiness.recoveryScore >= readiness.sleepQuality ? "trending up" : "asking for more attention")."

        return ProgressSummary(
            workoutsCompleted: monthlyWorkouts.count,
            newPRCount: monthlyRecords.count,
            recoveryDelta: recoveryDelta,
            summary: summary
        )
    }

    var primaryTrainingInsight: TrainingInsight? {
        guard !workoutHistory.isEmpty else { return nil }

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
        notificationSettings = settings   // didSet persists + reschedules
    }

    func setBriefNotificationsEnabled(_ isEnabled: Bool) {
        briefNotificationsEnabled = isEnabled   // didSet persists + reschedules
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
        nutritionPreferences = preferences   // didSet persists
        publishHomeWidgets()
    }

    func resyncNotifications(promptIfUndetermined: Bool = false) async {
        await ForgeNotificationScheduler.sync(
            settings: notificationSettings,
            briefEnabled: briefNotificationsEnabled,
            brief: ForgePersistence.loadBriefNotificationSettings(),
            promptIfUndetermined: promptIfUndetermined
        )
    }

    func loadDashboardFromAPI() async {
        dataLoadState = .loading
        await syncHealthBatchAndDashboard()
        await applyRemoteDailyPlan()
        await refreshCoachInsightsIfNeeded()
        publishHomeWidgets()
        dataLoadState = .loaded
        objectWillChange.send()
    }

    func deleteLocalAccount() {
        clearChatHistory()
        MedicationPharmacy.wipeSaved()
        PeopleDirectoryStore.forget()
        _ = MessageContextStore.shared.forgetAll()
        MenstrualHealthStore.shared.eraseForAccountDeletion()
        AriaContextStore.shared.eraseForAccountDeletion()
        PartnerCycleSharing.shared.discardRemoteSharing()
        PartnerInviteHandoff.clear()
        PartnerSupportGlanceStore.clear()
        userProfile = emptyProfile
        workoutHistory = []
        ForgeAuthClient.shared.eraseLocalIdentity()
        signOut(persistChat: false)
    }

    func signOut(persistChat: Bool = true) {
        if persistChat {
            persistChatSession()
        }
        HealthKitManager.shared.stopBidirectionalSync()
        ForgeAuthClient.shared.signOut()
        AriaContextStore.shared.configure(userId: "local-\(UUID().uuidString)")
        isAuthenticated = false
        isOnboarded = false
        authProvider = ""
        authEmail = ""
        AriaForgePrepHandoff.clearInterviewComplete()
        UserDefaults.standard.set(false, forKey: "forge.auth.session.v1")
        UserDefaults.standard.removeObject(forKey: "forge.auth.provider.v1")
        UserDefaults.standard.removeObject(forKey: "forge.auth.email.v1")
        resetInMemoryChat()
        lastCloudSyncError = nil
        lastLifeIngestError = nil
        isHealthKitPulling = false
        healthKitLive = false
        remoteSleepInsight = nil
        remoteProgressReview = nil
        metricSources = []
        activeTab = .home
        onboardingStep = 0
    }

    func exportUserDataJSON() -> String {
        let payload: [String: Any] = [
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "userId": persistenceUserId(),
            "profileName": userProfile.name,
            "readiness": readiness.overall,
            "dailyMetrics": [
                "steps": dailyMetrics.steps,
                "activeCalories": dailyMetrics.activeCalories,
                "hrv": dailyMetrics.hrv,
                "restingHR": dailyMetrics.restingHR,
                "totalSleepMinutes": dailyMetrics.totalSleep,
            ],
            "sources": metricSources,
            "workouts": workoutHistory.map {
                ["id": $0.id, "date": $0.date, "name": $0.name, "duration": $0.duration]
            },
            "personalRecords": personalRecords.map {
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
            isLive: healthKitLive || hk.canWriteAnyRequestedType,
            canPresentSheet: hk.canPresentAuthorizationSheet
        )
        switch action {
        case .resync:
            scheduleHealthKitHydrate()
        case .requestSheet:
            do {
                try await hk.requestAuthorization()
                healthKitLive = hk.isAuthorized
                objectWillChange.send()
                if healthKitLive {
                    scheduleHealthKitHydrate()
                } else {
                    lastLifeIngestError = LifeIngestError.skipped(
                        doing: "Couldn't reconnect Apple Health",
                        because: hk.authorizationErrorMessage
                            ?? "the Health permission sheet finished without granting read access"
                    )
                }
            } catch {
                healthKitLive = false
                lastLifeIngestError = hk.authorizationErrorMessage
                    ?? LifeIngestError.explain(
                        error,
                        doing: "Couldn't reconnect Apple Health"
                    )
            }
        case .openHealthSharing:
            healthKitLive = false
            lastLifeIngestError = HealthKitLiveEvidence.sharingAfterDeny
            hk.openAppleHealthSharingDestination()
        }
        objectWillChange.send()
    }

    /// Hydrate after an honest status flip. Keep Home / You interactive.
    private func scheduleHealthKitHydrate() {
        isHealthKitPulling = true
        objectWillChange.send()
        Task { @MainActor in
            await HealthKitManager.shared.applyConnectedHealthToForge()
            await refreshDailyData()
            healthKitLive = await HealthKitManager.shared.checkAuthorizationStatus()
            isHealthKitPulling = false
            objectWillChange.send()
        }
    }
}
