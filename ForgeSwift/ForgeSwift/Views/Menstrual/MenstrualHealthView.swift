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

    @EnvironmentObject var store: AppStore
    @ObservedObject var cycleStore = MenstrualHealthStore.shared

    var initialPane: Pane? = nil

    @State var pane: Pane = .me
    @State var selectedFlow: MenstrualFlowLevel = .medium
    @State var selectedSymptoms: Set<CycleSymptom> = []
    @State var bbtText = ""
    @State var partnerFlow: MenstrualFlowLevel = .medium
    @State var partnerNameDraft = ""
    @State var partnerRelDraft = "partner"
    @State var supportRole: CycleSupportRole = .romantic
    /// Seed partner drafts once. Reappearing used to overwrite an unsaved
    /// name, label, or role the person was still typing.
    @State var didSeedPartnerDrafts = false
    @State var lastSyncedPartnerName = ""
    @State var lastSyncedPartnerRel = "partner"
    @State var lastSyncedSupportRole: CycleSupportRole = .romantic
    @State var logExpanded = true
    // Presentation-only disclosure and event state.
    @State var showAllSymptoms = false
    @State var showMethod = false
    @State var heroEventGlow = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) var orbitRingSize: CGFloat = 168
    @ScaledMetric(relativeTo: .title3) var partnerRingSize: CGFloat = 72
    @ScaledMetric(relativeTo: .caption) var dayCellSize: CGFloat = 36
    @State var historyExpanded = false
    @State var privacyAccepted = false
    @State var editingDayKey: String?
    @State var editFlow: MenstrualFlowLevel = .medium
    @State var editSymptoms: Set<CycleSymptom> = []
    @State var editNotes = ""
    @State var editBBT = ""
    @FocusState var bbtFocused: Bool
    @State var editOvulationTest: OvulationTestResult?
    @State var editMucus: CervicalMucusQuality?
    @State var editPain = 0
    @State var showWipeConfirm = false
    @State var showSharing = false
    /// Sharing lives here as well as inside `CycleSharingView` so the Support
    /// pane can render a digest someone shared with this user without the
    /// sharing sheet ever being opened.
    @ObservedObject var sharing = PartnerCycleSharing.shared
    @State var showDayEditor = false
    /// "Delete this day" asks first: it can't be undone and reaches Apple Health.
    @State var confirmDayDelete = false
    @State var showAccuracyExplainer = false
    @State var feedbackOffset = 1
    @State var modelToast: String?
    /// Identifies the toast currently on screen so a newer toast's timer can't be
    /// cancelled early by an older one still counting down.
    @State var toastToken = UUID()
    @State var showPeriodEndFeedback = false
    @State var periodEndEpisode: PeriodEpisode?
    @State var bbtUnit: BBTUnit = .celsius
    @State var saveError: String?
    @State var showAddPerson = false
    @State var confirmRemovePerson = false
    /// `handleAppear` used to re-apply `initialPane` on every appear, which
    /// snapped Support back to My cycle after a sheet dismissed.
    @State var didApplyLaunchPane = false
    @State var coldStartDate = Date()
    @State var showRhythmReport = false
    @State var calendarMonth = Date()
    @State var supportCardDraft = ""
    /// Lazy stacks recreate the support card. Seed the draft once so an
    /// unsaved line survives scrolling the card off screen and back.
    @State var didSeedSupportCardDraft = false
    /// Last saved support line the draft was synced from. Used when the lazy
    /// card is off screen and cannot observe `supportCardLine` itself.
    @State var lastSyncedSupportCardLine: String? = nil
    @State var showDiscretionAsk = false
    @State var discretionLockDraft = false
    @State var lastDraftDayKey = ""
    @State var showCustomizePage = false
    @State var greetingNameDraft = ""
    @State var selectedSharedOwnerID: String? = nil
    @State var isRefreshingShared = false

    var isPartnerOnlySupporter: Bool {
        cycleStore.isPartnerOnlySupporter(for: store.profile.userProfile)
    }

    var activePartnerSharedState: PartnerSharedAccessState {
        cycleStore.partnerSharedAccessState(selectedOwnerID: selectedSharedOwnerID)
    }

    var accent: Color {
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

    func supporterDigestAccent(_ phase: PartnerCycleDigest.SupportPhase) -> Color {
        switch phase {
        case .bleeding: return periodColor
        case .rebuilding: return Color.vitality
        case .winding: return Color.indigo
        case .notBleeding, .unknown: return Color.steel
        }
    }

    /// One color per cycle phase. Stages, the hero, the timeline and the
    /// flow dots all route through this so they always agree.
    func phaseColor(_ phase: MenstrualPhase) -> Color {
        Color(hex: phase.accentHex)
    }

    /// Period identity color (menstruation's own hue, not a status color).
    var periodColor: Color { phaseColor(.menstruation) }

    /// ARIA orb mood matched to the current cycle phase.
    var ariaPhaseMood: ARIAMood {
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
    func motion(_ animation: Animation = ForgeMotion.snappy, _ changes: () -> Void) {
        if reduceMotion {
            changes()
        } else {
            withAnimation(animation) { changes() }
        }
    }

    var expandTransition: AnyTransition {
        if reduceMotion { return AnyTransition.opacity }
        return AnyTransition.opacity.combined(with: .scale(scale: 0.97, anchor: .top))
    }

    /// Keeps the alert presentation binding out of the giant `body` expression.
    var saveErrorPresented: Binding<Bool> {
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
            .onChange(of: cycleStore.settings.supportCardLine) { old, new in
                syncSupportCardDraft(previousSaved: old, saved: new)
            }
            .onChange(of: cycleStore.partnerSettings) { _, _ in
                syncPartnerDrafts()
            }
            .onChange(of: initialPane) { _, newPane in
                if let newPane {
                    pane = isPartnerOnlySupporter ? .partner : newPane
                }
            }
    }

    /// Navigation chrome + presentation (sheets / dialogs / alert) broken out of `body`
    /// so the type checker doesn't time out on one enormous expression.
    var presentedRoot: some View {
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
                    lastSyncedPartnerName = partnerNameDraft
                    lastSyncedPartnerRel = partnerRelDraft
                    lastSyncedSupportRole = supportRole
                    didSeedPartnerDrafts = true
                    showAddPerson = false
                }
                .preferredColorScheme(.dark)
            }
            .onChange(of: cycleStore.selectedPersonId) { _, _ in
                syncPartnerDrafts(force: true)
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

    var navigatedRoot: some View {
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

    var rootStack: some View {
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                // Cards are direct children so the lazy stack can skip the
                // ones below the fold. Wrapping a pane in one `some View`
                // would mount the whole page on first paint.
                ForgeScreenStack(lazy: true) {
                    heroHeader
                    if !isPartnerOnlySupporter {
                        panePicker
                    }
                    if isPartnerOnlySupporter {
                        partnerOnlySupporterContent
                    } else {
                        switch pane {
                        case .me:
                            if !cycleStore.settings.enabled {
                                enableCard
                            } else if isColdStart {
                                coldStartContent
                            } else {
                                personalViewModeBar
                                switch cycleStore.personalViewMode {
                                case .aiPowered:
                                    aiPoweredViewContent
                                case .clinical:
                                    clinicalPrimaryLead
                                    clinicalPrimaryTrail
                                    meEnabledSecondary
                                }
                            }
                        case .partner:
                            partnerContent
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .forgeScreenBackground(accent: accent)

            if let modelToast {
                toastBanner(modelToast)
            }
        }
    }

    var isColdStart: Bool {
        cycleStore.settings.enabled
            && cycleStore.settings.lifeStage == .cycling
            && cycleStore.snapshot.lastPeriodStartDayKey == nil
            && cycleStore.snapshot.cyclesObserved == 0
    }

    var personalViewModeOptions: [ForgeSegmentOption<CyclePersonalViewMode>] {
        CyclePersonalViewMode.allCases.map {
            ForgeSegmentOption(value: $0, title: $0.label, icon: $0.icon)
        }
    }

    var personalViewModeBar: some View {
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
    var aiPoweredViewContent: some View {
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

    var ariaSimplifiedHeroCard: some View {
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
                ForgeVibeChip(label: forecast?.confidenceLabel ?? "\((snap.confidence * 100).forgeTruncatedInt)% confidence", energy: heroColor)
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
                            ?? "\(snap.cycleLengthMedian.forgeRoundedInt)d",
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

    func ariaQuickPromptChip(_ title: String, icon: String) -> some View {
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

    func expectedSignalsCard(_ signals: [CycleExpectedSymptomSignal]) -> some View {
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

    func expectedSignalRow(_ item: CycleExpectedSymptomSignal) -> some View {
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

    /// Owner-authored holistic Support card — single line, 280 chars, vaulted.
    /// Whole-person intent (`symptoms`/`flow`/`notes` stay vaulted) that travels
    /// in `PartnerCycleDigest` so male can grasp conversations ARIA has *and*
    /// things she didn't tell him directly — without auto-sharing a diary.
    /// Female keeps full snapshot (phase, scores, training) inside Cycle Health;
    /// this card is the only holistic line that leaves it, and workout listing
    /// never shows period phases.
    var supportCardComposer: some View {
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
            if let preview = (trimmedDraft.isEmpty ? nil : trimmedDraft) ?? cycleStore.settings.supportCardLine {
                Text("Partner will see: \"\(preview)\"")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }
            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                ForgeSecondaryButton(title: "Save card", accent: .indigo) {
                    cycleStore.updateSupportCard(supportCardDraft)
                    // The store collapses newlines and repeated spaces. Show
                    // the line that was actually saved.
                    supportCardDraft = cycleStore.settings.supportCardLine ?? ""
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
    var extraCareCard: some View {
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
    func actionRowLabel(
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

    var trainingPrescriptionCard: some View {
        CycleTrainingPrescriptionCard(prescription: cycleStore.trainingPrescription) {
            let rx = cycleStore.trainingPrescription
            store.openChat(with: "My goal is \(cycleStore.settings.lifestyleGoal.label). I'm in \(cycleStore.snapshot.phase.label). \(rx.headline) \(rx.volumeLine) Shape today's session.")
        }
    }

    /// Invite lives on Support. My cycle is the owner's log — not the place
    /// you send someone a share.
    var shareSupportCard: some View {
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
    var fertileScoreSection: some View {
        if let score = cycleStore.snapshot.fertileScore {
            FertileScoreCard(score: score, phase: cycleStore.snapshot.phase) {
                store.openChat(with: "My Fertile Score is \(score)/100 right now. What does that mean for training, readiness, and lifestyle timing today?")
            }
        }
    }

    @ViewBuilder
    var twwSection: some View {
        if cycleStore.settings.cycleGoal == .ttc,
           let tww = cycleStore.snapshot.twwDaysElapsed {
            TWWSectionCard(daysElapsed: tww) {
                store.openChat(with: "I'm on day \(tww) of my two-week wait. What should I know?")
            }
        }
    }

    func toastBanner(_ message: String) -> some View {
        ForgeToast(title: message, energy: accent)
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.bottom, FDS.Spacing.lg)
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity))
    }

    @ToolbarContentBuilder
    var cycleToolbar: some ToolbarContent {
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

    func handleAppear() {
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
        syncPartnerDrafts()
        privacyAccepted = cycleStore.settings.privacyAcknowledged
        greetingNameDraft = cycleStore.settings.personalGreetingName ?? ""
        if !didSeedSupportCardDraft {
            supportCardDraft = cycleStore.settings.supportCardLine ?? ""
            didSeedSupportCardDraft = true
        } else if supportCardDraft == (lastSyncedSupportCardLine ?? "") {
            supportCardDraft = cycleStore.settings.supportCardLine ?? ""
        }
        lastSyncedSupportCardLine = cycleStore.settings.supportCardLine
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

    /// Follow saved partner fields only when the drafts still match what was
    /// last loaded, or already match what was just saved. An in-progress
    /// name, label, or role stays put. Last-synced values move only when the
    /// drafts are refreshed, so a normalized save cannot leave them dirty.
    func syncPartnerDrafts(force: Bool = false) {
        let name = cycleStore.partnerSettings.partnerName
        let rel = cycleStore.partnerSettings.relationshipLabel
        let role = cycleStore.partnerSettings.resolvedRole
        let draftsMatchSaved = partnerNameDraft == name
            && partnerRelDraft == rel
            && supportRole == role
        let draftsUnchanged = partnerNameDraft == lastSyncedPartnerName
            && partnerRelDraft == lastSyncedPartnerRel
            && supportRole == lastSyncedSupportRole
        if force || !didSeedPartnerDrafts || draftsUnchanged || draftsMatchSaved {
            partnerNameDraft = name
            partnerRelDraft = rel
            supportRole = role
            didSeedPartnerDrafts = true
            lastSyncedPartnerName = name
            lastSyncedPartnerRel = rel
            lastSyncedSupportRole = role
        }
    }

    /// After Save, show the values the store kept. An empty relationship
    /// label becomes the role’s suggested label.
    func adoptSavedPartnerDrafts() {
        syncPartnerDrafts(force: true)
    }

    /// Follow a saved-line change only when the field still shows the line it
    /// was last synced from. An in-progress edit stays put.
    func syncSupportCardDraft(previousSaved: String?, saved: String?) {
        let previous = previousSaved ?? ""
        if !didSeedSupportCardDraft || supportCardDraft == previous || supportCardDraft == (lastSyncedSupportCardLine ?? "") {
            supportCardDraft = saved ?? ""
            didSeedSupportCardDraft = true
        }
        lastSyncedSupportCardLine = saved
    }

    func syncTodayDraftIfNeeded() {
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

    var discretionAskSheet: some View {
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

    func discretionOptionCard(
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

    func chooseDiscretion(_ mode: CycleDiscretionMode) {
        cycleStore.updateSettings {
            $0.discretionMode = mode
            $0.cycleLockEnabled = discretionLockDraft || mode == .stealth
            $0.discretionChosen = true
        }
        showDiscretionAsk = false
    }

    var heroEyebrow: String {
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

    var heroTitle: String {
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

    var heroSubtitle: String {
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

    var heroHeader: some View {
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

    var paneOptions: [ForgeSegmentOption<Pane>] {
        Pane.allCases.map { ForgeSegmentOption(value: $0, title: $0.label, icon: $0.icon) }
    }

    var panePicker: some View {
        ForgeSegmentedControl(paneOptions, selection: $pane, accent: accent)
    }

    // MARK: Enable self

    var isCyclePhysiologyProfile: Bool {
        store.profile.userProfile.biologicalSex?.cycleAutoEnabled == true
            || store.profile.userProfile.gender == .female
    }

    var enableCard: some View {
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

    func unlockCycleIfNeeded() {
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

    func showToast(_ msg: String, haptic: Bool = true) {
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

    func shortDate(_ key: String) -> String {
        CycleDayKey.shortDisplay(key)
    }
}
