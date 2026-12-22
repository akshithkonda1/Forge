import SwiftUI
import LocalAuthentication
import ForgeCore

/// Flagship menstrual intelligence UI — self tracking + family support.
struct MenstrualHealthView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case me, partner
        var id: String { rawValue }
        var label: String {
            switch self {
            case .me: return "My cycle"
            case .partner: return "Support"
            }
        }
        var icon: String {
            switch self {
            case .me: return "circle.hexagongrid.fill"
            case .partner: return "heart.circle.fill"
            }
        }
    }

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var cycleStore = MenstrualHealthStore.shared

    var initialPane: Pane? = nil

    @State private var pane: Pane = .me
    @State private var selectedFlow: MenstrualFlowLevel = .medium
    @State private var selectedSymptoms: Set<CycleSymptom> = []
    @State private var bbtText = ""
    @State private var partnerFlow: MenstrualFlowLevel = .medium
    @State private var partnerNameDraft = ""
    @State private var partnerRelDraft = "partner"
    @State private var supportRole: CycleSupportRole = .romantic
    @State private var logExpanded = true
    // Presentation-only disclosure and event state.
    @State private var showAllSymptoms = false
    @State private var showMethod = false
    @State private var heroEventGlow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var orbitRingSize: CGFloat = 168
    @ScaledMetric(relativeTo: .title3) private var partnerRingSize: CGFloat = 72
    @ScaledMetric(relativeTo: .caption) private var dayCellSize: CGFloat = 36
    @State private var historyExpanded = false
    @State private var privacyAccepted = false
    @State private var editingDayKey: String?
    @State private var editFlow: MenstrualFlowLevel = .medium
    @State private var editSymptoms: Set<CycleSymptom> = []
    @State private var editNotes = ""
    @State private var editBBT = ""
    @FocusState private var bbtFocused: Bool
    @State private var editOvulationTest: OvulationTestResult?
    @State private var editMucus: CervicalMucusQuality?
    @State private var editPain = 0
    @State private var showWipeConfirm = false
    @State private var showSharing = false
    /// Sharing lives here as well as inside `CycleSharingView` so the Support
    /// pane can render a digest someone shared with this user without the
    /// sharing sheet ever being opened.
    @ObservedObject private var sharing = PartnerCycleSharing.shared
    @State private var showDayEditor = false
    /// "Delete this day" asks first: it can't be undone and reaches Apple Health.
    @State private var confirmDayDelete = false
    @State private var showAccuracyExplainer = false
    @State private var feedbackOffset = 1
    @State private var modelToast: String?
    /// Identifies the toast currently on screen so a newer toast's timer can't be
    /// cancelled early by an older one still counting down.
    @State private var toastToken = UUID()
    @State private var showPeriodEndFeedback = false
    @State private var periodEndEpisode: PeriodEpisode?
    @State private var bbtUnit: BBTUnit = .celsius
    @State private var saveError: String?
    @State private var showAddPerson = false
    @State private var confirmRemovePerson = false
    /// `handleAppear` used to re-apply `initialPane` on every appear, which
    /// snapped Support back to My cycle after a sheet dismissed.
    @State private var didApplyLaunchPane = false
    @State private var coldStartDate = Date()
    @State private var showRhythmReport = false
    @State private var calendarMonth = Date()
    @State private var supportCardDraft = ""
    @State private var showDiscretionAsk = false
    @State private var discretionLockDraft = false
    @State private var lastDraftDayKey = ""
    @State private var showCustomizePage = false
    @State private var greetingNameDraft = ""
    @State private var selectedSharedOwnerID: String? = nil
    @State private var isRefreshingShared = false

    private var isPartnerOnlySupporter: Bool {
        cycleStore.isPartnerOnlySupporter(for: store.profile.userProfile)
    }

    private var activePartnerSharedState: PartnerSharedAccessState {
        cycleStore.partnerSharedAccessState(selectedOwnerID: selectedSharedOwnerID)
    }

    private var accent: Color {
        if isPartnerOnlySupporter {
            switch activePartnerSharedState {
            case .shared(_, _, _, let digest, _):
                return supporterDigestAccent(digest.phase)
            case .sharingPaused:
                return Color.steel
            case .waitingForShare:
                return Color.indigo
            }
        }
        let phase = pane == .me ? cycleStore.snapshot.phase : cycleStore.partnerSnapshot.phase
        return phaseColor(phase)
    }

    private func supporterDigestAccent(_ phase: PartnerCycleDigest.SupportPhase) -> Color {
        switch phase {
        case .bleeding: return periodColor
        case .rebuilding: return Color.vitality
        case .winding: return Color.indigo
        case .notBleeding, .unknown: return Color.steel
        }
    }

    /// One color per cycle phase. Stages, the hero, the timeline and the
    /// flow dots all route through this so they always agree.
    private func phaseColor(_ phase: MenstrualPhase) -> Color {
        Color(hex: phase.accentHex)
    }

    /// Period identity color (menstruation's own hue, not a status color).
    private var periodColor: Color { phaseColor(.menstruation) }

    /// ARIA orb mood matched to the current cycle phase.
    private var ariaPhaseMood: ARIAMood {
        switch cycleStore.snapshot.phase {
        case .menstruation, .luteal:
            return .calm
        case .follicular, .ovulation:
            return .energized
        case .fertileWindow, .unknown:
            return .focused
        }
    }

    /// Runs a state change with the standard spring, or instantly under
    /// Reduce Motion.
    private func motion(_ animation: Animation = ForgeMotion.snappy, _ changes: () -> Void) {
        if reduceMotion {
            changes()
        } else {
            withAnimation(animation) { changes() }
        }
    }

    private var expandTransition: AnyTransition {
        if reduceMotion { return AnyTransition.opacity }
        return AnyTransition.opacity.combined(with: .scale(scale: 0.97, anchor: .top))
    }

    /// Keeps the alert presentation binding out of the giant `body` expression.
    private var saveErrorPresented: Binding<Bool> {
        Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )
    }

    var body: some View {
        presentedRoot
            .onChange(of: cycleStore.pendingPeriodEndEpisode) { _, episode in
                guard let episode else { return }
                periodEndEpisode = episode
                showPeriodEndFeedback = true
            }
            .onChange(of: cycleStore.lastModelUpdateMessage) { _, msg in
                guard let msg else { return }
                showToast(msg)
                cycleStore.lastModelUpdateMessage = nil
            }
            .onAppear(perform: handleAppear)
            .onChange(of: initialPane) { _, newPane in
                if let newPane {
                    pane = isPartnerOnlySupporter ? .partner : newPane
                }
            }
    }

    /// Navigation chrome + presentation (sheets / dialogs / alert) broken out of `body`
    /// so the type checker doesn't time out on one enormous expression.
    private var presentedRoot: some View {
        navigatedRoot
            .sheet(isPresented: $showAccuracyExplainer) {
                CycleAccuracyExplainerSheet(report: cycleStore.accuracyReport)
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showCustomizePage) {
                customizePageSheet
            }
            .sheet(isPresented: $showPeriodEndFeedback, onDismiss: {
                cycleStore.dismissPeriodEndFeedback()
                periodEndEpisode = nil
            }) {
                if let episode = periodEndEpisode ?? cycleStore.pendingPeriodEndEpisode {
                    PeriodEndFeedbackView(episode: episode) {
                        showPeriodEndFeedback = false
                        periodEndEpisode = nil
                    }
                    .preferredColorScheme(.dark)
                }
            }
            // Day editor and the wipe dialog used to hang off `settingsCard`, so they only
            // worked while that specific card happened to be in the view tree.
            .sheet(isPresented: $showDayEditor) { dayEditorSheet }
            .sheet(isPresented: $showSharing) {
                CycleSharingView(cycleStore: cycleStore)
                    .environmentObject(store)
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showRhythmReport) {
                CycleRhythmReportView(cycleStore: cycleStore)
            }
            .sheet(isPresented: $showAddPerson) {
                AddSupportedPersonSheet(cycleStore: cycleStore) { person in
                    partnerNameDraft = person.settings.partnerName
                    partnerRelDraft = person.settings.relationshipLabel
                    supportRole = person.role
                    showAddPerson = false
                }
                .preferredColorScheme(.dark)
            }
            .onChange(of: cycleStore.selectedPersonId) { _, _ in
                partnerNameDraft = cycleStore.partnerSettings.partnerName
                partnerRelDraft = cycleStore.partnerSettings.relationshipLabel
                supportRole = cycleStore.partnerSettings.resolvedRole
            }
            .confirmationDialog(
                "Remove \(cycleStore.partnerSettings.displayName)?",
                isPresented: $confirmRemovePerson,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let id = cycleStore.selectedPersonId {
                        cycleStore.removeSupportedPerson(id)
                    }
                }
                Button("Keep", role: .cancel) {}
            } message: {
                Text("Local notes for them leave this device. A share they sent you stays until they revoke it.")
            }
            .confirmationDialog(
                "Wipe all self cycle logs?",
                isPresented: $showWipeConfirm,
                titleVisibility: .visible
            ) {
                Button("Wipe logs only", role: .destructive) {
                    cycleStore.wipeSelfCycleData(includingSettings: false)
                    ForgeHaptics.play(.warning)
                    showToast("Cycle logs wiped", haptic: false)
                }
                Button("Wipe logs + disable tracking", role: .destructive) {
                    cycleStore.wipeSelfCycleData(includingSettings: true)
                    ForgeHaptics.play(.warning)
                    showToast("Cycle data wiped · tracking off", haptic: false)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Logs, learned bias, prediction history, and period feedback are erased. Partner / support logs are kept. This cannot be undone.")
            }
            .sheet(isPresented: $showDiscretionAsk) {
                discretionAskSheet
            }
            .alert("Check that entry", isPresented: saveErrorPresented) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
    }

    private var navigatedRoot: some View {
        rootStack
            .navigationTitle("Cycle Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { cycleToolbar }
            .overlay {
                if !cycleStore.cycleUnlockedThisSession,
                   cycleStore.settings.enabled,
                   cycleStore.settings.cycleLockEnabled || cycleStore.settings.discretionMode == .stealth {
                    ZStack {
                        Color.background.opacity(0.96).ignoresSafeArea()
                        VStack(spacing: ForgeLayout.blockGap) {
                            Image(systemName: "lock.shield.fill")
                                .font(ForgeFont.sans(36, weight: .regular, relativeTo: .largeTitle))
                                .foregroundStyle(Color.vitality)
                                .accessibilityHidden(true)
                            Text("Cycle Health is locked")
                                .font(HomeType.sessionTitle)
                                .foregroundColor(.textPrimary)
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                            Text("Face ID or your device passcode. Discretion Mode is on.")
                                .font(HomeType.body)
                                .foregroundColor(.textSecondary)
                                .multilineTextAlignment(.center)
                                .forgeWrapping()
                            ForgePrimaryButton(title: "Unlock", icon: "lock.open.fill", accent: .ember) {
                                unlockCycleIfNeeded()
                            }
                        }
                        .padding(ForgeLayout.cardPadding)
                    }
                    .accessibilityElement(children: .contain)
                }
            }
    }

    private var rootStack: some View {
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                ForgeScreenStack {
                    heroHeader
                    if !isPartnerOnlySupporter {
                        panePicker
                    }
                    paneBody
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .forgeScreenBackground(accent: accent)

            if let modelToast {
                toastBanner(modelToast)
            }
        }
    }

    @ViewBuilder
    private var paneBody: some View {
        if isPartnerOnlySupporter {
            partnerOnlySupporterContent
        } else {
            switch pane {
            case .me:
                mePaneContent
            case .partner:
                partnerContent
            }
        }
    }

    @ViewBuilder
    private var mePaneContent: some View {
        if !cycleStore.settings.enabled {
            enableCard
        } else {
            meEnabledContent
        }
    }

    private var isColdStart: Bool {
        cycleStore.settings.enabled
            && cycleStore.settings.lifeStage == .cycling
            && cycleStore.snapshot.lastPeriodStartDayKey == nil
            && cycleStore.snapshot.cyclesObserved == 0
    }

    @ViewBuilder
    private var meEnabledContent: some View {
        if isColdStart {
            coldStartContent
        } else {
            personalViewModeBar
            switch cycleStore.personalViewMode {
            case .aiPowered:
                aiPoweredViewContent
            case .clinical:
                clinicalViewContent
            }
        }
    }

    private var personalViewModeOptions: [ForgeSegmentOption<CyclePersonalViewMode>] {
        CyclePersonalViewMode.allCases.map {
            ForgeSegmentOption(value: $0, title: $0.label, icon: $0.icon)
        }
    }

    private var personalViewModeBar: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            ForgeSegmentedControl(
                personalViewModeOptions,
                selection: Binding(
                    get: { cycleStore.personalViewMode },
                    set: { mode in
                        motion(ForgeMotion.smooth) {
                            cycleStore.setPersonalViewMode(mode)
                        }
                    }
                ),
                accent: accent
            )
            .accessibilityLabel("Cycle view mode")

            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .center) {
                Text(cycleStore.personalViewMode.subtitle)
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    ForgeHaptics.play(.selection)
                    greetingNameDraft = cycleStore.settings.personalGreetingName ?? ""
                    showCustomizePage = true
                } label: {
                    HStack(spacing: FDS.Spacing.xs) {
                        Image(systemName: "slider.horizontal.3")
                            .font(ForgeFont.sans(FDS.Icon.xs, weight: .semibold, relativeTo: .caption))
                        Text("Customize")
                            .font(HomeType.micro)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, FDS.Spacing.sm)
                    .padding(.vertical, FDS.Spacing.xs)
                    .background(accent.opacity(0.12))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(accent.opacity(0.28), lineWidth: ForgeUX.hairline))
                }
                .buttonStyle(ForgePressStyle())
                .accessibilityLabel("Customize my Cycle page")
            }
        }
    }

    // MARK: - Simplified AI-Powered View

    @ViewBuilder
    private var aiPoweredViewContent: some View {
        ariaSimplifiedHeroCard
        if cycleStore.isSectionVisible(.symptomInsights),
           let forecast = cycleStore.predictiveForecast,
           !forecast.expectedSymptomSignals.isEmpty {
            expectedSignalsCard(forecast.expectedSymptomSignals)
        }
        if cycleStore.isSectionVisible(.dailyCheckIn) {
            quickLogCard
        }
        if cycleStore.isSectionVisible(.trainingGuidance) {
            trainingPrescriptionCard
        }
        if cycleStore.isSectionVisible(.cycleTimeline) {
            cycleStageCard
        }
        if cycleStore.isSectionVisible(.fertilityWindow),
           cycleStore.snapshot.lifeStage == .cycling,
           cycleStore.snapshot.cyclesObserved > 0 {
            fertileScoreSection
            twwSection
        }
        if let condition = cycleStore.settings.condition.activeCase {
            conditionCard(condition)
        }
        Group {
            if cycleStore.isSectionVisible(.partnerSharing) {
                supportCardComposer
                extraCareCard
            }
            customizeEntryCard
            sexualHealthCard
            settingsCard
            disclaimerFooter
        }
    }

    private var ariaSimplifiedHeroCard: some View {
        let snap = cycleStore.snapshot
        let forecast = cycleStore.predictiveForecast
        let heroColor = phaseColor(snap.phase)
        let narrative = forecast?.ariaSimpleExplanation ?? snap.trainingNote
        return VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .center) {
                ARIAIdentityMark(
                    state: cycleStore.isLoadingForecast ? .processing : .idle,
                    mood: ariaPhaseMood,
                    size: 48,
                    amplitude: 0.28,
                    showsPresence: true
                )
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    HStack(spacing: FDS.Spacing.xs) {
                        Text("ARIA · TODAY")
                            .forgeSectionLabel(tint: heroColor)
                        if cycleStore.isLoadingForecast {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(heroColor)
                        }
                    }
                    Text(snap.dayInCycle.map { "\(snap.displayTitle) · Day \($0)" } ?? snap.displayTitle)
                        .font(HomeType.sessionTitle)
                        .monospacedDigit()
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ForgeFlowLayout(spacing: FDS.Spacing.sm, lineSpacing: FDS.Spacing.xs) {
                ForgeVibeChip(label: forecast?.confidenceLabel ?? "\(Int(snap.confidence * 100))% confidence", energy: heroColor)
                ForgeVibeChip(label: cycleStore.personalFocus.label, energy: .ember)
                if snap.isCurrentlyBleeding {
                    ForgeVibeChip(label: "Bleeding today", energy: periodColor)
                }
            }

            Text(narrative)
                .font(ForgeType.ariaVoice)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()

            if let abstention = forecast?.abstentionUserMessage {
                HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                    Image(systemName: "sparkles")
                        .font(ForgeFont.sans(FDS.Icon.sm, weight: .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Color.steel)
                        .accessibilityHidden(true)
                    Text(abstention)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
            }

            if snap.lifeStage == .cycling {
                ForgeStatGrid(columns: 3) {
                    ForgeStatTile(
                        label: "NEXT PERIOD",
                        value: forecast?.nextPeriodWindow.likelyDateDisplay
                            ?? snap.nextPeriod.map { shortDate($0.medianDayKey) }
                            ?? "—",
                        energy: periodColor
                    )
                    ForgeStatTile(
                        label: "RHYTHM",
                        value: forecast.map { String(format: "%.0fd", $0.predictedCycleLength.rounded()) }
                            ?? "\(Int(snap.cycleLengthMedian.rounded()))d",
                        unit: forecast.map { String(format: "±%.0f", max(1, $0.cycleLengthCIDays.rounded())) },
                        energy: Color.steel
                    )
                    ForgeStatTile(
                        label: "READINESS",
                        value: snap.recommendRecoveryBias ? "Gentle" : "Ready",
                        energy: heroColor
                    )
                }
            }

            if snap.stage == .period, !snap.periodEndConfirmed {
                periodFinishedButton
            } else {
                periodStartButton
            }

            VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                Text("ASK ARIA")
                    .forgeSectionLabel(tint: .ember)
                ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                    ariaQuickPromptChip("How should I pace today?", icon: "sparkles")
                    ariaQuickPromptChip("What symptoms might show up?", icon: "heart.text.square")
                    ariaQuickPromptChip("Shape my workout for today", icon: "figure.run")
                }
            }

            Text(forecast?.disclaimer ?? CyclePredictiveForecast.defaultDisclaimer)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
        .forgeContentCard(tint: heroColor)
        .privacySensitive()
        .accessibilityElement(children: .contain)
    }

    private func ariaQuickPromptChip(_ title: String, icon: String) -> some View {
        ForgeChipButton(label: title, icon: icon, energy: .ember) {
            let phase = cycleStore.snapshot.phase.label
            let focus = cycleStore.personalFocus.label
            let dayPart = cycleStore.snapshot.dayInCycle.map { " (day \($0))" } ?? ""
            let prompt: String = {
                if cycleStore.settings.shareWithAria {
                    return "\(title) My focus is \(focus), and I'm in \(phase)\(dayPart)."
                }
                return title
            }()
            store.openChat(with: prompt, voice: false)
        }
    }

    private func expectedSignalsCard(_ signals: [CycleExpectedSymptomSignal]) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("EXPECTED SIGNALS", meta: "Predictive", metaColor: accent)
            VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
                ForEach(signals.prefix(4)) { item in
                    expectedSignalRow(item)
                }
            }
        }
        .forgeContentCard(tint: accent)
        .privacySensitive()
    }

    private func expectedSignalRow(_ item: CycleExpectedSymptomSignal) -> some View {
        let chipTint: Color = {
            switch item.likelihood.lowercased() {
            case "elevated": return Color.ember
            case "moderate": return accent
            default: return Color.steel
            }
        }()
        return HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: item.icon, tint: chipTint)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                ForgeAdaptiveStack(spacing: FDS.Spacing.xs, alignment: .firstTextBaseline) {
                    Text(item.label)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Spacer(minLength: 0)
                    ForgeVibeChip(label: item.likelihood.capitalized, energy: chipTint)
                }
                Text(item.rationale)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.label), \(item.likelihood) likelihood. \(item.rationale)")
    }

    // MARK: - Full Clinical View

    @ViewBuilder
    private var clinicalViewContent: some View {
        meEnabledPrimary
        meEnabledSecondary
    }

    private var clinicalPredictiveCard: some View {
        let forecast = cycleStore.predictiveForecast
        let heroColor = phaseColor(cycleStore.snapshot.phase)
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(
                title: "PREDICTIVE MODELING",
                tint: heroColor
            ) {
                HStack(spacing: FDS.Spacing.sm) {
                    if let forecast {
                        ForgeVibeChip(
                            label: forecast.isRemoteModel ? "Calibrated" : "On-device",
                            energy: forecast.isRemoteModel ? .vitality : .steel
                        )
                    }
                    Button {
                        ForgeHaptics.play(.selection)
                        Task { await cycleStore.refreshPredictiveForecast() }
                    } label: {
                        if cycleStore.isLoadingForecast {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(heroColor)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(ForgeFont.sans(FDS.Icon.sm, weight: .semibold, relativeTo: .subheadline))
                                .foregroundStyle(heroColor)
                        }
                    }
                    .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                    .buttonStyle(ForgePressStyle())
                    .accessibilityLabel("Refresh predictive forecast")
                }
            }

            if let forecast {
                ForgeStatGrid(columns: 3) {
                    ForgeStatTile(
                        label: "CYCLE EST.",
                        value: String(format: "%.1f", forecast.predictedCycleLength),
                        unit: String(format: "±%.1fd", forecast.cycleLengthCIDays),
                        energy: Color.steel
                    )
                    ForgeStatTile(
                        label: "NEXT PERIOD",
                        value: forecast.nextPeriodWindow.likelyDateDisplay ?? "Day \(forecast.nextPeriodWindow.likelyDay)",
                        energy: periodColor
                    )
                    ForgeStatTile(
                        label: "CONFIDENCE",
                        value: "\(forecast.confidencePercent)%",
                        energy: heroColor
                    )
                }

                VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                    stageFact(
                        icon: "calendar",
                        label: "Period window",
                        value: forecast.nextPeriodWindow.displayRange,
                        color: periodColor
                    )
                    if let ovu = forecast.ovulationEstimate {
                        let band = ovu.uncertaintyDays.map { String(format: " (±%.1fd)", $0) } ?? ""
                        let datePart = ovu.dateDisplay.map { " · \($0)" } ?? ""
                        stageFact(
                            icon: "sparkles",
                            label: "Ovulation est.",
                            value: "Day \(ovu.day)\(band)\(datePart)",
                            color: phaseColor(.ovulation)
                        )
                    }
                    if let fertile = forecast.fertileWindow {
                        stageFact(
                            icon: "waveform.path.ecg",
                            label: "Fertile band",
                            value: "\(fertile.displayRange) (±\(String(format: "%.1f", fertile.uncertaintyDays))d)",
                            color: phaseColor(.fertileWindow)
                        )
                    }
                }

                if !forecast.biometricSignalsUsed.isEmpty {
                    VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                        Text("BIOMETRICS INCORPORATED")
                            .forgeSectionLabel()
                        ForgeFlowLayout(spacing: FDS.Spacing.sm, lineSpacing: FDS.Spacing.xs) {
                            ForEach(forecast.biometricSignalsUsed, id: \.self) { signal in
                                ForgeVibeChip(
                                    label: signal.replacingOccurrences(of: "_", with: " ").capitalized,
                                    energy: .vitality
                                )
                            }
                        }
                    }
                }

                if let abstention = forecast.abstentionUserMessage {
                    Text(abstention)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .forgeWell()
                }

                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    HStack(spacing: ForgeLayout.rowGap) {
                        ARIAIdentityMark(state: .idle, mood: .focused, size: 22, amplitude: 0.2)
                        Text("ARIA CLINICAL RATIONALE")
                            .forgeSectionLabel(tint: .ember)
                    }
                    Text(forecast.ariaClinicalExplanation)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()

                if !forecast.expectedSymptomSignals.isEmpty {
                    VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
                        Text("EXPECTED PHYSIOLOGICAL SIGNALS")
                            .forgeSectionLabel()
                        ForEach(forecast.expectedSymptomSignals.prefix(4)) { item in
                            expectedSignalRow(item)
                        }
                    }
                }

                Text(forecast.disclaimer)
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            } else {
                ForgeEmptyNote(
                    title: "Building predictive baseline",
                    message: "Log a cycle start or sync Apple Health to generate calibrated prediction intervals.",
                    systemImage: "waveform.path.ecg",
                    tint: heroColor
                )
            }
        }
        .forgeContentCard(tint: heroColor)
        .privacySensitive()
        .accessibilityElement(children: .contain)
    }

    private var customizeEntryCard: some View {
        Button {
            ForgeHaptics.play(.selection)
            greetingNameDraft = cycleStore.settings.personalGreetingName ?? ""
            showCustomizePage = true
        } label: {
            ForgeListRow(
                icon: "slider.horizontal.3",
                iconColor: accent,
                title: "Personalize my Cycle page",
                subtitle: "\(cycleStore.personalViewMode.label) · \(cycleStore.personalFocus.label) · \(cycleStore.visibleSections.count)/\(CyclePersonalSection.allCases.count) sections",
                showChevron: true
            )
            .forgeContentCard(tint: accent, padding: ForgeLayout.compactCardPadding)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Opens view mode, focus, and visible section settings")
    }

    private var customizePageSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                ForgeScreenStack(top: FDS.Spacing.lg) {
                    VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                        ForgeCardHeader("DEFAULT VIEW", tint: accent)
                        ForEach(CyclePersonalViewMode.allCases) { mode in
                            let selected = cycleStore.personalViewMode == mode
                            Button {
                                ForgeHaptics.play(.selection)
                                cycleStore.setPersonalViewMode(mode)
                            } label: {
                                HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                                    ForgeIconWell(systemImage: mode.icon, tint: selected ? accent : .steel)
                                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                                        Text(mode.fullTitle)
                                            .font(HomeType.status)
                                            .foregroundStyle(Color.textPrimary)
                                            .forgeWrapping()
                                        Text(mode.subtitle)
                                            .font(HomeType.body)
                                            .foregroundStyle(Color.textSecondary)
                                            .forgeWrapping()
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(accent)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .padding(ForgeLayout.tilePadding)
                                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                                        .fill(selected ? accent.opacity(0.14) : Color.wellFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                                        .stroke(selected ? accent.opacity(0.32) : Color.wellBorder, lineWidth: ForgeUX.stroke)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(ForgePressStyle())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .forgeContentCard(tint: accent)

                    VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                        ForgeCardHeader("YOUR FOCUS", tint: .ember)
                        Text("Shapes ARIA’s greeting, highlight order, and plain-language coaching.")
                            .font(HomeType.body)
                            .foregroundStyle(Color.textSecondary)
                            .forgeWrapping()
                        ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                            ForEach(CyclePersonalFocus.allCases) { focus in
                                ForgeChipButton(
                                    label: focus.label,
                                    icon: focus.icon,
                                    energy: .ember,
                                    selected: cycleStore.personalFocus == focus
                                ) {
                                    cycleStore.setPersonalFocus(focus)
                                }
                            }
                        }
                    }
                    .forgeContentCard(tint: .ember)

                    VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                        ForgeCardHeader("GREETING NAME")
                        TextField("Preferred first name or nickname (optional)", text: $greetingNameDraft)
                            .textFieldStyle(.plain)
                            .font(HomeType.body)
                            .foregroundStyle(Color.textPrimary)
                            .frame(minHeight: ForgeUX.minTap)
                            .padding(.horizontal, FDS.Spacing.md)
                            .forgeWell(padding: 0)
                            .onChange(of: greetingNameDraft) { _, newVal in
                                cycleStore.setPersonalGreetingName(newVal)
                            }
                    }
                    .forgeContentCard()

                    VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                        ForgeCardHeader(
                            "VISIBLE SECTIONS",
                            meta: "\(cycleStore.visibleSections.count)/\(CyclePersonalSection.allCases.count)"
                        )
                        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                            ForEach(CyclePersonalSection.allCases) { section in
                                Toggle(isOn: Binding(
                                    get: { cycleStore.isSectionVisible(section) },
                                    set: { visible in cycleStore.setSection(section, visible: visible) }
                                )) {
                                    HStack(spacing: ForgeLayout.rowGap) {
                                        ForgeIconWell(systemImage: section.icon, tint: accent)
                                        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                                            Text(section.label)
                                                .font(HomeType.status)
                                                .foregroundStyle(Color.textPrimary)
                                                .forgeWrapping()
                                            Text(section.subtitle)
                                                .font(HomeType.body)
                                                .foregroundStyle(Color.textTertiary)
                                                .forgeWrapping()
                                        }
                                    }
                                }
                                .tint(accent)
                                .frame(minHeight: ForgeUX.minTap)
                            }
                        }
                        if !cycleStore.settings.hiddenSections.isEmpty {
                            ForgeTextLink(title: "Show all sections", accent: accent) {
                                cycleStore.resetVisibleSections()
                            }
                        }
                    }
                    .forgeContentCard()
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .forgeScreenBackground(accent: accent)
            .navigationTitle("Personalize Cycle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showCustomizePage = false }
                        .foregroundStyle(Color.ember)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var coldStartContent: some View {
        phaseOrbitCard
        coldStartCard
        quickLogCard
        sexualHealthCard
        Group {
            settingsCard
            disclaimerFooter
        }
    }

    @ViewBuilder
    private var meEnabledPrimary: some View {
        // Hero, calibrated predictive telemetry, where you are, today's log, then what is ahead.
        phaseOrbitCard
        if cycleStore.isSectionVisible(.ariaForecast) {
            clinicalPredictiveCard
        }
        if cycleStore.isSectionVisible(.cycleTimeline) {
            cycleStageCard
        }
        if cycleStore.isSectionVisible(.dailyCheckIn) {
            quickLogCard
        }
        if cycleStore.isSectionVisible(.fertilityWindow),
           cycleStore.snapshot.lifeStage == .cycling,
           cycleStore.snapshot.cyclesObserved > 0 {
            predictionGrid
            fertileScoreSection
        }
        Group {
            if cycleStore.isSectionVisible(.cycleTimeline) {
                dayStrip
                monthCalendarCard
            }
            if cycleStore.isSectionVisible(.symptomInsights) {
                symptomPatternCard
            }
        }
        if cycleStore.isSectionVisible(.trainingGuidance) {
            trainingPrescriptionCard
        }
        if let condition = cycleStore.settings.condition.activeCase {
            conditionCard(condition)
        }
    }

    @ViewBuilder
    private var meEnabledSecondary: some View {
        Group {
            if cycleStore.isSectionVisible(.biometrics) {
                if cycleStore.accuracyReport.sampleCount > 0 {
                    accuracyCard
                }
                ariaAnalystCard
                if cycleStore.settings.highAccuracyMode {
                    highAccuracyCueCard
                }
                predictionFeedbackCard
            }
            CycleGoalSelectorCard(
                goal: cycleStore.settings.cycleGoal,
                lifestyleGoal: cycleStore.settings.lifestyleGoal,
                periodTrainingStyle: cycleStore.settings.periodTrainingStyle,
                onUpdate: { cycleStore.updateCycleGoal($0) },
                onLifestyle: { goal in cycleStore.updateSettings { $0.lifestyleGoal = goal } },
                onPeriodStyle: { style in cycleStore.updateSettings { $0.periodTrainingStyle = style } }
            )
            if cycleStore.isSectionVisible(.fertilityWindow) {
                twwSection
            }
        }
        historyCard
        insightsCard
        // Support entry points sit together after the insights.
        if cycleStore.isSectionVisible(.partnerSharing) {
            supportCardComposer
            extraCareCard
        }
        ariaCoachCard
        sexualHealthCard
        // Grouped rather than listed flat: `ViewBuilder` takes at most ten
        // children, and adding sharing as an eleventh sibling is a compile
        // error with a diagnostic that points nowhere near the real cause.
        Group {
            customizeEntryCard
            settingsCard
            disclaimerFooter
        }
    }

    /// Owner-authored holistic Support card — single line, 280 chars, vaulted.
    /// Whole-person intent (`symptoms`/`flow`/`notes` stay vaulted) that travels
    /// in `PartnerCycleDigest` so male can grasp conversations ARIA has *and*
    /// things she didn't tell him directly — without auto-sharing a diary.
    /// Female keeps full snapshot (phase, scores, training) inside Cycle Health;
    /// this card is the only holistic line that leaves it, and workout listing
    /// never shows period phases.
    private var supportCardComposer: some View {
        let trimmedDraft = supportCardDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftUnchanged = trimmedDraft == (cycleStore.settings.supportCardLine ?? "")
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Support card for partner", meta: "\(supportCardDraft.count)/280", metaColor: .textTertiary, tint: .ember)
            Text("What helps you, in your words. Shared on Support coach + Timing. Never auto-filled from cramps/pain/notes.")
                .font(HomeType.body)
                .foregroundColor(.textTertiary)
                .forgeWrapping()
            TextField("e.g. tea + quiet tonight, heat pad helps, space first 2 days…", text: $supportCardDraft, axis: .vertical)
                .accessibilityLabel("Support card for partner")
                .textFieldStyle(.plain)
                .font(HomeType.body)
                .foregroundColor(.textPrimary)
                .lineLimit(3...4)
                .frame(minHeight: ForgeUX.minTap, alignment: .topLeading)
                .forgeWell()
                .onChange(of: supportCardDraft) { _, v in if v.count > 280 { supportCardDraft = String(v.prefix(280)) } }
                .onAppear { supportCardDraft = cycleStore.settings.supportCardLine ?? "" }
                .onChange(of: cycleStore.settings.supportCardLine) { _, v in supportCardDraft = v ?? "" }
            if let preview = (trimmedDraft.isEmpty ? nil : trimmedDraft) ?? cycleStore.settings.supportCardLine {
                Text("Partner will see: \"\(preview)\"")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }
            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                ForgeSecondaryButton(title: "Save card", accent: .indigo) {
                    cycleStore.updateSupportCard(supportCardDraft)
                    ForgeHaptics.play(.success)
                }
                .disabled(draftUnchanged)
                .opacity(draftUnchanged ? 0.5 : 1)
                if cycleStore.settings.supportCardLine != nil {
                    ForgeTextLink(title: "Clear", accent: .indigo) {
                        supportCardDraft = ""
                        cycleStore.updateSupportCard(nil)
                    }
                }
            }
        }
        .forgeContentCard()
        .privacySensitive()
    }

    /// Extra care ping for supporters — stays on My cycle because it is about
    /// *today's* body, not an invite.
    private var extraCareCard: some View {
        let active = cycleStore.settings.extraCareIsActive()
        return Button {
            ForgeHaptics.play(.selection)
            cycleStore.updateSettings { s in
                s.needExtraCareDayKey = active ? nil : CycleDayKey.key()
            }
        } label: {
            actionRowLabel(
                icon: active ? "heart.circle.fill" : "heart.circle",
                tint: .ember,
                title: active ? "Extra care is on" : "Need extra care today",
                subtitle: "Supporters see a thoughtfulness ping — not why. Expires in 48 hours.",
                showChevron: false
            )
            .forgeContentCard(tint: .ember)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityValue(active ? "On" : "Off")
        .accessibilityHint("Toggles the extra care ping for your supporters")
    }

    /// Shared anatomy for tappable action cards: icon well, status title,
    /// body subtitle and an optional chevron.
    private func actionRowLabel(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        showChevron: Bool = true
    ) -> some View {
        HStack(spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: icon, tint: tint)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(title)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(subtitle)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(ForgeType.eyebrow)
                    .foregroundStyle(Color.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: ForgeUX.minTap)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var trainingPrescriptionCard: some View {
        CycleTrainingPrescriptionCard(prescription: cycleStore.trainingPrescription) {
            let rx = cycleStore.trainingPrescription
            store.openChat(with: "My goal is \(cycleStore.settings.lifestyleGoal.label). I'm in \(cycleStore.snapshot.phase.label). \(rx.headline) \(rx.volumeLine) Shape today's session.")
        }
    }

    /// Invite lives on Support. My cycle is the owner's log — not the place
    /// you send someone a share.
    private var shareSupportCard: some View {
        Button {
            showSharing = true
        } label: {
            actionRowLabel(
                icon: "person.2.badge.key.fill",
                tint: .ember,
                title: "Invite someone to support me",
                subtitle: "They see how to help. They never see your log."
            )
            .forgeContentCard(tint: .ember)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Opens sharing")
    }

    @ViewBuilder
    private var fertileScoreSection: some View {
        if let score = cycleStore.snapshot.fertileScore {
            FertileScoreCard(score: score, phase: cycleStore.snapshot.phase) {
                store.openChat(with: "My Fertile Score is \(score)/100 right now. What does that mean for training, readiness, and lifestyle timing today?")
            }
        }
    }

    @ViewBuilder
    private var twwSection: some View {
        if cycleStore.settings.cycleGoal == .ttc,
           let tww = cycleStore.snapshot.twwDaysElapsed {
            TWWSectionCard(daysElapsed: tww) {
                store.openChat(with: "I'm on day \(tww) of my two-week wait. What should I know?")
            }
        }
    }

    private func toastBanner(_ message: String) -> some View {
        ForgeToast(title: message, energy: accent)
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.bottom, FDS.Spacing.lg)
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity))
    }

    @ToolbarContentBuilder
    private var cycleToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: FDS.Spacing.md) {
                if !isPartnerOnlySupporter, pane == .me, cycleStore.settings.enabled {
                    Button {
                        ForgeHaptics.play(.selection)
                        greetingNameDraft = cycleStore.settings.personalGreetingName ?? ""
                        showCustomizePage = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .foregroundStyle(accent)
                    }
                    .accessibilityLabel("Personalize Cycle page")

                    Button {
                        showAccuracyExplainer = true
                    } label: {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(accent)
                    }
                    .accessibilityLabel("Accuracy explainer")

                    Button {
                        Task {
                            await cycleStore.syncFromHealthKit()
                            cycleStore.refresh(from: store)
                            await cycleStore.refreshPredictiveForecast()
                            ForgeHaptics.play(.success)
                        }
                    } label: {
                        if cycleStore.isSyncing {
                            ProgressView().tint(accent)
                        } else {
                            Image(systemName: "heart.text.square.fill")
                                .foregroundStyle(accent)
                        }
                    }
                    .accessibilityLabel("Sync Apple Health")
                    .accessibilityValue(cycleStore.isSyncing ? "Syncing" : "")
                }
            }
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { bbtFocused = false }
        }
    }

    private func handleAppear() {
        if let sex = store.profile.userProfile.biologicalSex {
            cycleStore.enableForBiologicalSexIfNeeded(sex)
        }
        cycleStore.enableForFemaleProfileIfNeeded(gender: store.profile.userProfile.gender)
        if !didApplyLaunchPane {
            if isPartnerOnlySupporter {
                pane = .partner
            } else if let initialPane {
                pane = initialPane
            }
            didApplyLaunchPane = true
        } else if isPartnerOnlySupporter {
            pane = .partner
        }
        partnerNameDraft = cycleStore.partnerSettings.partnerName
        partnerRelDraft = cycleStore.partnerSettings.relationshipLabel
        supportRole = cycleStore.partnerSettings.resolvedRole
        privacyAccepted = cycleStore.settings.privacyAcknowledged
        greetingNameDraft = cycleStore.settings.personalGreetingName ?? ""
        syncTodayDraftIfNeeded()
        if store.navigation.pendingCycleSharingOpen, !isPartnerOnlySupporter {
            showSharing = true
            store.navigation.pendingCycleSharingOpen = false
        }
        cycleStore.seedTestReadyCycleIfNeeded(testReady: AriaService.shouldUseTestReadyDummy)
        cycleStore.refresh(from: store)
        if cycleStore.settings.enabled {
            Task { await cycleStore.syncFromHealthKit() }
            Task { await cycleStore.refreshPredictiveForecast() }
        }
        // Refetched every appearance rather than cached: a revoke on the owner's
        // side shows up as the zone disappearing, and the supporter should stop
        // seeing a digest on their next visit, not whenever a push happens to
        // arrive.
        Task { await cycleStore.syncSharedPeriodFinished() }
        cycleStore.applyPendingWatchBleed()
        unlockCycleIfNeeded()
        if cycleStore.settings.enabled, !cycleStore.settings.discretionChosen {
            discretionLockDraft = cycleStore.settings.cycleLockEnabled
            showDiscretionAsk = true
        }
    }

    private func syncTodayDraftIfNeeded() {
        let today = CycleDayKey.key()
        guard lastDraftDayKey != today else { return }
        lastDraftDayKey = today
        if let log = cycleStore.logs.first(where: { $0.dayKey == today }) {
            selectedFlow = log.flow
            selectedSymptoms = Set(log.symptoms)
            bbtText = log.bbtCelsius.map { String(format: "%.2f", bbtUnit.fromCelsius($0)) } ?? ""
        } else {
            selectedFlow = .medium
            selectedSymptoms = []
            bbtText = ""
        }
    }

    private var discretionAskSheet: some View {
        NavigationStack {
            ScrollView {
                ForgeScreenStack(top: FDS.Spacing.lg) {
                    Text(CycleVoice.discretionAskTitle)
                        .font(HomeType.sessionTitle)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                        .accessibilityAddTraits(.isHeader)

                    discretionOptionCard(
                        icon: "heart.fill",
                        tint: .vitality,
                        title: CycleVoice.discretionKindTitle,
                        detail: CycleVoice.discretionKindDetail,
                        selected: cycleStore.settings.discretionMode == .kind
                    ) {
                        chooseDiscretion(.kind)
                    }

                    discretionOptionCard(
                        icon: "waveform.path.ecg",
                        tint: .steel,
                        title: CycleVoice.discretionClinicalTitle,
                        detail: CycleVoice.discretionClinicalDetail,
                        selected: cycleStore.settings.discretionMode == .clinical
                    ) {
                        chooseDiscretion(.clinical)
                    }

                    Toggle(isOn: $discretionLockDraft) {
                        HStack(spacing: ForgeLayout.rowGap) {
                            ForgeIconWell(systemImage: "faceid", tint: .vitality)
                            Text(CycleVoice.discretionLockTitle)
                                .font(HomeType.status)
                                .foregroundStyle(Color.textPrimary)
                                .forgeWrapping()
                        }
                    }
                    .tint(Color.vitality)
                    .frame(minHeight: ForgeUX.minTap)
                    .forgeContentCard(padding: ForgeLayout.compactCardPadding)
                }
            }
            .forgeScreenBackground(accent: .vitality)
            .navigationTitle("Lock screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showDiscretionAsk = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func discretionOptionCard(
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            ForgeHaptics.play(.selection)
            action()
        } label: {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: icon, tint: tint)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(detail)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            .padding(ForgeLayout.tilePadding)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .fill(selected ? tint.opacity(0.14) : Color.wellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .stroke(selected ? tint.opacity(0.32) : Color.wellBorder, lineWidth: ForgeUX.stroke)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func chooseDiscretion(_ mode: CycleDiscretionMode) {
        cycleStore.updateSettings {
            $0.discretionMode = mode
            $0.cycleLockEnabled = discretionLockDraft || mode == .stealth
            $0.discretionChosen = true
        }
        showDiscretionAsk = false
    }

    /// The end-to-end arc of the current cycle: bleed → post-period → fertile → pre-menstrual.
    /// Its one episode control (start or finish) is the pane's primary action,
    /// and it is not repeated anywhere further down the page.
    private var cycleStageCard: some View {
        let snap = cycleStore.snapshot
        let stage = snap.stage
        let tint = stageColor(stage)
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
                ForgeCardHeader("WHERE YOU ARE")
                ForgeVibeChip(label: stage.label, energy: tint)
            }

            cycleTimeline(snap: snap, stage: stage)

            if !snap.stageNarrative.isEmpty {
                Text(snap.stageNarrative)
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }

            // Facts, not vibes: real dates for the two things people actually plan around.
            stageFactsSection(snap: snap)

            // One episode control — start or finish — not a third copy further down the page.
            if stage == .period, !snap.periodEndConfirmed {
                periodFinishedButton
            } else {
                periodStartButton
            }
        }
        .forgeContentCard(tint: tint)
        .privacySensitive()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func stageFactsSection(snap: MenstrualCycleSnapshot) -> some View {
        VStack(spacing: FDS.Spacing.sm) {
            if let end = snap.currentPeriodEndDayKey, let count = snap.currentPeriodDayCount {
                let daysLabel = ForgePlural.count(count, "day")
                stageFact(
                    icon: snap.periodEndConfirmed ? "checkmark.circle.fill" : "drop.circle",
                    label: snap.periodEndConfirmed ? "Period finished" : "Last bleed logged",
                    value: "\(shortDate(end)) · \(daysLabel)",
                    color: periodColor
                )
            }
            if let startDay = snap.fertileStartDayInCycle,
               let endDay = snap.fertileEndDayInCycle,
               let lastStart = snap.lastPeriodStartDayKey,
               let fs = CycleDayKey.addDays(lastStart, startDay - 1),
               let fe = CycleDayKey.addDays(lastStart, endDay - 1) {
                stageFact(
                    icon: "waveform.path.ecg",
                    label: "Fertile window",
                    value: "\(shortDate(fs)) – \(shortDate(fe))",
                    color: phaseColor(.fertileWindow)
                )
            }
            if let next = snap.nextPeriod {
                stageFact(
                    icon: "calendar",
                    label: "Next period",
                    value: nextPeriodValue(next: next, daysUntil: snap.daysUntilNextPeriod),
                    color: periodColor
                )
            }
        }
    }

    private func nextPeriodValue(next: CyclePredictionRange, daysUntil: Int?) -> String {
        let date = shortDate(next.medianDayKey)
        guard let d = daysUntil else { return date }
        if d < 0 {
            return "\(date) · \(-d)d overdue"
        }
        if d == 0 {
            return "\(date) · due today"
        }
        if d == 1 {
            return "\(date) · tomorrow"
        }
        return "\(date) · in \(d)d"
    }

    /// Brief glow on the hero ring for a confirmed period start or finish.
    private func pulseHeroRing() {
        guard !reduceMotion else { return }
        heroEventGlow = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            heroEventGlow = false
        }
    }

    private var periodFinishedButton: some View {
        ForgePrimaryButton(title: "My period finished", icon: "checkmark.circle.fill", accent: .ember) {
            let msg = cycleStore.confirmPeriodEndedToday()
            cycleStore.refresh(from: store)
            cycleStore.refreshAnalyst(lastAction: "period_ended_today")
            showToast(msg, haptic: false)
            pulseHeroRing()
            if let episode = cycleStore.pendingPeriodEndEpisode {
                periodEndEpisode = episode
                showPeriodEndFeedback = true
            }
        }
    }

    private var periodStartButton: some View {
        ForgePrimaryButton(title: "My period started", icon: "flag.fill", accent: .ember) {
            let msg = cycleStore.confirmPeriodStartedToday(
                flow: selectedFlow == .none ? .medium : selectedFlow
            )
            cycleStore.refresh(from: store)
            cycleStore.refreshAnalyst(lastAction: "period_started_today")
            showToast(msg, haptic: false)
            pulseHeroRing()
        }
    }

    private var coldStartCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("ANCHOR THIS CYCLE")
            Text("When did your last period start?")
                .font(HomeType.sessionTitle)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
            Text("One start date unlocks phase, next period, and training bias. Everything else can wait.")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()

            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                coldStartChip("Today", daysAgo: 0)
                coldStartChip("3 days ago", daysAgo: 3)
                coldStartChip("1 week ago", daysAgo: 7)
            }

            DatePicker(
                "Last start",
                selection: $coldStartDate,
                in: Calendar.current.date(byAdding: .day, value: -45, to: Date())!...Date(),
                displayedComponents: .date
            )
            .datePickerStyle(.compact)
            .tint(periodColor)
            .foregroundColor(.textPrimary)

            ForgePrimaryButton(title: "Log this start", accent: .ember) {
                logColdStart(on: CycleDayKey.key(for: coldStartDate))
            }
        }
        .forgeContentCard(tint: periodColor)
    }

    private func coldStartChip(_ title: String, daysAgo: Int) -> some View {
        ForgeChipButton(label: title, energy: periodColor) {
            if let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) {
                coldStartDate = date
                logColdStart(on: CycleDayKey.key(for: date))
            }
        }
    }

    private func logColdStart(on dayKey: String) {
        cycleStore.logPeriodStart(on: dayKey, flow: selectedFlow == .none ? .medium : selectedFlow)
        cycleStore.refresh(from: store)
        cycleStore.refreshAnalyst(lastAction: "period_started")
        showToast("Start logged · \(shortDate(dayKey))", haptic: false)
        pulseHeroRing()
    }

    /// Each stage takes its phase's own color so stages and phases agree.
    private func stageColor(_ stage: CycleStage) -> Color {
        switch stage {
        case .period:        return phaseColor(.menstruation)
        case .postPeriod:    return phaseColor(.follicular)
        case .fertile:       return phaseColor(.fertileWindow)
        case .ovulation:     return phaseColor(.ovulation)
        case .premenstrual:  return phaseColor(.luteal)
        case .unknown:       return phaseColor(.unknown)
        }
    }

    /// Proportional cycle map: day 1 to the typical cycle length, with the
    /// period, the fertile window, the ovulation estimate and today marked in
    /// phase colors. Presentation only, built from the current snapshot.
    private func cycleTimeline(snap: MenstrualCycleSnapshot, stage: CycleStage) -> some View {
        let length: Double = max(21, min(45, snap.cycleLengthMedian))
        let periodDays: Double = min(length, max(1, snap.periodLengthMedian.rounded()))
        let fertileRange: ClosedRange<Double>? = {
            guard let fs = snap.fertileStartDayInCycle,
                  let fe = snap.fertileEndDayInCycle,
                  fe >= fs else { return nil }
            return Double(fs - 1)...Double(fe)
        }()
        let ovulationPos: Double? = snap.ovulationDayInCycle.map { Double($0) - 0.5 }
        let todayPos: Double? = snap.dayInCycle.map { Double($0) - 0.5 }

        var parts: [String] = ["Cycle map, \(stage.label)"]
        if let d = snap.dayInCycle { parts.append("day \(d) of about \(Int(length))") }
        parts.append("period about \(Int(periodDays)) days")
        if let range = fertileRange {
            parts.append("fertile window days \(Int(range.lowerBound) + 1) to \(Int(range.upperBound))")
        }
        if let o = snap.ovulationDayInCycle { parts.append("ovulation estimated day \(o)") }
        let summary = parts.joined(separator: ", ")

        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            GeometryReader { geo in
                timelineTrack(
                    width: geo.size.width,
                    length: length,
                    periodDays: periodDays,
                    fertileRange: fertileRange,
                    ovulationPos: ovulationPos,
                    todayPos: todayPos
                )
            }
            .frame(height: 20)
            HStack {
                Text("Day 1")
                Spacer(minLength: FDS.Spacing.sm)
                Text("Day \(Int(length))")
            }
            .font(HomeType.micro)
            .monospacedDigit()
            .foregroundStyle(Color.textTertiary)

            ForgeFlowLayout(spacing: FDS.Spacing.md, lineSpacing: FDS.Spacing.xs) {
                timelineLegendDot(color: periodColor, label: "Period")
                if fertileRange != nil {
                    timelineLegendDot(color: phaseColor(.fertileWindow), label: "Fertile")
                }
                if ovulationPos != nil {
                    timelineLegendDot(color: phaseColor(.ovulation), label: "Ovulation")
                }
                if todayPos != nil {
                    timelineLegendDot(color: Color.textPrimary, label: "Today")
                }
            }
            .padding(.top, FDS.Spacing.xxs)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityValue(snap.dayInCycle.map { "Day \($0)" } ?? "Day not known yet")
    }

    private func timelineLegendDot(color: Color, label: String) -> some View {
        HStack(spacing: FDS.Spacing.xs) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
        }
    }

    private func timelineTrack(
        width: CGFloat,
        length: Double,
        periodDays: Double,
        fertileRange: ClosedRange<Double>?,
        ovulationPos: Double?,
        todayPos: Double?
    ) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.trackFill)
                .frame(height: 8)
            timelineBand(from: 0, to: periodDays, length: length, width: width, color: periodColor)
            if let fertileRange {
                timelineBand(
                    from: fertileRange.lowerBound,
                    to: fertileRange.upperBound,
                    length: length,
                    width: width,
                    color: phaseColor(.fertileWindow)
                )
            }
            if let ovulationPos {
                let rawX = CGFloat(ovulationPos / length) * width
                let clampedX = min(max(rawX, 6), max(6, width - 6))
                Circle()
                    .fill(phaseColor(.ovulation))
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.background, lineWidth: 2))
                    .offset(x: clampedX - 6)
            }
            if let todayPos {
                let rawX = CGFloat(min(max(todayPos / length, 0), 1)) * width
                let clampedX = min(max(rawX, 1.5), max(1.5, width - 1.5))
                Capsule()
                    .fill(Color.textPrimary)
                    .frame(width: 3, height: 20)
                    .offset(x: clampedX - 1.5)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func timelineBand(from start: Double, to end: Double, length: Double, width: CGFloat, color: Color) -> some View {
        let x = max(0, CGFloat(start / length) * width)
        let w = min(max(4, CGFloat((end - start) / length) * width), max(4, width - x))
        return Capsule()
            .fill(color.opacity(0.85))
            .frame(width: w, height: 8)
            .offset(x: x)
    }

    private func stageFact(icon: String, label: String, value: String, color: Color) -> some View {
        ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .firstTextBaseline) {
            HStack(spacing: ForgeLayout.rowGap) {
                Image(systemName: icon)
                    .font(ForgeFont.sans(13, weight: .semibold, relativeTo: .footnote))
                    .foregroundStyle(color)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(label)
                    .font(HomeType.label)
                    .foregroundStyle(Color.textTertiary)
                    .lineLimit(2)
            }
            Spacer(minLength: FDS.Spacing.xs)
            Text(value)
                .font(HomeType.status)
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)
                .multilineTextAlignment(.trailing)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }

    /// Condition context, shown right under the hero so the user can see *why*
    /// their windows behave differently — and take it straight to ARIA.
    private func conditionCard(_ condition: CycleCondition) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: condition.label, tint: Color.steel)
            Text(condition.trackingImplication)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
            ForgeTextLink(title: "Ask ARIA about \(condition.label)", accent: .ember) {
                store.openChat(
                    with: "I track my cycle with \(condition.label). I'm on \(cycleStore.snapshot.phase.label)"
                        + (cycleStore.snapshot.dayInCycle.map { ", day \($0)" } ?? "")
                        + ". What should I expect this week, and what's worth raising with a clinician?",
                    voice: false
                )
            }
        }
        .forgeContentCard(tint: Color.steel)
        .accessibilityElement(children: .contain)
    }

    // MARK: Header

    private var heroEyebrow: String {
        if isPartnerOnlySupporter {
            return "PARTNER CYCLE SUPPORT"
        }
        if pane == .me {
            return cycleStore.settings.enabled
                ? "CYCLE INTELLIGENCE · \(cycleStore.personalViewMode.label.uppercased())"
                : "CYCLE INTELLIGENCE"
        }
        return "FAMILY SUPPORT"
    }

    private var heroTitle: String {
        if isPartnerOnlySupporter {
            switch activePartnerSharedState {
            case .shared(_, let ownerName, _, _, _):
                return "Supporting \(ownerName)"
            case .sharingPaused(let ownerName):
                return "Supporting \(ownerName)"
            case .waitingForShare:
                return "Partner Cycle Support"
            }
        }
        if pane == .me {
            return cycleStore.settings.enabled
                ? cycleStore.personalGreeting(for: store.profile.userProfile)
                : "Know your rhythm"
        }
        return "Show up for them"
    }

    private var heroSubtitle: String {
        if isPartnerOnlySupporter {
            switch activePartnerSharedState {
            case .shared(_, let ownerName, _, _, _):
                return "Shared with you by \(ownerName). Supportive cues only — her raw logs and notes always stay private."
            case .sharingPaused(let ownerName):
                return "\(ownerName) paused sharing for now. She decides when updates resume."
            case .waitingForShare:
                return "Only visible when she explicitly shares her cycle with you. Zero unshared data is ever shown here."
            }
        }
        if pane == .me {
            if cycleStore.settings.enabled {
                return cycleStore.personalViewMode == .aiPowered
                    ? "ARIA translates your predicted phase, energy, and next steps into plain human language."
                    : "Periods, fertile windows, prediction intervals, and biometrics — personal math from your signals."
            }
            return "Periods, fertile windows, and readiness — personal math from your signals. Lifestyle guidance only."
        }
        return "Partners, spouses, daughters — log what they share so ARIA can coach you with care."
    }

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(heroEyebrow)
                .forgeSectionLabel(tint: accent)
                .padding(.top, ForgeLayout.screenTop)
            ForgePageHeader(
                title: heroTitle,
                subtitle: heroSubtitle,
                accent: accent
            )
        }
    }

    private var paneOptions: [ForgeSegmentOption<Pane>] {
        Pane.allCases.map { ForgeSegmentOption(value: $0, title: $0.label, icon: $0.icon) }
    }

    private var panePicker: some View {
        ForgeSegmentedControl(paneOptions, selection: $pane, accent: accent)
    }

    // MARK: Enable self

    private var isCyclePhysiologyProfile: Bool {
        store.profile.userProfile.biologicalSex?.cycleAutoEnabled == true
            || store.profile.userProfile.gender == .female
    }

    private var enableCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeIconWell(
                systemImage: isCyclePhysiologyProfile ? "drop.fill" : "person.crop.circle.badge.checkmark",
                tint: isCyclePhysiologyProfile ? periodColor : Color.vitality,
                diameter: 56
            )
            Text(isCyclePhysiologyProfile ? "Track with precision" : "This is my cycle")
                .font(HomeType.sessionTitle)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text(isCyclePhysiologyProfile
                 ? "Log flow, symptoms, and optional BBT. ARIA personalizes cycle length, ovulation estimates, and training bias — never medical diagnosis."
                 : "Cycle tracking is built for the person whose cycle it is — typically female physiology. You can turn it on anytime if that's you. If you are here to help someone else, stay on Support.")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForgeBulletRow(text: "Period episodes & predictions", tint: periodColor)
                ForgeBulletRow(text: "Multi-signal confidence + feedback MAE", tint: periodColor)
                ForgeBulletRow(text: "Phase-aware ARIA coaching", tint: periodColor)
                ForgeBulletRow(text: CyclePrivacy.shortPromise, tint: periodColor)
                ForgeBulletRow(text: CyclePrivacy.ariaShareLine, tint: periodColor)
                if !isCyclePhysiologyProfile {
                    ForgeBulletRow(text: "Males can opt in at any time — Support stays available", tint: periodColor)
                }
            }

            Toggle(isOn: $privacyAccepted) {
                Text("I understand cycle data is for my coaching only — never sold")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }
            .tint(Color.vitality)

            ForgePrimaryButton(
                title: isCyclePhysiologyProfile ? "Enable my cycle" : "Turn on my cycle",
                accent: .ember
            ) {
                guard privacyAccepted else { return }
                cycleStore.updateSettings {
                    $0.enabled = true
                    $0.shareWithAria = false
                    $0.privacyAcknowledged = true
                }
                if !isCyclePhysiologyProfile {
                    store.profile.userProfile.educationalCycleMode = true
                }
                showToast("Cycle tracking on", haptic: false)
                Task { await cycleStore.syncFromHealthKit() }
            }
            .disabled(!privacyAccepted)
            .opacity(privacyAccepted ? 1 : 0.5)
        }
        .forgeContentCard(tint: periodColor)
    }

    // MARK: Accuracy

    private var accuracyCard: some View {
        let report = cycleStore.accuracyReport
        let eval = cycleStore.lastEvaluation
        let gradeColor = Color(hex: eval.qualityGrade.accentHex)
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
                ForgeCardHeader("PREDICTION ACCURACY")
                ForgeVibeChip(label: eval.qualityGrade.label, energy: gradeColor)
            }
            accuracyStats(report: report)
            Text(report.gradeDetail)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()

            Rectangle()
                .fill(Color.forgeSeparator)
                .frame(height: 0.5)
                .accessibilityHidden(true)

            ForgeTextLink(title: "How we score this", accent: accent, expanded: showMethod) {
                motion(ForgeMotion.smooth) { showMethod.toggle() }
            }
            if showMethod {
                accuracyMethodDetail(report: report, eval: eval)
                    .transition(expandTransition)
            }
        }
        .forgeContentCard(tint: accent)
        .privacySensitive()
    }

    private func accuracyStats(report: CycleAccuracyReport) -> some View {
        ForgeStatGrid(columns: 3) {
            ForgeStatTile(
                label: "MAE",
                value: report.maeDays.map { String(format: "%.1fd", $0) } ?? "—",
                energy: Color.vitality
            )
            ForgeStatTile(
                label: "±1 DAY",
                value: report.withinOneDayRate.map { "\(Int($0 * 100))%" } ?? "—",
                energy: Color.aurora
            )
            ForgeStatTile(
                label: "±2 DAY",
                value: report.withinTwoDayRate.map { "\(Int($0 * 100))%" } ?? "—",
                energy: Color.steel
            )
            ForgeStatTile(
                label: "SAMPLES",
                value: "\(report.sampleCount)",
                energy: Color.ember
            )
            ForgeStatTile(
                label: "PERIOD CONF",
                value: "\(Int(cycleStore.snapshot.periodTimingConfidence * 100))%",
                energy: Color.steel
            )
            ForgeStatTile(
                label: "OVU CONF",
                value: "\(Int(cycleStore.snapshot.ovulationConfidence * 100))%",
                energy: Color.aurora
            )
        }
    }

    /// The part of the accuracy card behind "How we score this".
    private func accuracyMethodDetail(report: CycleAccuracyReport, eval: CycleDataEvaluation) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Text(eval.userFacingSummary)
                .font(HomeType.body)
                .foregroundColor(.textTertiary)
                .forgeWrapping()
            if abs(report.calibrationOffsetDays) >= 0.2 {
                Text("Bias auto-correct: \(report.calibrationOffsetDays >= 0 ? "+" : "")\(String(format: "%.1f", report.calibrationOffsetDays)) days · \(cycleStore.snapshot.predictionMethodSummary)")
                    .font(HomeType.body)
                    .monospacedDigit()
                    .foregroundColor(.textTertiary)
                    .forgeWrapping()
            }

            forecastTrail

            Text("Personal timing error — multi-signal + confirms. Not a fake global % badge. Not itself birth control.")
                .font(HomeType.body)
                .foregroundColor(.textTertiary)
                .forgeWrapping()

            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                ForgeTextLink(title: "Science & methods", accent: accent) {
                    showAccuracyExplainer = true
                }
                if cycleStore.settings.shareWithAria,
                   let prompt = cycleStore.ariaChatPromptForCycle() {
                    ForgeTextLink(title: "Ask ARIA", accent: .ember) {
                        store.openChat(with: prompt, voice: false)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var forecastTrail: some View {
        let closed = cycleStore.forecastArchive.filter { !$0.isOpen }
        if !closed.isEmpty {
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("FORECAST TRAIL")
                    .forgeSectionLabel()
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: ForgeLayout.labelValueGap) {
                    ForEach(closed.suffix(4).reversed()) { rec in
                        forecastTrailRow(rec)
                    }
                }
            }
        }
    }

    private func forecastTrailRow(_ rec: CycleForecastRecord) -> some View {
        let predicted = shortDate(rec.predictedMedianDayKey)
        let actual = rec.scoredActualStartDayKey.map { shortDate($0) } ?? "—"
        let errorText: String = rec.scoredErrorDays.map { $0 >= 0 ? "+\($0)d" : "\($0)d" } ?? "—"
        let errorTint: Color = rec.scoredErrorDays.map { abs($0) <= 1 ? Color.vitality : ForgeProgressChrome.miss } ?? Color.textMuted
        return ForgeMetricRow(
            label: "\(predicted) → \(actual)",
            value: errorText,
            tint: errorTint
        )
    }

    @ViewBuilder
    private var analystHeader: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            ARIAIdentityMark(state: .idle, mood: .focused, size: 22, amplitude: 0.22)
            if dynamicTypeSize.isAccessibilitySize {
                Text("ARIA · UNDERSTAND · EVALUATE · TEACH")
                    .forgeSectionLabel()
                    .forgeWrapping()
                    .accessibilityAddTraits(.isHeader)
            } else {
                ForgeCardHeader("ARIA · UNDERSTAND · EVALUATE · TEACH")
            }
        }
    }

    private var ariaAnalystCard: some View {
        let brief = cycleStore.lastAriaBrief
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            analystHeader
            if let g = brief?.evaluationGrade {
                ForgeVibeChip(label: g.label, energy: Color(hex: g.accentHex))
            }
            if let brief {
                analystBlock("Understood", brief.understood)
                analystBlock("Evaluation", brief.evaluationPoints.joined(separator: " "))
                analystBlock("Teaching", brief.teaching)
                if let sexual = brief.sexualHealthLifestyleNote {
                    analystBlock("Sexual health (lifestyle)", sexual)
                }
                Text(brief.disclaimer)
                    .font(HomeType.body)
                    .foregroundColor(.textTertiary)
                    .forgeWrapping()
                Text(brief.privacyLine)
                    .font(HomeType.body)
                    .foregroundColor(.textTertiary)
                    .forgeWrapping()
            } else {
                Text("Log or confirm a start — ARIA will understand your data, evaluate quality, then teach next steps.")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }

            if let msg = cycleStore.lastTeachingMessage {
                Text(msg)
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .forgeWell()
            }
        }
        .forgeContentCard(tint: .ember)
        .privacySensitive()
    }

    private func analystBlock(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text(title)
                .forgeSectionLabel()
            Text(body)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var highAccuracyCueCard: some View {
        let snap = cycleStore.snapshot
        let nearFertile = snap.phase == .fertileWindow || snap.phase == .ovulation
            || (snap.dayInCycle.map { d in
                guard let fs = snap.fertileStartDayInCycle, let fe = snap.fertileEndDayInCycle else { return false }
                return d >= max(1, fs - 2) && d <= fe + 1
            } ?? false)

        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("HIGH-ACCURACY MODE", tint: .aurora)
            if nearFertile {
                Text("Fertile window nearby — log BBT, OPK if you have it, and confirm period start the same day it begins.")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            } else {
                Text("On: we nudge BBT/OPK around fertile days and same-day period confirms for sharper personal MAE. Lifestyle only — not birth control.")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .aurora)
    }

    private var predictionFeedbackCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("FORECAST OFFSET")
            Text("If the window was early or late, tell the model once. Start and finish live in Where you are.")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()

            if cycleStore.coachingPreferences.sampleCount > 0,
               let summary = cycleStore.coachingPreferences.lastLearnedSummary {
                Text(summary)
                    .font(HomeType.body)
                    .foregroundStyle(Color.aurora)
                    .forgeWrapping()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .forgeWell()
            }

            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                Text("Offset days")
                    .font(HomeType.label)
                    .foregroundColor(.textSecondary)
                Spacer(minLength: 0)
                Stepper(value: $feedbackOffset, in: 1...7) {
                    Text("\(feedbackOffset)")
                        .font(HomeType.metric)
                        .monospacedDigit()
                        .foregroundColor(.textPrimary)
                        .frame(minWidth: 24)
                }
            }

            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap, threshold: .xxxLarge) {
                ForgeSecondaryButton(title: "Early by \(feedbackOffset)", icon: "arrow.left", accent: accent) {
                    let msg = cycleStore.confirmPeriodOffsetFromPrediction(
                        daysFromPredicted: -feedbackOffset,
                        flow: selectedFlow == .none ? .medium : selectedFlow
                    )
                    cycleStore.refresh(from: store)
                    showToast(msg, haptic: false)
                }
                ForgeSecondaryButton(title: "Late by \(feedbackOffset)", icon: "arrow.right", accent: accent) {
                    let msg = cycleStore.confirmPeriodOffsetFromPrediction(
                        daysFromPredicted: feedbackOffset,
                        flow: selectedFlow == .none ? .medium : selectedFlow
                    )
                    cycleStore.refresh(from: store)
                    showToast(msg, haptic: false)
                }
            }

            ForgeSecondaryButton(title: "Still no period", icon: "clock.badge.questionmark", accent: ForgeProgressChrome.miss) {
                let msg = cycleStore.reportStillNoPeriod()
                showToast(msg, haptic: false)
            }
        }
        .forgeContentCard(tint: accent)
    }

    private func unlockCycleIfNeeded() {
        let locked = cycleStore.settings.cycleLockEnabled
            || cycleStore.settings.discretionMode == .stealth
        guard locked, cycleStore.settings.enabled, !cycleStore.cycleUnlockedThisSession else {
            cycleStore.cycleUnlockedThisSession = true
            return
        }
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            cycleStore.cycleUnlockedThisSession = true
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Cycle Health") { success, _ in
            DispatchQueue.main.async {
                cycleStore.cycleUnlockedThisSession = success
            }
        }
    }

    private func showToast(_ msg: String, haptic: Bool = true) {
        let token = UUID()
        toastToken = token
        motion { modelToast = msg }
        if haptic { ForgeHaptics.play(.success) }
        UIAccessibility.post(notification: .announcement, argument: msg)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            // Only the toast that scheduled this timer may dismiss it — otherwise a
            // second action inside the window cleared the *new* message early.
            guard toastToken == token else { return }
            motion { modelToast = nil }
        }
    }

    // MARK: Phase orbit (hero)

    /// The pane's one hero: phase ring with the cycle day, the phase eyebrow,
    /// a three-stat strip and today's training note.
    private var phaseOrbitCard: some View {
        let snap = cycleStore.snapshot
        let heroColor = phaseColor(snap.phase)
        let ringSize = ForgeLayout.scaledCap(orbitRingSize, base: 168)
        let percent = Int((cycleProgress(snap) * 100).rounded())
        return VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            ForgeCardHeader(title: snap.displayTitle, tint: heroColor) {
                if cycleStore.isSyncing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(heroColor)
                }
            }

            ForgeProgressRing(progress: percent, energy: heroColor, size: ringSize, eventGlow: heroEventGlow) {
                orbitCenter(snap: snap, color: heroColor)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(orbitAccessibilityLabel(snap))
            .accessibilityValue(
                snap.lifeStage == .cycling
                    ? "\(percent) percent through the cycle"
                    : snap.lifeStage.trackingNote
            )

            if snap.isCurrentlyBleeding {
                ForgeVibeChip(label: "Bleeding logged today", energy: periodColor)
                    .frame(maxWidth: .infinity)
            }

            if snap.lifeStage == .cycling {
                ForgeStatGrid(columns: 3) {
                    ForgeStatTile(
                        label: "CONFIDENCE",
                        value: "\(Int(snap.confidence * 100))%",
                        energy: heroColor
                    )
                    ForgeStatTile(
                        label: "CYCLE",
                        value: "\(Int(snap.cycleLengthMedian.rounded()))d",
                        energy: Color.steel
                    )
                    ForgeStatTile(
                        label: "PERIOD",
                        value: "~\(Int(snap.periodLengthMedian.rounded()))d",
                        energy: periodColor
                    )
                }
            } else {
                Text(snap.lifeStage.trackingNote)
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }

            Text(snap.trainingNote)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .forgeWrapping()
        }
        .forgeContentCard()
        .privacySensitive()
        .accessibilityElement(children: .contain)
    }

    private func orbitCenter(snap: MenstrualCycleSnapshot, color: Color) -> some View {
        VStack(spacing: ForgeLayout.labelValueGap) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: snap.phase.icon)
                    .font(ForgeFont.sans(16, weight: .semibold, relativeTo: .callout))
                    .foregroundStyle(color)
            }
            if let day = snap.dayInCycle {
                if !dynamicTypeSize.isAccessibilitySize {
                    Text("DAY")
                        .font(HomeType.micro)
                        .tracking(1.4)
                        .foregroundStyle(Color.textTertiary)
                        .forgeGlanceText()
                }
                Text("\(day)")
                    .font(HomeType.heroScore)
                    .monospacedDigit()
                    .foregroundStyle(Color.textPrimary)
                    .forgeGlanceText()
                    .contentTransition(.numericText())
            } else {
                Text("—")
                    .font(HomeType.heroScore)
                    .foregroundStyle(Color.textTertiary)
                    .forgeGlanceText()
            }
        }
        .accessibilityHidden(true)
    }

    private func orbitAccessibilityLabel(_ snap: MenstrualCycleSnapshot) -> String {
        let day = snap.dayInCycle.map { "Day \($0)" } ?? "Day not known yet"
        return "\(day), \(snap.displayTitle), confidence \(Int(snap.confidence * 100)) percent"
    }

    private func cycleProgress(_ snap: MenstrualCycleSnapshot) -> CGFloat {
        guard let day = snap.dayInCycle else { return 0.08 }
        let len = max(21, min(45, snap.cycleLengthMedian))
        return min(0.98, CGFloat(day) / CGFloat(len))
    }

    // MARK: Day strip

    private var dayStrip: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("LAST 14 DAYS", meta: cycleStore.snapshot.dataQuality.capitalized)
            // Edge-bleed rail that opens on today (the newest day is last).
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FDS.Spacing.xs) {
                    ForEach(recentDayKeys(), id: \.self) { key in
                        dayCell(key)
                    }
                }
                .padding(.horizontal, ForgeLayout.cardPadding)
                .padding(.vertical, FDS.Spacing.sm)
            }
            .defaultScrollAnchor(.trailing)
            .padding(.horizontal, -ForgeLayout.cardPadding)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Last 14 days of cycle logs")
        }
        .forgeContentCard(tint: accent)
        .privacySensitive()
    }

    private var monthCalendarCard: some View {
        let calendar = CycleDayKey.calendar
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: calendarMonth)) ?? calendarMonth
        let title = monthStart.formatted(.dateTime.month(.wide).year())
        let cells = monthCells(for: monthStart, calendar: calendar)
        let symbols = calendar.shortWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        let weekdayLabels = Array(symbols[shift...] + symbols[..<shift])
        let rows = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeCardHeader("MONTH", meta: title)
                Spacer(minLength: ForgeLayout.pairGap)
                Button { shiftCalendarMonth(-1) } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(Color.textSecondary)
                        .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                }
                .buttonStyle(ForgePressStyle())
                .accessibilityLabel("Previous month")
                Button { shiftCalendarMonth(1) } label: {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.textSecondary)
                        .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                }
                .buttonStyle(ForgePressStyle())
                .accessibilityLabel("Next month")
            }
            HStack {
                ForEach(weekdayLabels, id: \.self) { label in
                    Text(label)
                        .font(HomeType.micro)
                        .foregroundColor(.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: FDS.Spacing.xs) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: FDS.Spacing.xs) {
                        ForEach(0..<7, id: \.self) { index in
                            if index < row.count, let key = row[index] {
                                monthDay(key)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Month calendar")
            if !cycleStore.snapshot.physiologyLine.isEmpty {
                Text(cycleStore.snapshot.physiologyLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: accent)
        .privacySensitive()
    }

    private var symptomPatternCard: some View {
        let patterns = cycleStore.snapshot.symptomPatterns
        return Group {
            if !patterns.isEmpty {
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    ForgeCardHeader("PATTERNS", meta: "From your logs")
                    ForEach(patterns.prefix(3)) { pattern in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pattern.line)
                                .font(HomeType.body)
                                .foregroundColor(.textPrimary)
                                .forgeWrapping()
                            if !pattern.spoken.isEmpty {
                                Text(pattern.spoken)
                                    .font(HomeType.body)
                                    .foregroundColor(.textSecondary)
                                    .forgeWrapping()
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(pattern.spoken.isEmpty ? pattern.line : pattern.spoken)
                    }
                    Text("A count of what you logged. Not a diagnosis.")
                        .font(HomeType.body)
                        .foregroundColor(.textTertiary)
                        .forgeWrapping()
                }
                .forgeContentCard(tint: accent)
                .privacySensitive()
            }
        }
    }

    private func monthDay(_ key: String) -> some View {
        let log = cycleStore.logs.first { $0.dayKey == key }
        let flow = log?.flow ?? .none
        let isToday = key == CycleDayKey.key()
        let hasSymptoms = !(log?.symptoms.isEmpty ?? true)
        let dayNum = CycleDayKey.date(from: key).map { Calendar.current.component(.day, from: $0) } ?? 0
        return Button {
            ForgeHaptics.play(.selection)
            openDayEditor(key: key)
        } label: {
            VStack(spacing: 2) {
                Text("\(dayNum)")
                    .font(HomeType.micro)
                    .monospacedDigit()
                    .foregroundColor(isToday ? accent : .textSecondary)
                Circle()
                    .fill(flowDotColor(flow))
                    .frame(width: flow.isBleeding ? 8 : 5, height: flow.isBleeding ? 8 : 5)
                Circle()
                    .fill(hasSymptoms ? Color.ember.opacity(0.7) : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel(dayCellAccessibilityLabel(key: key, dayNum: "\(dayNum)", isToday: isToday))
        .accessibilityValue(dayCellAccessibilityValue(flow: flow, symptoms: log?.symptoms ?? []))
        .accessibilityHint("Opens the day editor")
    }

    private func shiftCalendarMonth(_ delta: Int) {
        if let next = CycleDayKey.calendar.date(byAdding: .month, value: delta, to: calendarMonth) {
            calendarMonth = next
        }
    }

    private func monthCells(for monthStart: Date, calendar: Calendar) -> [String?] {
        guard let interval = calendar.dateInterval(of: .month, for: monthStart),
              let dayCount = calendar.dateComponents([.day], from: interval.start, to: interval.end).day else {
            return []
        }
        let weekday = calendar.component(.weekday, from: interval.start)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        var cells: [String?] = Array(repeating: nil, count: leading)
        for offset in 0..<dayCount {
            if let date = calendar.date(byAdding: .day, value: offset, to: interval.start) {
                cells.append(CycleDayKey.key(for: date))
            }
        }
        return cells
    }

    private func recentDayKeys() -> [String] {
        (0..<14).reversed().compactMap { offset in
            guard let d = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) else { return nil }
            return CycleDayKey.key(for: d)
        }
    }

    private func dayCell(_ key: String) -> some View {
        let log = cycleStore.logs.first { $0.dayKey == key }
        let flow = log?.flow ?? .none
        let isToday = key == CycleDayKey.key()
        let hasSymptoms = !(log?.symptoms.isEmpty ?? true)
        let cellWidth = max(ForgeUX.minTap, ForgeLayout.scaledCap(dayCellSize, base: 36))
        let dayNum: String = {
            guard let d = CycleDayKey.date(from: key) else { return "·" }
            return "\(Calendar.current.component(.day, from: d))"
        }()
        return Button {
            ForgeHaptics.play(.selection)
            openDayEditor(key: key)
        } label: {
            VStack(spacing: FDS.Spacing.sm) {
                Text(dayNum)
                    .font(HomeType.micro)
                    .monospacedDigit()
                    .foregroundColor(isToday ? accent : .textTertiary)
                Circle()
                    .fill(flowDotColor(flow))
                    .frame(width: flow.isBleeding ? 14 : 8, height: flow.isBleeding ? 14 : 8)
                    .overlay {
                        if isToday {
                            Circle().strokeBorder(Color.textPrimary.opacity(0.55), lineWidth: 1.5)
                                .frame(width: 20, height: 20)
                        }
                    }
                Circle()
                    .fill(hasSymptoms ? Color.ember.opacity(0.7) : Color.clear)
                    .frame(width: 6, height: 6)
            }
            .frame(minWidth: cellWidth, minHeight: ForgeUX.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel("Calendar day \(shortDate(key))")
        .accessibilityValue({
            var parts: [String] = []
            parts.append(flow.isBleeding ? "\(flow.label) flow" : "No flow logged")
            if hasSymptoms { parts.append("symptoms logged") }
            if isToday { parts.append("today") }
            return parts.joined(separator: ", ")
        }())
        .accessibilityHint("Opens the day editor")
    }

    private func dayCellAccessibilityLabel(key: String, dayNum: String, isToday: Bool) -> String {
        let date = CycleDayKey.date(from: key)
        let spoken = date?.formatted(.dateTime.month(.wide).day()) ?? "Day \(dayNum)"
        return isToday ? "Today, \(spoken)" : spoken
    }

    private func dayCellAccessibilityValue(flow: MenstrualFlowLevel, symptoms: [CycleSymptom]) -> String {
        var parts: [String] = []
        parts.append(flow.isBleeding || flow == .none ? "\(flow.label) flow" : flow.label)
        if !symptoms.isEmpty {
            parts.append(symptoms.map(\.label).joined(separator: ", "))
        }
        return parts.joined(separator: ". ")
    }

    private func openDayEditor(key: String) {
        editingDayKey = key
        let log = cycleStore.logs.first { $0.dayKey == key }
        editFlow = log?.flow ?? .none
        editSymptoms = Set(log?.symptoms ?? [])
        editNotes = log?.notes ?? ""
        editBBT = log?.bbtCelsius.map { String(format: "%.2f", bbtUnit.fromCelsius($0)) } ?? ""
        editOvulationTest = log?.ovulationTest
        editMucus = log?.mucus
        editPain = log?.painScale ?? 0
        showDayEditor = true
    }

    /// Flow intensity is the period hue at four strengths.
    private func flowDotColor(_ flow: MenstrualFlowLevel) -> Color {
        switch flow {
        case .heavy: return periodColor
        case .medium: return periodColor.opacity(0.78)
        case .light: return periodColor.opacity(0.56)
        case .spotting: return periodColor.opacity(0.36)
        default: return Color.trackFill
        }
    }

    // MARK: Predictions

    private var predictionGrid: some View {
        let snap = cycleStore.snapshot
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("AHEAD")
            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap, alignment: .top) {
                predictionTile(
                    icon: "calendar",
                    title: "Next period",
                    value: snap.nextPeriod.map { shortDate($0.medianDayKey) } ?? "—",
                    sub: snap.nextPeriod.map { "\(shortDate($0.earliestDayKey))–\(shortDate($0.latestDayKey))" } ?? "Log starts to predict",
                    color: periodColor
                )
                predictionTile(
                    icon: "heart.text.square",
                    title: "Ovulation est.",
                    value: snap.ovulationDayInCycle.map { "Day \($0)" } ?? "—",
                    sub: ovulationMethodLabel(snap.ovulationMethod),
                    color: phaseColor(.ovulation)
                )
            }
            if let fs = snap.fertileStartDayInCycle, let fe = snap.fertileEndDayInCycle {
                fertileWindowRow(start: fs, end: fe, irregular: snap.irregularityFlag)
            }
        }
        .forgeContentCard(tint: accent)
        .privacySensitive()
    }

    /// Human copy for the stored ovulation-method identifier.
    private func ovulationMethodLabel(_ method: String?) -> String {
        guard let method else { return "Learning" }
        switch method {
        case "lh_surge": return "LH surge"
        case "bbt_shift": return "Temperature shift"
        case "peak_mucus", "mucus": return "Cervical mucus"
        case "wrist_temperature": return "Wrist temperature"
        case "skin_temperature": return "Skin temperature"
        case "population_fallback": return "Not enough personal data"
        default: return method.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func fertileWindowRow(start: Int, end: Int, irregular: Bool) -> some View {
        ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
            HStack(spacing: ForgeLayout.rowGap) {
                Image(systemName: "waveform.path.ecg")
                    .font(ForgeFont.sans(14, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(phaseColor(.fertileWindow))
                    .accessibilityHidden(true)
                Text("Fertile window · days \(start)–\(end)")
                    .font(HomeType.status)
                    .monospacedDigit()
                    .foregroundColor(.textPrimary)
                    .forgeWrapping()
            }
            Spacer(minLength: 0)
            if irregular {
                ForgeVibeChip(label: "Variable", energy: ForgeProgressChrome.miss)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Fertile window")
        .accessibilityValue(irregular ? "Days \(start) to \(end), variable" : "Days \(start) to \(end)")
    }

    private func predictionTile(icon: String, title: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Image(systemName: icon)
                .font(ForgeFont.sans(16, weight: .semibold, relativeTo: .callout))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(title)
                .font(HomeType.micro)
                .foregroundColor(.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(HomeType.metric)
                .monospacedDigit()
                .foregroundColor(.textPrimary)
                .forgeSingleLine()
                .contentTransition(.numericText())
            Text(sub)
                .font(HomeType.body)
                .foregroundColor(.textTertiary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue("\(value), \(sub)")
    }

    // MARK: Quick log

    private var quickLogCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Button {
                motion { logExpanded.toggle() }
            } label: {
                ForgeCardHeader(title: "LOG TODAY") {
                    Image(systemName: logExpanded ? "chevron.up" : "chevron.down")
                        .font(ForgeFont.sans(12, weight: .semibold, relativeTo: .caption))
                        .foregroundColor(.textTertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log today")
            .accessibilityValue(logExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows or hides the logging controls")

            if logExpanded {
                quickLogBody
                    .transition(expandTransition)
            }
        }
        .forgeContentCard(accent: accent)
        .privacySensitive()
    }

    private var quickLogBody: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            quickLogGroup("Flow") {
                flowSelector(selection: $selectedFlow, accent: accent)
            }
            quickLogGroup("Symptoms") {
                symptomGrid
            }
            bbtRow
            ForgeSecondaryButton(title: "Save log", accent: accent) {
                saveToday()
            }
        }
    }

    private func quickLogGroup<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text(label)
                .forgeSectionLabel()
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var bbtRow: some View {
        ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
            HStack(spacing: FDS.Spacing.md) {
                Text("BBT")
                    .font(HomeType.label)
                    .foregroundColor(.textSecondary)
                // The field was hard-coded to °C, so anyone using a Fahrenheit
                // thermometer either skipped BBT or typed "97.8" and had it silently
                // rejected as an impossible Celsius reading.
                Picker("Unit", selection: $bbtUnit) {
                    ForEach(BBTUnit.allCases) { unit in
                        Text(unit.symbol).tag(unit)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 160)
            }
            Spacer(minLength: 0)
            TextField(bbtUnit.placeholder, text: $bbtText)
                .keyboardType(.decimalPad)
                .focused($bbtFocused)
                .multilineTextAlignment(.trailing)
                .font(HomeType.metric)
                .monospacedDigit()
                .foregroundColor(.textPrimary)
                .frame(minWidth: 72, minHeight: ForgeUX.minTap)
                .padding(.horizontal, FDS.Spacing.md)
                .forgeWell(padding: 0)
                .accessibilityLabel("Basal body temperature in \(bbtUnit.accessibilityName)")
        }
    }

    // MARK: Symptoms

    /// Symptoms that are most relevant to the current phase come first.
    private var leadSymptoms: [CycleSymptom] {
        switch cycleStore.snapshot.phase {
        case .menstruation:
            return [.cramps, .backache, .fatigue, .headache, .bloating, .pelvicPain, .moodLow, .nausea]
        case .follicular:
            return [.energyHigh, .moodHigh, .acne, .headache, .fatigue, .cravings, .insomnia, .bloating]
        case .fertileWindow, .ovulation:
            return [.libidoHigh, .energyHigh, .moodHigh, .pelvicPain, .bloating, .spotting, .headache, .cramps]
        case .luteal:
            return [.bloating, .cravings, .moodLow, .breastTenderness, .fatigue, .insomnia, .acne, .anxietyHigh]
        case .unknown:
            return [.cramps, .headache, .bloating, .fatigue, .moodLow, .backache, .cravings, .insomnia]
        }
    }

    /// Lead symptoms, plus any already-selected one so it never disappears
    /// behind the disclosure; everything once expanded.
    private var visibleSymptoms: [CycleSymptom] {
        let lead = leadSymptoms
        let rest = CycleSymptom.allCases.filter { !lead.contains($0) }
        if showAllSymptoms { return lead + rest }
        return lead + rest.filter { selectedSymptoms.contains($0) }
    }

    private var symptomGrid: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForEach(visibleSymptoms) { symptom in
                    ForgeChipButton(
                        label: symptom.label,
                        icon: symptom.icon,
                        energy: accent,
                        selected: selectedSymptoms.contains(symptom)
                    ) {
                        if selectedSymptoms.contains(symptom) {
                            selectedSymptoms.remove(symptom)
                        } else {
                            selectedSymptoms.insert(symptom)
                        }
                    }
                }
            }
            if showAllSymptoms || visibleSymptoms.count < CycleSymptom.allCases.count {
                ForgeTextLink(title: "More symptoms", accent: accent, expanded: showAllSymptoms) {
                    motion(ForgeMotion.smooth) { showAllSymptoms.toggle() }
                }
            }
        }
    }

    private var flowOptions: [ForgeSegmentOption<MenstrualFlowLevel>] {
        [MenstrualFlowLevel.none, .spotting, .light, .medium, .heavy].map {
            ForgeSegmentOption(value: $0, title: $0.label)
        }
    }

    private func flowSelector(selection: Binding<MenstrualFlowLevel>, accent: Color) -> some View {
        ForgeSegmentedControl(
            flowOptions,
            selection: selection,
            accent: accent,
            bleed: ForgeLayout.cardPadding
        )
        .accessibilityLabel("Flow level")
        .accessibilityValue(selection.wrappedValue.label)
    }

    // MARK: History

    private var historyCard: some View {
        // Card used to be hidden entirely when `logs` was empty, which also hid the only
        // control that expands it — so a user with no logs could never see the empty state.
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Button {
                motion { historyExpanded.toggle() }
            } label: {
                ForgeCardHeader(title: "RECENT LOGS") {
                    HStack(spacing: FDS.Spacing.sm) {
                        ForgeCardMeta(text: "\(cycleStore.logs.count)", color: .textTertiary)
                        Image(systemName: historyExpanded ? "chevron.up" : "chevron.down")
                            .font(ForgeType.eyebrow)
                            .foregroundColor(.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Recent logs, \(ForgePlural.count(cycleStore.logs.count, "entry", plural: "entries"))")
            .accessibilityHint(historyExpanded ? "Collapses the list" : "Expands the list")

            if historyExpanded {
                historyRows
                    .transition(expandTransition)
            }
        }
        .forgeContentCard()
        .privacySensitive()
    }

    @ViewBuilder
    private var historyRows: some View {
        if cycleStore.logs.isEmpty {
            ForgeEmptyNote(title: "Nothing logged yet. Save a day above and it will show up here.")
        } else {
            VStack(spacing: ForgeLayout.rowGap) {
                ForEach(cycleStore.logs.suffix(12).reversed()) { log in
                    historyRow(log)
                }
            }
        }
    }

    private func historyRow(_ log: CycleDayLog) -> some View {
        let subtitle = log.flow.label + (log.symptoms.isEmpty ? "" : " · \(ForgePlural.count(log.symptoms.count, "symptom"))")
        let bbtValue: String? = log.bbtCelsius.map { String(format: "%.2f%@", bbtUnit.fromCelsius($0), bbtUnit.symbol) }
        return Button {
            ForgeHaptics.play(.selection)
            openDayEditor(key: log.dayKey)
        } label: {
            ForgeListRow(
                icon: log.flow.isBleeding ? "drop.fill" : "circle.fill",
                iconColor: log.flow.isBleeding ? flowDotColor(log.flow) : Color.steel,
                title: shortDate(log.dayKey),
                subtitle: subtitle,
                trailing: bbtValue,
                showChevron: true
            )
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel("\(shortDate(log.dayKey)), \(subtitle)")
        .accessibilityValue(bbtValue.map { "BBT \($0)" } ?? "No temperature")
        .accessibilityHint("Opens the day editor")
    }

    // MARK: Insights + ARIA

    private var insightsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("INSIGHTS")
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(cycleStore.snapshot.insights.prefix(5), id: \.self) { line in
                    ForgeBulletRow(text: line, tint: accent)
                }
            }
            Text(cycleStore.snapshot.readinessNote)
                .font(HomeType.body)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
        }
        .forgeContentCard(tint: .aurora)
        .privacySensitive()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Insights")
    }

    private var ariaCoachCard: some View {
        Button {
            ForgeHaptics.play(.selection)
            let prompt: String = {
                if cycleStore.settings.shareWithAria {
                    let phase = cycleStore.snapshot.phase.label
                    let rx = cycleStore.trainingPrescription
                    return "My goal is \(cycleStore.settings.lifestyleGoal.label). I'm in \(phase). \(rx.headline) How should I train today?"
                }
                return "Help me train and rest today."
            }()
            store.openChat(with: prompt, voice: false)
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ZStack {
                    Circle()
                        .fill(Color.clear)
                        .frame(width: ForgeUX.minTap, height: ForgeUX.minTap)
                    ARIAIdentityMark(state: .idle, mood: .energized, size: 26, amplitude: 0.24)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Ask ARIA about today")
                        .font(HomeType.status)
                        .foregroundColor(.textPrimary)
                        .forgeWrapping()
                    Text("Phase-aware training & readiness")
                        .font(HomeType.body)
                        .foregroundColor(.textTertiary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(ForgeType.eyebrow)
                    .foregroundColor(.textMuted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: ForgeUX.minTap)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .forgeContentCard(tint: .ember)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Opens ARIA chat")
    }

    private var sexualHealthCard: some View {
        SexualHealthEntryCard(
            store: store,
            cycleStore: cycleStore
        )
    }

    /// Toggle with a status title and an optional body subtitle.
    private func settingToggle(
        _ title: String,
        subtitle: String? = nil,
        tint: Color,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(title)
                    .font(HomeType.status)
                    .foregroundColor(.textPrimary)
                    .forgeWrapping()
                if let subtitle {
                    Text(subtitle)
                        .font(HomeType.body)
                        .foregroundColor(.textTertiary)
                        .forgeWrapping()
                }
            }
        }
        .tint(tint)
        .frame(minHeight: ForgeUX.minTap)
        .accessibilityLabel(subtitle.map { "\(title). \($0)" } ?? title)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("PRIVACY & CONTROL")

            privacyShieldBanner

            CycleNotificationSettingsCard(cycleStore: cycleStore)

            CycleLifeStageSelectorCard(
                lifeStage: Binding(
                    get: { cycleStore.settings.lifeStage },
                    set: { stage in cycleStore.updateSettings { $0.lifeStage = stage } }
                )
            )

            CycleConditionSelectorCard(
                condition: Binding(
                    get: { cycleStore.settings.condition },
                    set: { cycleStore.updateCondition($0) }
                )
            )

            settingsToggles

            discretionControl

            settingsRows
        }
        .forgeContentCard()
    }

    private var settingsToggles: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            settingToggle(
                "ARIA reads cycle on this iPhone",
                subtitle: CyclePrivacy.ariaShareLine,
                tint: .ember,
                isOn: Binding(
                    get: { cycleStore.settings.shareWithAria },
                    set: { v in cycleStore.updateSettings { $0.shareWithAria = v } }
                )
            )
            settingToggle(
                "On hormonal contraception",
                tint: .ember,
                isOn: Binding(
                    get: { cycleStore.settings.usesHormonalContraception },
                    set: { v in cycleStore.updateSettings { $0.usesHormonalContraception = v } }
                )
            )
            settingToggle(
                "High-accuracy mode",
                subtitle: "On or off — always. When on, BBT/OPK cues and learned period-end prefs tighten today's training cap.",
                tint: .aurora,
                isOn: Binding(
                    get: { cycleStore.settings.highAccuracyMode },
                    set: { v in cycleStore.updateSettings { $0.highAccuracyMode = v } }
                )
            )
        }
    }

    private var discretionControl: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Picker("Discretion", selection: Binding(
                get: { cycleStore.settings.discretionMode },
                set: { mode in cycleStore.updateSettings { $0.discretionMode = mode } }
            )) {
                ForEach(CycleDiscretionMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text(cycleStore.settings.discretionMode.detail)
                .font(HomeType.body)
                .foregroundColor(.textTertiary)
                .forgeWrapping()
        }
    }

    private var settingsRows: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Button {
                showRhythmReport = true
            } label: {
                ForgeListRow(
                    icon: "lock.rectangle.stack.fill",
                    iconColor: .vitality,
                    title: "Apple Cycle report",
                    showChevron: true
                )
            }
            .buttonStyle(ForgePressStyle())
            .accessibilityHint("Opens the cycle report")

            settingToggle(
                "Tracking enabled",
                tint: .ember,
                isOn: Binding(
                    get: { cycleStore.settings.enabled },
                    set: { v in cycleStore.updateSettings { $0.enabled = v } }
                )
            )

            Button(role: .destructive) {
                showWipeConfirm = true
            } label: {
                ForgeListRow(
                    icon: "trash.fill",
                    iconColor: .danger,
                    title: "Wipe my cycle logs"
                )
            }
            .buttonStyle(ForgePressStyle())
            .accessibilityHint("Asks you to confirm before erasing")
        }
    }

    private var flowLevels: [MenstrualFlowLevel] {
        [MenstrualFlowLevel.none, .spotting, .light, .medium, .heavy]
    }

    /// Five segments truncate their labels as text grows, so larger sizes use a menu.
    @ViewBuilder
    private var dayEditorFlowPicker: some View {
        if dynamicTypeSize >= .xLarge {
            Picker("Flow", selection: $editFlow) {
                ForEach(flowLevels, id: \.self) { level in
                    Text(level.label).tag(level)
                }
            }
            .pickerStyle(.menu)
        } else {
            Picker("Flow", selection: $editFlow) {
                ForEach(flowLevels, id: \.self) { level in
                    Text(level.label).tag(level)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var dayEditorPainTint: Color {
        switch editPain {
        case ...0: return Color.textTertiary
        case 1...3: return Color.steel
        case 4...6: return Color.ember
        default: return ForgeProgressChrome.miss
        }
    }

    private var dayEditorSheet: some View {
        NavigationStack {
            Form {
                Section("Day") {
                    Text(editingDayKey.map(shortDate) ?? "—")
                        .foregroundColor(.secondary)
                }
                Section("Flow") {
                    dayEditorFlowPicker
                }
                Section("Symptoms") {
                    ForEach(CycleSymptom.allCases) { symptom in
                        Toggle(symptom.label, isOn: Binding(
                            get: { editSymptoms.contains(symptom) },
                            set: { on in
                                if on { editSymptoms.insert(symptom) } else { editSymptoms.remove(symptom) }
                            }
                        ))
                    }
                }
                Section("Basal temperature") {
                    ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                        Picker("Unit", selection: $bbtUnit) {
                            ForEach(BBTUnit.allCases) { unit in
                                Text(unit.symbol).tag(unit)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 160)
                        Spacer(minLength: 0)
                        TextField(bbtUnit.placeholder, text: $editBBT)
                            .accessibilityLabel("Basal body temperature")
                            .keyboardType(.decimalPad)
                            .focused($bbtFocused)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(minWidth: 72)
                    }
                    if !editBBT.isEmpty {
                        Button("Clear temperature", role: .destructive) { editBBT = "" }
                            .font(ForgeFont.sans(.footnote))
                    }
                }
                // `painScale` existed on the model with an endometriosis comment but had
                // no entry point anywhere in the app — the field could never be set.
                Section("Pain") {
                    ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                        Text(editPain == 0 ? "None" : "\(editPain)/10")
                            .font(HomeType.status)
                            .monospacedDigit()
                            .foregroundStyle(dayEditorPainTint)
                            .frame(minWidth: 64, alignment: .leading)
                        Slider(
                            value: Binding(
                                get: { Double(editPain) },
                                set: { editPain = Int($0.rounded()) }
                            ),
                            in: 0...10,
                            step: 1
                        )
                        .tint(dayEditorPainTint)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Pain level")
                    .accessibilityValue(editPain == 0 ? "None" : "\(editPain) out of 10")
                }
                // OPK and mucus were read-only imports from Apple Health with no way to
                // enter or correct them in Forge, even though the engine ranks them above
                // the calendar fallback when estimating ovulation.
                Section("Fertility signals") {
                    Picker("Ovulation test", selection: $editOvulationTest) {
                        Text("Not logged").tag(OvulationTestResult?.none)
                        ForEach(OvulationTestResult.allCases, id: \.self) { result in
                            Text(result.label).tag(OvulationTestResult?.some(result))
                        }
                    }
                    Picker("Cervical mucus", selection: $editMucus) {
                        Text("Not logged").tag(CervicalMucusQuality?.none)
                        ForEach(CervicalMucusQuality.allCases, id: \.self) { quality in
                            Text(quality.label).tag(CervicalMucusQuality?.some(quality))
                        }
                    }
                }
                Section("Notes") {
                    TextField("Optional notes", text: $editNotes, axis: .vertical)
                        .lineLimit(2...4)
                }
                if let key = editingDayKey, cycleStore.logs.contains(where: { $0.dayKey == key }) {
                    Section {
                        Button("Delete this day", role: .destructive) {
                            confirmDayDelete = true
                        }
                    }
                    .confirmationDialog(
                        "Delete this day's log?",
                        isPresented: $confirmDayDelete,
                        titleVisibility: .visible
                    ) {
                        Button("Delete day", role: .destructive) {
                            cycleStore.deleteLog(dayKey: key)
                            showDayEditor = false
                            ForgeHaptics.play(.warning)
                            showToast("Day deleted", haptic: false)
                        }
                        Button("Keep", role: .cancel) {}
                    } message: {
                        Text("Everything logged for this day is removed from Forge, and its period and spotting entries are removed from Apple Health. This can't be undone.")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showDayEditor = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveDayEdit() }
                        .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { bbtFocused = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func saveDayEdit() {
        guard let key = editingDayKey else { return }
        let raw = editBBT.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        var bbtCelsius: Double?
        if !raw.isEmpty {
            guard let entered = Double(raw), let celsius = bbtUnit.toCelsius(entered),
                  BBTUnit.plausibleCelsius.contains(celsius) else {
                saveError = "Basal temperature should be about \(bbtUnit.plausibleCopy). Check the reading and try again."
                ForgeHaptics.play(.error)
                return
            }
            bbtCelsius = celsius
        }
        let trimmedNotes = editNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        cycleStore.upsertLog(
            CycleDayLog(
                dayKey: key,
                flow: editFlow,
                symptoms: Array(editSymptoms),
                bbtCelsius: bbtCelsius,
                ovulationTest: editOvulationTest,
                mucus: editMucus,
                notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
                source: "manual",
                painScale: editPain > 0 ? editPain : nil
            ),
            // The editor shows the complete state of the day, so an emptied note or a
            // cleared temperature has to actually clear — a merge-only upsert kept them.
            fieldsAreAuthoritative: true
        )
        cycleStore.refresh(from: store)
        showDayEditor = false
        ForgeHaptics.play(.success)
        showToast("Saved \(shortDate(key))", haptic: false)
    }

    private var privacyShieldBanner: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "lock.shield.fill", tint: .vitality)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(CyclePrivacy.title)
                        .font(HomeType.status)
                        .foregroundColor(.textPrimary)
                        .forgeWrapping()
                    Text(CyclePrivacy.shortPromise)
                        .font(HomeType.body)
                        .foregroundColor(.textSecondary)
                        .forgeWrapping()
                }
            }
            ForEach(CyclePrivacy.bullets, id: \.text) { item in
                HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.md) {
                    Image(systemName: item.icon)
                        .font(HomeType.label)
                        .foregroundStyle(Color.vitality)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    Text(item.text)
                        .font(HomeType.body)
                        .foregroundColor(.textSecondary)
                        .forgeWrapping()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(CyclePrivacy.title + ". " + CyclePrivacy.shortPromise + " " + CyclePrivacy.ariaShareLine)
    }

    private var disclaimerFooter: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text(CyclePrivacy.policy)
                .font(HomeType.body)
                .foregroundColor(.textTertiary)
                .forgeWrapping()
            Text(MenstrualCycleEngine.disclaimer)
                .font(HomeType.body)
                .foregroundColor(.textTertiary)
                .forgeWrapping()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Strict Shared-Only Partner Mode (men / supporters in relationships)

    /// Shown for male / supporter-only profiles. Strictly reads ONLY from
    /// `activePartnerSharedState` (`PartnerCycleSharing.shared.receivedDigests`),
    /// never unshared personal snapshots, raw logs, or unshared predictions.
    private var partnerOnlySupporterContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            if sharing.receivedDigests.count > 1 {
                sharedPeopleStrip
            }

            switch activePartnerSharedState {
            case .shared(_, let ownerName, let role, let digest, let ariaPartnerGuidance):
                partnerSharedAriaCard(ownerName: ownerName, guidance: ariaPartnerGuidance)
                SupporterDigestView(
                    digest: digest,
                    lens: PartnerSupportLens(
                        role: role,
                        supporterSex: store.profile.userProfile.biologicalSex
                    ),
                    personName: ownerName
                )
                partnerSharedRefreshCard(
                    title: "Shared by \(ownerName)",
                    subtitle: "Only what \(ownerName) chose to share appears here. She can change tiers, pause, or stop sharing anytime."
                )

            case .sharingPaused(let ownerName):
                partnerPausedCard(ownerName: ownerName)

            case .waitingForShare:
                partnerWaitingForShareCard
            }

            privacyShieldBanner

            Text(PartnerSupportBrief.disclaimer)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }

    private var sharedPeopleStrip: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeSectionHeader(title: "SHARED WITH YOU")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ForgeLayout.chipGap) {
                    ForEach(sharing.receivedDigests) { received in
                        let isSelected: Bool = {
                            if let selectedSharedOwnerID {
                                return received.id == selectedSharedOwnerID
                            }
                            return received.id == sharing.receivedDigests.first?.id
                        }()
                        ForgeChipButton(
                            label: received.ownerName,
                            icon: received.role.icon,
                            energy: .indigo,
                            selected: isSelected
                        ) {
                            selectedSharedOwnerID = received.id
                        }
                    }
                }
                .padding(.horizontal, ForgeLayout.screenInset)
                .padding(.vertical, FDS.Spacing.sm)
            }
            .padding(.horizontal, -ForgeLayout.screenInset)
        }
    }

    private func partnerSharedAriaCard(ownerName: String, guidance: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .center) {
                ARIAIdentityMark(
                    state: .idle,
                    mood: .calm,
                    size: 36,
                    amplitude: 0.22,
                    showsPresence: true
                )
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("ARIA PARTNER GUIDANCE")
                        .forgeSectionLabel(tint: .indigo)
                    Text("How to support \(ownerName) today")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(guidance)
                .font(ForgeType.ariaVoice)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()

            ForgePrimaryButton(
                title: "Ask ARIA how to show up",
                icon: "message.fill",
                accent: .ember
            ) {
                let prompt = cycleStore.ariaChatPromptForCycle(isPartner: true)
                    ?? "Help me support \(ownerName) thoughtfully today based on what she chose to share."
                store.openChat(with: prompt, voice: false)
            }
        }
        .forgeContentCard(tint: .indigo)
        .privacySensitive()
        .accessibilityElement(children: .contain)
    }

    private func partnerSharedRefreshCard(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "checkmark.shield.fill", tint: .vitality)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(subtitle)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForgeSecondaryButton(
                title: isRefreshingShared ? "Checking for updates…" : "Refresh shared updates",
                icon: "arrow.triangle.2.circlepath",
                accent: .indigo,
                isLoading: isRefreshingShared
            ) {
                refreshSharedPartnerDigests()
            }
        }
        .forgeContentCard(tint: .vitality)
    }

    private func partnerPausedCard(ownerName: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeIconWell(systemImage: "pause.circle.fill", tint: .steel, diameter: 56)
            Text("\(ownerName) paused sharing")
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text("She keeps full control over what is visible here. Nothing is shown while updates are paused — check back when she resumes.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            ForgeSecondaryButton(
                title: isRefreshingShared ? "Checking…" : "Check for updates",
                icon: "arrow.triangle.2.circlepath",
                accent: .indigo,
                isLoading: isRefreshingShared
            ) {
                refreshSharedPartnerDigests()
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private var partnerWaitingForShareCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeIconWell(systemImage: "lock.shield.fill", tint: .indigo, diameter: 56)
            Text("Only visible when she shares it with you")
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text("Forge protects her cycle privacy completely. You will only see supportive guidance here after your partner explicitly chooses to share from her Cycle Health page.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("HOW PARTNER SHARING WORKS")
                    .forgeSectionLabel(tint: .indigo)
                    .accessibilityAddTraits(.isHeader)
                partnerShareStep(
                    number: 1,
                    text: "She opens Cycle Health → Support → Invite someone to support me on her iPhone."
                )
                partnerShareStep(
                    number: 2,
                    text: "She picks how much to share — supportive cues only, never private notes, symptoms, or raw logs."
                )
                partnerShareStep(
                    number: 3,
                    text: "Once she shares, her supportive digest and ARIA partner guidance appear right here."
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeWell()

            ForgeSecondaryButton(
                title: isRefreshingShared ? "Checking…" : "Check for shared invite",
                icon: "arrow.triangle.2.circlepath",
                accent: .indigo,
                isLoading: isRefreshingShared
            ) {
                refreshSharedPartnerDigests()
            }
        }
        .forgeContentCard(tint: .indigo)
    }

    private func partnerShareStep(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            Text("\(number)")
                .font(HomeType.label)
                .monospacedDigit()
                .foregroundStyle(Color.indigo)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.indigo.opacity(0.16)))
                .accessibilityHidden(true)
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }

    private func refreshSharedPartnerDigests() {
        guard !isRefreshingShared else { return }
        isRefreshingShared = true
        Task {
            await cycleStore.syncSharedPeriodFinished()
            isRefreshingShared = false
            showToast(
                cycleStore.hasSharedPartnerDigest
                    ? "Shared support updated"
                    : "No active partner share yet"
            )
        }
    }

    // MARK: Partner / support

    private var partnerContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            // A digest someone shared with this user comes first, above anything
            // logged locally. It is the only part of this pane that is actually
            // *from them* rather than the user's own notes about them, so it
            // outranks a guess assembled from manual entries.
            sharedWithMeSection

            shareSupportCard

            if !cycleStore.settings.enabled {
                myCycleOptInCard
            }

            peopleStrip

            if cycleStore.supportedPeople.isEmpty {
                partnerEnableCard
            } else if !cycleStore.partnerSettings.enabled {
                partnerEnableCard
            } else if !cycleStore.partnerSettings.consentAcknowledged {
                partnerConsentCard
            } else {
                partnerPhaseHero
                if let brief = cycleStore.partnerSupportBrief {
                    partnerSupportCard(brief)
                }
                partnerLogger
                partnerSettingsCard
                Text(PartnerSupportBrief.disclaimer)
                    .font(HomeType.body)
                    .foregroundColor(.textTertiary)
                    .forgeWrapping()
            }
        }
    }

    /// Support is help-someone. My cycle is *this body*. Males can opt in
    /// anytime without redoing onboarding.
    private var myCycleOptInCard: some View {
        Button {
            ForgeHaptics.play(.selection)
            pane = .me
        } label: {
            actionRowLabel(
                icon: "checkmark.seal.fill",
                tint: .vitality,
                title: "This is my cycle — turn on tracking",
                subtitle: isCyclePhysiologyProfile
                    ? "Open My cycle to enable your log."
                    : "Cycle tracking is for the person whose cycle it is. You can opt in anytime. Support stays here for helping someone else."
            )
            .forgeContentCard(tint: .vitality)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Switches to My cycle")
    }

    /// Partner, daughter, sister — each is a chip, not a rewrite of the last one.
    @ViewBuilder
    private var peopleStrip: some View {
        if !cycleStore.supportedPeople.isEmpty {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                ForgeSectionHeader(title: "PEOPLE YOU SUPPORT")
                // Edge-bleed rail: chips scroll to the screen edge, not the page inset.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ForgeLayout.chipGap) {
                        ForEach(cycleStore.supportedPeople) { person in
                            ForgeChipButton(
                                label: person.displayName,
                                icon: person.role.icon,
                                energy: .indigo,
                                selected: cycleStore.selectedPersonId == person.id
                            ) {
                                cycleStore.selectPerson(person.id)
                            }
                        }
                        ForgeChipButton(label: "Add", icon: "plus", energy: .indigo) {
                            showAddPerson = true
                        }
                    }
                    .padding(.horizontal, ForgeLayout.screenInset)
                    .padding(.vertical, FDS.Spacing.sm)
                }
                .padding(.horizontal, -ForgeLayout.screenInset)
            }
        }
    }

    /// Renders a digest received through CloudKit sharing.
    ///
    /// Note what is passed in: a `PartnerCycleDigest`, never `partnerSnapshot`.
    /// The local Support pane below is the user's *own* notes about someone —
    /// they typed it, so there is nothing to withhold. This section is the other
    /// direction, and it is the one that has to be redacted.
    @ViewBuilder
    private var sharedWithMeSection: some View {
        // One block per person. A supporter can hold shares from more than one
        // sharer — a partner and a daughter, say — and each gets its own lens,
        // because the role decides whether intimate material appears at all.
        ForEach(sharing.receivedDigests) { received in
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                SupporterDigestView(
                    digest: received.digest,
                    // The role comes from the share, not from local settings.
                    lens: PartnerSupportLens(
                        role: received.role,
                        supporterSex: store.profile.userProfile.biologicalSex
                    ),
                    personName: received.ownerName
                )
                if !received.digest.periodFinished {
                    ForgeSecondaryButton(
                        title: "Mark \(received.ownerName)'s period finished",
                        icon: "checkmark.circle.fill",
                        accent: .vitality
                    ) {
                        cycleStore.adoptReceivedDigests([received])
                        if let person = cycleStore.personBound(to: received.id) {
                            cycleStore.selectPerson(person.id)
                            let msg = cycleStore.logPartnerPeriodEnd(personId: person.id)
                            cycleStore.refresh(from: store)
                            showToast(msg, haptic: false)
                        }
                    }
                }
            }
        }
    }

    private var partnerEnableCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeIconWell(systemImage: "heart.circle.fill", tint: .indigo, diameter: 56)
            Text(cycleStore.supportedPeople.isEmpty
                 ? "Support someone you love"
                 : "Turn support back on")
                .font(HomeType.sessionTitle)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text("Partners, daughters, family, friends — each person is their own. Log what they share; ARIA coaches you in that role, not through one romantic lens.")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
            Text(CyclePrivacy.shortPromise)
                .font(HomeType.body)
                .foregroundStyle(Color.vitality)
                .forgeWrapping()
            rolePicker
            ForgePrimaryButton(title: "Continue", accent: .ember) {
                if cycleStore.supportedPeople.isEmpty || cycleStore.selectedPerson == nil {
                    _ = cycleStore.addSupportedPerson(
                        name: partnerNameDraft,
                        role: supportRole,
                        relationshipLabel: supportRole.suggestedLabels.first ?? "partner",
                        consentAcknowledged: false
                    )
                } else {
                    cycleStore.updatePartnerSettings {
                        $0.enabled = true
                        $0.shareWithAria = false
                        $0.supportRole = supportRole
                        $0.relationshipLabel = supportRole.suggestedLabels.first ?? "partner"
                    }
                }
                partnerRelDraft = supportRole.suggestedLabels.first ?? "partner"
            }
        }
        .forgeContentCard(tint: .indigo)
    }

    private var rolePicker: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("WHO")
                .forgeSectionLabel()
                .accessibilityAddTraits(.isHeader)
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForEach(CycleSupportRole.selectableRoles) { role in
                    ForgeChipButton(
                        label: role.shortLabel,
                        icon: role.icon,
                        energy: .indigo,
                        selected: supportRole == role
                    ) {
                        supportRole = role
                        partnerRelDraft = role.suggestedLabels.first ?? partnerRelDraft
                    }
                }
            }
        }
    }

    private var partnerConsentCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Text(supportRole == .child ? "Care first" : "Consent first")
                .font(HomeType.sessionTitle)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text(
                supportRole == .child
                    ? "Only track what fits your caregiver role — preferably with her knowledge. Period starts are enough."
                    : "Only log what they’re comfortable sharing. Starts alone unlock strong support coaching."
            )
            .font(HomeType.body)
            .foregroundColor(.textSecondary)
            .forgeWrapping()
            rolePicker
            partnerTextField(supportRole == .child ? "Name (optional)" : "Name (optional)", text: $partnerNameDraft)
            partnerTextField(
                supportRole == .child ? "Label (daughter / child…)" : "Label (partner / wife…)",
                text: $partnerRelDraft
            )

            ForgePrimaryButton(
                title: supportRole == .child ? "I’m supporting as a parent" : "I have their okay",
                accent: .ember
            ) {
                cycleStore.updatePartnerSettings {
                    $0.consentAcknowledged = true
                    $0.partnerName = partnerNameDraft
                    $0.supportRole = supportRole
                    $0.relationshipLabel = partnerRelDraft.isEmpty
                        ? (supportRole.suggestedLabels.first ?? "partner")
                        : partnerRelDraft
                    $0.shareWithAria = false
                }
                ForgeHaptics.play(.success)
            }
        }
        .forgeContentCard(tint: .indigo)
    }

    /// Single-line field in the shared inner well, 44 pt tall.
    private func partnerTextField(_ placeholder: String, text: Binding<String>) -> some View {
            TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(HomeType.body)
            .foregroundColor(.textPrimary)
            .frame(minHeight: ForgeUX.minTap)
            .padding(.horizontal, FDS.Spacing.md)
            .forgeWell(padding: 0)
            .accessibilityLabel(placeholder)
    }

    private var partnerPhaseHero: some View {
        let snap = cycleStore.partnerSnapshot
        let heroColor = phaseColor(snap.phase)
        let name = cycleStore.partnerSettings.displayName
        let ringSize = ForgeLayout.scaledCap(partnerRingSize, base: 72)
        let percent = Int((cycleProgress(snap) * 100).rounded())
        return VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                ForgeProgressRing(progress: percent, energy: heroColor, size: ringSize) {
                    Image(systemName: snap.phase.icon)
                        .font(ForgeFont.sans(18, weight: .semibold, relativeTo: .headline))
                        .foregroundStyle(heroColor)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name), \(snap.phase.label)")
                .accessibilityValue({
                    var parts = ["\(percent) percent through the cycle"]
                    if let day = snap.dayInCycle {
                        parts.append("day \(day)")
                    }
                    parts.append("\(Int(snap.confidence * 100)) percent confidence")
                    return parts.joined(separator: ", ")
                }())
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(name)
                        .forgeSectionLabel(tint: heroColor)
                    Text(snap.stage == .unknown ? snap.phase.label : snap.stage.partnerLabel(name: name))
                        .font(HomeType.sessionTitle)
                        .foregroundColor(.textPrimary)
                        .forgeWrapping()
                    if let day = snap.dayInCycle {
                        Text("Day \(day) · \(Int(snap.confidence * 100))% confidence")
                            .font(HomeType.body)
                            .foregroundColor(.textSecondary)
                            .forgeWrapping()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The transition itself is the useful signal for a supporter.
            if snap.stage == .postPeriod, let since = snap.daysSincePeriodEnd, since <= 2 {
                Label(
                    since == 0 ? "Finished today — back to everyday support"
                               : "Finished \(since == 1 ? "yesterday" : "\(since) days ago") — back to everyday support",
                    systemImage: "arrow.uturn.forward.circle.fill"
                )
                .font(HomeType.body)
                .foregroundStyle(Color.vitality)
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
            }
            if let next = snap.nextPeriod {
                Text("Next period window · \(shortDate(next.earliestDayKey)) – \(shortDate(next.latestDayKey))")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }
            ForgePrimaryButton(title: "Ask ARIA how to show up", icon: "message.fill", accent: .ember) {
                let role = cycleStore.partnerSettings.resolvedRole
                let prompt = role == .child
                    ? "Help me support my daughter \(name) — \(snap.phase.label). What should I do?"
                    : "Help me support \(name) — \(snap.phase.label). What should I do?"
                store.openChat(with: prompt, voice: false)
            }
        }
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    private func partnerSupportCard(_ brief: PartnerSupportBrief) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(brief.role == .child ? "PARENT PLAYBOOK" : "HOW YOU SHOW UP")
            Text(brief.headline)
                .font(HomeType.status)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(brief.supportMoves.prefix(4), id: \.self) { line in
                    ForgeBulletRow(text: line, tint: .vitality)
                }
            }
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("Ease off")
                    .font(HomeType.status)
                    .foregroundColor(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(brief.avoidMoves.prefix(3), id: \.self) { line in
                    ForgeBulletRow(text: line, tint: .textTertiary)
                }
            }
            Text(brief.communicationTip)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
        }
        .forgeContentCard(tint: .vitality)
    }

    private var partnerLogger: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("LOG FOR \(cycleStore.partnerSettings.displayName.uppercased())")
            Text("Confirming their start keeps support predictions sharp — history is retained.")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
            flowSelector(selection: $partnerFlow, accent: Color.indigo)

            ForgeSecondaryButton(title: "Their period started", icon: "flag.fill", accent: .indigo) {
                cycleStore.logPartnerPeriodStart(flow: partnerFlow == .none ? .medium : partnerFlow)
                showToast(cycleStore.lastModelUpdateMessage ?? "Logged · support model refreshed", haptic: false)
            }

            partnerLoggerPair
        }
        .forgeContentCard(tint: .indigo)
    }

    private var partnerLoggerPair: some View {
        let isPeriod = cycleStore.partnerSnapshot.stage == .period
        return ForgeAdaptiveStack(spacing: ForgeLayout.tileGap, threshold: .xLarge) {
            // Without this, support coaching had no way to leave period mode — it sat
            // there until the median bleed length elapsed, regardless of reality.
            ForgeSecondaryButton(title: "Their period finished", icon: "checkmark.circle.fill", accent: .vitality) {
                let msg = cycleStore.logPartnerPeriodEnd()
                cycleStore.refresh(from: store)
                showToast(msg, haptic: false)
            }
            .disabled(!isPeriod)
            .opacity(isPeriod ? 1 : 0.45)

            ForgeSecondaryButton(title: "Save today", accent: .steel) {
                cycleStore.logPartnerToday(flow: partnerFlow)
                ForgeHaptics.play(.success)
                showToast("Saved today for \(cycleStore.partnerSettings.displayName)", haptic: false)
            }
        }
    }

    private var partnerSettingsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("SETTINGS")
            rolePicker
            partnerTextField("Name", text: $partnerNameDraft)
            partnerTextField("Relationship label", text: $partnerRelDraft)
            ForgeSecondaryButton(title: "Save", accent: .indigo) {
                cycleStore.updatePartnerSettings {
                    $0.partnerName = partnerNameDraft
                    $0.supportRole = supportRole
                    $0.relationshipLabel = partnerRelDraft.isEmpty
                        ? (supportRole.suggestedLabels.first ?? "partner")
                        : partnerRelDraft
                }
            }
            partnerSettingToggles
            ForgeSecondaryButton(
                title: "Remove \(cycleStore.partnerSettings.displayName)",
                icon: "person.crop.circle.badge.minus",
                accent: .danger
            ) {
                confirmRemovePerson = true
            }
        }
        .forgeContentCard()
    }

    private var partnerSettingToggles: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            settingToggle(
                "ARIA reads this on this iPhone",
                subtitle: CyclePrivacy.ariaShareLine + " Never uploaded to Forge. Claude/Grok do not get their chart.",
                tint: .ember,
                isOn: Binding(
                    get: { cycleStore.partnerSettings.shareWithAria },
                    set: { v in cycleStore.updatePartnerSettings { $0.shareWithAria = v } }
                )
            )
            settingToggle(
                "Support tracking on",
                tint: .ember,
                isOn: Binding(
                    get: { cycleStore.partnerSettings.enabled },
                    set: { v in
                        cycleStore.updatePartnerSettings {
                            $0.enabled = v
                            if !v { $0.consentAcknowledged = false }
                        }
                    }
                )
            )
        }
    }

    // MARK: Actions

    private func saveToday() {
        let raw = bbtText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        var bbtCelsius: Double?
        if !raw.isEmpty {
            // An unvalidated field accepted anything — "99" was stored as 99 °C, which
            // poisons the BBT shift detector for every future cycle.
            guard let entered = Double(raw), let celsius = bbtUnit.toCelsius(entered),
                  BBTUnit.plausibleCelsius.contains(celsius) else {
                saveError = "Basal temperature should be about \(bbtUnit.plausibleCopy). Check the reading and try again."
                ForgeHaptics.play(.error)
                return
            }
            bbtCelsius = celsius
        }

        cycleStore.logToday(
            flow: selectedFlow,
            symptoms: Array(selectedSymptoms),
            bbtCelsius: bbtCelsius
        )
        cycleStore.refresh(from: store)
        // Draft state persisted after saving, so re-opening the card showed yesterday's
        // symptoms as if they were today's unsaved entry.
        bbtText = ""
        selectedSymptoms = []
        showToast(bbtCelsius == nil ? "Saved today's log" : "Saved today's log · BBT recorded")
    }

    private func shortDate(_ key: String) -> String {
        CycleDayKey.shortDisplay(key)
    }
}
