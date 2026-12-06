import Foundation
import Combine
import UIKit
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

extension AppStore {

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
        currentExerciseIndex = 0
        currentSet = 1
        isWorkoutActive = true
    }

    /// Open Train on today's plan without starting the session. Home and empty
    /// states land here so the board — day call, age chip, Start — is the CTA.
    func openTrainHome() {
        if todayWorkout == nil {
            rebuildTodayPlanFromLife()
        }
        activeTab = .workout
    }

    /// Open today's existing plan without rewriting it from life signals.
    /// Rebuilds only when there is nothing to start.
    func startExistingWorkout() {
        if !isWorkoutActive {
            if todayWorkout == nil {
                rebuildTodayPlanFromLife()
            }
            startWorkout()
        }
        activeTab = .workout
    }

    func nextSet() {
        currentSet += 1
    }

    func nextExercise() {
        currentExerciseIndex += 1
        currentSet = 1
    }

    func endWorkout(
        completed: Bool = true,
        startedAt: Date? = nil,
        elapsedSeconds: Int? = nil,
        energyKilocalories: Double? = nil
    ) {
        isWorkoutActive = false
        currentExerciseIndex = 0
        currentSet = 1
        
        let planId = todayWorkout?.id ?? "today-workout"
        if let workout = todayWorkout, completed {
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
                volume: workout.exercises.reduce(0) { $0 + ($1.sets * ($1.weight ?? 0)) },
                intensity: workout.intensity
            )
            workoutHistory.insert(history, at: 0)
            let energy = energyKilocalories ?? Double(workout.estimatedCalories)
            let started = startedAt ?? finishedAt.addingTimeInterval(-TimeInterval(max(1, minutes) * 60))
            Task {
                await HealthKitManager.shared.saveTrainWorkout(
                    startedAt: started,
                    endedAt: finishedAt,
                    name: workout.name,
                    energyKilocalories: energy
                )
            }
        }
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
        todayWorkout = AdaptiveEngine.apply(
            to: plan,
            readiness: readiness,
            experience: userProfile.experienceLevel
        )
    }

    /// Lifestyle suggestion → today's Train board, already scaled.
    func adoptCustomWorkoutPlan(_ plan: CustomWorkoutPlan) {
        guard !isWorkoutActive else { return }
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
        todayWorkout = AdaptiveEngine.apply(
            to: mapped,
            readiness: readiness,
            experience: userProfile.experienceLevel,
            cycle: MenstrualHealthStore.shared.trainingSnapshot
        )
    }

    /// User feels good — add a working set on this movement without undoing ARIA's scale.
    func addFeltSet(exerciseId: String) {
        guard var workout = todayWorkout,
              let index = workout.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        workout.exercises[index].sets += 1
        todayWorkout = workout
    }
    
    // MARK: - Data Management

    func recomputeStreak() {
        currentStreak = Self.consecutiveWorkoutStreak(workoutHistory)
    }

    /// A fact about today — not a streak to protect.
    var didTrainToday: Bool {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return workoutHistory.contains { history in
            if let historyDate = ISO8601DateFormatter().date(from: history.date) {
                return cal.isDate(historyDate, inSameDayAs: today)
            }
            if history.date.count >= 10 {
                let f = DateFormatter()
                f.calendar = cal
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd"
                if let historyDate = f.date(from: String(history.date.prefix(10))) {
                    return cal.isDate(historyDate, inSameDayAs: today)
                }
            }
            return false
        }
    }

    private static func consecutiveWorkoutStreak(_ history: [WorkoutHistory], now: Date = Date()) -> Int {
        let cal = Calendar.current
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withInternetDateTime, .withFractionalSeconds]
        let dayFormatter = ISO8601DateFormatter()
        dayFormatter.formatOptions = [.withFullDate]

        func dayStart(_ raw: String) -> Date? {
            if let date = formatter.date(from: raw) ?? dayFormatter.date(from: String(raw.prefix(10))) {
                return cal.startOfDay(for: date)
            }
            if raw.count >= 10 {
                let slice = String(raw.prefix(10))
                let f = DateFormatter()
                f.calendar = cal
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd"
                return f.date(from: slice).map { cal.startOfDay(for: $0) }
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
        if let index = personalRecords.firstIndex(where: { $0.exercise == exercise }) {
            // Update existing record if new value is better
            if value > personalRecords[index].value {
                personalRecords[index] = PersonalRecord(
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
            personalRecords.append(newRecord)
        }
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
