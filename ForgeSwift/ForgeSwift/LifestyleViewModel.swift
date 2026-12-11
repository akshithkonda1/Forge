import SwiftUI
import Combine
import ForgeCore

@MainActor
final class LifestyleViewModel: ObservableObject {
    @Published private(set) var metrics: LifestyleMetrics = .default
    @Published private(set) var recommendations: [AIRecommendation] = []
    @Published private(set) var isLoading = false
    @Published var error: LifestyleError?
    
    // Real-time health data
    @Published var healthStats: DailyHealthStats?
    @Published var weeklyTrends: [WeeklyHealthTrend] = []
    @Published var mindfulTrend: [MindfulDay] = []
    @Published var qolHistory: [QOLDay] = []
    /// Lifetime's six-month trends (sleep, training, protein). nil until read.
    @Published var longTermHabits: [LongTermTrend]?
    private var longTermReadAt: Date?
    /// 0...1 — share of life's pillars that had data behind the latest QoL score.
    /// The UI presents the number as an estimate when this is low.
    @Published private(set) var qolConfidence: Double = 0
    @Published var aiWorkouts: [AIWorkoutSuggestion] = []
    @Published var loggedMeals: [MealLog] = []
    /// Latest HealthKit blood glucose in mg/dL. Nil until a CGM shares into Health.
    @Published var latestGlucoseMgDl: Double?
    @Published var glucosePoints: [GlucosePoint] = []
    private var connectedDeviceIDs: [String] = []
    @Published var mindfulMinutesToday: Int = 0
    @Published var mindfulMinutesWeek: Int = 0
    @Published var deepHabits: [DeepHabit] = []
    /// ARIA's line on where to start in Optimize's life breakdown, and the area
    /// it was asked about (a new start area asks again).
    @Published var ariaBreakdownNote: String?
    private var ariaBreakdownNoteArea: LifeArea?

    // Live ARIA insights — overlay real Claude/Bedrock reasoning onto the cards.
    // When nil, the cards render their existing local heuristic content (fallback).
    @Published var aiLifeAnalysis: String?
    @Published var aiNutritionInsight: String?
    @Published var aiBestPicksNote: String?
    @Published var aiMealNote: String?
    /// ARIA's one line on a food pick, by recipe id. Missing → the pick's own
    /// reason is all the card shows.
    @Published var ariaFoodNotes: [String: String] = [:]
    @Published var aiInsightsLive = false      // true when the last refresh came from the remote engine
    @Published var aiInsightsLoading = false

    private let healthManager = HealthKitManager.shared
    private let workoutManager = WorkoutPlanManager()
    private let notificationManager = SmartNotificationManager.shared
    static let shared = LifestyleViewModel()

    private var lastLoadAt: Date?
    private var remindersArmed = false
    private var lastInsightAt: Date?
    private var lastInsightKey: String?
    private static let loadTTL: TimeInterval = 90
    private static let insightTTL: TimeInterval = 15 * 60

    init() {}

    // Personalization for QoL targets (protein/calorie/hydration/sleep-need).
    // Optional: population defaults are used when the profile has not set them.
    private var personalWeightKg: Double?
    private var personalAge: Int?
    private var personalSexFemale: Bool?

    var agingSnapshot: AgingSnapshot {
        AgingBridge.snapshot(age: personalAge, sexFemale: personalSexFemale, stats: healthStats)
    }

    var metabolicSnapshot: MetabolicHealthSnapshot {
        // Apple Watch-derived hints, from rollups HealthKit already fetched
        // (DailyHealthStats + weekly trends). No new HealthKit queries.
        let stats = healthStats
        let watchInputs = MetabolicWatchInputs(
            restingHRBpm: stats?.restingHeartRate ?? 0,
            hrvMs: stats?.hrv ?? 0,
            hrvBaselineMs: trailingMean(weeklyTrends.map(\.avgHRV)),
            vo2Max: stats?.vo2Max ?? 0,
            activeCalories: Double(stats?.activeCalories ?? 0),
            exerciseMinutes: stats?.exerciseMinutes ?? 0,
            sleepHours: stats?.sleepHours ?? 0,
            sleepBaselineHours: trailingMean(weeklyTrends.map(\.sleepHours))
        )
        return MetabolicHealthSnapshot.evaluate(
            meals: loggedMeals.map {
                MetabolicMealEvent(
                    name: $0.name,
                    date: $0.date,
                    calories: $0.calories,
                    carbs: $0.carbs,
                    protein: $0.protein,
                    fat: $0.fat
                )
            },
            glucose: glucosePoints,
            dayCarbs: healthStats?.carbs,
            dayProtein: healthStats?.protein,
            dayFat: healthStats?.fat,
            dayCalories: healthStats.map { Double($0.totalCalories) },
            connectedDeviceIDs: connectedDeviceIDs,
            watchEstimate: MetabolicWatchEstimate.evaluate(watchInputs),
            isEnabled: AppStore.isMetabolicHealthEnabled()
        )
    }

    /// Mean of positive values; 0 when there is no data. Used for watch-derived
    /// baselines (HRV, sleep) — zeros are missing HealthKit fields, not readings.
    private func trailingMean(_ values: [Double]) -> Double {
        let valid = values.filter { $0 > 0 }
        guard !valid.isEmpty else { return 0 }
        return valid.reduce(0, +) / Double(valid.count)
    }

    /// Copied from the live AppStore — AppStore is a @StateObject, not a singleton.
    private var storeDeepSleepMinutes: Double?
    private var storeReadinessStress0to1: Double?

    /// Feed the signed-in profile so QoL targets are personal, not one-size-fits-all.
    /// Safe to call repeatedly; it only copies the fields QoL uses.
    func applyPersonalization(
        _ profile: UserProfile?,
        dailyDeepSleepMinutes: Int = 0,
        readinessStressLevel: Int = 0
    ) {
        personalWeightKg = profile?.weight
        personalAge = profile?.age
        if let sex = profile?.biologicalSex {
            switch sex {
            case .female: personalSexFemale = true
            case .male: personalSexFemale = false
            case .intersex, .preferNotToSay: personalSexFemale = nil
            }
        }
        storeDeepSleepMinutes = dailyDeepSleepMinutes > 0 ? Double(dailyDeepSleepMinutes) : nil
        storeReadinessStress0to1 = readinessStressLevel > 0
            ? min(1, max(0, Double(readinessStressLevel) / 100.0))
            : nil
        if let devices = profile?.connectedDevices {
            connectedDeviceIDs = HealthDeviceCatalog.migrateStoredIDs(devices)
        }
    }

    func load(force: Bool = false) async {
        guard !isLoading else { return }
        if !force,
           let last = lastLoadAt,
           Date().timeIntervalSince(last) < Self.loadTTL,
           healthStats != nil {
            applyCachedHealth()
            if glucosePoints.isEmpty, healthManager.isAuthorized {
                await loadGlucoseIfNeeded()
            }
            return
        }
        isLoading = true
        defer { isLoading = false }
        error = nil

        // Apple Health and notifications are optional. A denied prompt must not
        // blank the whole Lifestyle tab — that was the "unusable" bug.
        // Don't re-prompt on every tab tap.
        if !healthManager.isAuthorized {
            _ = try? await healthManager.requestAuthorization()
            if healthManager.isAuthorized {
                await healthManager.applyConnectedHealthToForge()
            }
        }

        await healthManager.fetchTodayStats(force: force)
        healthStats = healthManager.todayStats
        loggedMeals = healthManager.loggedMeals
        if healthManager.isAuthorized {
            await loadGlucoseIfNeeded(force: force)
        }

        await AriaAgingNorms.refresh()

        metrics = (try? await fetchMetrics()) ?? .default
        recommendations = (try? await fetchRecommendations()) ?? []
        qolHistory = LifestyleWellbeingStore.recordQOL(metrics.qualityOfLifeScore)
        lastLoadAt = Date()

        if !remindersArmed {
            remindersArmed = true
            await scheduleSmartReminders()
        }
        syncAriaContext()
    }

    func refresh() async { await load(force: true) }

    /// Trends and mindful minutes — only when Wellbeing is on screen.
    func loadWellbeingExtrasIfNeeded() async {
        if weeklyTrends.isEmpty {
            await healthManager.fetchWeeklyTrends()
            weeklyTrends = healthManager.weeklyTrends
        }
        if mindfulTrend.isEmpty {
            await healthManager.fetchMindfulTrend()
            mindfulTrend = healthManager.mindfulTrend
        }
        if mindfulMinutesToday == 0 && mindfulMinutesWeek == 0 {
            let now = Date()
            let startOfDay = Calendar.current.startOfDay(for: now)
            let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? startOfDay
            async let today = healthManager.fetchMindfulMinutes(from: startOfDay, to: now)
            async let week = healthManager.fetchMindfulMinutes(from: weekAgo, to: now)
            mindfulMinutesToday = Int(await today)
            mindfulMinutesWeek = Int(await week)
        }
    }

    /// Workout cards — only when AI Optimize is on screen.
    func loadWorkoutsIfNeeded() async {
        guard aiWorkouts.isEmpty else { return }
        aiWorkouts = await generateAIWorkouts(from: healthStats)
    }

    /// Six months of sleep, workouts and protein from Apple Health, read at most
    /// hourly. Without Health access every trend says it has no data yet.
    func loadLongTermHabitsIfNeeded(now: Date = Date()) async {
        if let at = longTermReadAt, now.timeIntervalSince(at) < 3600, longTermHabits != nil { return }
        longTermReadAt = now
        let calendar = Calendar.current
        let days = LongTermHabits.lookbackDays(now: now, calendar: calendar)
        async let nights = healthManager.fetchLongTermNightlySleep(days: days)
        async let workouts = healthManager.fetchLongTermWorkoutDays(days: days)
        async let protein = healthManager.fetchLongTermDailyProtein(days: days)
        let (nightly, workoutDays, dailyProtein) = await (nights, workouts, protein)
        longTermHabits = [
            LongTermHabits.sleep(nightly: nightly, now: now, calendar: calendar),
            LongTermHabits.training(workoutDays: workoutDays, now: now, calendar: calendar),
            LongTermHabits.food(dailyProtein: dailyProtein, now: now, calendar: calendar),
        ]
    }

    func loadGlucoseIfNeeded(force: Bool = false) async {
        guard healthManager.isAuthorized else { return }
        if !force, !glucosePoints.isEmpty { return }
        glucosePoints = await healthManager.fetchRecentBloodGlucose()
        if let latest = glucosePoints.first?.mgdl {
            latestGlucoseMgDl = latest
        } else {
            latestGlucoseMgDl = await healthManager.fetchLatestBloodGlucoseMgDl()
        }
    }

    private func applyCachedHealth() {
        if healthStats == nil { healthStats = healthManager.todayStats }
        if loggedMeals.isEmpty { loggedMeals = healthManager.loggedMeals }
        if weeklyTrends.isEmpty { weeklyTrends = healthManager.weeklyTrends }
        if mindfulTrend.isEmpty { mindfulTrend = healthManager.mindfulTrend }
    }

    func syncAriaContext() {
        // Deep habit companion: markers/social are carried via FakeHealthPack when HealthKit is seeded;
        // until HealthKitManager exposes them, HabitEngine works from sleep variance + steps + macros.
        AriaContextStore.shared.syncLifestyleSignals(
            metrics: metrics,
            stats: healthStats,
            recommendations: recommendations,
            loggedMeals: loggedMeals
        )
        deepHabits = AriaContextStore.shared.context.deepHabits
        LifestyleWidgetBridge.update(metrics: metrics, recommendations: recommendations)
        fileAppleHealthFacts()
    }

    private func fileAppleHealthFacts() {
        var facts: [AriaKnowledgeFact] = []
        if let stats = healthStats {
            if stats.sleepHours > 0 {
                facts.append(AriaKnowledgeFact(
                    category: .appleHealth,
                    kind: "sleep",
                    summary: String(format: "Last night: %.1f hours of sleep.", stats.sleepHours),
                    source: "apple-health"
                ))
            }
            if stats.steps > 0 {
                facts.append(AriaKnowledgeFact(
                    category: .appleHealth,
                    kind: "steps",
                    summary: "Steps today: \(stats.steps).",
                    source: "apple-health"
                ))
            }
            if stats.hrv > 0 {
                facts.append(AriaKnowledgeFact(
                    category: .appleHealth,
                    kind: "hrv",
                    summary: String(format: "HRV today: %.0f ms.", stats.hrv),
                    source: "apple-health"
                ))
            }
            if let glucose = latestGlucoseMgDl {
                facts.append(AriaKnowledgeFact(
                    category: .appleHealth,
                    kind: "glucose",
                    summary: "Latest glucose: \(Int(glucose.rounded())) mg/dL.",
                    source: "apple-health"
                ))
            }
        }
        if !agingSnapshot.oneBreathLine.isEmpty {
            facts.append(AriaKnowledgeFact(
                category: .appleHealth,
                kind: "aging",
                summary: agingSnapshot.oneBreathLine,
                source: "apple-health"
            ))
        }
        facts.append(AriaKnowledgeFact(
            category: .appleHealth,
            kind: "qol",
            summary: "Lifestyle QoL \(metrics.qualityOfLifeScore)/100 — the number ARIA uses.",
            source: "apple-health"
        ))
        AriaKnowledgeLedgerStore.replace(category: .appleHealth, source: "apple-health", with: facts)
    }

    /// Overlay ARIA onto the cards. Local orchestrators always run (testers
    /// and on-device mode). Remote Bedrock stays opt-in via pull-to-refresh.
    func refreshAIInsights(store: AppStore, allowNetwork: Bool = false) async {
        guard !aiInsightsLoading else { return }
        if aiLifeAnalysis == nil {
            aiLifeAnalysis = localLifestyleSummary()
        }
        let localCoach = AriaService.shouldUseTestReadyDummy || AriaOperatingMode.current.isLocalTesting
        guard allowNetwork || localCoach else { return }

        let key = insightCacheKey
        if let lastInsightAt,
           lastInsightKey == key,
           Date().timeIntervalSince(lastInsightAt) < Self.insightTTL {
            return
        }

        aiInsightsLoading = true
        defer { aiInsightsLoading = false }

        syncAriaContext()
        let analysisResp = await store.ariaInsight(prompt: lifestyleAnalysisPrompt(store: store))
        if let prose = analysisResp.map({ $0.proseSummary ?? $0.message }) {
            aiLifeAnalysis = prose
        }
        // Testers run the full local coach — treat that as live ARIA, not a dead badge.
        aiInsightsLive = analysisResp != nil && (
            !AriaService.shared.isLocalFallback || AriaService.shared.isTestReady
        )
        lastInsightAt = Date()
        lastInsightKey = key
    }

    private var insightCacheKey: String {
        "\(metrics.qualityOfLifeScore)|\(metrics.dailySteps)|\(Int(healthStats?.protein ?? 0))|\(metrics.stressLevel.rawValue)"
    }

    private func localLifestyleSummary() -> String {
        let qol = metrics.qualityOfLifeScore
        if qol >= 80 {
            return "Today looks solid — keep the same small habits. Sleep, water, and a walk will compound."
        }
        if metrics.stressLevel == .high || (healthStats?.hrv ?? 100) < 40 {
            return "Recovery is asking for less today. One easy win: water, a short walk, or an earlier night."
        }
        if metrics.sleepAverage < 7 {
            return "Sleep is the highest-leverage change right now. Protect bedtime — everything else gets easier."
        }
        return "One small change today beats a perfect plan. Pick water, a walk, or protein at the next meal."
    }

    private func lifestyleAnalysisPrompt(store: AppStore) -> String {
        let s = healthStats
        let t = store.lifestyleTargets
        return """
        Analyze my lifestyle today in 2-3 sentences. QOL \(metrics.qualityOfLifeScore)/100, \
        sleep \(String(format: "%.1f", metrics.sleepAverage))h (target \(String(format: "%.1f", t.sleepHoursTarget))), \
        \(metrics.dailySteps) steps (target \(t.stepTarget)), \
        stress \(metrics.stressLevel.rawValue), protein \(Int(s?.protein ?? 0))g (target \(t.proteinGrams)), \
        HRV \(Int(s?.hrv ?? 0))ms. \
        What is the single highest-impact change I should make right now?
        """
    }

    private func nutritionCoachPrompt(store: AppStore) -> String {
        let s = healthStats
        let t = store.lifestyleTargets
        return """
        Coach my nutrition in 2-3 sentences. Today: \(Int(s?.protein ?? 0))g protein (target \(t.proteinGrams)), \
        \(s?.totalCalories ?? 0) kcal (target \(t.calorieTarget)), \(Int(s?.water ?? 0)) glasses water today \
        (target \(t.waterGlassesTarget)). \
        Give one specific, actionable tip for my next meal.
        """
    }

    /// Lazy ARIA coaching note for the restaurant "Best Picks" — fired only when the
    /// Restaurants tab appears. Leaves the note nil (heuristic-only) on failure.
    func refreshBestPicksNote(store: AppStore) async {
        guard aiBestPicksNote == nil else { return }
        let t = store.lifestyleTargets
        let gap = max(0, t.proteinGrams - Int(healthStats?.protein ?? 0))
        let kcalLeft = max(0, t.calorieTarget - (healthStats?.totalCalories ?? 0))
        let prompt = """
        I'm picking a restaurant meal. I have about \(gap)g protein and \(kcalLeft) kcal left today. \
        In 1-2 sentences, what should I prioritize ordering to close my protein gap without \
        overshooting calories?
        """
        let resp = await store.ariaInsight(prompt: prompt)
        aiBestPicksNote = resp.map { $0.proseSummary ?? $0.message }
    }

    /// Lazy ARIA line for a Cooking or Treats pick: why this recipe, today. Asked
    /// once per recipe; a failed or empty answer leaves the card on its own reason.
    func refreshAriaFoodNote(for pick: FoodPick, occasion: String, store: AppStore) async {
        guard ariaFoodNotes[pick.meal.id] == nil else { return }
        let t = store.lifestyleTargets
        let gap = max(0, t.proteinGrams - Int(healthStats?.protein ?? 0))
        let kcalLeft = max(0, t.calorieTarget - (healthStats?.totalCalories ?? 0))
        let prompt = """
        In one sentence, tell me why \(pick.meal.name) (\(pick.meal.calories) kcal, \(pick.meal.protein) g protein) \
        is a good \(occasion) for me today. I have about \(kcalLeft) kcal and \(gap) g protein left.
        """
        let resp = await store.ariaInsight(prompt: prompt)
        if let line = resp.map({ $0.proseSummary ?? $0.message }), !line.isEmpty {
            ariaFoodNotes[pick.meal.id] = line
        }
    }

    /// Lazy ARIA dish suggestion for the Nutrition tab's meal-suggestions card.
    /// Distinct from the macro coach tip; nil → heuristic rows only.
    func refreshMealNote(store: AppStore) async {
        guard aiMealNote == nil else { return }
        let t = store.lifestyleTargets
        let gap = max(0, t.proteinGrams - Int(healthStats?.protein ?? 0))
        let kcalLeft = max(0, t.calorieTarget - (healthStats?.totalCalories ?? 0))
        let prompt = """
        Suggest one specific dish or meal to eat next, in a single sentence, to help me close \
        a \(gap)g protein gap within \(kcalLeft) kcal remaining today.
        """
        let resp = await store.ariaInsight(prompt: prompt)
        aiMealNote = resp.map { $0.proseSummary ?? $0.message }
    }

    /// Lazy ARIA macro coaching tip for `AINutritionCoachCard` — fired only when
    /// that card appears. Distinct from the meal-suggestion and best-picks notes
    /// above; nil → the card's local heuristic tips render instead (never fake
    /// "LIVE" badge, since the card only shows that badge once this is set).
    func refreshNutritionCoachNote(store: AppStore) async {
        guard aiNutritionInsight == nil else { return }
        let resp = await store.ariaInsight(prompt: nutritionCoachPrompt(store: store))
        aiNutritionInsight = resp.map { $0.proseSummary ?? $0.message }
    }

    /// Lazy ARIA line for the breakdown's "Start here": ARIA sees every area's
    /// read and answers in one sentence. A failed or empty answer leaves the
    /// card on its own change line.
    func refreshBreakdownNote(start: LifeAreaRead, reads: [LifeAreaRead], store: AppStore) async {
        guard ariaBreakdownNoteArea != start.area else { return }
        ariaBreakdownNoteArea = start.area
        ariaBreakdownNote = nil
        let picture = reads.map { "\($0.area.title): \($0.now) (\($0.level.label))" }.joined(separator: "; ")
        let prompt = """
        Here is my day by area: \(picture). I'm starting with \(start.area.title.lowercased()). \
        In one sentence, tell me the single change to make there today and why it matters most right now.
        """
        let resp = await store.ariaInsight(prompt: prompt)
        guard ariaBreakdownNoteArea == start.area else { return }
        if let line = resp.map({ $0.proseSummary ?? $0.message }), !line.isEmpty {
            ariaBreakdownNote = line
        }
    }

    func logMeal(name: String, calories: Double, protein: Double, carbs: Double, fat: Double) async {
        let meal = MealLog(name: name, calories: calories, protein: protein, carbs: carbs, fat: fat)
        do {
            try await healthManager.logMeal(meal)
            ForgeHaptics.play(.success)
        } catch {
            // The write did not land in Apple Health — say so in the hand.
            ForgeHaptics.play(.warning)
        }
        await refresh()
    }
    
    func logWater(glasses: Int) async {
        do {
            try await healthManager.logWater(
                milliliters: HydrationEngine.milliliters(fromGlasses: Double(glasses))
            )
            ForgeHaptics.play(.success)
        } catch {
            ForgeHaptics.play(.warning)
        }
        await refresh()
    }
    
    func logMindfulSession(minutes: Int) async {
        do {
            try await healthManager.logMindfulSession(minutes: Double(minutes))
            ForgeHaptics.play(.success)
        } catch {
            ForgeHaptics.play(.warning)
            ReliabilityLog.noteFailure(.healthKit, .healthWrite, error: error)
        }
        await refresh()
    }

    private func generateAIWorkouts(from stats: DailyHealthStats?) async -> [AIWorkoutSuggestion] {
        var suggestions: [AIWorkoutSuggestion] = []
        
        if let hrv = stats?.hrv, hrv < 30 {
            let recoveryWorkout = await workoutManager.generateAIWorkout(
                goals: [.mobility],
                equipment: [.bodyweight, .bands],
                duration: 30
            )
            suggestions.append(AIWorkoutSuggestion(
                title: "Active Recovery",
                reason: "HRV is low (\(Int(hrv))ms) — prioritize mobility and light movement",
                workout: recoveryWorkout
            ))
        } else {
            let strengthWorkout = await workoutManager.generateAIWorkout(
                goals: [.strength, .hypertrophy],
                equipment: [.barbell, .dumbbells],
                duration: 60
            )
            suggestions.append(AIWorkoutSuggestion(
                title: "Strength Focus",
                reason: "Recovery metrics are solid — time to push hard",
                workout: strengthWorkout
            ))
        }
        
        if let stats, stats.steps < 6000 {
            let cardioWorkout = await workoutManager.generateAIWorkout(
                goals: [.endurance],
                equipment: [.bodyweight],
                duration: 30
            )
            suggestions.append(AIWorkoutSuggestion(
                title: "HIIT Cardio",
                reason: "Only \(stats.steps) steps today — let's boost activity",
                workout: cardioWorkout
            ))
        }
        
        return suggestions
    }
    
    private func scheduleSmartReminders() async {
        // Hydration reminder every 2 hours
        await notificationManager.scheduleHydrationReminder(every: 2)
        
        // Meal reminders
        var lunch = DateComponents()
        lunch.hour = 12
        lunch.minute = 0
        await notificationManager.scheduleMealReminder(time: lunch, mealType: "Lunch")
        
        var dinner = DateComponents()
        dinner.hour = 18
        dinner.minute = 30
        await notificationManager.scheduleMealReminder(time: dinner, mealType: "Dinner")
        
        // Sleep reminder
        var bedtime = DateComponents()
        bedtime.hour = 22
        bedtime.minute = 0
        await notificationManager.scheduleSleepReminder(bedtime: bedtime)
    }

    private func fetchMetrics() async throws -> LifestyleMetrics {
        // Grade every aspect of life we actually have data for, personalized to
        // the profile. No fabricated "82" when data is thin and no "insufficient
        // data" refusal — the calculator scores whatever is present and reports
        // how much of life that covered via `confidence`.
        let stats = healthStats
        let persona = QualityOfLifeLivingStore.loadPersona()
        let inputs = qualityOfLifeInputs(from: stats, persona: persona)
        // Smooth against yesterday so one noisy night doesn't swing a measure
        // that is meant to be stable; scaled by today's confidence internally.
        let previousOverall = LifestyleWellbeingStore.loadQOLHistory()
            .last { !Calendar.current.isDateInToday($0.date) }?.score
        let qol = QualityOfLifeCalculator.score(from: inputs, persona: persona)
            .smoothed(previousOverall: previousOverall)
        qolConfidence = qol.confidence
        QualityOfLifeLivingStore.publish(qol, persona: persona)

        let sleepQuality = qol.score(for: .sleep) ?? 0
        let nutritionScore = qol.score(for: .nutrition) ?? 0

        // Legacy display fields are projections of the independent pillars so the
        // existing cards keep rendering; `qualityOfLifeScore` is the authority.
        let physicalHealth = average(of: [qol.score(for: .activity),
                                          qol.score(for: .vitals),
                                          qol.score(for: .hydration)])
        let mentalWellbeing = qol.score(for: .mind) ?? qol.score(for: .vitals) ?? 0
        let energyLevels = average(of: [qol.score(for: .sleep),
                                        qol.score(for: .activity),
                                        qol.score(for: .vitals)])

        let sleepNeed = persona.sleepNeedPreferenceHours
            ?? personalAge.map { $0 < 18 ? 9.0 : ($0 >= 65 ? 7.5 : 8.0) }
            ?? 8.0
        let stress: StressLevel = {
            guard let hrv = stats?.hrv, hrv > 0 else { return .medium }
            return hrv < 30 ? .high : hrv < 50 ? .medium : .low
        }()

        return LifestyleMetrics(
            sleepAverage: stats?.sleepHours ?? 0,
            sleepTarget: sleepNeed,
            nutritionQuality: Double(nutritionScore) / 100.0,
            dailySteps: stats?.steps ?? 0,
            stressLevel: stress,
            qualityOfLifeScore: qol.overall,
            physicalHealth: physicalHealth,
            mentalWellbeing: mentalWellbeing,
            energyLevels: energyLevels,
            sleepQuality: sleepQuality,
            nutritionScore: nutritionScore
        )
    }

    private func qualityOfLifeInputs(
        from stats: DailyHealthStats?,
        persona: QualityOfLifePersona
    ) -> QualityOfLifeInputs {
        var inputs = QualityOfLifeInputs()
        inputs.bodyMassKg = personalWeightKg
        inputs.age = personalAge
        inputs.biologicalSexFemale = personalSexFemale
        inputs.mindfulMinutes = mindfulMinutesToday > 0 ? Double(mindfulMinutesToday) : nil
        inputs.sleepNeedPreferenceHours = persona.sleepNeedPreferenceHours
        inputs.workStrain0to10 = persona.workStrain0to10
        inputs.socialConnection0to10 = persona.socialEnergy0to10
        inputs.weeklyMood0to10 = AriaKnowledgeLedgerStore.load().latestWeeklyMood(
            prefs: AriaCompanionPreferencesStore.load()
        )
        let weekBusy = CalendarManager.shared.weekBusyWindows
        if weekBusy > 0 {
            inputs.calendarBusyness0to1 = min(1, Double(weekBusy) / 14.0)
        }

        // Personal HRV baseline from the trailing week, so recovery is scored
        // against the individual's own norm rather than a population constant.
        let recentHRV = weeklyTrends.map(\.avgHRV).filter { $0 > 0 }
        if !recentHRV.isEmpty {
            inputs.hrvBaselineMs = recentHRV.reduce(0, +) / Double(recentHRV.count)
        }

        if let deep = storeDeepSleepMinutes {
            inputs.deepSleepMinutes = deep
        }
        if let night = HealthKitSleepService.shared.cachedSleepData.first {
            if night.deepMinutes > 0 { inputs.deepSleepMinutes = Double(night.deepMinutes) }
            if night.remMinutes > 0 { inputs.remSleepMinutes = Double(night.remMinutes) }
        }

        guard let stats else {
            // Stress from readiness when HK stats are thin.
            if let readinessStress = storeReadinessStress0to1 {
                inputs.stressLevel0to1 = readinessStress
            }
            return inputs
        }
        inputs.sleepHours = stats.sleepHours > 0 ? stats.sleepHours : nil
        inputs.steps = stats.steps > 0 ? stats.steps : nil
        inputs.activeCalories = stats.activeCalories > 0 ? stats.activeCalories : nil
        inputs.exerciseMinutes = stats.exerciseMinutes > 0 ? stats.exerciseMinutes : nil
        inputs.proteinGrams = stats.protein > 0 ? stats.protein : nil
        inputs.totalCalories = stats.totalCalories > 0 ? stats.totalCalories : nil
        inputs.fiberGrams = stats.fiber > 0 ? stats.fiber : nil
        inputs.addedSugarGrams = stats.sugar > 0 ? stats.sugar : nil
        inputs.waterGlasses = stats.water > 0 ? stats.water : nil
        inputs.hrvMs = stats.hrv > 0 ? stats.hrv : nil
        inputs.restingHR = stats.restingHeartRate > 0 ? stats.restingHeartRate : nil
        inputs.vo2Max = stats.vo2Max > 0 ? stats.vo2Max : nil
        if stats.oxygenSaturation > 0 {
            // HealthKit reports SpO2 as a 0...1 fraction; the scorer wants percent.
            inputs.oxygenSaturationPercent = stats.oxygenSaturation <= 1
                ? stats.oxygenSaturation * 100
                : stats.oxygenSaturation
        }
        inputs.respiratoryRate = stats.respiratoryRate > 0 ? stats.respiratoryRate : nil
        if stats.hrv > 0 {
            inputs.stressLevel0to1 = stats.hrv < 30 ? 0.85 : (stats.hrv < 50 ? 0.45 : 0.2)
        } else if let readinessStress = storeReadinessStress0to1 {
            inputs.stressLevel0to1 = readinessStress
        }
        return inputs
    }

    private func average(of values: [Int?]) -> Int {
        let present = values.compactMap { $0 }
        guard !present.isEmpty else { return 0 }
        return present.reduce(0, +) / present.count
    }

    private func fetchRecommendations() async throws -> [AIRecommendation] {
        var recommendations: [AIRecommendation] = []
        
        // Generate personalized recommendations based on real data
        if let stats = healthStats {
            // Protein recommendation
            if stats.protein < 150 {
                let target = max(100, Int((personalWeightKg ?? 75) * 1.6))
                let deficit = max(0, target - Int(stats.protein))
                recommendations.append(AIRecommendation(
                    title: "Increase protein by \(deficit)g",
                    description: "You've consumed \(Int(stats.protein))g today. Add \(deficit)g to hit your \(target)g target — try Greek yogurt or chicken.",
                    impact: .high,
                    category: .nutrition
                ))
            }
            
            // Sleep recommendation
            if stats.sleepHours < 7.5 {
                let deficit = 8.0 - stats.sleepHours
                recommendations.append(AIRecommendation(
                    title: "Add \(String(format: "%.1f", deficit)) hours of sleep",
                    description: "Last night: \(String(format: "%.1f", stats.sleepHours))h. Deep sleep improves by 18% when you hit 8 hours.",
                    impact: .high,
                    category: .sleep
                ))
            }
            
            // HRV/Recovery recommendation
            if stats.hrv < 40 {
                recommendations.append(AIRecommendation(
                    title: "Priority: Recovery",
                    description: "HRV is \(Int(stats.hrv))ms (low). Consider mobility work, meditation, or a rest day.",
                    impact: .high,
                    category: .wellbeing
                ))
            }
            
            // Steps recommendation
            if stats.steps < 8000 {
                let deficit = 10000 - stats.steps
                recommendations.append(AIRecommendation(
                    title: "Boost movement by \(deficit.formatted()) steps",
                    description: "Currently at \(stats.steps.formatted()) steps. A 15-min walk adds ~2,000 steps.",
                    impact: .medium,
                    category: .fitness
                ))
            }
        }
        
        // Add baseline recommendations if none generated
        if recommendations.isEmpty {
            return AIRecommendation.sampleRecommendations
        }
        
        return recommendations
    }
}
