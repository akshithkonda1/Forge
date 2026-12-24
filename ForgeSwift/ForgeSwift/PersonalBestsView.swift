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
                                    value: best.value,
                                    unit: best.unit.isEmpty ? nil : best.unit,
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

    /// Turns the app's dated rows into the pure inputs `PersonalBests` takes.
    static func bests(
        sleep: [SleepData],
        workouts: [WorkoutHistory],
        calendar: Calendar = .current
    ) -> PersonalBests {
        let nights: [PersonalBests.Night] = sleep.compactMap { night in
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
