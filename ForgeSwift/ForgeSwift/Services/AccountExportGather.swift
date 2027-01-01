import Foundation
import ForgeCore

/// Builds the readable archive from what is already on this iPhone.
@MainActor
enum AccountExportGather {
    static func archive(
        purpose: AccountExportArchive.Purpose,
        store: AppStore,
        cycle: MenstrualHealthStore = .shared,
        memory: AriaContextMemory.Snapshot? = nil,
        insights: [String] = [],
        now: Date = Date(),
        membershipEndsOn: String? = nil
    ) -> AccountExportArchive {
        let today = AccountExportDay.key(for: now)
        let through = AccountExportDay.throughDay(membershipEndsOn: membershipEndsOn, today: today)
        let remembered = memory ?? AriaContextStore.shared.memory
        let notes = insights.isEmpty ? AriaContextStore.shared.context.lastInsights : insights
        let learnings = learnings(from: remembered, insights: notes, today: today)
        let health = health(from: store, cycle: cycle, today: today)
        return AccountExportArchive(
            purpose: purpose,
            exportedAt: now,
            membershipThroughDay: through,
            profileName: store.profile.userProfile.name,
            learnings: learnings,
            health: health
        ).through(through)
    }

    private static func learnings(
        from memory: AriaContextMemory.Snapshot,
        insights: [String],
        today: String
    ) -> [AccountExportArchive.Learning] {
        let fromMemory = memory.active.map { item in
            AccountExportArchive.Learning(
                id: item.id,
                text: item.summary?.isEmpty == false ? (item.summary ?? item.text) : item.text,
                dayKey: AccountExportDay.key(for: item.createdAt),
                domain: item.domain.rawValue
            )
        }
        if !fromMemory.isEmpty { return fromMemory }
        return insights.enumerated().map { index, text in
            AccountExportArchive.Learning(
                id: "insight-\(index)",
                text: text,
                dayKey: today,
                domain: "insight"
            )
        }
    }

    private static func health(
        from store: AppStore,
        cycle: MenstrualHealthStore,
        today: String
    ) -> AccountExportArchive.Health {
        let nights = store.health.sleepData.compactMap { night -> AccountExportArchive.Night? in
            guard let day = AccountExportDay.normalized(night.date) else { return nil }
            return AccountExportArchive.Night(
                dayKey: day,
                totalMinutes: (night.totalHours * 60).forgeRoundedInt
            )
        }
        let workouts = store.health.workoutHistory.compactMap { session -> AccountExportArchive.Workout? in
            guard let day = AccountExportDay.normalized(session.date) else { return nil }
            return AccountExportArchive.Workout(
                id: session.id,
                dayKey: day,
                name: session.name,
                durationMinutes: session.duration
            )
        }
        let cycleDays = cycle.logs.compactMap { log -> AccountExportArchive.CycleDay? in
            let hasFlow = log.flow != .none && log.flow != .unspecified
            let hasNote = !(log.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasFlow || hasNote else {
                return nil
            }
            let note = log.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
            let clipped = note.map { String($0.prefix(280)) }
            return AccountExportArchive.CycleDay(
                dayKey: log.dayKey,
                flow: log.flow.label,
                note: clipped?.isEmpty == true ? nil : clipped
            )
        }
        let metricsDay = AccountExportDay.normalized(today)
        let includeToday = metricsDay != nil
        return AccountExportArchive.Health(
            nights: nights,
            workouts: workouts,
            cycleDays: cycleDays,
            steps: includeToday ? store.health.dailyMetrics.steps : nil,
            sleepMinutes: includeToday ? store.health.dailyMetrics.totalSleep : nil
        )
    }
}
