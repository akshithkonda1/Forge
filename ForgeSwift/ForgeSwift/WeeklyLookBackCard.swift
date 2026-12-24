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
    ///
    /// - Nights are placed by the day they ended when Health gave a wake time,
    ///   because the row's own date can be the bedtime day or, from the local
    ///   fallback, today. Rows with no wake time use their date.
    /// - Sessions stored as a bare day key come from Health in UTC, so they are
    ///   counted against today's UTC day. A full timestamp uses the local day.
    static func lookBack(
        sleep: [SleepData],
        workouts: [WorkoutHistory],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WeeklyLookBack {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        func days(from date: Date, in calendar: Calendar, now: Date) -> Int? {
            calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: date),
                to: calendar.startOfDay(for: now)
            ).day
        }

        let nights: [WeeklyLookBack.Night] = sleep.compactMap { night in
            let ago: Int?
            if let wake = night.wake {
                ago = days(from: wake, in: calendar, now: now)
            } else if let date = WorkoutHistoryDate.parse(night.date, calendar: calendar) {
                ago = days(from: date, in: calendar, now: now)
            } else {
                ago = nil
            }
            guard let ago, ago >= 0 else { return nil }
            return WeeklyLookBack.Night(daysAgo: ago, hours: night.totalHours)
        }
        let sessions: [WeeklyLookBack.Session] = workouts.compactMap { workout in
            let isDayKey = workout.date.count == 10 && !workout.date.contains("T")
            let zone = isDayKey ? utc : calendar
            guard let date = WorkoutHistoryDate.parse(workout.date, calendar: zone),
                  let ago = days(from: date, in: zone, now: now), ago >= 0 else { return nil }
            return WeeklyLookBack.Session(daysAgo: ago, minutes: workout.duration)
        }
        return WeeklyLookBack.make(nights: nights, sessions: sessions)
    }
}
