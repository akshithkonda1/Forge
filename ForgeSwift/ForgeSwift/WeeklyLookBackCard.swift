import SwiftUI
import ForgeCore

/// "Your week": the last seven days in a few calm lines. Built from the
/// sleep and sessions already on this phone, and hidden until there is
/// something to say.
struct WeeklyLookBackCard: View {
    @EnvironmentObject var store: AppStore
    @State private var goals = WeeklyGoalStore.load()
    @State private var showGoals = false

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
                    ForEach(goals.progress(sessions: current.sessions, minutes: current.activeMinutes)) { item in
                        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                            Text(item.kind == .sessions ? "Sessions goal" : "Active minutes goal")
                                .font(HomeType.micro)
                                .foregroundStyle(Color.textTertiary)
                            ProgressView(value: item.fraction)
                                .tint(item.isReached ? Color.vitality : Color.ember)
                                .accessibilityHidden(true)
                            Text(item.line)
                                .font(HomeType.body)
                                .foregroundStyle(Color.textSecondary)
                                .forgeWrapping()
                        }
                        .accessibilityElement(children: .combine)
                    }
                    ForgeSecondaryButton(
                        title: goals.isEmpty ? "Set a goal" : "Change goals",
                        icon: "target",
                        accent: .steel
                    ) {
                        showGoals = true
                    }
                    ForgeSecondaryButton(title: "Talk it through with ARIA", icon: "bubble.left", accent: .steel) {
                        store.openChat(with: "Look back at my week with me, gently.", voice: false)
                    }
                }
                .forgeContentCard()
            }
            .sheet(isPresented: $showGoals) { WeeklyGoalsSheet(goals: $goals) }
            .onChange(of: goals) { _, new in WeeklyGoalStore.save(new) }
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
    /// - Nights keep the day on their own row, one convention for every row,
    ///   so this week and the week before use the same days. The core looks one
    ///   day further back to cover rows dated by bedtime. Two rows that ended at
    ///   the same moment are one night stored twice, so only the longer counts.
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

        var longestByWake: [Int: SleepData] = [:]
        var withoutWake: [SleepData] = []
        for night in sleep {
            guard let wake = night.wake else {
                withoutWake.append(night)
                continue
            }
            let minute = Int(wake.timeIntervalSince1970 / 60)
            if let kept = longestByWake[minute], kept.totalHours >= night.totalHours { continue }
            longestByWake[minute] = night
        }
        let nights: [WeeklyLookBack.Night] = (Array(longestByWake.values) + withoutWake).compactMap { night in
            guard let date = WorkoutHistoryDate.parse(night.date, calendar: calendar),
                  let ago = days(from: date, in: calendar, now: now), ago >= 0 else { return nil }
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
