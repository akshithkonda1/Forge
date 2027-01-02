import SwiftUI
import Charts
import UIKit
import ForgeCore

/// Manual overlay for the Progress mosaic. Same day only — Health stays the
/// ingest path; this is the honest write when the watch was off.
enum StatsManualLog {
    static let storageKey = "forge.stats.manual.v1"

    struct Entry: Codable, Equatable {
        var dayKey: String
        var sleepHours: Double?
        var waterGlasses: Double?
        var steps: Int?
        var habitsDone: Int?
    }

    static func dayKey(now: Date = Date(), calendar: Calendar = .current) -> String {
        let c = calendar.dayKeyCalendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static let decoder = JSONDecoder()
    private static let encoder = JSONEncoder()

    static func load(defaults: UserDefaults = .standard, now: Date = Date()) -> Entry {
        let key = dayKey(now: now)
        guard let data = defaults.data(forKey: storageKey),
              let entry = try? decoder.decode(Entry.self, from: data),
              entry.dayKey == key else {
            return Entry(dayKey: key)
        }
        return entry
    }

    /// `entry` if it is from today, else an empty entry for today. A card that
    /// stays on screen past midnight holds yesterday's entry in memory; this
    /// keeps it from overriding today's Health data.
    static func current(_ entry: Entry, now: Date = Date()) -> Entry {
        let key = dayKey(now: now)
        return entry.dayKey == key ? entry : Entry(dayKey: key)
    }

    static func save(_ entry: Entry, defaults: UserDefaults = .standard) {
        guard let data = try? encoder.encode(entry) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

struct StatsMosaicCard: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var health = HealthKitManager.shared
    @State private var showManual = false
    @State private var selectedTrack: StatsMosaic.Track?
    @State private var manual: StatsManualLog.Entry = StatsManualLog.load()
    @Environment(\.dynamicTypeSize) private var typeSize

    private var mosaic: StatsMosaic.Snapshot {
        // Yesterday's manual entry must not outlive midnight while the card is mounted.
        let manual = StatsManualLog.current(self.manual)
        let sleepHours: Double?
        let sleepManual: Bool
        if let logged = manual.sleepHours {
            sleepHours = logged
            sleepManual = true
        } else if store.health.dailyMetrics.totalSleep > 0 {
            sleepHours = Double(store.health.dailyMetrics.totalSleep) / 60
            sleepManual = false
        } else if let hours = health.todayStats?.sleepHours, hours > 0 {
            sleepHours = hours
            sleepManual = false
        } else {
            sleepHours = nil
            sleepManual = false
        }

        let water: Double?
        let waterManual: Bool
        if let logged = manual.waterGlasses {
            water = logged
            waterManual = true
        } else if let glasses = health.todayStats?.water, glasses > 0 {
            water = glasses
            waterManual = false
        } else {
            water = nil
            waterManual = false
        }

        let steps: Int?
        let stepsManual: Bool
        if let logged = manual.steps {
            steps = logged
            stepsManual = true
        } else if store.health.dailyMetrics.steps > 0 {
            steps = store.health.dailyMetrics.steps
            stepsManual = false
        } else if let healthSteps = health.todayStats?.steps, healthSteps > 0 {
            steps = healthSteps
            stepsManual = false
        } else {
            steps = nil
            stepsManual = false
        }

        let today = Self.todayKeyFormatter.string(from: Date())
        let contribution = HobbyFit.dayContribution(
            hobbies: store.profile.userProfile.lifestyleProfile.hobbies,
            todayISO: today
        )
        let input = HobbyFit.applyToMosaic(
            StatsMosaic.Input(
                sleepHours: sleepHours,
                sleepManual: sleepManual,
                workoutsThisWeek: workoutsThisWeek,
                workoutGoal: 3,
                waterGlasses: water,
                waterManual: waterManual,
                steps: steps,
                stepsManual: stepsManual,
                habitsDone: manual.habitsDone ?? 0,
                habitsGoal: 3
            ),
            contribution: contribution
        )
        let live = StatsMosaic.snapshot(input)
        return ForgeTutorial.mosaic(for: store.session.mosaicTutorial, live: live)
    }

    /// Built once: this runs inside the mosaic's body, which re-evaluates on every
    /// store change. `autoupdatingCurrent` follows a time-zone change.
    private static let todayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar.autoupdatingCurrent.dayKeyCalendar
        f.timeZone = .autoupdatingCurrent
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var workoutsThisWeek: Int {
        let calendar = Calendar.current
        let start = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())) ?? Date()
        return store.health.workoutHistory.filter { workout in
            guard let date = ForgeDates.parse(workout.date) else { return false }
            return date >= start
        }.count
    }


    var body: some View {
        let snap = mosaic
        VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            mosaicHeader(snap)
            mosaicTesseraStrip(snap.tiles)
            mosaicTiles(snap.tiles)
            if let selectedTrack, let tile = snap.tiles.first(where: { $0.track == selectedTrack }) {
                let beat = SurfaceTalk.mosaic(
                    track: tile.track,
                    headline: tile.headline,
                    progress: tile.progress,
                    empty: tile.source == .empty
                )
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(beat.line)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForgeTextLink(title: beat.openTitle, accent: .ember) {
                        store.openSurface(beat.place, ask: beat.ask)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
                .accessibilityElement(children: .contain)
            }
            ForgeSecondaryButton(title: "Ask ARIA about this picture", accent: .ember) {
                let prompt = selectedPrompt(in: snap) ?? snap.mosaicLine
                store.openChat(with: prompt, voice: false)
            }
            .accessibilityLabel("Ask ARIA about today’s mosaic")
        }
        .forgeContentCard()
        .accessibilityElement(children: .contain)
        .onAppear {
            manual = StatsManualLog.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            manual = StatsManualLog.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            manual = StatsManualLog.load()
        }
        .sheet(isPresented: $showManual, onDismiss: {
            manual = StatsManualLog.load()
        }) {
            StatsManualEntrySheet()
                .environmentObject(store)
        }
    }

    private func mosaicHeader(_ snap: StatsMosaic.Snapshot) -> some View {
        let headline = snap.closing
            ? "\(snap.dayPercent)% · one left to close"
            : "\(snap.dayPercent)% · \(snap.doneCount) of 5 done"
        return ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text("TODAY’S MOSAIC")
                    .forgeSectionLabel(tint: ForgeProgressChrome.plate)
                    .accessibilityAddTraits(.isHeader)
                Text(headline)
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForgeTextLink(title: "Log manually", accent: .ember) {
                showManual = true
            }
            .accessibilityLabel("Log today’s stats manually")
        }
    }

    @ViewBuilder
    private func mosaicTiles(_ tiles: [StatsMosaic.Tile]) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: ForgeLayout.tileGap) {
                ForEach(tiles) { tile in
                    mosaicTile(tile)
                }
            }
        } else {
            Grid(horizontalSpacing: ForgeLayout.tileGap, verticalSpacing: ForgeLayout.tileGap) {
                ForEach(Array(stride(from: 0, to: tiles.count, by: 2)), id: \.self) { start in
                    GridRow {
                        mosaicTile(tiles[start])
                            .gridCellColumns(start + 1 < tiles.count ? 1 : 2)
                        if start + 1 < tiles.count {
                            mosaicTile(tiles[start + 1])
                        }
                    }
                }
            }
        }
    }

    private func tileIcon(for track: StatsMosaic.Track) -> String {
        switch track {
        case .sleep:  return "moon.zzz.fill"
        case .train:  return "figure.strengthtraining.traditional"
        case .water:  return "drop.fill"
        case .move:   return "figure.walk"
        case .habits: return "checkmark"
        }
    }

    private func tileIsLit(_ tile: StatsMosaic.Tile) -> Bool {
        tile.source != .empty && tile.progress >= 1.0
    }

    private func tileEnergy(_ tile: StatsMosaic.Tile) -> Color {
        if tileIsLit(tile) { return Color.ember }
        if tile.almostThere || tile.source != .empty { return ForgeProgressChrome.plate }
        return ForgeProgressChrome.miss
    }

    private func tileBarTint(_ tile: StatsMosaic.Tile) -> Color {
        if tileIsLit(tile) { return Color.ember }
        if tile.source == .empty { return ForgeProgressChrome.miss }
        return ForgeProgressChrome.plate
    }

    /// Normal tiles keep the well's own white edge; only almost-there and
    /// empty tiles add a colored one.
    private func tileEdge(_ tile: StatsMosaic.Tile) -> Color {
        if tile.almostThere { return ForgeProgressChrome.plate.opacity(0.50) }
        if tile.source == .empty { return ForgeProgressChrome.miss.opacity(0.16) }
        return Color.clear
    }

    /// Unified five-tesserae strip matching Home's `ForgeMosaicStrip` grammar.
    /// Each tessera is interactive and focuses its matching track detail below.
    private func mosaicTesseraStrip(_ tiles: [StatsMosaic.Tile]) -> some View {
        HStack(spacing: ForgeLayout.tileGap) {
            ForEach(tiles) { tile in
                let lit = tileIsLit(tile)
                let selected = selectedTrack == tile.track
                Button {
                    focus(tile)
                } label: {
                    VStack(spacing: FDS.Spacing.xs) {
                        ForgeTessera(
                            lit: lit,
                            energy: tileEnergy(tile),
                            closing: tile.almostThere,
                            size: 36,
                            systemImage: tileIcon(for: tile.track)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                                .stroke(
                                    selected ? Color.textPrimary.opacity(0.55) : Color.clear,
                                    lineWidth: ForgeUX.stroke
                                )
                        )
                        Text(tile.track.title)
                            .font(HomeType.micro)
                            .foregroundStyle(
                                lit || tile.almostThere || selected
                                    ? Color.textPrimary
                                    : Color.textTertiary
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if !typeSize.isAccessibilitySize {
                            Text(tile.source == .empty ? "—" : tile.headline)
                                .font(HomeType.micro)
                                .monospacedDigit()
                                .foregroundStyle(Color.textTertiary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ForgePressStyle())
                .accessibilityLabel("\(tile.track.title), \(lit ? "lit" : (tile.source == .empty ? "open" : "in progress")), \(tile.headline)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func focus(_ tile: StatsMosaic.Tile) {
        ForgeHaptics.play(.selection)
        store.recordTutorial(.focusedTile)
        withForgeMotion(ForgeMotion.smooth) {
            selectedTrack = selectedTrack == tile.track ? nil : tile.track
        }
    }

    private func selectedPrompt(in snap: StatsMosaic.Snapshot) -> String? {
        guard let selectedTrack else { return nil }
        return snap.tiles.first(where: { $0.track == selectedTrack })?.ariaPrompt
    }

    private func mosaicTile(_ tile: StatsMosaic.Tile) -> some View {
        let selected = selectedTrack == tile.track
        return Button {
            focus(tile)
        } label: {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                HStack(alignment: .center, spacing: FDS.Spacing.xs) {
                    Text(tile.track.title)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                    Spacer(minLength: 0)
                    ForgeTessera(
                        lit: tileIsLit(tile),
                        energy: tileEnergy(tile),
                        closing: tile.almostThere,
                        size: 22,
                        systemImage: tileIcon(for: tile.track)
                    )
                }
                Text(tile.headline)
                    .font(HomeType.metric)
                    .monospacedDigit()
                    .foregroundStyle(tile.source == .empty ? Color.textTertiary : Color.textPrimary)
                    .forgeSingleLine()
                    .contentTransition(.numericText())
                Text(tile.almostThere ? "Almost there · \(tile.detail)" : tile.detail)
                    .font(HomeType.micro)
                    .foregroundStyle(tile.almostThere ? ForgeProgressChrome.plate : Color.textTertiary)
                    .lineLimit(2)
                Spacer(minLength: FDS.Spacing.xs)
                ForgeProgressBar(fraction: tile.progress, tint: tileBarTint(tile), height: 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .forgeWell()
            .overlay(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .stroke(
                        selected ? Color.textPrimary.opacity(0.45) : tileEdge(tile),
                        lineWidth: ForgeUX.stroke
                    )
            )
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel("\(tile.track.title), \(tile.headline), \(tile.detail)")
        .accessibilityValue("\((tile.progress * 100).forgeRoundedInt) percent")
        .accessibilityHint(selected ? "Hides the note" : "Shows what this tile means")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct StatsManualEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entry = StatsManualLog.load()
    @FocusState private var numericFieldFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Forge reads these from Apple Health. Log here only for a day Health missed. These are lifestyle numbers, not a medical record.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                Section("Sleep (hours)") {
                    TextField("7.5", value: $entry.sleepHours, format: .number)
                        .accessibilityLabel("Sleep hours")
                        .keyboardType(.decimalPad)
                        .focused($numericFieldFocused)
                }
                Section("Water (glasses)") {
                    TextField("8", value: $entry.waterGlasses, format: .number)
                        .accessibilityLabel("Water glasses")
                        .keyboardType(.decimalPad)
                        .focused($numericFieldFocused)
                }
                Section("Steps") {
                    TextField("8000", value: $entry.steps, format: .number)
                        .accessibilityLabel("Steps")
                        .keyboardType(.numberPad)
                        .focused($numericFieldFocused)
                }
                Section("Habits marked") {
                    Stepper(value: Binding(
                        get: { entry.habitsDone ?? 0 },
                        set: { entry.habitsDone = $0 }
                    ), in: 0...3) {
                        Text("\(entry.habitsDone ?? 0) of 3")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Color.background.ignoresSafeArea())
            .navigationTitle("Log today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        numericFieldFocused = false
                        var next = entry
                        next.dayKey = StatsManualLog.dayKey()
                        StatsManualLog.save(next)
                        ForgeHaptics.play(.success)
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { numericFieldFocused = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }
}

struct QuickStatsOverviewView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let timeRange: ProgressPageView.TimeRange
    @State private var focus: SurfaceTalk.RangeFocus = .workouts
    @State private var chartRevealed = false

    private struct TrendBucket: Identifiable {
        let id: Int
        let label: String
        let minutes: Int
        let calories: Int
        let count: Int
    }

    private struct OverviewSnapshot {
        let workoutCountText: String
        let workoutDelta: (text: String, up: Bool)?
        let caloriesText: String
        let caloriesDelta: (text: String, up: Bool)?
        let avgDurationText: String
        let durationDelta: (text: String, up: Bool)?
        let chartBuckets: [TrendBucket]
    }

    private func makeSnapshot(now: Date = Date(), calendar cal: Calendar = .current) -> OverviewSnapshot {
        let windowDays: Int
        let bucketCount: Int
        let daysPerBucket: Int
        switch timeRange {
        case .week:
            windowDays = 7
            bucketCount = 7
            daysPerBucket = 1
        case .month:
            windowDays = 30
            bucketCount = 6
            daysPerBucket = 5
        case .year:
            windowDays = 365
            bucketCount = 12
            daysPerBucket = 30
        }

        let currentCutoff = cal.date(byAdding: .day, value: -windowDays, to: now) ?? now
        let previousCutoff = cal.date(byAdding: .day, value: -windowDays * 2, to: now) ?? currentCutoff

        let tomorrowStart = cal.startOfDay(for: now).addingTimeInterval(86_400)
        var bucketStarts: [Date] = []
        var bucketEnds: [Date] = []
        bucketStarts.reserveCapacity(bucketCount)
        bucketEnds.reserveCapacity(bucketCount)
        for idx in 0..<bucketCount {
            let offsetFromEnd = (bucketCount - 1 - idx) * daysPerBucket
            let end = cal.date(byAdding: .day, value: -offsetFromEnd, to: tomorrowStart) ?? now
            let start = cal.date(byAdding: .day, value: -daysPerBucket, to: end) ?? end
            bucketStarts.append(start)
            bucketEnds.append(end)
        }
        let earliestBucket = bucketStarts.first ?? now
        let latestBucket = bucketEnds.last ?? now

        var currentCount = 0
        var currentDuration = 0
        var previousCount = 0
        var previousDuration = 0
        var bucketCounts = Array(repeating: 0, count: bucketCount)
        var bucketMinutes = Array(repeating: 0, count: bucketCount)

        // Parse each workout date once and tally current window, previous window,
        // and trend buckets in a single linear pass.
        for workout in store.health.workoutHistory {
            guard let date = ForgeDates.parse(workout.date) else { continue }
            if date >= currentCutoff {
                currentCount += 1
                currentDuration += workout.duration
            } else if date >= previousCutoff {
                previousCount += 1
                previousDuration += workout.duration
            }
            if date >= earliestBucket && date < latestBucket {
                for idx in 0..<bucketCount where date >= bucketStarts[idx] && date < bucketEnds[idx] {
                    bucketCounts[idx] += 1
                    bucketMinutes[idx] += workout.duration
                    break
                }
            }
        }

        let workoutCountValue: Int = {
            if let completed = store.progressSummary?.workoutsCompleted, timeRange == .month {
                return completed
            }
            return currentCount
        }()

        let workoutDelta: (text: String, up: Bool)? = {
            guard previousCount > 0 else { return nil }
            let diff = workoutCountValue - previousCount
            guard diff != 0 else { return ("Even", true) }
            return (diff > 0 ? "+\(diff)" : "\(diff)", diff > 0)
        }()

        let caloriesValue = currentDuration * 5
        let caloriesText = caloriesValue >= 1000
            ? String(format: "%.1fk", Double(caloriesValue) / 1000.0)
            : String(caloriesValue)

        let caloriesDelta: (text: String, up: Bool)? = {
            let prev = previousDuration * 5
            guard prev > 0 else { return nil }
            let pct = (Double(caloriesValue - prev) / Double(prev) * 100.0).forgeRoundedInt
            guard pct != 0 else { return nil }
            return (pct > 0 ? "+\(pct)%" : "\(pct)%", pct > 0)
        }()

        let avgDurationValue = currentCount > 0 ? currentDuration / currentCount : nil
        let avgDurationText = avgDurationValue.map { String($0) } ?? "—"

        let durationDelta: (text: String, up: Bool)? = {
            guard let curr = avgDurationValue, previousCount > 0 else { return nil }
            let prev = previousDuration / previousCount
            let diff = curr - prev
            guard diff != 0 else { return nil }
            return (diff > 0 ? "+\(diff)m" : "\(diff)m", diff > 0)
        }()

        let buckets: [TrendBucket] = (0..<bucketCount).map { idx in
            let start = bucketStarts[idx]
            let label: String
            switch timeRange {
            case .week:
                label = start.formatted(.dateTime.weekday(.narrow))
            case .month:
                label = start.formatted(.dateTime.day())
            case .year:
                label = start.formatted(.dateTime.month(.narrow))
            }
            let mins = bucketMinutes[idx]
            return TrendBucket(
                id: idx,
                label: label,
                minutes: mins,
                calories: mins * 5,
                count: bucketCounts[idx]
            )
        }

        return OverviewSnapshot(
            workoutCountText: String(workoutCountValue),
            workoutDelta: workoutDelta,
            caloriesText: caloriesText,
            caloriesDelta: caloriesDelta,
            avgDurationText: avgDurationText,
            durationDelta: durationDelta,
            chartBuckets: buckets
        )
    }

    private func metricValue(for bucket: TrendBucket) -> Int {
        switch focus {
        case .workouts: return bucket.count
        case .calories: return bucket.calories
        case .minutes: return bucket.minutes
        }
    }

    private func focusValue(from snap: OverviewSnapshot) -> String {
        switch focus {
        case .workouts: return snap.workoutCountText
        case .calories: return snap.caloriesText
        case .minutes: return snap.avgDurationText
        }
    }

    var body: some View {
        let snap = makeSnapshot()
        let buckets = snap.chartBuckets
        let hasChartData = buckets.contains { metricValue(for: $0) > 0 }
        let peakValue = hasChartData ? (buckets.map { metricValue(for: $0) }.max() ?? 0) : 0
        let peakBucket = hasChartData ? buckets.first { metricValue(for: $0) == peakValue } : nil
        let averageBucketValue: Double = {
            guard !buckets.isEmpty else { return 0 }
            let sum = buckets.reduce(0.0) { $0 + Double(metricValue(for: $1)) }
            return sum / Double(buckets.count)
        }()

        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Overview", meta: timeRange.rawValue, tint: .ember)

            ForgeStatGrid(columns: 3) {
                rangeStat(
                    .workouts,
                    icon: "figure.strengthtraining.traditional",
                    value: snap.workoutCountText,
                    label: "Workouts",
                    delta: snap.workoutDelta
                )
                rangeStat(
                    .calories,
                    icon: "flame.fill",
                    value: snap.caloriesText,
                    label: "Est. calories",
                    delta: snap.caloriesDelta
                )
                rangeStat(
                    .minutes,
                    icon: "timer",
                    value: snap.avgDurationText,
                    label: "Avg Min",
                    delta: snap.durationDelta
                )
            }

            if hasChartData {
                VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                    HStack(spacing: FDS.Spacing.sm) {
                        Text(focusChartTitle.uppercased())
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .tracking(0.8)
                        Spacer()
                        if peakValue > 0 {
                            Text("Peak \(peakValue)")
                                .font(HomeType.micro)
                                .monospacedDigit()
                                .foregroundStyle(Color.amber)
                                .padding(.horizontal, FDS.Spacing.xs)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.amber.opacity(0.14)))
                        }
                        if averageBucketValue > 0 {
                            Text(String(format: "Avg %.1f", averageBucketValue))
                                .font(HomeType.micro)
                                .monospacedDigit()
                                .foregroundStyle(Color.textTertiary)
                        }
                    }

                    Chart {
                        ForEach(buckets) { bucket in
                            let val = chartRevealed || reduceMotion ? metricValue(for: bucket) : 0
                            let isPeak = bucket.id == peakBucket?.id && peakValue > 0
                            BarMark(
                                x: .value("Period", bucket.id),
                                y: .value("Value", val)
                            )
                            // One solid note per bar; the peak is the amber one.
                            .foregroundStyle(isPeak ? Color.amber : Color.ember.opacity(0.7))
                            .cornerRadius(5)
                        }
                        if let peakBucket, peakValue > 0, (chartRevealed || reduceMotion) {
                            PointMark(
                                x: .value("Period", peakBucket.id),
                                y: .value("Value", peakValue)
                            )
                            .foregroundStyle(Color.amber)
                            .symbolSize(34)
                        }
                        if averageBucketValue > 0 {
                            RuleMark(y: .value("Average", averageBucketValue))
                                .foregroundStyle(Color.steel.opacity(0.75))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: buckets.map(\.id)) { value in
                            AxisValueLabel {
                                if let idx = value.as(Int.self), idx >= 0, idx < buckets.count {
                                    Text(buckets[idx].label)
                                        .font(HomeType.micro)
                                        .foregroundStyle(idx == peakBucket?.id ? Color.amber : Color.textTertiary)
                                }
                            }
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 98)
                    .animation(reduceMotion ? nil : ForgeMotion.sweep, value: chartRevealed)
                    .onAppear {
                        guard !chartRevealed else { return }
                        chartRevealed = true
                    }
                    .accessibilityHidden(true)
                }
                .forgeWell()
            }

            Text(SurfaceTalk.rangeLine(focus: focus, value: focusValue(from: snap), range: timeRange.rawValue))
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .forgeContentCard(tint: .ember)
        .animation(reduceMotion ? nil : ForgeMotion.smooth, value: timeRange)
        .animation(reduceMotion ? nil : ForgeMotion.smooth, value: focus)
    }

    private var focusChartTitle: String {
        switch focus {
        case .workouts: return "Sessions cadence"
        case .calories: return "Calorie burn trend"
        case .minutes: return "Training minutes"
        }
    }

    private func rangeStat(
        _ kind: SurfaceTalk.RangeFocus,
        icon: String,
        value: String,
        label: String,
        delta: (text: String, up: Bool)?
    ) -> some View {
        let selected = focus == kind
        return Button {
            ForgeHaptics.play(.selection)
            withForgeMotion(ForgeMotion.smooth) { focus = kind }
        } label: {
            QuickStatCard(
                icon: icon,
                value: value,
                label: label,
                trend: delta?.text,
                trendUp: delta?.up ?? true,
                selected: selected
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Explains this number")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A stat cell in the Home well. Callers place the cells in one card via
/// `ForgeStatGrid`. `appeared` and `delay` are kept for source compatibility;
/// the entrance cascade they drove was retired.
struct QuickStatCard: View {
    let icon: String
    let value: String
    let label: String
    let trend: String?
    let trendUp: Bool
    var appeared: Bool = false
    var delay: Double = 0
    var selected: Bool = false

    private var trendTint: Color {
        trendUp ? Color.vitality : ForgeProgressChrome.miss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(alignment: .top, spacing: FDS.Spacing.xs) {
                Image(systemName: icon)
                    .forgeIconFont(FDS.Icon.sm, weight: .semibold)
                    .foregroundStyle(Color.ember)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if let trend, !trend.isEmpty {
                    trendChip(trend)
                }
            }

            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(value)
                    .font(HomeType.metric)
                    .monospacedDigit()
                    .foregroundStyle(Color.textPrimary)
                    .forgeSingleLine()
                    .contentTransition(.numericText())
                Text(label)
                    .font(HomeType.micro)
                    .foregroundStyle(selected ? Color.textPrimary : Color.textTertiary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, maxHeight: .infinity, alignment: .topLeading)
        .forgeWell()
        .overlay(
            RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                .stroke(selected ? Color.textPrimary.opacity(0.35) : Color.clear, lineWidth: ForgeUX.hairline)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel)
    }

    private var spokenLabel: String {
        guard let trend, !trend.isEmpty else { return "\(label) \(value)" }
        return "\(label) \(value), \(trend)"
    }

    private func trendChip(_ trend: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: trendUp ? "arrow.up.right" : "arrow.down.right")
                .forgeIconFont(FDS.Icon.xxs, weight: .bold)
                .accessibilityHidden(true)
            Text(trend)
                .font(HomeType.micro)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
        }
        .foregroundStyle(trendTint)
        .padding(.horizontal, FDS.Spacing.sm)
        .padding(.vertical, FDS.Spacing.xs)
        .background(Capsule().fill(trendTint.opacity(0.12)))
        .overlay(Capsule().stroke(trendTint.opacity(0.28), lineWidth: ForgeUX.hairline))
    }
}

struct StreaksAndMilestonesView: View {
    @EnvironmentObject var store: AppStore

    // Longest run of consecutive workout days in the loaded history.
    private var longestStreak: Int {
        let calendar = Calendar.current
        let days = Set(store.health.workoutHistory.compactMap { workout in
            ForgeDates.parse(workout.date).map { calendar.startOfDay(for: $0) }
        })
        var longest = 0
        for day in days {
            // Only walk forward from the first day of each run.
            if let previous = calendar.date(byAdding: .day, value: -1, to: day), days.contains(previous) { continue }
            var length = 1
            var cursor = day
            while let next = calendar.date(byAdding: .day, value: 1, to: cursor), days.contains(next) {
                length += 1
                cursor = next
            }
            longest = max(longest, length)
        }
        return max(longest, store.health.currentStreak)
    }

    private var streakMessage: String {
        let current = store.health.currentStreak
        let best = longestStreak
        if current == 0 {
            return "No session logged today. That’s fine — the stretch stays open."
        }
        if current >= best {
            return "Longest stretch so far. A fact, not a record to defend."
        }
        return "Longest stretch: \(best) days. Consecutive days are a note, not a ladder."
    }

    private func nextTarget(above value: Int, ladder: [Int]) -> Int {
        ladder.first { value < $0 } ?? ladder[ladder.count - 1]
    }

    private func compact(_ value: Int) -> String {
        value >= 1000 ? String(format: "%.1fk", Double(value) / 1000) : String(value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Your training", tint: .ember)

            streakRow

            Divider().background(Color.white.opacity(0.08))

            milestoneRows
        }
        .forgeContentCard(tint: .ember)
    }

    private var streakCount: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text("\(store.health.currentStreak)")
                .font(HomeType.metric)
                .foregroundStyle(Color.textPrimary)
                .forgeSingleLine()
                .contentTransition(.numericText())
            Text(store.health.currentStreak == 1 ? "day" : "days")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .lineLimit(1)
        }
        .layoutPriority(1)
    }

    private var streakRow: some View {
        ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .top) {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "flame.fill", tint: .ember)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Days in a row")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text(streakMessage)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            streakCount
        }
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Days trained in a row: \(store.health.currentStreak). \(streakMessage)")
    }

    // Milestones — next goal scales with actual progress
    private var milestoneRows: some View {
        let workoutCount = store.health.workoutHistory.count
        let workoutTarget = nextTarget(above: workoutCount, ladder: [10, 25, 50, 100, 250, 500])
        let totalVolume = store.health.workoutHistory.reduce(0) { $0 + $1.volume }
        let volumeTarget = nextTarget(above: totalVolume, ladder: [50_000, 100_000, 250_000, 500_000, 1_000_000])
        let prCount = store.health.personalRecords.count
        let prTarget = nextTarget(above: prCount, ladder: [3, 5, 10, 25, 50])
        let streakTarget = nextTarget(above: longestStreak, ladder: [7, 14, 30, 60, 90])

        return VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            MilestoneCard(
                icon: "trophy.fill",
                title: "\(workoutTarget) Workouts",
                subtitle: "\(workoutCount)/\(workoutTarget)",
                progress: min(1, Double(workoutCount) / Double(workoutTarget)),
                color: .ember
            )
            MilestoneCard(
                icon: "scalemass.fill",
                title: "\(compact(volumeTarget)) lbs Lifted",
                subtitle: "\(compact(totalVolume))/\(compact(volumeTarget))",
                progress: min(1, Double(totalVolume) / Double(volumeTarget)),
                color: .ember
            )
            MilestoneCard(
                icon: "figure.strengthtraining.traditional",
                title: "\(prTarget) Personal Records",
                subtitle: "\(prCount)/\(prTarget)",
                progress: min(1, Double(prCount) / Double(prTarget)),
                color: .amber
            )
            MilestoneCard(
                icon: "chart.line.uptrend.xyaxis",
                title: "\(streakTarget) days in a row",
                subtitle: "Best: \(longestStreak)",
                progress: min(1, Double(longestStreak) / Double(streakTarget)),
                color: .ember
            )
        }
    }
}

/// One milestone as a compact row: label, count, progress bar. It sits inside
/// the shared "Your training" card, so it carries no chrome of its own.
struct MilestoneCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let progress: Double
    let color: Color
    @State private var animatedProgress: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.sm) {
                    Image(systemName: icon)
                        .forgeIconFont(FDS.Icon.sm, weight: .semibold)
                        .foregroundStyle(color)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(subtitle)
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .monospacedDigit()
                    .forgeSingleLine()
                    .layoutPriority(1)
            }
            ForgeProgressBar(fraction: animatedProgress, tint: color, height: 5)
                .padding(.vertical, FDS.Spacing.xs)
        }
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityValue("\((min(1, max(0, progress)) * 100).forgeRoundedInt) percent")
        .onAppear {
            if reduceMotion {
                animatedProgress = progress
            } else {
                withAnimation(ForgeMotion.sweep.delay(0.12)) {
                    animatedProgress = progress
                }
            }
        }
    }
}

struct ShareProgressView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var store: AppStore
    @State private var copied = false
    @State private var showDataExport = false

    private var summaryText: String {
        var lines = ["My Forge progress 🔥"]
        let workouts = store.progressSummary?.workoutsCompleted ?? store.health.workoutHistory.count
        if workouts > 0 {
            lines.append("• \(ForgePlural.count(workouts, "workout")) this month")
        }
        if store.health.currentStreak > 0 {
            lines.append("• \(store.health.currentStreak)-day streak")
        }
        for pr in store.health.personalRecords.prefix(3) {
            lines.append("• \(pr.exercise) PR: \(pr.formattedValue) \(pr.unit)")
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    shareIntro

                    // Preview of what gets shared
                    Text(summaryText)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .forgeContentCard(tint: .ember)

                    shareOptions
                }
                .forgeScreenInsets(top: ForgeLayout.groupBreak)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundColor(.ember)
                }
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showDataExport) {
            DataExportView()
                .environmentObject(store)
        }
    }

    private var shareIntro: some View {
        VStack(spacing: ForgeLayout.blockGap) {
            ForgeIconWell(systemImage: "square.and.arrow.up", tint: .ember, diameter: 56)

            VStack(spacing: ForgeLayout.pairGap) {
                Text("Share your progress")
                    .font(ForgeType.title)
                    .foregroundStyle(Color.textPrimary)
                    .multilineTextAlignment(.center)
                    .forgeWrapping()
                    .accessibilityAddTraits(.isHeader)

                Text("Send your numbers to someone you train with.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .forgeWrapping()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var shareOptions: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ShareLink(item: summaryText) {
                ShareOptionRow(icon: "square.and.arrow.up", title: "Share", subtitle: "Send your stats anywhere")
            }
            .buttonStyle(.plain)

            Button {
                UIPasteboard.general.string = summaryText
                if reduceMotion {
                    copied = true
                } else {
                    withForgeMotion(ForgeMotion.smooth) { copied = true }
                }
                ForgeHaptics.play(.success)
            } label: {
                ShareOptionRow(
                    icon: copied ? "checkmark" : "doc.on.doc",
                    title: copied ? "Copied!" : "Copy to Clipboard",
                    subtitle: "Paste your stats anywhere"
                )
            }
            .buttonStyle(.plain)

            Button {
                showDataExport = true
            } label: {
                ShareOptionRow(
                    icon: "doc.text.fill",
                    title: "Export my data",
                    subtitle: "The file Forge keeps on this iPhone"
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens your data file")
        }
        .forgeContentCard()
    }
}

/// Agenda-row anatomy for the share options. The rows live together in one
/// card, so a row carries no chrome of its own.
struct ShareOptionRow: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        ForgeListRow(
            icon: icon,
            iconColor: .ember,
            title: title,
            subtitle: subtitle,
            showChevron: true
        )
    }
}
