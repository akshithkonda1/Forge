import SwiftUI
import ForgeCore

/// "Your week": the last seven days in a few calm lines. Built from the
/// sleep and sessions already on this phone, and hidden until there is
/// something to say.
struct WeeklyLookBackCard: View {
    @EnvironmentObject var store: AppStore

    private var week: WeeklyLookBack {
        Self.lookBack(sleep: store.health.sleepData, workouts: store.health.workoutHistory)
    }

    var body: some View {
        let current = week
        if current.hasAnything {
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForgeSectionHeader(title: "Your week", energy: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    Text(current.headline)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                        .accessibilityAddTraits(.isHeader)
                    if let wentWell = current.wentWell {
                        line(label: "What went well", text: wentWell, tint: .vitality)
                    }
                    line(label: "For next week", text: current.nextWeek, tint: .steel)
                    if current.sessions > 0 || current.previousSessions > 0 {
                        ForgeMetricRow(
                            label: "Sessions",
                            value: "\(current.sessions)",
                            tint: Color.ember,
                            detail: "\(current.previousSessions) the week before"
                        )
                    }
                    if let average = current.averageSleepHours {
                        ForgeMetricRow(
                            label: "Sleep a night",
                            value: WeeklyLookBack.hoursText(average),
                            tint: Color.steel,
                            detail: current.previousAverageSleepHours.map {
                                "\(WeeklyLookBack.hoursText($0)) the week before"
                            }
                        )
                    }
                    ForgeSecondaryButton(title: "Talk it through with ARIA", icon: "bubble.left", accent: .steel) {
                        store.openChat(with: "Look back at my week with me, gently.", voice: false)
                    }
                }
                .forgeContentCard()
            }
        }
    }

    private func line(label: String, text: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text(label)
                .font(HomeType.micro)
                .foregroundStyle(tint)
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .accessibilityElement(children: .combine)
    }

    /// Turns the app's dated rows into whole days back from today.
    static func lookBack(
        sleep: [SleepData],
        workouts: [WorkoutHistory],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WeeklyLookBack {
        let today = calendar.startOfDay(for: now)
        func daysAgo(_ raw: String) -> Int? {
            guard let date = WorkoutHistoryDate.parse(raw, calendar: calendar) else { return nil }
            let day = calendar.startOfDay(for: date)
            return calendar.dateComponents([.day], from: day, to: today).day
        }
        let nights: [WeeklyLookBack.Night] = sleep.compactMap { night in
            guard let ago = daysAgo(night.date), ago >= 0 else { return nil }
            return WeeklyLookBack.Night(daysAgo: ago, hours: night.totalHours)
        }
        let sessions: [WeeklyLookBack.Session] = workouts.compactMap { workout in
            guard let ago = daysAgo(workout.date), ago >= 0 else { return nil }
            return WeeklyLookBack.Session(daysAgo: ago, minutes: workout.duration)
        }
        return WeeklyLookBack.make(nights: nights, sessions: sessions)
    }
}
