import Foundation
import Combine
import UIKit
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

extension AppStore {

    /// Readiness first, then the cycle scale. Every production path uses this
    /// so a later session builder cannot forget the snapshot.
    func scaledWorkout(
        _ workout: WorkoutPlan,
        readiness: ReadinessData,
        experience: ExperienceLevel
    ) -> WorkoutPlan {
        Self.scaledWorkout(
            workout,
            readiness: readiness,
            experience: experience,
            cycle: MenstrualHealthStore.shared.trainingSnapshot
        )
    }

    /// The same scale for work off the main actor (the daily refresh). The
    /// caller reads the cycle snapshot on the main actor first.
    nonisolated static func scaledWorkout(
        _ workout: WorkoutPlan,
        readiness: ReadinessData,
        experience: ExperienceLevel,
        cycle: MenstrualCycleSnapshot?
    ) -> WorkoutPlan {
        AdaptiveEngine.apply(
            to: workout,
            readiness: readiness,
            experience: experience,
            cycle: cycle
        )
    }

    /// Pushes today's session read (readiness framing, muscle emphasis,
    /// intensity flags, calorie projection — the same lines
    /// `WorkoutInsightsView` already renders under "ARIA INSIGHTS") into
    /// ARIA's shared context, so the main chat can reference this session
    /// instead of reasoning about the plan from scratch. Guards against
    /// re-pushing the same read every time the workout screen re-renders.
    @MainActor
    func shareWorkoutInsightsIfNeeded(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        let text = "Train: " + lines.joined(separator: " ")
        guard AriaContextStore.shared.context.lastInsights.first != text else { return }
        AriaContextStore.shared.addInsight(text)
    }

    func startWorkout() {
        self.workout.currentExerciseIndex = 0
        self.workout.currentSet = 1
        self.workout.isWorkoutActive = true
        // A new session must not inherit a clock left behind by a killed workout.
        _ = WorkoutCardiacSession.begin(startedAt: Date())
    }

    /// Open Train on today's plan without starting the session. Home and empty
    /// states land here so the board — day call, age chip, Start — is the CTA.
    func openTrainHome() {
        if self.workout.todayWorkout == nil {
            rebuildTodayPlanFromLife()
        }
        self.navigation.activeTab = .workout
    }

    /// Open today's existing plan without rewriting it from life signals.
    /// Rebuilds only when there is nothing to start.
    func startExistingWorkout() {
        if !self.workout.isWorkoutActive {
            if self.workout.todayWorkout == nil {
                rebuildTodayPlanFromLife()
            }
            startWorkout()
        }
        self.navigation.activeTab = .workout
    }

    func nextSet() {
        self.workout.currentSet += 1
    }

    func nextExercise() {
        self.workout.currentExerciseIndex += 1
        self.workout.currentSet = 1
    }

    func endWorkout(
        completed: Bool = true,
        startedAt: Date? = nil,
        elapsedSeconds: Int? = nil,
        energyKilocalories: Double? = nil,
        setLog: [PersistedSetLog] = []
    ) {
        self.workout.isWorkoutActive = false
        WorkoutCardiacSession.clear()
        self.workout.currentExerciseIndex = 0
        self.workout.currentSet = 1
        
        let planId = self.workout.todayWorkout?.id ?? "today-workout"
        if let workout = self.workout.todayWorkout, completed {
            let minutes = max(1, (elapsedSeconds ?? (workout.duration * 60)) / 60)
            let finishedAt = WorkoutSessionStamp.finishedAt(
                startedAt: startedAt,
                elapsedSeconds: elapsedSeconds
            )
            let history = WorkoutHistory(
                id: UUID().uuidString,
                date: ISO8601DateFormatter().string(from: finishedAt),
                name: workout.name,
                type: workout.type,
                duration: minutes,
                // Actual logged volume when we have it; plan estimate only
                // for finishes that never went through the set logger.
                volume: setLog.isEmpty
                    ? workout.exercises.reduce(0) { $0 + ($1.sets * ($1.weight ?? 0)) }
                    : setLog.reduce(0) { $0 + $1.repsPerformed * max(1, $1.weightUsed) },
                intensity: workout.intensity
            )
            self.health.workoutHistory.insert(history, at: 0)
            let energy = energyKilocalories ?? Double(workout.estimatedCalories)
            let started = startedAt ?? finishedAt.addingTimeInterval(-TimeInterval(max(1, minutes) * 60))
            // Local record first — HealthKit is a mirror, never the only
            // copy. The mirror save is an outbox entry retried until it
            // lands, instead of a fire-and-forget that silently no-ops
            // without permission.
            let record = CompletedWorkoutRecord(
                id: history.id,
                startedAt: started,
                finishedAt: finishedAt,
                name: workout.name,
                typeRaw: workout.type.rawValue,
                durationMinutes: minutes,
                volume: history.volume,
                intensityRaw: workout.intensity.rawValue,
                energyKilocalories: energy
            )
            let unit = unitsLabel
            LocalWorkoutStore.update { archive in
                archive.append(record)
                for candidate in LocalWorkoutArchive.personalRecordCandidates(from: setLog) {
                    archive.recordPersonalRecord(
                        exercise: candidate.exercise, value: candidate.value, unit: unit)
                }
            }
            for candidate in LocalWorkoutArchive.personalRecordCandidates(from: setLog) {
                updatePersonalRecord(exercise: candidate.exercise, value: candidate.value, unit: unit)
            }
            Task { await retryPendingHealthKitWorkouts() }
        }
        // The session is over either way; a resume offer for it would be a lie.
        WorkoutSessionSnapshotStore.clear()
        recomputeStreak()

        Task {
            await FeedbackService.shared.processPlanOutcome(
                userId: AriaContextStore.shared.context.userId,
                planId: planId,
                completed: completed
            )
        }
    }

    // MARK: - Chat Actions

    func adoptWorkoutFromRichCard(_ card: RichCardData) {
        guard card.type == .workoutPlan,
              let name = card.workoutName,
              let moves = card.workoutExercises, !moves.isEmpty else { return }
        let duration = card.workoutDuration ?? max(20, moves.count * 8)
        let exercises = moves.enumerated().map { idx, move in
            Exercise(
                id: "aria-live-\(idx)",
                name: move.name,
                sets: move.sets,
                reps: move.reps,
                weight: nil,
                restSeconds: 60,
                notes: nil
            )
        }
        let intensity: WorkoutIntensity = {
            if duration >= 50 { return .high }
            if duration >= 35 { return .moderate }
            return .low
        }()
        let plan = WorkoutPlan(
            id: "aria-today-\(UUID().uuidString.prefix(6))",
            name: name,
            type: .strength,
            duration: duration,
            intensity: intensity,
            exercises: exercises
        )
        self.workout.todayWorkout = scaledWorkout(
            plan,
            readiness: self.health.readiness,
            experience: self.profile.userProfile.experienceLevel
        )
    }

    /// Lifestyle suggestion → today's Train board, already scaled.
    func adoptCustomWorkoutPlan(_ plan: CustomWorkoutPlan) {
        guard !self.workout.isWorkoutActive else { return }
        let exercises = plan.exercises.enumerated().map { index, move in
            Exercise(
                id: move.id.uuidString,
                name: move.name,
                sets: move.sets,
                reps: "\(move.reps)",
                weight: nil,
                restSeconds: move.restSeconds,
                notes: nil
            )
        }
        let mapped = WorkoutPlan(
            id: plan.id.uuidString,
            name: plan.name,
            type: .strength,
            duration: plan.duration,
            intensity: .moderate,
            exercises: exercises
        )
        self.workout.todayWorkout = scaledWorkout(
            mapped,
            readiness: self.health.readiness,
            experience: self.profile.userProfile.experienceLevel
        )
    }

    /// User feels good — add a working set on this movement without undoing ARIA's scale.
    func addFeltSet(exerciseId: String) {
        guard var workout = self.workout.todayWorkout,
              let index = workout.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        workout.exercises[index].sets += 1
        self.workout.todayWorkout = workout
    }
    
    // MARK: - Data Management

    func recomputeStreak() {
        self.health.currentStreak = Self.consecutiveWorkoutStreak(self.health.workoutHistory)
    }

    /// A fact about today — not a streak to protect.
    var didTrainToday: Bool {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return self.health.workoutHistory.contains { history in
            guard let historyDate = WorkoutHistoryDate.parse(history.date, calendar: cal) else { return false }
            return cal.isDate(historyDate, inSameDayAs: today)
        }
    }

    /// Pure. `nonisolated` so the daily-refresh compute can run it off the main actor.
    /// Old streak parse, cached. The combined formatter is tried first, then
    /// `.withFullDate`, which reads `yyyy-MM-dd` as GMT midnight. `startOfDay`
    /// then uses `calendar`, so a zone west of UTC can land on the previous day.
    private static let streakInstantParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private static let streakDayParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    nonisolated static func consecutiveWorkoutStreak(
        _ history: [WorkoutHistory],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let cal = calendar

        func dayStart(_ raw: String) -> Date? {
            if let date = streakInstantParser.date(from: raw) ?? streakDayParser.date(from: String(raw.prefix(10))) {
                return cal.startOfDay(for: date)
            }
            if raw.count >= 10 {
                return WorkoutHistoryDate.dayKey(String(raw.prefix(10)), calendar: cal)
                    .map { cal.startOfDay(for: $0) }
            }
            return nil
        }

        let days = Set(history.compactMap { dayStart($0.date) })
        guard !days.isEmpty else { return 0 }
        var cursor = cal.startOfDay(for: now)
        if !days.contains(cursor) {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        var streak = 0
        while days.contains(cursor) {
            streak += 1
            guard let previous = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    func updatePersonalRecord(exercise: String, value: Double, unit: String) {
        if let index = self.health.personalRecords.firstIndex(where: { $0.exercise == exercise }) {
            // Update existing record if new value is better
            if value > self.health.personalRecords[index].value {
                self.health.personalRecords[index] = PersonalRecord(
                    exercise: exercise,
                    value: value,
                    unit: unit,
                    date: ISO8601DateFormatter().string(from: Date())
                )
            }
        } else {
            // Add new record
            let newRecord = PersonalRecord(
                exercise: exercise,
                value: value,
                unit: unit,
                date: ISO8601DateFormatter().string(from: Date())
            )
            self.health.personalRecords.append(newRecord)
        }
    }

    /// Weight unit label for PRs, matching the set logger.
    var unitsLabel: String {
        profile.userProfile.measurementSystem == .metric ? "kg" : "lb"
    }

    /// Drain the HealthKit outbox: every locally-recorded workout whose
    /// mirror save has not landed yet. Called after endWorkout and when
    /// the app becomes active. Records stay pending while HealthKit is
    /// unavailable/unauthorized — the local copy is already safe, and a
    /// later permission grant lets the mirror catch up.
    func retryPendingHealthKitWorkouts() async {
        let pending = LocalWorkoutStore.load().pendingHealthKit
        guard !pending.isEmpty else { return }
        for record in pending {
            let saved = await HealthKitManager.shared.saveTrainWorkout(
                startedAt: record.startedAt,
                endedAt: record.finishedAt,
                name: record.name,
                energyKilocalories: record.energyKilocalories
            )
            if saved {
                LocalWorkoutStore.update { $0.markHealthKitSaved(id: record.id) }
            }
        }
    }

    /// Fold the durable local archive into the in-memory history/PRs.
    /// Local records win over their HealthKit mirrors (same session,
    /// richer data); PRs merge by taking the best value per exercise.
    func loadLocalWorkoutArchive() {
        let archive = LocalWorkoutStore.load()
        guard !archive.records.isEmpty || !archive.personalRecords.isEmpty else { return }
        let formatter = ISO8601DateFormatter()
        var merged = Dictionary(
            health.workoutHistory.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for record in archive.records {
            merged[record.id] = WorkoutHistory(
                id: record.id,
                date: formatter.string(from: record.finishedAt),
                name: record.name,
                type: WorkoutType(rawValue: record.typeRaw) ?? .strength,
                duration: record.durationMinutes,
                volume: record.volume,
                intensity: WorkoutIntensity(rawValue: record.intensityRaw) ?? .moderate
            )
        }
        health.workoutHistory = merged.values.sorted { $0.date > $1.date }
        for pr in archive.personalRecords {
            updatePersonalRecord(exercise: pr.exercise, value: pr.value, unit: pr.unit)
        }
        recomputeStreak()
    }
}

/// Finish time belongs to the session, not the moment `endWorkout` runs.
/// HealthKit and history used to stamp `Date()` after summary work, so a
/// delayed finish (confirm sheet, HR flush) moved the session forward.
enum WorkoutSessionStamp {
    static func finishedAt(
        startedAt: Date?,
        elapsedSeconds: Int?,
        now: Date = Date()
    ) -> Date {
        guard let startedAt else { return now }
        if let elapsedSeconds {
            return startedAt.addingTimeInterval(TimeInterval(max(0, elapsedSeconds)))
        }
        return now
    }
}

// MARK: - Workout history dates

/// Parses `WorkoutHistory.date` (an ISO 8601 instant, or a `yyyy-MM-dd` day
/// key) with shared parsers. Home reads "trained today" and "this week"
/// several times per redraw, and building a formatter per workout each time
/// made that cost grow with history. Day-key parsers are cached per time zone
/// so a zone change still parses in the new zone.
enum WorkoutHistoryDate {
    private static let instant = ISO8601DateFormatter()
    private static let dayKeyParsers = NSCache<NSString, DateFormatter>()

    static func parse(_ raw: String, calendar: Calendar = .current) -> Date? {
        if let date = instant.date(from: raw) { return date }
        guard raw.count >= 10 else { return nil }
        return dayKey(String(raw.prefix(10)), calendar: calendar)
    }

    static func dayKey(_ key: String, calendar: Calendar = .current) -> Date? {
        let cacheKey = calendar.timeZone.identifier as NSString
        let parser: DateFormatter
        if let cached = dayKeyParsers.object(forKey: cacheKey) {
            parser = cached
        } else {
            parser = DateFormatter()
            parser.calendar = calendar.dayKeyCalendar
            parser.timeZone = calendar.timeZone
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.dateFormat = "yyyy-MM-dd"
            dayKeyParsers.setObject(parser, forKey: cacheKey)
        }
        return parser.date(from: key)
    }
}
