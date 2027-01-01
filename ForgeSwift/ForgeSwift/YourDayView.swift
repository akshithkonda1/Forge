import SwiftUI
import ForgeCore

/// "Your day": sleep, sessions and meals from today, in order, from what is
/// already on this phone. Nothing here lists what was not done.
struct YourDayView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var healthKit = HealthKitManager.shared
    @Environment(\.dismiss) private var dismiss

    private var timeline: DayTimeline {
        Self.timeline(
            sleep: store.health.sleepData,
            workouts: store.health.workoutHistory,
            meals: healthKit.loggedMeals
        )
    }

    var body: some View {
        let today = timeline
        ScrollView(showsIndicators: false) {
            ForgeScreenStack {
                ForgePageHeader(
                    title: "Your day",
                    subtitle: today.isEmpty ? Date().formatted(.dateTime.weekday(.wide).month().day()) : today.summary,
                    accent: Color.steel
                ) {
                    ForgeIconButton(
                        systemImage: "xmark",
                        accent: Color.steel,
                        accessibilityLabel: "Close"
                    ) { dismiss() }
                }

                if today.isEmpty {
                    ForgeEmptyNote(
                        title: "Nothing logged yet today",
                        message: "Sleep from Apple Health, sessions and meals show up here as the day goes.",
                        systemImage: "clock",
                        tint: .steel
                    )
                    .forgeContentCard(accent: .steel)
                } else {
                    VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                        ForEach(today.entries) { entry in
                            row(entry)
                        }
                    }
                    .forgeContentCard(accent: .steel)
                }
            }
        }
        .forgeScreenBackground(accent: Color.steel)
    }

    private func row(_ entry: DayTimeline.Entry) -> some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            Text(entry.hasTime ? entry.date.formatted(date: .omitted, time: .shortened) : "Today")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .monospacedDigit()
                .frame(minWidth: ForgeLayout.iconWell * 2, alignment: .leading)
            Image(systemName: Self.icon(entry.kind))
                .foregroundStyle(Self.tint(entry.kind))
                .frame(width: ForgeLayout.iconWell)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(entry.title)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
            }
        }
        .frame(minHeight: ForgeUX.minTap, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    static func icon(_ kind: DayTimeline.Kind) -> String {
        switch kind {
        case .sleep: return "moon.zzz"
        case .session: return "figure.strengthtraining.traditional"
        case .meal: return "fork.knife"
        }
    }

    static func tint(_ kind: DayTimeline.Kind) -> Color {
        switch kind {
        case .sleep: return .steel
        case .session: return .ember
        case .meal: return .amber
        }
    }

    /// Turns the app's dated rows into today's timeline.
    ///
    /// - A night is placed by the time it ended, so only nights with a wake
    ///   time can appear.
    /// - A session stored as a bare day key (Health, in UTC) knows the day but
    ///   not the time, so it sits first as "Today" when that UTC day is today's.
    static func timeline(
        sleep: [SleepData],
        workouts: [WorkoutHistory],
        meals: [MealLog],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DayTimeline {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        var entries: [DayTimeline.Entry] = []

        for night in sleep where night.totalHours.isFinite && night.totalHours > 0 {
            guard let wake = night.wake else { continue }
            let minutes = (night.totalHours * 60).forgeRoundedInt
            entries.append(.init(
                id: "sleep-\(night.date)",
                kind: .sleep,
                title: "Woke up",
                detail: "Slept \(minutes / 60) h \(minutes % 60) min",
                date: wake,
                hasTime: true
            ))
        }

        for workout in workouts {
            let isDayKey = workout.date.count == 10 && !workout.date.contains("T")
            if isDayKey {
                guard let day = WorkoutHistoryDate.parse(workout.date, calendar: utc),
                      utc.isDate(day, inSameDayAs: now) else { continue }
                entries.append(.init(
                    id: "session-\(workout.id)",
                    kind: .session,
                    title: workout.name,
                    detail: "\(workout.duration) min",
                    date: calendar.startOfDay(for: now),
                    hasTime: false
                ))
            } else if let date = WorkoutHistoryDate.parse(workout.date, calendar: calendar) {
                entries.append(.init(
                    id: "session-\(workout.id)",
                    kind: .session,
                    title: workout.name,
                    detail: "\(workout.duration) min",
                    date: date,
                    hasTime: true
                ))
            }
        }

        for meal in meals {
            entries.append(.init(
                id: "meal-\(meal.id.uuidString)",
                kind: .meal,
                title: meal.name,
                detail: "\(meal.calories.forgeTruncatedInt) cal · \(meal.protein.forgeTruncatedInt) g protein",
                date: meal.date,
                hasTime: true
            ))
        }

        return DayTimeline.make(entries: entries, now: now, calendar: calendar)
    }
}
