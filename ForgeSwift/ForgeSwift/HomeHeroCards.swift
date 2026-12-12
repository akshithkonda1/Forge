import SwiftUI
import ForgeCore

/// Reads `AppStore` and `MenstrualHealthStore.shared`, both of which are
/// `@MainActor`, so this is too. Without the annotation the two static functions
/// below are nonisolated and every property access is an error — eleven of them.
/// Both call sites are already on the main actor (a `View` body and a Button
/// action), so nothing at the call sites changes.
@MainActor
enum HomeLifeSentence {
    struct Line {
        let text: String
        let detail: String?
    }

    struct Chip: Identifiable {
        let id: String
        let icon: String
        let label: String
    }

    static func chips(store: AppStore) -> [Chip] {
        var chips: [Chip] = []

        let hours = SleepData.lastNight(in: store.health.sleepData)?.totalHours
            ?? (store.health.dailyMetrics.totalSleep > 0 ? Double(store.health.dailyMetrics.totalSleep) / 60.0 : nil)
        if let hours {
            chips.append(.init(id: "sleep", icon: "moon.fill", label: String(format: "%.1fh sleep", hours)))
        }

        let cycle = MenstrualHealthStore.shared
        if cycle.settings.enabled, cycle.snapshot.phase != .unknown {
            let label = cycle.snapshot.dayInCycle.map { "\(cycle.snapshot.phase.shortLabel) · \($0)" }
                ?? cycle.snapshot.phase.shortLabel
            chips.append(.init(id: "cycle", icon: cycle.snapshot.phase.icon, label: label))
        }

        let gear: String = {
            switch store.profile.userProfile.trainingEquipment {
            case .commercialGym: return "Gym"
            case .homeGym: return "Home"
            case .industrialGym: return "Industrial"
            case .bodyweight: return "No gear"
            case .hotelGym: return "Travel"
            case .crossfitBox: return "Box"
            case .other: return "Other"
            }
        }()
        chips.append(.init(id: "gear", icon: store.profile.userProfile.trainingEquipment.icon, label: gear))
        return chips
    }

    static func build(store: AppStore) -> Line {
        let text = chips(store: store).map(\.label).joined(separator: " · ")
        let detail: String?
        if let session = store.workout.todayWorkout {
            detail = "\(session.name) · \(session.duration) min · \(session.intensity.label)"
        } else {
            detail = "Today’s session will be written from this — not a catalog."
        }
        return Line(text: text, detail: detail)
    }
}

/// One card: readiness ring-field, supporting vitals, then how the day is filling in.
struct HomeTodayHero: View {
    @EnvironmentObject var store: AppStore
    /// Observed so today's stats (water) redraw when Health refreshes.
    @ObservedObject private var healthKit = HealthKitManager.shared
    /// Not read directly: `HomeLifeSentence` reads it for the chips.
    /// Observed so the cycle chip redraws when the cycle store refreshes.
    @ObservedObject private var cycle = MenstrualHealthStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let action: HomePrimaryAction
    var onDayClosed: () -> Void = {}
    @State private var showScore = false
    @State private var pulseTrackID: String?
    @State private var selectedTrackID: String?

    private var aging: AgingSnapshot {
        AgingBridge.snapshot(store: store)
    }

    private var progress: TodayProgress.Snapshot {
        let habits = LifestyleWellbeingStore.loadHabits()
        let water = healthKit.todayStats?.water ?? 0
        return TodayProgress.snapshot(.from(store: store, waterGlasses: water, habits: habits))
    }

    var body: some View {
        let snap = progress
        let energy = ForgeProgressChrome.energy(for: snap.vibeScore)
        VStack(alignment: .leading, spacing: HomeMetrics.heroStackGap) {
            AriaRingFieldHero(score: store.health.readiness.hasScore ? store.health.readiness.overall : nil)

            ForgeCardHeader(title: TodayProgress.headerTitle, tint: ForgeProgressChrome.plate) {
                ForgeVibeChip(label: snap.vibeLabel, energy: energy)
            }

            Text(homeStatusLine(store: store))
                .font(HomeType.status)
                .foregroundColor(.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)

            if store.hasMeaningfulLifeSignal || store.health.readiness.overall > 0 {
                HomeVitalsRow(
                    sleep: lastNightSleepMeasured(store: store) ? store.health.readiness.sleepQuality : nil,
                    recovery: store.health.readiness.recoveryScore,
                    load: store.health.readiness.stressLevel
                ) {
                    withForgeMotion(ForgeMotion.smooth) { showScore.toggle() }
                }
            }

            HomeDayProgressHeader(percent: snap.percent, stacked: dynamicTypeSize >= .accessibility3)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(progressSummary(snap))

            TodayTrackRow(
                tracks: snap.tracks,
                closingTrackID: snap.closingTrackID,
                pulseTrackID: pulseTrackID,
                energy: energy,
                selectedID: selectedTrackID,
                onSelect: { track in
                    ForgeHaptics.play(.selection)
                    withForgeMotion(ForgeMotion.smooth) {
                        selectedTrackID = selectedTrackID == track.id ? nil : track.id
                    }
                }
            )

            if let selectedTrackID,
               let track = snap.tracks.first(where: { $0.id == selectedTrackID }) {
                let beat = SurfaceTalk.dayTrack(id: track.id, detail: track.detail, done: track.done)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(beat.line)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForgeTextLink(title: beat.openTitle, accent: energy) {
                        store.openSurface(beat.place, ask: beat.ask)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
            }

            Text(snap.vibeLine)
                .font(HomeType.status)
                .foregroundColor(.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)

            HomeLifeChipRow(chips: HomeLifeSentence.chips(store: store))

            if let session = store.workout.todayWorkout {
                VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                    Text(displaySessionName(session.name))
                        .font(HomeType.sessionTitle)
                        .foregroundColor(.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(session.duration) min · \(session.intensity.label)")
                        .font(HomeType.label)
                        .foregroundColor(.textTertiary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    "\(displaySessionName(session.name)), \(session.duration) minutes, \(session.intensity.label)"
                )
            }

            if !aging.oneBreathLine.isEmpty {
                Button {
                    store.navigation.activeTab = .lifestyle
                    store.navigation.pendingLifestyleSegment = "lifetime"
                } label: {
                    Text(aging.oneBreathLine)
                        .font(HomeType.status)
                        .foregroundColor(.textPrimary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(aging.oneBreathLine)
                .accessibilityHint("Opens Lifetime in Life for the age comparison")
            }

            if showScore {
                HomeReadinessDetailStrip()
                    .forgeTransition(.opacity.combined(with: .move(edge: .top)))
            }

            if let picture = store.health.baselinePicture {
                WhyTodayCard(picture: picture)
            }

            HomePrimaryCTA(action: action)
        }
        .forgeContentCard()
        .homeEntrance(delay: 0.06)
        .accessibilityElement(children: .contain)
        // Closing the day is the goal; a single track ticking over is not.
        .forgeHaptic(.success, trigger: snap.completed) { old, new in
            new > old && new >= snap.total
        }
        .onChange(of: snap.completed) { old, new in
            guard new > old else { return }
            if let justLit = snap.tracks.last(where: { $0.done }) {
                pulseTrackID = justLit.id
            }
            if new >= snap.total {
                onDayClosed()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                pulseTrackID = nil
            }
        }
    }

    /// Readiness is spoken by the ring-field. This line is only the day.
    private func progressSummary(_ snap: TodayProgress.Snapshot) -> String {
        if snap.empty {
            return "Today's progress 0 out of 100. Nothing logged yet."
        }
        if snap.almostThere, let next = snap.nextOpenTrack {
            return "Today's progress \(snap.percent) out of 100. \(snap.completed) of \(snap.total) tracks done. One left: \(next.title)."
        }
        return "Today's progress \(snap.percent) out of 100. \(snap.completed) of \(snap.total) tracks done."
    }
}

private struct HomeDayProgressHeader: View {
    let percent: Int
    var stacked: Bool

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                title
                percentText
            }
        } else {
            HStack {
                title
                Spacer(minLength: FDS.Spacing.sm)
                percentText
            }
        }
    }

    private var title: some View {
        Text(TodayProgress.headerTitle)
            .forgeSectionLabel()
            .foregroundStyle(ForgeProgressChrome.plate)
    }

    private var percentText: some View {
        Text("\(percent)%")
            .font(HomeType.metric)
            .foregroundStyle(Color.textPrimary)
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(percent)))
    }
}

private struct TodayTrackRow: View {
    let tracks: [TodayProgress.Track]
    var closingTrackID: String? = nil
    var pulseTrackID: String? = nil
    var energy: Color = .ember
    var selectedID: String? = nil
    var onSelect: ((TodayProgress.Track) -> Void)? = nil

    var body: some View {
        HStack(spacing: ForgeLayout.tileGap) {
            ForEach(tracks) { track in
                let closing = track.id == closingTrackID
                let selected = track.id == selectedID
                Button {
                    onSelect?(track)
                } label: {
                    VStack(spacing: FDS.Spacing.xs) {
                        ForgeTessera(
                            lit: track.done,
                            energy: energy,
                            closing: closing,
                            pulsing: track.id == pulseTrackID,
                            size: 32,
                            systemImage: track.done ? "checkmark" : track.icon
                        )
                        Text(track.title)
                            .font(HomeType.micro)
                            .foregroundColor(
                                selected || track.done || closing ? .textPrimary : .textTertiary
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    closing
                        ? "\(track.title), \(track.detail). One left — close the picture."
                        : "\(track.title), \(track.detail)"
                )
                .accessibilityHint("Shows what this part of today means")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

private struct HomeReadinessDetailStrip: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(spacing: FDS.Spacing.sm) {
                readinessFact("Sleep", lastNightSleepMeasured(store: store) ? store.health.readiness.sleepQuality : nil)
                readinessFact("Readiness", store.health.readiness.recoveryScore)
                readinessFact("HRV", store.health.dailyMetrics.hrv, unit: "ms")
            }
            Text(readinessWhyCopy(store: store))
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .forgeWell()
    }

    /// A nil value (nothing measured) shows "—" rather than a fallback number.
    private func readinessFact(_ label: String, _ value: Int?, unit: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(HomeType.micro)
                .foregroundColor(.textTertiary)
                .tracking(0.6)
            Text(value.map { unit.isEmpty ? "\($0)" : "\($0)\(unit)" } ?? "—")
                .font(HomeType.metric)
                .foregroundColor(.textPrimary)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(value.map { unit.isEmpty ? "\(label) \($0)" : "\(label) \($0) \(unit)" } ?? "\(label) not recorded")
    }
}

/// Top two response signals versus this person's own baseline.
/// Training load is named as separate, and it is not one of the rows.
private struct WhyTodayCard: View {
    let picture: BaselinePicture

    private var accent: Color {
        if let score = picture.readiness.score {
            return HomeReadiness.color(score)
        }
        return .textSecondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(spacing: FDS.Spacing.sm) {
                Text("Why today")
                    .font(HomeType.label)
                    .foregroundColor(.textPrimary)
                if let stance = picture.readiness.stance {
                    Text(stance.label)
                        .font(HomeType.micro)
                        .foregroundColor(accent)
                }
            }
            Text(picture.readiness.headline)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(picture.readiness.contributors, id: \.signal) { contributor in
                ReadinessInsightRow(
                    icon: icon(for: contributor.signal),
                    title: contributor.signal.displayName,
                    value: contributor.sizeText,
                    color: accent
                )
            }
            if !picture.habit.forming {
                Text(picture.habit.sentence)
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !picture.timeSlot.forming {
                Text(picture.timeSlot.sentence)
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if picture.readiness.effort.todayMinutes != nil || picture.readiness.effort.historyDays > 0 {
                Text("Training load is tracked separately.")
                    .font(HomeType.micro)
                    .foregroundColor(.textTertiary)
            }
        }
        .forgeWell()
        .accessibilityElement(children: .combine)
    }

    private func icon(for signal: BaselineReadiness.Signal) -> String {
        switch signal {
        case .heartRateVariability: return "waveform.path.ecg"
        case .restingHeartRate: return "heart"
        case .sleepDuration: return "moon"
        case .sleepTiming: return "clock"
        }
    }
}

private struct HomeLifeChipRow: View {
    @EnvironmentObject private var store: AppStore
    let chips: [HomeLifeSentence.Chip]

    var body: some View {
        ForgeFlowLayout(
            spacing: ForgeLayout.chipGap,
            lineSpacing: ForgeLayout.interactiveChipLineGap
        ) {
            ForEach(chips) { chip in
                ForgeChipButton(label: chip.label, icon: chip.icon, energy: .ember) {
                    switch chip.id {
                    case "sleep":
                        store.openSurface(.sleep)
                    case "cycle":
                        store.openCycleHealth()
                    default:
                        store.openDestination(.profile)
                    }
                }
                .accessibilityHint(chipHint(chip.id))
            }
        }
    }

    private func chipHint(_ id: String) -> String {
        switch id {
        case "sleep": return "Opens Sleep"
        case "cycle": return "Opens cycle"
        default: return "Opens You, where your gear lives"
        }
    }
}

private struct HomePrimaryCTA: View {
    @EnvironmentObject var store: AppStore
    let action: HomePrimaryAction

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text(HomeCoachCopy.nextNowEyebrow(isLighter: action.usesRecoveryChrome(store: store)))
                .font(HomeType.micro)
                .foregroundColor(.textTertiary)
                .tracking(1.2)
                .accessibilityAddTraits(.isHeader)

            Button(action: perform) {
                HStack(spacing: FDS.Spacing.md) {
                    Image(systemName: action.icon)
                        .font(.system(size: 16, weight: .semibold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(action.title)
                            .font(HomeType.cta)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if let subtitle = action.subtitle(store: store) {
                            Text(subtitle)
                                .font(HomeType.micro)
                                .foregroundColor(.white.opacity(0.85))
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: FDS.Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold))
                        .accessibilityHidden(true)
                }
                .foregroundColor(.white)
                .padding(.vertical, FDS.Spacing.md)
                .padding(.horizontal, FDS.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    ZStack {
                        FDS.Gradient.ember
                        LinearGradient.premiumChrome
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                        .stroke(Color.white.opacity(0.20), lineWidth: 0.8)
                )
            }
            .buttonStyle(ForgePressStyle(pressHaptic: true))
            .accessibilityLabel(action.title)
            .accessibilityHint(action.subtitle(store: store) ?? "Opens today's session")

            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, threshold: .accessibility3) {
                Button {
                    let sentence = HomeLifeSentence.build(store: store)
                    store.openChat(
                        with: "Why this session today? \(sentence.text). \(sentence.detail ?? "") Adjust it if my life doesn't match.",
                        voice: false
                    )
                } label: {
                    HStack(spacing: FDS.Spacing.xs) {
                        // One live nest per screen: Today chrome is the readiness
                        // field, so this 14pt Nest mark stays still.
                        ARIAIdentityMark(state: .idle, mood: .energized, size: 14, amplitude: 0.22)
                            .environment(\.forgeMinimalAnimation, true)
                        Text("Why this session")
                            .font(HomeType.label)
                    }
                    .foregroundColor(.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, FDS.Spacing.sm)
                    .background(Color.white.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 1)
                    )
                    .forgeTapOutset(vertical: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Why this session")
                .accessibilityHint("Asks ARIA why today's session looks like this")

                Button {
                    store.navigation.activeTab = .lifestyle
                } label: {
                    HStack(spacing: FDS.Spacing.xs) {
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Lifestyle")
                            .font(HomeType.label)
                    }
                    .foregroundColor(Color.vitality)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, FDS.Spacing.sm)
                    .background(Color.vitality.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous)
                            .stroke(Color.vitality.opacity(0.28), lineWidth: 1)
                    )
                    .forgeTapOutset(vertical: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lifestyle")
                .accessibilityHint("Opens the Lifestyle tab")
            }
        }
    }

    private func perform() {
        switch action {
        case .startWorkout, .recoveryDay, .buildPlan:
            store.openTrainHome()
        case .continueWorkout:
            store.startExistingWorkout()
        }
    }
}
