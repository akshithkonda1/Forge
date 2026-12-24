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

/// One card: today's progress ring, readiness vibe, the session, the one thing to do.
/// The progress ring is the hero (restored Dec 2026 at Akshith's call after the
/// ring-field/readiness-ring detour): percent in the arc, vibe + tracks around it.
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
    @State private var eventGlow = false
    @State private var pulseTrackID: String?
    @State private var selectedTrackID: String?
    @State private var showWhyDetail = false
    @State private var glowResetTask: Task<Void, Never>? = nil

    private var showInArcMeta: Bool {
        HomeReadinessTokens.showsInArcMeta(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }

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
            if dynamicTypeSize >= .accessibility3 {
                VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                    Text(TodayProgress.headerTitle)
                        .forgeSectionLabel()
                        .foregroundStyle(ForgeProgressChrome.plate)
                    Button {
                        ForgeHaptics.play(.selection)
                        withForgeMotion(ForgeMotion.smooth) {
                            ForgeAuraStore.shared.cycleNextAura()
                        }
                    } label: {
                        ForgeVibeChip(label: snap.vibeLabel, energy: energy)
                    }
                    .buttonStyle(ForgePressStyle(scale: 0.94))
                    .accessibilityHint("Cycles your Forge Aura theme")
                }
            } else {
                HStack {
                    Text(TodayProgress.headerTitle)
                        .forgeSectionLabel()
                        .foregroundStyle(ForgeProgressChrome.plate)
                    Spacer()
                    Button {
                        ForgeHaptics.play(.selection)
                        withForgeMotion(ForgeMotion.smooth) {
                            ForgeAuraStore.shared.cycleNextAura()
                        }
                    } label: {
                        ForgeVibeChip(label: snap.vibeLabel, energy: energy)
                    }
                    .buttonStyle(ForgePressStyle(scale: 0.94))
                    .accessibilityHint("Cycles your Forge Aura theme")
                }
            }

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

            ForgeProgressRing(
                progress: snap.percent,
                energy: energy,
                almostThere: snap.almostThere,
                eventGlow: eventGlow
            ) {
                VStack(spacing: 2) {
                    Text("\(snap.percent)")
                        .font(HomeType.heroScore)
                        .foregroundStyle(Color.textPrimary)
                        .forgeGlanceText()
                        .contentTransition(.numericText(value: Double(snap.percent)))
                        .forgeAnimation(ForgeMotion.smooth, value: snap.percent)
                    if showInArcMeta {
                        Text(snap.vibeLabel.uppercased())
                            .font(HomeType.micro)
                            .foregroundColor(energy)
                            .tracking(1.6)
                            .forgeGlanceText()
                        Text("\(snap.completed)/\(snap.total)")
                            .font(HomeType.micro)
                            .foregroundColor(ForgeProgressChrome.plate.opacity(0.72))
                            .forgeGlanceText()
                    }
                }
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(snap.voiceOverLabel)

            if !showInArcMeta {
                Text("\(snap.vibeLabel) · \(snap.completed)/\(snap.total)")
                    .font(HomeType.micro)
                    .foregroundColor(energy)
                    .forgeGlanceText()
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }

            // Forge's edge in one glance: ARIA's one-line why, directly under
            // the hero. Tap opens the contributors in place.
            HomeWhyTodayLine(
                picture: store.health.baselinePicture,
                isLoading: HomeWhyTodayCopy.isLoading(
                    picture: store.health.baselinePicture,
                    loadState: store.health.dataLoadState
                ),
                expanded: showWhyDetail
            ) {
                withForgeMotion(ForgeMotion.smooth) { showWhyDetail.toggle() }
            }

            if showWhyDetail, let picture = store.health.baselinePicture {
                WhyTodayCard(picture: picture)
                    .forgeTransition(.opacity.combined(with: .move(edge: .top)))
            }

            if store.hasMeaningfulLifeSignal || store.health.readiness.overall > 0 {
                HomeVitalsRow(
                    sleep: lastNightSleepMeasured(store: store) ? store.health.readiness.sleepQuality : nil,
                    recovery: store.health.readiness.recoveryScore,
                    load: store.health.readiness.stressLevel
                ) {
                    withForgeMotion(ForgeMotion.smooth) { showScore.toggle() }
                }
            }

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
                .buttonStyle(ForgePressStyle(scale: 0.985))
                .accessibilityLabel(aging.oneBreathLine)
                .accessibilityHint("Opens Lifetime in Life for the age comparison")
            }

            if showScore {
                HomeReadinessDetailStrip()
                    .forgeTransition(.opacity.combined(with: .move(edge: .top)))
            }

            HomePrimaryCTA(action: action)
        }
        .forgeContentCard()
        .forgeLuminousBorder(cornerRadius: HomeMetrics.cardRadius)
        .homeEntrance(delay: 0.06)
        .accessibilityElement(children: .contain)
        // Closing the day is the goal; a single track ticking over is not.
        .forgeHaptic(.success, trigger: snap.completed) { old, new in
            new > old && new >= snap.total
        }
        .onChange(of: snap.completed) { old, new in
            guard new > old else { return }
            eventGlow = true
            if let justLit = snap.tracks.last(where: { $0.done }) {
                pulseTrackID = justLit.id
            }
            if new >= snap.total {
                onDayClosed()
            }
            glowResetTask?.cancel()
            glowResetTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1_400))
                guard !Task.isCancelled else { return }
                eventGlow = false
                pulseTrackID = nil
            }
        }
        .onAppear {
            if ForgeAuraStore.shared.expandTelemetryByDefault {
                showScore = true
            }
        }
        .onDisappear {
            glowResetTask?.cancel()
            glowResetTask = nil
        }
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
                .buttonStyle(ForgePressStyle(scale: 0.94))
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private let columns = [
        GridItem(.flexible(), spacing: FDS.Spacing.sm),
        GridItem(.flexible(), spacing: FDS.Spacing.sm)
    ]

    private var restingHRValue: Int? {
        let hr = store.health.dailyMetrics.restingHR
        return hr > 0 ? hr : nil
    }

    private var hrvValue: Int? {
        let hrv = store.health.dailyMetrics.hrv
        return hrv > 0 ? hrv : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack {
                Text("BIOMETRIC TELEMETRY")
                    .forgeSectionLabel()
                    .foregroundColor(.textTertiary)
                Spacer()
                if !store.health.metricSources.isEmpty {
                    Text(store.health.metricSources.prefix(2).joined(separator: " · "))
                        .font(HomeType.micro)
                        .foregroundColor(.textTertiary)
                        .lineLimit(1)
                }
            }

            LazyVGrid(columns: columns, spacing: FDS.Spacing.sm) {
                readinessFact(
                    "Sleep",
                    lastNightSleepMeasured(store: store) ? store.health.readiness.sleepQuality : nil,
                    accent: .steel,
                    index: 0
                )
                readinessFact(
                    "Readiness",
                    store.health.readiness.hasScore ? store.health.readiness.recoveryScore : nil,
                    accent: HomeReadiness.color(store.health.readiness.recoveryScore),
                    index: 1
                )
                readinessFact(
                    "HRV",
                    hrvValue,
                    unit: " ms",
                    accent: .vitality,
                    index: 2
                )
                readinessFact(
                    "Resting HR",
                    restingHRValue,
                    unit: " bpm",
                    accent: .ember,
                    index: 3
                )
            }

            Text(readinessWhyCopy(store: store))
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .forgeWell()
        .onAppear {
            guard !appeared else { return }
            appeared = true
        }
    }

    /// A nil value (nothing measured) shows "—" rather than a fallback number.
    private func readinessFact(_ label: String, _ value: Int?, unit: String = "", accent: Color, index: Int) -> some View {
        let shown = appeared || reduceMotion
        return VStack(alignment: .leading, spacing: FDS.Spacing.xxs) {
            HStack(spacing: FDS.Spacing.xxs) {
                Circle()
                    .fill(value == nil ? Color.textMuted : accent)
                    .frame(width: 6, height: 6)
                    .shadow(color: value == nil ? .clear : accent.opacity(0.6), radius: 3)
                Text(label.uppercased())
                    .font(HomeType.micro)
                    .foregroundColor(.textTertiary)
                    .tracking(0.6)
            }
            Text(value.map { unit.isEmpty ? "\($0)" : "\($0)\(unit)" } ?? "—")
                .font(HomeType.metric)
                .monospacedDigit()
                .foregroundColor(value == nil ? .textTertiary : .textPrimary)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .padding(.horizontal, FDS.Spacing.sm)
        .padding(.vertical, FDS.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            value == nil ? Color.surface.opacity(0.55) : accent.opacity(0.11),
                            Color.surface.opacity(0.72)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                .stroke(value == nil ? Color.borderHairline : accent.opacity(0.24), lineWidth: 1)
        )
        .scaleEffect(shown ? 1 : 0.94)
        .opacity(shown ? 1 : 0)
        .animation(reduceMotion ? nil : ForgeMotion.gentle.delay(0.05 * Double(index)), value: appeared)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(value.map { unit.isEmpty ? "\(label) \($0)" : "\(label) \($0)\(unit)" } ?? "\(label) not recorded")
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
                    .accessibilityAddTraits(.isHeader)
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
        .accessibilityElement(children: .contain)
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

/// The one-line "why today" under the Home hero. Uses BaselineReadiness's own
/// headline (it already covers the still-forming and nothing-measured cases),
/// led by the stance word when there is one. Holds its row while the morning
/// read is loading so the hero does not jump when the picture lands.
private struct HomeWhyTodayLine: View {
    let picture: BaselinePicture?
    let isLoading: Bool
    let expanded: Bool
    let onToggle: () -> Void

    var body: some View {
        if let picture {
            Button(action: onToggle) {
                HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.sm) {
                    Text(HomeWhyTodayCopy.line(picture.readiness))
                        .font(HomeType.status)
                        .foregroundColor(.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: FDS.Spacing.xs)
                    Image(systemName: "chevron.down")
                        .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                        .foregroundColor(.textSecondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .forgeAnimation(ForgeMotion.snappy, value: expanded)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.985))
            .accessibilityLabel("Why today. \(HomeWhyTodayCopy.line(picture.readiness))")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows the signals behind today's readiness")
        } else if isLoading {
            Text(HomeWhyTodayCopy.loading)
                .font(HomeType.status)
                .foregroundColor(.textTertiary)
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
        }
    }
}

enum HomeWhyTodayCopy {
    static let loading = "Reading last night's signals"

    /// The placeholder holds the row until the baseline picture actually
    /// lands. Keying off `dataLoadState == .loading` never worked: the
    /// launch refresh deliberately publishes idle → loaded (one commit,
    /// no .loading), and the picture is computed after. A failed load
    /// shows nothing rather than a placeholder forever.
    static func isLoading(picture: BaselinePicture?, loadState: DataLoadState) -> Bool {
        picture == nil && loadState != .failed
    }

    static func line(_ readiness: BaselineReadiness.Result) -> String {
        guard let stance = readiness.stance else { return readiness.headline }
        return "\(stance.label) \u{00B7} \(readiness.headline)"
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

            ForgePrimaryButton(
                title: action.title,
                icon: action.icon,
                subtitle: action.subtitle(store: store),
                action: perform
            )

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
                            .font(.system(size: FDS.Icon.xs, weight: .semibold))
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
