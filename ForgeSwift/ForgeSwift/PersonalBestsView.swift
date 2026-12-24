import SwiftUI
import ForgeCore

/// "Your bests": every lift mark, plus the longest night of sleep and the
/// biggest sessions. All from data already on this phone. Only good news.
struct PersonalBestsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var others: PersonalBests {
        Self.bests(sleep: store.health.sleepData, workouts: store.health.workoutHistory)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            ForgeScreenStack {
                ForgePageHeader(
                    title: "Your bests",
                    subtitle: "Marks you've set so far",
                    accent: Color.amber
                ) {
                    ForgeIconButton(
                        systemImage: "xmark",
                        accent: Color.amber,
                        accessibilityLabel: "Close"
                    ) { dismiss() }
                }

                if store.health.personalRecords.isEmpty && others.isEmpty {
                    ForgeEmptyNote(
                        title: "Nothing here yet",
                        message: "Finish a few sessions and a few nights of sleep and your bests will show up here.",
                        systemImage: "trophy",
                        tint: .amber
                    )
                    .forgeContentCard(accent: .amber)
                } else {
                    if !store.health.personalRecords.isEmpty {
                        ForgeSectionHeader(title: "Lifts", energy: .amber)
                        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                            ForEach(store.health.personalRecords) { pr in
                                ForgeMetricRow(
                                    label: pr.exercise,
                                    value: pr.formattedValue,
                                    unit: pr.unit,
                                    tint: Color.amber,
                                    detail: ForgeDates.displayDate(pr.date)
                                )
                            }
                        }
                        .forgeContentCard(accent: .amber)
                    }
                    if !others.isEmpty {
                        ForgeSectionHeader(title: "Sleep and sessions", energy: .steel)
                        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                            ForEach(others.bests) { best in
                                ForgeMetricRow(
                                    label: best.title,
                                    value: valueText(best),
                                    unit: unitText(best),
                                    tint: Color.steel,
                                    detail: best.date.formatted(date: .abbreviated, time: .omitted)
                                )
                            }
                        }
                        .forgeContentCard(accent: .steel)
                    }
                }
            }
        }
        .forgeScreenBackground(accent: Color.amber)
    }

    private var units: MeasurementSystem { store.profile.userProfile.measurementSystem }

    /// History keeps volume in pounds, so the volume best is shown in the person's units.
    private func valueText(_ best: PersonalBests.Best) -> String {
        guard let pounds = best.volumePounds else { return best.value }
        return TrainingWeight.volume(pounds, units)
    }

    private func unitText(_ best: PersonalBests.Best) -> String? {
        if best.volumePounds != nil { return TrainingWeight.unit(units) }
        return best.unit.isEmpty ? nil : best.unit
    }

    /// Turns the app's dated rows into the pure inputs `PersonalBests` takes.
    /// Two rows that ended at the same moment are one night stored twice.
    static func bests(
        sleep: [SleepData],
        workouts: [WorkoutHistory],
        calendar: Calendar = .current
    ) -> PersonalBests {
        var longestByWake: [Int: SleepData] = [:]
        var withoutWake: [SleepData] = []
        for night in sleep where night.totalHours.isFinite {
            guard let wake = night.wake else {
                withoutWake.append(night)
                continue
            }
            let minute = Int(wake.timeIntervalSince1970 / 60)
            if let kept = longestByWake[minute], kept.totalHours >= night.totalHours { continue }
            longestByWake[minute] = night
        }
        let nights: [PersonalBests.Night] = (Array(longestByWake.values) + withoutWake).compactMap { night in
            guard let date = WorkoutHistoryDate.parse(night.date, calendar: calendar) else { return nil }
            return PersonalBests.Night(date: date, hours: night.totalHours)
        }
        let sessions: [PersonalBests.Session] = workouts.compactMap { workout in
            guard let date = WorkoutHistoryDate.parse(workout.date, calendar: calendar) else { return nil }
            return PersonalBests.Session(date: date, minutes: workout.duration, volume: workout.volume)
        }
        return PersonalBests.make(nights: nights, sessions: sessions)
    }
}
