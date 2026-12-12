import SwiftUI
import ForgeCore

extension LifeBreakdownInput {
    /// Today's input from the stores ARIA already reads.
    @MainActor
    static func current(vm: LifestyleViewModel, store: AppStore, now: Date = Date()) -> LifeBreakdownInput {
        let calendar = Calendar.current
        let targets = store.lifestyleTargets
        let stats = vm.healthStats
        let habits = LifestyleWellbeingStore.loadHabits()
        let planned = WeeklySplit.normalized(store.profile.userProfile.weeklySplit).filter { !$0.isRest }.count
        let readiness = store.health.readiness
        return LifeBreakdownInput(
            hour: calendar.component(.hour, from: now),
            sleepHoursLastNight: stats?.sleepHours,
            sleepTargetHours: targets.sleepHoursTarget,
            sessionsLast7Days: sessions(in: store.health.workoutHistory.map(\.date), days: 7, now: now, calendar: calendar),
            plannedSessionsPerWeek: planned > 0 ? planned : 3,
            readiness: readiness.hasScore ? readiness.overall : nil,
            stepsToday: stats?.steps,
            proteinToday: stats?.protein,
            proteinTarget: targets.proteinGrams,
            waterGlassesToday: stats?.water,
            waterTarget: targets.waterGlassesTarget,
            hrv: stats?.hrv,
            habitsDone: habits.filter(\.done).count,
            habitsTotal: habits.count,
            habitBreaker: AriaContextStore.shared.context.deepHabits.first?.breaker,
            people: PeopleDirectoryStore.load().coachingPeople.map(\.firstName)
        )
    }

    private static let isoParser = ISO8601DateFormatter()

    /// Distinct days with a workout in the last `days` days, today included.
    static func sessions(in rawDates: [String], days: Int, now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return 0 }
        let trained = Set(rawDates.compactMap { raw -> Date? in
            guard let date = isoParser.date(from: raw) ?? DateFormatter.cachedYMD.date(from: raw) else { return nil }
            return calendar.startOfDay(for: date)
        })
        return trained.filter { $0 >= start && $0 <= today }.count
    }
}

/// Life → Optimize's first card: your life broken into areas, where to start,
/// and the one change for each. Every row opens the place to make that change.
struct LifeBreakdownCard: View {
    @ObservedObject var vm: LifestyleViewModel
    @EnvironmentObject var store: AppStore

    var body: some View {
        let reads = LifeBreakdown.read(.current(vm: vm, store: store))
        let start = LifeBreakdown.startHere(reads)
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Your life today", meta: LifeBreakdown.summary(reads))

            if let start {
                startHere(start, reads: reads)
            } else {
                Text("Everything ARIA can measure is on track. Keep the same rhythm.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(reads) { read in
                    row(read)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    // MARK: Start here

    private func startHere(_ read: LifeAreaRead, reads: [LifeAreaRead]) -> some View {
        let tint = Self.tint(for: read.level)
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text("Start here · \(read.area.title)")
                .forgeSectionLabel(tint: tint)
                .accessibilityAddTraits(.isHeader)
            Text(read.change)
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
            if let note = vm.ariaBreakdownNote, !note.isEmpty {
                HStack(alignment: .top, spacing: FDS.Spacing.sm) {
                    ARIAIdentityMark(state: .idle, mood: .energized, size: 16, amplitude: 0.2)
                        .accessibilityHidden(true)
                    Text(note)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("ARIA: \(note)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .task(id: read.area) {
            await vm.refreshBreakdownNote(start: read, reads: reads, store: store)
        }
    }

    // MARK: Rows

    private func row(_ read: LifeAreaRead) -> some View {
        let tint = Self.tint(for: read.level)
        return Button {
            ForgeHaptics.play(.selection)
            open(read.area)
        } label: {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: read.area.icon, tint: tint)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.sm) {
                        Text(read.area.title)
                            .font(HomeType.status)
                            .foregroundStyle(Color.textPrimary)
                            .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                        Text(read.level.label)
                            .font(HomeType.micro)
                            .foregroundStyle(tint)
                            .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                    }
                    Text(read.now)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                    Text(read.change)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: FDS.Spacing.xs)
                Image(systemName: "chevron.right")
                    .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                    .foregroundStyle(Color.textMuted)
                    .padding(.top, FDS.Spacing.xs)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, ForgeLayout.rowVerticalPadding)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(read.area.title), \(read.level.label). \(read.now). \(read.change)")
        .accessibilityHint(Self.hint(for: read.area))
    }

    /// Ember is energy, never guilt; no alert red for an area that needs work.
    static func tint(for level: LifeAreaLevel) -> Color {
        switch level {
        case .focus: return .ember
        case .close: return .amber
        case .onTrack: return .vitality
        case .noData: return .textTertiary
        }
    }

    static func hint(for area: LifeArea) -> String {
        switch area {
        case .sleep: return "Opens Sleep"
        case .training: return "Opens Train"
        case .food: return "Opens Nutrition"
        case .stress, .habits, .people: return "Opens Wellbeing"
        }
    }

    private func open(_ area: LifeArea) {
        switch area {
        case .sleep:
            store.navigation.pendingSleepTab = "night"
            store.navigation.activeTab = .sleep
        case .training:
            store.openTrainHome()
        case .food:
            store.navigation.pendingLifestyleSegment = "nutrition"
        case .stress, .habits, .people:
            store.navigation.pendingLifestyleSegment = "wellbeing"
        }
    }
}
