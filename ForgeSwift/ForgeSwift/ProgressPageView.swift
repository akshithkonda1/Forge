import SwiftUI
import ForgeCore

struct ProgressPageView: View {
    @EnvironmentObject var store: AppStore
    @State private var showShareSheet = false
    @State private var showYourDay = false
    @State private var selectedTimeRange: TimeRange = .month

    enum TimeRange: String, CaseIterable {
        case week = "Week"
        case month = "Month"
        case year = "Year"
    }

    // Skeletons only on first load — during pull-to-refresh existing content stays put.
    private var isInitialLoading: Bool {
        store.health.dataLoadState == .loading && store.health.workoutHistory.isEmpty && store.progressSummary == nil
    }

    private var hasNoProgressData: Bool {
        store.health.workoutHistory.isEmpty && store.progressSummary == nil && store.health.personalRecords.isEmpty
    }

    private var hasFailedWithoutData: Bool {
        store.health.dataLoadState == .failed && hasNoProgressData
    }

    private var showsLoadedContent: Bool {
        !isInitialLoading && !hasFailedWithoutData && !hasNoProgressData
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            ForgeScreenStack(lazy: true) {
                ForgePageHeader(
                    title: "Progress",
                    subtitle: "History, PRs, streaks — your training story",
                    accent: Color.steel
                ) {
                    askAriaButton
                    ForgeIconButton(
                        systemImage: "clock",
                        accent: Color.steel,
                        accessibilityLabel: "Your day"
                    ) {
                        showYourDay = true
                    }
                    ForgeIconButton(
                        systemImage: "square.and.arrow.up",
                        accent: Color.steel,
                        accessibilityLabel: "Share progress"
                    ) {
                        showShareSheet = true
                    }
                }

                StatsMosaicCard()

                // Sleep-only bests stay reachable even when training history is empty.
                PersonalBestsEntry()

                if isInitialLoading {
                    loadingContent
                } else if hasFailedWithoutData {
                    ForgeErrorState(
                        title: "Couldn’t load your progress",
                        message: "Pull down to refresh, or try again now."
                    ) {
                        Task { await store.loadDashboardFromAPI() }
                    }
                } else if hasNoProgressData {
                    ForgeEmptyStateCard(
                        icon: "chart.line.uptrend.xyaxis",
                        title: "No sessions yet",
                        message: "Complete a workout and your history, PRs, and streaks will show up here.",
                        accent: .ember,
                        cta: "Ask ARIA to write a session",
                        action: { store.openChat(with: HomeInsightFlow.todayPlanPrompt, voice: false) }
                    )
                }

                // Groups stay small so ViewBuilder's child limit holds, and
                // each group is still a lazy child instead of one page-sized
                // wrapper that mounts every card on first paint.
                if showsLoadedContent {
                    MonthlySummaryView()
                        .forgeScrollDepth()
                    WorkoutHistoryListView()
                        .forgeScrollDepth()
                    PersonalRecordsBoardView()
                        .forgeScrollDepth()
                }
                if showsLoadedContent {
                    CalendarHeatmapView()
                        .forgeScrollDepth()
                    TimeRangePicker(selection: $selectedTimeRange)
                    QuickStatsOverviewView(timeRange: selectedTimeRange)
                        .forgeScrollDepth()
                }
                if showsLoadedContent {
                    StreaksAndMilestonesView()
                        .forgeScrollDepth()
                    BehavioralInsightView()
                        .forgeScrollDepth()
                }
            }
        }
        .forgeScreenBackground(accent: Color.steel)
        .refreshable {
            await store.loadDashboardFromAPI()
        }
        .sheet(isPresented: $showShareSheet) {
            ShareProgressView()
        }
        .sheet(isPresented: $showYourDay) { YourDayView() }
    }

    /// The ARIA mark is 28 pt (the still pose) inside a 44 pt tap area.
    private var askAriaButton: some View {
        Button {
            store.openChat(with: "Walk me through my progress, PRs, and what to train next.", voice: false)
        } label: {
            ARIAIdentityMark(state: .idle, mood: .energized, size: 28, amplitude: 0.24)
                .frame(width: ForgeUX.minTap, height: ForgeUX.minTap)
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.94))
        .accessibilityLabel("Ask ARIA about progress")
    }

    private var loadingContent: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            ForgeSkeletonBlock(height: 88, cornerRadius: FDS.Radius.xl)
            ForgeSkeletonBlock(height: 160, cornerRadius: FDS.Radius.xl)
            ForgeSkeletonBlock(height: 220, cornerRadius: FDS.Radius.xl)
            ForgeSkeletonBlock(height: 160, cornerRadius: FDS.Radius.xl)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading your progress")
    }

}

struct MonthlySummaryView: View {
    @EnvironmentObject var store: AppStore
    @State private var focus: SurfaceTalk.MonthFocus = .overview

    private var monthLabel: String {
        Date().formatted(.dateTime.month(.wide))
    }

    private var workoutsCompleted: String {
        String(store.progressSummary?.workoutsCompleted ?? store.health.workoutHistory.count)
    }

    private var newPRs: String {
        String(store.progressSummary?.newPRCount ?? store.health.personalRecords.count)
    }

    private var recoveryDelta: String {
        guard let delta = store.progressSummary?.recoveryDelta else { return "—" }
        let sign = delta > 0 ? "+" : ""
        return "\(sign)\(delta.forgeRoundedInt)%"
    }

    private var summaryText: String {
        store.progressSummary?.summary
            ?? "Keep training consistently and Forge will surface your monthly progress here."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("This month", meta: monthLabel, tint: .ember)

            ForgeStatGrid(columns: 3) {
                monthStat(.workouts, value: workoutsCompleted, label: "Workouts")
                monthStat(.marks, value: newPRs, label: "New PRs")
                monthStat(.nights, value: recoveryDelta, label: "Readiness")
            }

            Text(
                SurfaceTalk.monthLine(
                    focus: focus,
                    workouts: workoutsCompleted,
                    marks: newPRs,
                    nights: recoveryDelta,
                    overview: summaryText
                )
            )
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .forgeContentCard(tint: .ember)
    }

    private func monthStat(
        _ kind: SurfaceTalk.MonthFocus,
        value: String,
        label: String
    ) -> some View {
        let selected = focus == kind
        return Button {
            ForgeHaptics.play(.selection)
            withForgeMotion(ForgeMotion.smooth) {
                focus = selected ? .overview : kind
            }
        } label: {
            StatPillCard(value: value, label: label, selected: selected)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.96))
        .accessibilityHint(selected ? "Shows the month as a whole" : "Explains this number")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A stat cell in the Home well. Callers lay the cells out in `ForgeStatGrid`.
/// `appeared` and `delay` are kept for source compatibility; the entrance
/// cascade they drove was retired.
struct StatPillCard: View {
    let value: String
    let label: String
    var appeared: Bool = false
    var delay: Double = 0
    var selected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
            Text(value)
                .font(FDS.TypeScale.Dynamic.headline)
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)
                .forgeSingleLine()
                .contentTransition(.numericText())
            Text(label)
                .font(HomeType.micro)
                .foregroundStyle(selected ? Color.textPrimary : Color.textTertiary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, maxHeight: .infinity, alignment: .topLeading)
        .forgeWell()
        .overlay(
            RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                .stroke(selected ? Color.textPrimary.opacity(0.35) : Color.clear, lineWidth: ForgeUX.hairline)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value)")
    }
}

struct CalendarHeatmapView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedDate: String?

    private static let gridGap: CGFloat = 6
    private static let dayLabels = ["M", "T", "W", "T", "F", "S", "S"]

    // Build date->intensity map from workout history. In-app finishes store a
    // full ISO-8601 instant, so keys are normalised to the calendar day and a
    // multi-session day keeps its highest intensity.
    var dateMap: [String: Int] {
        var m: [String: Int] = [:]
        for w in store.health.workoutHistory {
            let level: Int
            switch w.intensity {
            case .max, .high:     level = 3
            case .moderate:       level = 2
            case .low:            level = 1
            }
            let key: String
            if let parsed = WorkoutHistoryWindow.parseDate(w.date) {
                key = ForgeDates.yyyyMMdd(from: parsed)
            } else {
                key = w.date
            }
            m[key] = max(m[key] ?? 0, level)
        }
        return m
    }

    struct DayCell: Identifiable {
        var id: String
        var day: Int?
        var date: String
        var level: Int
    }

    private var displayMonth: Date {
        Date()
    }

    var monthTitle: String {
        ForgeDates.monthYearTitle(for: displayMonth)
    }

    var weeks: [[DayCell]] {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month], from: displayMonth)
        guard let firstOfMonth = calendar.date(from: components),
              let dayRange = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return []
        }

        let levels = dateMap
        var cells: [DayCell] = []
        let startOffset = ForgeDates.mondayBasedStartOffset(for: firstOfMonth, calendar: calendar)
        for index in 0..<startOffset {
            cells.append(DayCell(id: "lead-\(index)", day: nil, date: "", level: 0))
        }
        for day in dayRange {
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: firstOfMonth) else { continue }
            let dateStr = ForgeDates.yyyyMMdd(from: date)
            cells.append(DayCell(id: dateStr, day: day, date: dateStr, level: levels[dateStr] ?? 0))
        }
        while cells.count % 7 != 0 {
            cells.append(DayCell(id: "trail-\(cells.count)", day: nil, date: "", level: 0))
        }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
    }

    func heatColor(_ level: Int) -> Color {
        switch level {
        case 1: return Color.ember.opacity(0.3)
        case 2: return Color.ember.opacity(0.6)
        case 3: return Color.ember
        default: return Color.white.opacity(0.05)
        }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Self.gridGap), count: 7)
    }

    private static func sessionName(for level: Int) -> String {
        switch level {
        case 1: return "Light session"
        case 2: return "Moderate session"
        case 3: return "Intense session"
        default: return "No session"
        }
    }

    private static func legendName(for level: Int) -> String {
        switch level {
        case 1: return "Light"
        case 2: return "Moderate"
        case 3: return "Intense"
        default: return "None"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Consistency", meta: monthTitle, tint: .ember)

            LazyVGrid(columns: gridColumns, spacing: Self.gridGap) {
                ForEach(0..<7, id: \.self) { index in
                    Text(Self.dayLabels[index])
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .frame(maxWidth: .infinity, minHeight: 20)
                        .accessibilityHidden(true)
                }
                ForEach(weeks.flatMap { $0 }) { cell in
                    dayCellView(cell)
                }
            }

            if let selectedDate, let cell = weeks.flatMap({ $0 }).first(where: { $0.date == selectedDate }) {
                let today = ForgeDates.yyyyMMdd(from: Date())
                let session = sessionName(on: selectedDate)
                Text(
                    SurfaceTalk.calendarLine(
                        level: cell.level,
                        isToday: selectedDate == today,
                        isFuture: selectedDate > today,
                        sessionName: session
                    )
                )
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
            }

            legend
        }
        .forgeContentCard(tint: .ember)
    }

    private func sessionName(on date: String) -> String? {
        store.health.workoutHistory.first { workout in
            if let parsed = WorkoutHistoryWindow.parseDate(workout.date) {
                return ForgeDates.yyyyMMdd(from: parsed) == date
            }
            return workout.date == date
        }?.name
    }

    @ViewBuilder
    private func dayCellView(_ cell: DayCell) -> some View {
        if let day = cell.day {
            let today = ForgeDates.yyyyMMdd(from: Date())
            let isToday = cell.date == today
            let isFuture = cell.date > today
            let selected = cell.date == selectedDate
            let spoken = ForgeDates.displayDate(cell.date)
            let status = isFuture ? "Upcoming" : Self.sessionName(for: cell.level)
            Button {
                ForgeHaptics.play(.selection)
                withForgeMotion(ForgeMotion.smooth) {
                    selectedDate = selected ? nil : cell.date
                }
            } label: {
                RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous)
                    .fill(heatColor(cell.level))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { dayNumber(day, level: cell.level) }
                    .overlay {
                        if isToday || selected {
                            RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous)
                                .stroke(selected ? Color.textPrimary : Color.ember, lineWidth: selected ? 1.5 : 1)
                        }
                    }
                    .opacity(isFuture ? 0.4 : 1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(spoken), \(status)\(isToday ? ", today" : "")")
            .accessibilityHint("Shows what this day was")
            .accessibilityAddTraits(selected ? .isSelected : [])
        } else {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func dayNumber(_ day: Int, level: Int) -> some View {
        if !typeSize.isAccessibilitySize {
            Text("\(day)")
                .font(HomeType.micro)
                .foregroundStyle(level > 0 ? Color.white.opacity(0.9) : Color.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private var legend: some View {
        ForgeFlowLayout(spacing: ForgeLayout.rowGap, lineSpacing: ForgeLayout.chipGap) {
            ForEach(0..<4, id: \.self) { level in
                HStack(spacing: FDS.Spacing.xs) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(heatColor(level))
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                    Text(Self.legendName(for: level))
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct PersonalRecordsBoardView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAllPRs = false
    @State private var openRecord: String?

    private static let collapsedCount = 3

    private var visibleRecords: [PersonalRecord] {
        showAllPRs ? store.health.personalRecords : Array(store.health.personalRecords.prefix(Self.collapsedCount))
    }

    private func toggleShowAll() {
        if reduceMotion {
            showAllPRs.toggle()
        } else {
            withForgeMotion(ForgeMotion.smooth) { showAllPRs.toggle() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            header

            if store.health.personalRecords.isEmpty {
                ForgeEmptyNote(
                    title: "No records yet",
                    message: "Finish a few workouts and your personal bests will show up here.",
                    systemImage: "trophy",
                    tint: .amber
                )
            } else {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    ForEach(visibleRecords) { pr in
                        recordBlock(pr)
                    }
                }

                if store.health.personalRecords.count > Self.collapsedCount {
                    ForgeTextLink(
                        title: showAllPRs ? "Show Less" : "View All (\(store.health.personalRecords.count))",
                        accent: .amber,
                        expanded: showAllPRs
                    ) {
                        toggleShowAll()
                    }
                }
            }
        }
        .forgeContentCard(accent: .amber)
    }

    @ViewBuilder
    private var header: some View {
        if store.health.personalRecords.isEmpty {
            ForgeCardHeader("Personal Records", tint: .amber)
        } else {
            ForgeCardHeader("Personal Records", meta: "\(store.health.personalRecords.count) total", tint: .amber)
        }
    }

    private func recordBlock(_ pr: PersonalRecord) -> some View {
        let open = openRecord == pr.exercise
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Button {
                ForgeHaptics.play(.selection)
                withForgeMotion(ForgeMotion.smooth) {
                    openRecord = open ? nil : pr.exercise
                }
            } label: {
                recordRow(pr)
                    .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Hides the note" : "Says what this mark means")
            .accessibilityAddTraits(open ? .isSelected : [])

            if open {
                Text(SurfaceTalk.recordLine(exercise: pr.exercise, value: pr.formattedValue, unit: pr.unit))
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForgeTextLink(title: "Ask ARIA", accent: .amber) {
                    store.openChat(
                        with: SurfaceTalk.recordAsk(
                            exercise: pr.exercise,
                            value: pr.formattedValue,
                            unit: pr.unit
                        ),
                        voice: false
                    )
                }
            }
        }
    }

    private func recordRow(_ pr: PersonalRecord) -> some View {
        ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(pr.exercise)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                Text(ForgeDates.displayDate(pr.date))
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(pr.formattedValue)
                    .font(HomeType.metric)
                    .foregroundStyle(Color.textPrimary)
                    .forgeSingleLine()
                    .contentTransition(.numericText())
                Text(pr.unit)
                    .font(HomeType.label)
                    .foregroundStyle(Color.amber)
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            }
            .layoutPriority(1)
        }
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(pr.exercise), \(pr.formattedValue) \(pr.unit), set \(ForgeDates.displayDate(pr.date))")
    }
}

struct BehavioralInsightView: View {
    @EnvironmentObject var store: AppStore

    private var insightTitle: String {
        store.primaryTrainingInsight?.title ?? "Pattern Insight"
    }

    private var insightBody: String {
        if let remote = store.health.remoteProgressReview, !remote.isEmpty {
            return remote
        }
        if let insight = store.primaryTrainingInsight {
            return "\(insight.observation) \(insight.recommendation)"
        }
        if let summary = store.progressSummary?.summary, !summary.isEmpty {
            return summary
        }
        return "Complete a few workouts and Forge will start surfacing training patterns here."
    }

    var body: some View {
        Button {
            store.openChat(with: "Review my last 30 days. One win, one risk, one recommendation.", voice: false)
        } label: {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "chart.line.uptrend.xyaxis", tint: .aurora)

                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(insightTitle)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text(insightBody)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.leading)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                    .foregroundStyle(Color.textMuted)
                    .frame(height: ForgeLayout.iconWell)
                    .accessibilityHidden(true)
            }
            .forgeContentCard(tint: .aurora)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(insightTitle). \(insightBody)")
        .accessibilityHint("Opens ARIA")
        .task { store.shareProgressInsightIfNeeded() }
    }
}

/// One row under the mosaic that opens "Your bests". Hidden until there is
/// at least one lift mark, night of sleep or session behind it.
struct PersonalBestsEntry: View {
    @EnvironmentObject var store: AppStore
    @State private var showBests = false

    private var hasAnyBest: Bool {
        !store.health.personalRecords.isEmpty
            || !PersonalBestsView.bests(sleep: store.health.sleepData, workouts: store.health.workoutHistory).isEmpty
    }

    var body: some View {
        if hasAnyBest {
            Button {
                ForgeHaptics.play(.selection)
                showBests = true
            } label: {
                HStack(spacing: ForgeLayout.rowGap) {
                    Image(systemName: "trophy")
                        .foregroundStyle(Color.amber)
                        .accessibilityHidden(true)
                    Text("Your bests")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                    Spacer(minLength: ForgeLayout.pairGap)
                    Image(systemName: "chevron.right")
                        .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                        .foregroundStyle(Color.textMuted)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle())
            .forgeContentCard(accent: .amber)
            .accessibilityHint("Opens your best lifts, nights of sleep and sessions")
            .sheet(isPresented: $showBests) { PersonalBestsView() }
        }
    }
}
