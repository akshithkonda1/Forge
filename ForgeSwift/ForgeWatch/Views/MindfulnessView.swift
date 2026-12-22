import SwiftUI
import WatchKit
import ForgeCore

// MARK: - MindfulnessView
//
// The dedicated session experience: pre-session recommendation → guided
// breathing with the orb + haptics → calm debrief. Complications deep-link
// straight here pre-filled (forgewatch://mindfulness).
//
// Tone contract: nothing on these screens can ever read as pressure.
// Skipping is one tap, acknowledged warmly, and never tracked as a streak
// break.

struct MindfulnessView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ContextEngine.self) private var contextEngine
    @Environment(ARIAWatchService.self) private var aria
    @Environment(MindfulnessSessionManager.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPractice: PracticeType = .focusReset
    @State private var selectedDuration: TimeInterval = 180
    @State private var showSkipSheet = false
    @State private var showAriaSheet = false
    @State private var ariaPulsing = false
    @State private var didPrefill = false
    @State private var durationCrownIndex: Double = 1
    @FocusState private var durationCrownFocused: Bool

    var body: some View {
        Group {
            switch session.state {
            case .idle:
                preSession
            case .active, .paused:
                ActiveSessionView()
            case .debrief:
                DebriefView()
            }
        }
        .navigationTitle("Reset")
        .onAppear(perform: prefillFromRecommendation)
        .sheet(isPresented: $showAriaSheet) {
            NavigationStack {
                WatchAriaSheet()
            }
        }
    }

    // MARK: Pre-session

    private var preSession: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
                if let ack = session.lastSkipAcknowledgement {
                    Text(ack)
                        .font(ForgeFont.sans(12))
                        .foregroundStyle(ForgePalette.textSecondary)
                        .padding(.bottom, ForgeDS.Spacing.xs)
                        .accessibilityLabel(ack)
                }

                // Why this, why now — the ARIA reasoning up front, interactive.
                if let reason = currentReason {
                    HapticButton(haptic: .click) {
                        withForgeMotion(ForgeMotion.snappy) { ariaPulsing = true }
                        showAriaSheet = true
                        Task {
                            try? await Task.sleep(nanoseconds: 650_000_000)
                            withForgeMotion(ForgeMotion.smooth) { ariaPulsing = false }
                        }
                    } label: {
                        HStack(alignment: .top, spacing: ForgeDS.Spacing.sm) {
                            AriaNestBadgeWatch(size: 16, isPulsing: ariaPulsing)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ARIA")
                                    .font(ForgeType.Compact.micro)
                                    .tracking(1.0)
                                    .foregroundStyle(ForgePalette.ember)
                                Text(reason)
                                    .font(ForgeFont.sans(12))
                                    .foregroundStyle(ForgePalette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                                .foregroundStyle(ForgePalette.textTertiary)
                                .padding(.top, 2)
                        }
                        .padding(ForgeDS.Spacing.sm)
                        .background(
                            RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                                .fill(ForgePalette.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                                        .stroke(ForgePalette.ember.opacity(ariaPulsing ? 0.55 : 0.22), lineWidth: 0.75)
                                )
                        )
                    }
                    .buttonStyle(WatchCardPressStyle(scale: 0.97))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("ARIA: \(reason)")
                    .accessibilityHint("Opens interactive ARIA coaching and iPhone stream monitor.")
                }

                practicePicker
                durationPicker

                HapticButton(haptic: .start) {
                    session.start(practice: selectedPractice, duration: selectedDuration, health: health)
                } label: {
                    Label("Begin", systemImage: "play.fill")
                        .font(ForgeType.caption(15))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(selectedPractice.accentColor.opacity(0.85))
                .foregroundStyle(ForgePalette.ink)
                .primaryDoubleTapShortcut() // Double Tap starts the practice
                .accessibilityLabel("Begin \(selectedPractice.displayName), \(durationLabel(selectedDuration))")
                .accessibilityHint("Starts the guided breathing session with wrist-tap pacing.")

                Button("Not right now") { showSkipSheet = true }
                    .buttonStyle(WatchCardPressStyle(scale: 0.96))
                    .font(ForgeFont.sans(12))
                    .foregroundStyle(ForgePalette.textTertiary)
                    .frame(maxWidth: .infinity)
                    .accessibilityHint("Skips this suggestion. No judgment — you can say why or just close.")
            }
            .padding(.horizontal, 2)
        }
        .sheet(isPresented: $showSkipSheet) { skipSheet }
    }

    private var currentReason: String? {
        if let rec = aria.recommendation, rec.practice == selectedPractice {
            return rec.reason
        }
        return nil
    }

    private var practicePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ForgeDS.Spacing.sm) {
                ForEach(orderedPractices) { practice in
                    let selected = practice == selectedPractice
                    HapticButton(haptic: .click) {
                        selectedPractice = practice
                        selectedDuration = practice.defaultDuration
                    } label: {
                        Label(practice.displayName, systemImage: practice.symbolName)
                            .font(ForgeFont.sans(11.5, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, ForgeDS.Spacing.sm)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(selected
                                    ? practice.accentColor.opacity(0.4)
                                    : ForgePalette.surface)
                            )
                            .overlay(
                                Capsule().stroke(
                                    selected ? practice.accentColor : ForgePalette.surfaceElevated,
                                    lineWidth: 1
                                )
                            )
                    }
                    .buttonStyle(WatchCardPressStyle(scale: 0.95))
                    .accessibilityLabel(practice.displayName)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .accessibilityLabel("Practice type")
        .accessibilityHint("Swipe through breathing practices. The recommended one is first.")
    }

    private var orderedPractices: [PracticeType] {
        // Recommended practice leads; the rest follow in canonical order.
        guard let recommended = aria.recommendation?.practice else { return PracticeType.allCases }
        return [recommended] + PracticeType.allCases.filter { $0 != recommended }
    }

    private var durationPicker: some View {
        let durations = selectedPractice.offeredDurations
        return VStack(spacing: ForgeDS.Spacing.xs) {
            HStack(spacing: ForgeDS.Spacing.sm) {
                ForEach(Array(durations.enumerated()), id: \.offset) { idx, duration in
                    let selected = duration == selectedDuration
                    HapticButton(haptic: .click) {
                        selectedDuration = duration
                        durationCrownIndex = Double(idx)
                        WKInterfaceDevice.current().play(.click)
                    } label: {
                        Text(durationLabel(duration))
                            .font(ForgeFont.sans(12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: ForgeDS.Radius.sm)
                                    .fill(selected ? ForgePalette.steel.opacity(0.4) : ForgePalette.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ForgeDS.Radius.sm)
                                    .stroke(selected ? ForgePalette.steel : Color.clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(WatchCardPressStyle(scale: 0.95))
                    .accessibilityLabel(durationLabel(duration))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .focusable(true)
            .focused($durationCrownFocused)
            .digitalCrownRotation(
                $durationCrownIndex,
                from: 0,
                through: Double(max(0, durations.count - 1)),
                by: 1,
                sensitivity: .medium,
                isContinuous: false,
                isHapticFeedbackEnabled: true
            )
            .onChange(of: durationCrownIndex) { _, newValue in
                let idx = min(max(0, Int(newValue.rounded())), durations.count - 1)
                selectedDuration = durations[idx]
            }
            .onChange(of: selectedPractice) { _, _ in
                // Keep crown in sync when practice changes default duration.
                if let idx = durations.firstIndex(of: selectedDuration) {
                    durationCrownIndex = Double(idx)
                } else {
                    durationCrownIndex = 1
                    selectedDuration = durations[min(1, durations.count - 1)]
                }
            }
            .onAppear { durationCrownFocused = true }

            HStack(spacing: ForgeDS.Spacing.xs) {
                Image(systemName: "digitalcrown.horizontal.press.fill")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary)
                Text("Crown to adjust · tap to pick")
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(ForgePalette.textTertiary)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session length")
        .accessibilityAdjustableAction { direction in
            let idx = min(max(0, Int(durationCrownIndex.rounded())), durations.count - 1)
            switch direction {
            case .increment:
                let next = min(durations.count - 1, idx + 1)
                durationCrownIndex = Double(next)
                selectedDuration = durations[next]
            case .decrement:
                let prev = max(0, idx - 1)
                durationCrownIndex = Double(prev)
                selectedDuration = durations[prev]
            @unknown default: break
            }
        }
    }

    private var skipSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
                Text("All good — anything I should know?")
                    .font(ForgeType.caption(13))
                    .foregroundStyle(ForgePalette.textPrimary)
                ForEach(SkipReason.allCases) { reason in
                    HapticButton(haptic: .click) {
                        session.skip(reason: reason)
                        showSkipSheet = false
                    } label: {
                        Text(reason.label)
                            .font(ForgeFont.sans(12.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Logs this and closes. Nothing is held against you.")
                }
                Button("Just close") {
                    showSkipSheet = false
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(ForgeFont.sans(12))
                .foregroundStyle(ForgePalette.textTertiary)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func prefillFromRecommendation() {
        guard !didPrefill else { return }
        didPrefill = true
        aria.refresh(health: health, context: contextEngine, sessionsToday: session.sessionsCompletedToday, recentSkip: session.recentSkipReason)
        if let rec = aria.recommendation {
            selectedPractice = rec.practice
            selectedDuration = rec.duration
            let durations = rec.practice.offeredDurations
            if let idx = durations.firstIndex(of: rec.duration) {
                durationCrownIndex = Double(idx)
            }
        }
    }

    private func durationLabel(_ duration: TimeInterval) -> String {
        duration < 120 ? "\(Int(duration))s" : "\(Int(duration / 60)) min"
    }
}

// MARK: - Active session

private struct ActiveSessionView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(MindfulnessSessionManager.self) private var session
    @State private var tapPauseFlash = false

    var body: some View {
        VStack(spacing: ForgeDS.Spacing.sm) {
            if let pattern = session.activePattern, let practice = session.activePractice {
                BreathingOrb(
                    pattern: pattern,
                    accent: practice.accentColor,
                    elapsed: { session.elapsed(at: $0) },
                    isPaused: session.state == .paused
                )
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    if session.state == .paused {
                        session.resume(health: health)
                    } else {
                        session.pause()
                    }
                    WKInterfaceDevice.current().play(session.state == .paused ? .click : .start)
                    withAnimation(.easeInOut(duration: 0.15)) { tapPauseFlash = true }
                    Task {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        tapPauseFlash = false
                    }
                }
                .scaleEffect(tapPauseFlash ? 0.98 : 1)
                .animation(.easeInOut(duration: 0.15), value: tapPauseFlash)
                .accessibilityLabel(session.state == .paused ? "Tap to resume" : "Tap orb to pause")
                .accessibilityHint("Double Tap also starts from Home. Pause and end are the buttons below.")
            }

            // Remaining time + live HR, quiet and small — the orb leads.
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                HStack {
                    Text(timeString(session.remaining(at: timeline.date)))
                        .font(ForgeType.metric(16))
                        .foregroundStyle(ForgePalette.textSecondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .accessibilityLabel("Time remaining \(timeString(session.remaining(at: timeline.date)))")
                    Spacer()
                    if let bpm = health.liveHeartRate {
                        Label("\(Int(bpm))", systemImage: "heart.fill")
                            .font(ForgeFont.sans(12))
                            .foregroundStyle(ForgePalette.textTertiary)
                            .accessibilityLabel("Heart rate \(Int(bpm)) beats per minute")
                    }
                }
            }

            HStack(spacing: ForgeDS.Spacing.lg) {
                HapticButton(haptic: .click) {
                    if session.state == .paused {
                        session.resume(health: health)
                    } else {
                        session.pause()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(ForgePalette.amber.opacity(0.18))
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(ForgePalette.amber.opacity(0.55), lineWidth: 0.9))
                        Image(systemName: session.state == .paused ? "play.fill" : "pause.fill")
                            .font(.system(size: ForgeDS.Icon.sm, weight: .semibold))
                            .foregroundStyle(ForgePalette.amber)
                    }
                }
                .buttonStyle(WatchCardPressStyle(scale: 0.94))
                .accessibilityLabel(session.state == .paused ? "Resume session" : "Pause session")

                HapticButton(haptic: .stop) {
                    session.endEarly(health: health)
                } label: {
                    ZStack {
                        Circle()
                            .fill(ForgePalette.success.opacity(0.2))
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(ForgePalette.success.opacity(0.6), lineWidth: 0.9))
                        Image(systemName: "checkmark")
                            .font(.system(size: ForgeDS.Icon.sm, weight: .semibold))
                            .foregroundStyle(ForgePalette.success)
                    }
                }
                .buttonStyle(WatchCardPressStyle(scale: 0.94))
                .accessibilityLabel("End session now")
                .accessibilityHint("Anything over thirty seconds still counts as a reset.")
            }
        }
        .navigationBarBackButtonHidden(true)
    }

    private func timeString(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Debrief

private struct DebriefView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ContextEngine.self) private var contextEngine
    @Environment(ARIAWatchService.self) private var aria
    @Environment(MindfulnessSessionManager.self) private var session
    @Environment(CompanionGate.self) private var companionGate
    @Environment(\.dismiss) private var dismiss

    @State private var upgradedMessage: String?

    var body: some View {
        ScrollView {
            if let debrief = session.debrief {
                VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
                    HStack(spacing: ForgeDS.Spacing.xs) {
                        AriaNestBadgeWatch(size: 16)
                        Text("SESSION DEBRIEF")
                            .font(ForgeType.Compact.micro)
                            .tracking(0.8)
                            .foregroundStyle(ForgePalette.ember)
                    }

                    ContextCard(
                        systemImage: debrief.practice.symbolName,
                        title: debrief.minutesLogged > 0
                            ? "\(Int(debrief.minutesLogged.rounded().clamped(min: 1))) mindful min logged"
                            : "Reset noted",
                        body_: upgradedMessage ?? debrief.message,
                        accent: debrief.practice.accentColor
                    )

                    if let line = debrief.biofeedbackLine {
                        HStack(spacing: ForgeDS.Spacing.xs) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                                .foregroundStyle(ForgePalette.success)
                            Text(line)
                                .font(ForgeFont.sans(11.5, weight: .medium))
                                .foregroundStyle(ForgePalette.success)
                        }
                        .padding(.horizontal, ForgeDS.Spacing.sm)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                                .fill(ForgePalette.success.opacity(0.12))
                        )
                        .accessibilityLabel(line)
                    }

                    if !debrief.healthKitSaved && debrief.minutesLogged > 0 {
                        Text("Couldn't reach Health just now — the session still counted for you.")
                            .font(ForgeFont.sans(11))
                            .foregroundStyle(ForgePalette.textTertiary)
                    }

                    if companionGate.allows(.phoneAriaChat) {
                        Text("Want to go deeper? Open Forge on your iPhone and ARIA will pick this up.")
                            .font(ForgeFont.sans(11))
                            .foregroundStyle(ForgePalette.textTertiary)
                    } else if let reason = companionGate.explanation(for: .phoneAriaChat) {
                        PhoneRequiredCaption(message: reason)
                    }

                    HapticButton(haptic: .click) {
                        session.dismissDebrief()
                        dismiss()
                    } label: {
                        Text("Done").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ForgePalette.steel.opacity(0.8))
                    .accessibilityLabel("Done")
                }
            }
        }
        .navigationBarBackButtonHidden(true)
        .task { await refreshAndUpgrade() }
    }

    private func refreshAndUpgrade() async {
        // The session changed today's mindful minutes → refresh signals so
        // Home + complications reflect it immediately.
        await health.refreshAll()
        aria.refresh(health: health, context: contextEngine, sessionsToday: session.sessionsCompletedToday, recentSkip: session.recentSkipReason)

        // Optionally upgrade the local debrief with backend coaching.
        guard let debrief = session.debrief else { return }
        if let deeper = await aria.deeperDebrief(
            practice: debrief.practice,
            minutes: debrief.minutesLogged,
            heartRateSettleBPM: debrief.heartRateSettleBPM,
            companionAllows: companionGate.allows(.deeperAriaDebrief)
        ) {
            withAnimation(.easeInOut(duration: 0.3)) { upgradedMessage = deeper }
        }
    }
}

private extension Double {
    func clamped(min lower: Double) -> Double { Swift.max(self, lower) }
}
