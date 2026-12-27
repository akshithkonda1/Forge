import SwiftUI
import LocalAuthentication
import ForgeCore

extension MenstrualHealthView {

    @ViewBuilder
    var coldStartContent: some View {
        phaseOrbitCard
        coldStartCard
        quickLogCard
        sexualHealthCard
        Group {
            settingsCard
            disclaimerFooter
        }
    }

    var coldStartCard: some View {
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

    func coldStartChip(_ title: String, daysAgo: Int) -> some View {
        ForgeChipButton(label: title, energy: periodColor) {
            if let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) {
                coldStartDate = date
                logColdStart(on: CycleDayKey.key(for: date))
            }
        }
    }

    func logColdStart(on dayKey: String) {
        cycleStore.logPeriodStart(on: dayKey, flow: selectedFlow == .none ? .medium : selectedFlow)
        cycleStore.refresh(from: store)
        cycleStore.refreshAnalyst(lastAction: "period_started")
        showToast("Start logged · \(shortDate(dayKey))", haptic: false)
        pulseHeroRing()
    }

    var quickLogCard: some View {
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

    var quickLogBody: some View {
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

    func quickLogGroup<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text(label)
                .forgeSectionLabel()
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    var bbtRow: some View {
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
    var leadSymptoms: [CycleSymptom] {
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
    var visibleSymptoms: [CycleSymptom] {
        let lead = leadSymptoms
        let rest = CycleSymptom.allCases.filter { !lead.contains($0) }
        if showAllSymptoms { return lead + rest }
        return lead + rest.filter { selectedSymptoms.contains($0) }
    }

    var symptomGrid: some View {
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

    var flowOptions: [ForgeSegmentOption<MenstrualFlowLevel>] {
        [MenstrualFlowLevel.none, .spotting, .light, .medium, .heavy].map {
            ForgeSegmentOption(value: $0, title: $0.label)
        }
    }

    func flowSelector(selection: Binding<MenstrualFlowLevel>, accent: Color) -> some View {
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

    func saveToday() {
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
}
