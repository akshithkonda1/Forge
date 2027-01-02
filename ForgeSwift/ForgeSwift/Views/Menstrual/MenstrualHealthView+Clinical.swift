import SwiftUI
import LocalAuthentication
import ForgeCore

extension MenstrualHealthView {

    @ViewBuilder
    var clinicalViewContent: some View {
        meEnabledPrimary
        meEnabledSecondary
    }

    var clinicalPredictiveCard: some View {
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

    var customizeEntryCard: some View {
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

    var customizePageSheet: some View {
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
    var meEnabledPrimary: some View {
        // Kept for call sites that still want the clinical lead as one block.
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            clinicalPrimaryLead
            clinicalPrimaryTrail
        }
    }

    @ViewBuilder
    var clinicalPrimaryLead: some View {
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
    }

    @ViewBuilder
    var clinicalPrimaryTrail: some View {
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
    var meEnabledSecondary: some View {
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

    /// The end-to-end arc of the current cycle: bleed → post-period → fertile → pre-menstrual.
    /// Its one episode control (start or finish) is the pane's primary action,
    /// and it is not repeated anywhere further down the page.
    var cycleStageCard: some View {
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
    func stageFactsSection(snap: MenstrualCycleSnapshot) -> some View {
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

    func nextPeriodValue(next: CyclePredictionRange, daysUntil: Int?) -> String {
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
    func pulseHeroRing() {
        guard !reduceMotion else { return }
        heroEventGlow = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            heroEventGlow = false
        }
    }

    var periodFinishedButton: some View {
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

    var periodStartButton: some View {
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

    /// Each stage takes its phase's own color so stages and phases agree.
    func stageColor(_ stage: CycleStage) -> Color {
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
    func cycleTimeline(snap: MenstrualCycleSnapshot, stage: CycleStage) -> some View {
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
        if let d = snap.dayInCycle { parts.append("day \(d) of about \(length.forgeTruncatedInt)") }
        parts.append("period about \(periodDays.forgeTruncatedInt) days")
        if let range = fertileRange {
            parts.append("fertile window days \(range.lowerBound.forgeTruncatedInt + 1) to \(range.upperBound.forgeTruncatedInt)")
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
                Text("Day \(length.forgeTruncatedInt)")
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

    func timelineLegendDot(color: Color, label: String) -> some View {
        HStack(spacing: FDS.Spacing.xs) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
        }
    }

    func timelineTrack(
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

    func timelineBand(from start: Double, to end: Double, length: Double, width: CGFloat, color: Color) -> some View {
        let x = max(0, CGFloat(start / length) * width)
        let w = min(max(4, CGFloat((end - start) / length) * width), max(4, width - x))
        return Capsule()
            .fill(color.opacity(0.85))
            .frame(width: w, height: 8)
            .offset(x: x)
    }

    func stageFact(icon: String, label: String, value: String, color: Color) -> some View {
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
    func conditionCard(_ condition: CycleCondition) -> some View {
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

    var accuracyCard: some View {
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

    func accuracyStats(report: CycleAccuracyReport) -> some View {
        ForgeStatGrid(columns: 3) {
            ForgeStatTile(
                label: "MAE",
                value: report.maeDays.map { String(format: "%.1fd", $0) } ?? "—",
                energy: Color.vitality
            )
            ForgeStatTile(
                label: "±1 DAY",
                value: report.withinOneDayRate.map { "\(($0 * 100).forgeTruncatedInt)%" } ?? "—",
                energy: Color.aurora
            )
            ForgeStatTile(
                label: "±2 DAY",
                value: report.withinTwoDayRate.map { "\(($0 * 100).forgeTruncatedInt)%" } ?? "—",
                energy: Color.steel
            )
            ForgeStatTile(
                label: "SAMPLES",
                value: "\(report.sampleCount)",
                energy: Color.ember
            )
            ForgeStatTile(
                label: "PERIOD CONF",
                value: "\((cycleStore.snapshot.periodTimingConfidence * 100).forgeTruncatedInt)%",
                energy: Color.steel
            )
            ForgeStatTile(
                label: "OVU CONF",
                value: "\((cycleStore.snapshot.ovulationConfidence * 100).forgeTruncatedInt)%",
                energy: Color.aurora
            )
        }
    }

    /// The part of the accuracy card behind "How we score this".
    func accuracyMethodDetail(report: CycleAccuracyReport, eval: CycleDataEvaluation) -> some View {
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
    var forecastTrail: some View {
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

    func forecastTrailRow(_ rec: CycleForecastRecord) -> some View {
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
    var analystHeader: some View {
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

    var ariaAnalystCard: some View {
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

    func analystBlock(_ title: String, _ body: String) -> some View {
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

    var highAccuracyCueCard: some View {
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

    var predictionFeedbackCard: some View {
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

    /// The pane's one hero: phase ring with the cycle day, the phase eyebrow,
    /// a three-stat strip and today's training note.
    var phaseOrbitCard: some View {
        let snap = cycleStore.snapshot
        let heroColor = phaseColor(snap.phase)
        let ringSize = ForgeLayout.scaledCap(orbitRingSize, base: 168)
        let percent = (cycleProgress(snap) * 100).forgeRoundedInt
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
                        value: "\((snap.confidence * 100).forgeTruncatedInt)%",
                        energy: heroColor
                    )
                    ForgeStatTile(
                        label: "CYCLE",
                        value: "\(snap.cycleLengthMedian.forgeRoundedInt)d",
                        energy: Color.steel
                    )
                    ForgeStatTile(
                        label: "PERIOD",
                        value: "~\(snap.periodLengthMedian.forgeRoundedInt)d",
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

    func orbitCenter(snap: MenstrualCycleSnapshot, color: Color) -> some View {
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

    func orbitAccessibilityLabel(_ snap: MenstrualCycleSnapshot) -> String {
        let day = snap.dayInCycle.map { "Day \($0)" } ?? "Day not known yet"
        return "\(day), \(snap.displayTitle), confidence \((snap.confidence * 100).forgeTruncatedInt) percent"
    }

    func cycleProgress(_ snap: MenstrualCycleSnapshot) -> CGFloat {
        guard let day = snap.dayInCycle else { return 0.08 }
        let len = max(21, min(45, snap.cycleLengthMedian))
        return min(0.98, CGFloat(day) / CGFloat(len))
    }

    // MARK: Day strip

    var dayStrip: some View {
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

    var monthCalendarCard: some View {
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

    var symptomPatternCard: some View {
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

    func monthDay(_ key: String) -> some View {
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

    func shiftCalendarMonth(_ delta: Int) {
        if let next = CycleDayKey.calendar.date(byAdding: .month, value: delta, to: calendarMonth) {
            calendarMonth = next
        }
    }

    func monthCells(for monthStart: Date, calendar: Calendar) -> [String?] {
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

    func recentDayKeys() -> [String] {
        (0..<14).reversed().compactMap { offset in
            guard let d = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) else { return nil }
            return CycleDayKey.key(for: d)
        }
    }

    func dayCell(_ key: String) -> some View {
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

    func dayCellAccessibilityLabel(key: String, dayNum: String, isToday: Bool) -> String {
        let date = CycleDayKey.date(from: key)
        let spoken = date?.formatted(.dateTime.month(.wide).day()) ?? "Day \(dayNum)"
        return isToday ? "Today, \(spoken)" : spoken
    }

    func dayCellAccessibilityValue(flow: MenstrualFlowLevel, symptoms: [CycleSymptom]) -> String {
        var parts: [String] = []
        parts.append(flow.isBleeding || flow == .none ? "\(flow.label) flow" : flow.label)
        if !symptoms.isEmpty {
            parts.append(symptoms.map(\.label).joined(separator: ", "))
        }
        return parts.joined(separator: ". ")
    }

    func openDayEditor(key: String) {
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
    func flowDotColor(_ flow: MenstrualFlowLevel) -> Color {
        switch flow {
        case .heavy: return periodColor
        case .medium: return periodColor.opacity(0.78)
        case .light: return periodColor.opacity(0.56)
        case .spotting: return periodColor.opacity(0.36)
        default: return Color.trackFill
        }
    }

    // MARK: Predictions

    var predictionGrid: some View {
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
    func ovulationMethodLabel(_ method: String?) -> String {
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

    func fertileWindowRow(start: Int, end: Int, irregular: Bool) -> some View {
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

    func predictionTile(icon: String, title: String, value: String, sub: String, color: Color) -> some View {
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

    var historyCard: some View {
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
    var historyRows: some View {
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

    func historyRow(_ log: CycleDayLog) -> some View {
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

    var insightsCard: some View {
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

    var ariaCoachCard: some View {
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

    var sexualHealthCard: some View {
        SexualHealthEntryCard(
            store: store,
            cycleStore: cycleStore
        )
    }

    /// Toggle with a status title and an optional body subtitle.
    func settingToggle(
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

    var settingsCard: some View {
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

    var settingsToggles: some View {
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

    var discretionControl: some View {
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

    var settingsRows: some View {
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

    var flowLevels: [MenstrualFlowLevel] {
        [MenstrualFlowLevel.none, .spotting, .light, .medium, .heavy]
    }

    /// Five segments truncate their labels as text grows, so larger sizes use a menu.
    @ViewBuilder
    var dayEditorFlowPicker: some View {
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

    var dayEditorPainTint: Color {
        switch editPain {
        case ...0: return Color.textTertiary
        case 1...3: return Color.steel
        case 4...6: return Color.ember
        default: return ForgeProgressChrome.miss
        }
    }

    var dayEditorSheet: some View {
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
                                set: { editPain = ($0).forgeRoundedInt }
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

    func saveDayEdit() {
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

    var privacyShieldBanner: some View {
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

    var disclaimerFooter: some View {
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
}
