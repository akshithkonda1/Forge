import SwiftUI
import UIKit
import ForgeCore

extension SettingsPageView {

    var aboutYouGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(
                "About you",
                subtitle: "Who you are, and the long-term context Forge uses."
            )
            SectionCard {
                settingsLink(
                    icon: "person.crop.circle",
                    iconColor: .ember,
                    label: "Edit profile",
                    trailingText: store.profile.userProfile.experienceLevel.label
                ) { showProfileEditor = true }

                SettingsHairline()
                settingsLink(
                    icon: "target",
                    iconColor: .ember,
                    label: "Goals",
                    trailingText: store.profile.userProfile.fitnessGoals.isEmpty
                        ? "Add"
                        : "\(store.profile.userProfile.fitnessGoals.count)"
                ) { showGoalsEditor = true }

                SettingsHairline()
                settingsLink(
                    icon: "heart.text.square",
                    iconColor: .steel,
                    label: "Health conditions",
                    trailingText: store.profile.userProfile.lifestyleProfile.healthConstraints.isEmpty
                        ? "None"
                        : "\(store.profile.userProfile.lifestyleProfile.healthConstraints.count)",
                    footnote: "Optional. On this iPhone unless you opt in."
                ) { showWhatIKnow = true }

                SettingsHairline()
                settingsLink(
                    icon: "pills.fill",
                    iconColor: .steel,
                    label: "Medicine & records",
                    trailingText: clinicalTrailingText,
                    footnote: MedicationPharmacy.shareWithAria
                        ? "ARIA may use names you save or type."
                        : "Private until you share medicine with ARIA."
                ) { store.openClinicalData() }

                SettingsHairline()
                settingsLink(
                    icon: "house.fill",
                    iconColor: .aurora,
                    label: "Cycle Health",
                    trailingText: "Open"
                ) { store.openCycleHealth() }

                SettingsHairline()
                settingsLink(
                    icon: "person.2.fill",
                    iconColor: .indigo,
                    label: "Cycle Support",
                    trailingText: "Partner"
                ) { store.openCycleHealth(pane: "partner") }
            }

            PeopleSettingsSection()
        }
    }

    var ariaCoachGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(
                "How ARIA should coach you",
                subtitle: "Tone, voice, and the plan she builds around."
            )
            SectionCard {
                settingsLink(
                    icon: "folder.fill",
                    iconColor: .ember,
                    label: "ARIA's memory",
                    footnote: "What ARIA remembers. Add or remove anything."
                ) { showWhatIKnow = true }

                SettingsHairline()
                settingsLink(
                    icon: "waveform.path.ecg",
                    iconColor: .ember,
                    label: "Your patterns",
                    footnote: "What ARIA learned, the evidence, and what it changed."
                ) { showPatterns = true }

                SettingsHairline()
                settingsLink(
                    icon: "face.smiling",
                    iconColor: .ember,
                    label: "ARIA personality",
                    trailingText: soul.config.blend.dominant.label,
                    footnote: "Coach, Friend, or Drill Sergeant. Next reply uses it."
                ) { showSoulPicker = true }

                SettingsHairline()
                settingsLink(
                    icon: "waveform",
                    iconColor: .ember,
                    label: "ARIA voice",
                    trailingText: voiceProfiles.selectedLabel,
                    footnote: "How she sounds. Next spoken reply uses it."
                ) { showVoicePicker = true }

                SettingsHairline()
                settingsLink(
                    icon: "person.fill",
                    iconColor: .ember,
                    label: "Coaching Style",
                    trailingText: store.profile.userProfile.coachingStyle.label,
                    footnote: store.profile.userProfile.coachingStyle.description
                ) { showCoachingStylePicker = true }

                SettingsHairline()
                settingsLink(
                    icon: "text.quote",
                    iconColor: .ember,
                    label: "Adaptive training model",
                    trailingText: store.profile.userProfile.coachingPersonality.displayLabel,
                    footnote: "In your words. Mindset and method only."
                ) { showCoachingPersonalityPicker = true }

                SettingsHairline()
                settingsLink(
                    icon: store.profile.userProfile.trainingTheme.icon,
                    iconColor: Color(hex: store.profile.userProfile.trainingTheme.accentHex),
                    label: "Training Theme",
                    trailingText: store.profile.userProfile.trainingTheme.label
                ) { showTrainingThemePicker = true }

                SettingsHairline()
                leadCoachBlock

                SettingsHairline()
                preferredTypesRow

                SettingsHairline()
                settingsLink(
                    icon: "dumbbell.fill",
                    iconColor: .ember,
                    label: "Training schedule",
                    trailingText: scheduleDays.isEmpty ? "Set days" : nil,
                    footnote: scheduleDays.isEmpty ? nil : scheduleDays
                ) { showScheduleEditor = true }

                SettingsHairline()
                settingsLink(
                    icon: store.profile.userProfile.trainingEquipment.icon,
                    iconColor: .steel,
                    label: "Gym and equipment",
                    trailingText: store.profile.userProfile.trainingEquipment.rawValue
                ) { showEquipmentPicker = true }

                SettingsHairline()
                settingsLink(
                    icon: "fork.knife",
                    iconColor: .amber,
                    label: "Nutrition targets",
                    trailingText: nutritionTargetsAreCustom ? "Custom" : "Recommended"
                ) { showNutritionTargetsEditor = true }

                SettingsHairline()
                toggleRow(
                    icon: "fork.knife",
                    iconColor: .amber,
                    label: "Metabolic Health",
                    isOn: Binding(
                        get: { store.profile.metabolicHealthEnabled },
                        set: { store.profile.metabolicHealthEnabled = $0 }
                    )
                )
                rowFootnote("Meals ↔ glucose plus Apple Watch estimates. Turn it off to hide Metabolic everywhere.")
            }
        }
    }

    /// Lead coach: a standard row, its explanation, then the pin chips at the row inset.
    var leadCoachBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(
                icon: "person.2.fill",
                iconColor: .ember,
                label: "Lead coach",
                trailingText: store.chat.pinnedCoachAgent?.label ?? "Auto"
            )
            .accessibilityElement(children: .combine)

            rowFootnote(
                "ARIA spawns as many specialists as the question needs — one live call, the rest in parallel on this phone. Pin one to lead, or leave Auto."
            )

            ariaRunBlock

            debugCoachModeBlock

            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                coachPinChip(nil, title: "Auto")
                // Same roster as the chat pin row: the five tracked modes plus
                // Cycle, not .allCases (which would also offer a redundant
                // direct pin to .aria -- "Auto" already covers that).
                ForEach(AriaCoachAgent.trackedModes + [.cycle]) { agent in
                    if AriaCoachAgentRouter.isAvailable(
                        agent,
                        context: AriaCoachAgentRouter.context(pinned: store.chat.pinnedCoachAgent)
                    ) {
                        coachPinChip(agent, title: agent.label)
                    }
                }
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.bottom, ForgeLayout.rowGap)
            .accessibilityElement(children: .contain)
        }
    }

    /// Where ARIA thinks: Auto, On this phone, or Cloud, plus any planned
    /// offline stretch. Shipped in every build; safety stays on this phone
    /// whichever is picked.
    var ariaRunBlock: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("Where ARIA thinks")
                .font(HomeType.label)
                .foregroundStyle(Color.textSecondary)
            ForEach(AriaRunPreference.allCases) { choice in
                Button {
                    AriaOfflineStore.shared.update { $0.preference = choice }
                    ariaRunPreference = choice
                    AriaOperatingMode.refresh()
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.label)
                                .font(HomeType.body)
                                .foregroundStyle(Color.textPrimary)
                            Text(choice.detail)
                                .font(HomeType.micro)
                                .foregroundStyle(Color.textSecondary)
                        }
                        Spacer()
                        if ariaRunPreference == choice {
                            Image(systemName: "checkmark")
                                .font(ForgeType.caption)
                                .foregroundStyle(Color.paper)
                        }
                    }
                    .frame(minHeight: ForgeUX.minTap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(ariaRunPreference == choice ? .isSelected : [])
            }
            if let window = offlineWindow {
                Text("Offline \(window.spokenSpan)\(window.reason.map { " · \($0)" } ?? "")")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textSecondary)
                Button("End offline stretch now") {
                    AriaOfflineStore.shared.update { $0.closeWindow() }
                    offlineWindow = nil
                    AriaOperatingMode.refresh()
                    Task { await AriaService.shared.sendOfflineRecapIfDue() }
                }
                .font(HomeType.label)
                .foregroundStyle(Color.textSecondary)
                .frame(minHeight: ForgeUX.minTap)
            } else {
                Text("Going somewhere without signal? Tell ARIA the dates in chat and she'll plan those days before you go.")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, FDS.Spacing.sm)
        .onAppear {
            let state = AriaOfflineStore.shared.update { $0.closeWindowIfOver(today: AriaOfflineDay.string(Date())) }
            ariaRunPreference = state.preference
            offlineWindow = state.window
        }
    }

    @ViewBuilder
    var debugCoachModeBlock: some View {
        #if DEBUG
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("ARIA coach mode")
                .font(HomeType.label)
                .foregroundStyle(Color.textSecondary)
            Text(AriaOperatingMode.current.badge)
                .font(HomeType.micro)
                .foregroundStyle(Color.textSecondary)
            ForEach(AriaOperatingMode.selectableCases) { mode in
                Button {
                    AriaOperatingMode.setOverride(mode)
                } label: {
                    HStack {
                        Text(mode.settingsLabel)
                            .font(HomeType.body)
                            .foregroundStyle(Color.textPrimary)
                        Spacer()
                        if AriaOperatingMode.current == mode {
                            Image(systemName: "checkmark")
                                .font(ForgeType.caption)
                                .foregroundStyle(Color.paper)
                        }
                    }
                    .frame(minHeight: ForgeUX.minTap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("Reset to auto") {
                AriaOperatingMode.setOverride(nil)
            }
            .font(HomeType.label)
            .foregroundStyle(Color.textSecondary)
            .frame(minHeight: ForgeUX.minTap)
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.bottom, FDS.Spacing.md)
        #endif
    }

    var dataAndPrivacyGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(
                "Your data & privacy",
                subtitle: "What stays on this iPhone, and what ARIA may use."
            )
            SectionCard {
                appleHealthRows

                SettingsHairline()
                toggleRow(
                    icon: "pills.fill",
                    iconColor: .steel,
                    label: "Share medicine with ARIA",
                    isOn: Binding(
                        get: { MedicationPharmacy.shareWithAria },
                        set: { value in
                            MedicationPharmacy.shareWithAria = value
                            AriaContextStore.shared.applyMedicationLayer()
                            store.objectWillChange.send()
                        }
                    )
                )
                rowFootnote("Off by default. ARIA only sees medicine names you save or type after you turn this on — never a dose, and never a diagnosis.")

                SettingsHairline()
                settingsLink(
                    icon: "lock.shield.fill",
                    iconColor: .steel,
                    label: "ARIA data permissions",
                    trailingText: "Manage"
                ) { showDataPermissions = true }

                SettingsHairline()
                settingsLink(
                    icon: "list.bullet.rectangle",
                    iconColor: .ember,
                    label: "See my data",
                    trailingText: "ARIA + health",
                    hint: "Opens ARIA's learnings and health data without deleting the account"
                ) { showMyData = true }

                SettingsHairline()
                settingsLink(
                    icon: "arrow.counterclockwise",
                    iconColor: .ember,
                    label: "Restore from your file",
                    footnote: "Bring back the file you saved when you left, or delete the copy kept here."
                ) { showRestore = true }

                SettingsHairline()
                settingsLink(
                    icon: "square.and.arrow.up",
                    iconColor: .ember,
                    label: "Export my data",
                    trailingText: "JSON",
                    hint: "Opens your data file"
                ) { showDataExport = true }

                SettingsHairline()
                settingsLink(
                    icon: "doc.text.fill",
                    iconColor: .textSecondary,
                    label: "Privacy Policy",
                    trailingText: "On this iPhone",
                    showChevron: true,
                    hint: "Opens the privacy policy"
                ) {
                    showLocalPrivacy = true
                }
            }
            ingestErrorBanner

            cyclePrivacyGroup
            LifeContextSettingsSection()
        }
    }

    var preferredTypesRow: some View {
        let types = store.profile.userProfile.preferredWorkouts
        return Button { showWorkoutsEditor = true } label: {
            VStack(alignment: .leading, spacing: 0) {
                SettingsRow(
                    icon: "square.grid.2x2.fill",
                    iconColor: .ember,
                    label: "Preferred Types",
                    showChevron: true
                )
                if types.isEmpty {
                    rowFootnote("Tap to choose the sessions you actually do.")
                } else {
                    ForgeFlowLayout {
                        ForEach(types) { type in
                            ForgeChip(label: type.label)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, SettingsMetrics.labelInset)
                    .padding(.trailing, SettingsMetrics.rowInset)
                    .padding(.bottom, FDS.Spacing.md)
                }
            }
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityHint("Opens Preferred Types")
    }

    var preferencesGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(
                "Preferences",
                subtitle: "Notifications, units, devices, and how the page should feel."
            )
            SectionCard {
                toggleRow(
                    icon: "moon.fill",
                    iconColor: .steel,
                    label: "Quiet mode",
                    isOn: Binding(
                        get: { store.profile.quietMode },
                        set: { store.setQuietMode($0) }
                    )
                )
                SettingsHairline()
                toggleRow(
                    icon: "figure.run",
                    iconColor: .ember,
                    label: "Workout reminders",
                    isOn: notificationBinding(\.workoutReminders)
                )
                SettingsHairline()
                toggleRow(
                    icon: "text.bubble",
                    iconColor: .aurora,
                    label: "ARIA proactive briefs",
                    isOn: Binding(
                        get: { store.profile.briefNotificationsEnabled },
                        set: { store.setBriefNotificationsEnabled($0) }
                    )
                )
                briefTimeRows
                SettingsHairline()
                settingsLink(
                    icon: "calendar.badge.clock",
                    iconColor: .ember,
                    label: "Weekly ARIA evaluation",
                    trailingText: weeklyReview.isDue ? "Due" : "Done"
                ) { weeklyReview.showSheet = true }

                SettingsHairline()
                toggleRow(
                    icon: "heart.fill",
                    iconColor: .steel,
                    label: "Sleep alerts",
                    isOn: notificationBinding(\.recoveryAlerts)
                )
                SettingsHairline()
                toggleRow(
                    icon: "calendar",
                    iconColor: .textSecondary,
                    label: "Weekly summary",
                    isOn: notificationBinding(\.weeklySummary)
                )
                SettingsHairline()
                toggleRow(
                    icon: "drop.fill",
                    iconColor: .steel,
                    label: "Lifestyle reminders",
                    isOn: notificationBinding(\.lifestyleReminders)
                )
                SettingsHairline()
                toggleRow(
                    icon: "moon.zzz.fill",
                    iconColor: .steel,
                    label: "Quiet week",
                    isOn: notificationBinding(\.sleepQuietWeek)
                )
                rowFootnote("Mutes sleep nudge urgency. Still shows one tonight move — never more than two nudges a day.")

                SettingsHairline()
                unitsBlock

                SettingsHairline()
                settingsLink(
                    icon: "accessibility",
                    iconColor: .steel,
                    label: "Accessibility",
                    trailingText: "iOS",
                    footnote: "Dynamic Type and Reduce Motion follow iPhone Settings. Forge does not change type size on its own."
                ) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }

            sectionHeader("Connected devices")
            SectionCard {
                Color.clear.frame(width: 0, height: 0).hidden().id(catalogRevision)
                connectedDeviceRows
                SettingsHairline()
                settingsLink(
                    icon: "plus",
                    iconColor: .ember,
                    label: "Browse compatible devices"
                ) { showDevicesSheet = true }

                SettingsHairline()
                settingsLink(
                    icon: "rectangle.on.rectangle.badge.gearshape",
                    iconColor: .steel,
                    label: "Customize StandBy face"
                ) { showStandBySheet = true }

                SettingsHairline()
                WatchStreamMonitorRow { showWatchStreamSheet = true }
            }

            sectionHeader(
                "Pages",
                subtitle: "Open a room when you need to log or override."
            )
            ForgeExploreDestinationsGrid()
        }
    }

    var unitsBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(
                icon: "ruler",
                iconColor: .steel,
                label: "Units",
                trailingText: store.profile.userProfile.measurementSystem.label
            )
            ForgeSegmentedControl(
                MeasurementSystem.allCases.map { ForgeSegmentOption(value: $0, title: $0.label) },
                selection: Binding(
                    get: { store.profile.userProfile.measurementSystem },
                    set: { store.updateProfile(measurementSystem: $0) }
                ),
                accent: .steel,
                bleed: SettingsMetrics.rowInset
            )
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.top, FDS.Spacing.xs)
            Text("Weight and height on You. Stored as kg and cm on this iPhone.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsMetrics.rowInset)
                .padding(.top, ForgeLayout.rowGap)
                .padding(.bottom, FDS.Spacing.md)
        }
    }

    @ViewBuilder
    var connectedDeviceRows: some View {
        if store.profile.userProfile.connectedDevices.isEmpty {
            ForgeEmptyNote(
                title: "No devices yet.",
                message: "Browse the library — LARQ, Oura, Garmin, Watch and more.",
                systemImage: "link.badge.plus",
                tint: .steel
            )
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, FDS.Spacing.md)
        } else {
            let ids = HealthDeviceCatalog.migrateStoredIDs(store.profile.userProfile.connectedDevices)
            ForEach(Array(ids.enumerated()), id: \.element) { idx, raw in
                if idx > 0 { SettingsHairline() }
                connectedDeviceRow(raw)
            }
        }
    }

    func connectedDeviceRow(_ raw: String) -> some View {
        Button { showDevicesSheet = true } label: {
            SettingsDeviceRow(
                device: HealthDeviceCatalog.device(matching: raw),
                fallbackName: raw,
                live: store.health.healthKitLive
            )
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityHint("Opens your devices")
    }

    @ViewBuilder
    var appleHealthRows: some View {
        SettingsRow(
            icon: "heart.text.square.fill",
            iconColor: store.health.healthKitLive ? Color.vitality : Color.warning,
            label: "Apple Health",
            trailingText: store.health.isHealthKitPulling
                ? "Pulling…"
                : (store.health.healthKitLive ? "Connected" : "Offline")
        ) {
            if store.health.isHealthKitPulling {
                ProgressView().controlSize(.mini)
            }
        }
        .accessibilityElement(children: .combine)

        SettingsHairline()
        settingsLink(
            icon: "arrow.triangle.2.circlepath",
            iconColor: .ember,
            label: store.health.healthKitLive ? "Resync Apple Health" : "Reconnect Apple Health",
            trailingText: "Now",
            hint: "Pulls your latest Apple Health data"
        ) {
            Task {
                await store.reconnectHealthKit()
                ForgeHaptics.play(store.health.healthKitLive ? .success : .warning)
            }
        }

        SettingsHairline()
        staticRow(
            icon: "calendar.badge.clock",
            iconColor: .steel,
            label: "Cycle quiet sync",
            trailingText: "Weekly"
        )
    }

    @ViewBuilder
    var ingestErrorBanner: some View {
        if let ingestError = store.health.lastLifeIngestError, !ingestError.isEmpty {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(HomeType.label)
                    .foregroundStyle(Color.warning)
                    .accessibilityHidden(true)
                Text(ingestError)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .forgeContentCard(tint: .warning, padding: ForgeLayout.compactCardPadding)
            .padding(.top, ForgeLayout.rowGap)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ingestError)
        }
    }

    // Cycle privacy (Home opens the full Cycle surface)
    var cyclePrivacyGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Cycle privacy")
            SectionCard {
                cycleVaultBlock
                SettingsHairline()
                discretionBlock
                SettingsHairline()
                toggleRow(
                    icon: "faceid",
                    iconColor: .ember,
                    label: "Lock Cycle Health",
                    isOn: Binding(
                        get: { cycleStore.settings.cycleLockEnabled
                            || cycleStore.settings.discretionMode == .stealth },
                        set: { v in cycleStore.updateSettings { $0.cycleLockEnabled = v } }
                    )
                )
                SettingsHairline()
                toggleRow(
                    icon: "eye.fill",
                    iconColor: .ember,
                    label: "ARIA reads cycle on this iPhone",
                    isOn: Binding(
                        get: { cycleStore.settings.shareWithAria },
                        set: { v in cycleStore.updateSettings { $0.shareWithAria = v } }
                    )
                )
                SettingsHairline()
                staticRow(
                    icon: "chart.line.uptrend.xyaxis",
                    iconColor: .ember,
                    label: "Prediction accuracy",
                    trailingText: predictionAccuracyText
                )
                SettingsHairline()
                toggleRow(
                    icon: "scope",
                    iconColor: .aurora,
                    label: "High-accuracy mode",
                    isOn: Binding(
                        get: { cycleStore.settings.highAccuracyMode },
                        set: { v in cycleStore.updateSettings { $0.highAccuracyMode = v } }
                    )
                )
            }
        }
    }

    var cycleVaultBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(
                icon: "lock.shield.fill",
                iconColor: .vitality,
                label: "Cycle Vault",
                trailingText: cycleStore.vaultSaveError == nil ? "Sealed" : "Retry"
            )
            .accessibilityElement(children: .combine)
            if let err = cycleStore.vaultSaveError {
                Button {
                    cycleStore.persistVault()
                } label: {
                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        Text(err)
                            .font(HomeType.body)
                            .foregroundStyle(Color.danger)
                            .forgeWrapping()
                        Text("Try again")
                            .font(HomeType.label)
                            .foregroundStyle(Color.ember)
                    }
                    .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                    .padding(.leading, SettingsMetrics.labelInset)
                    .padding(.trailing, SettingsMetrics.rowInset)
                }
                .buttonStyle(SettingsRowButtonStyle())
                .accessibilityHint("Tries saving the vault again")
            }
        }
    }

    var discretionBinding: Binding<CycleDiscretionMode> {
        Binding(
            get: { cycleStore.settings.discretionMode },
            set: { mode in cycleStore.updateSettings { $0.discretionMode = mode } }
        )
    }

    var discretionOptions: [ForgeSegmentOption<CycleDiscretionMode>] {
        CycleDiscretionMode.allCases.map { mode in
            ForgeSegmentOption(value: mode, title: mode.label)
        }
    }

    var discretionBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(
                icon: "eye.slash.fill",
                iconColor: .steel,
                label: "Discretion mode"
            )
            ForgeSegmentedControl(
                discretionOptions,
                selection: discretionBinding,
                accent: .steel,
                bleed: SettingsMetrics.rowInset
            )
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.top, FDS.Spacing.xs)
            Text(cycleStore.settings.discretionMode.detail)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsMetrics.rowInset)
                .padding(.top, ForgeLayout.rowGap)
                .padding(.bottom, FDS.Spacing.md)
        }
    }

    var predictionAccuracyText: String {
        if let mae = cycleStore.accuracyReport.maeDays {
            return String(format: "MAE %.1fd", mae)
        }
        return "Learning"
    }

    @ViewBuilder
    var briefTimeRows: some View {
        if store.profile.briefNotificationsEnabled {
            SettingsHairline()
            briefTimeRow(
                icon: "sunrise.fill",
                iconColor: Color.amber,
                label: "Morning brief",
                hour: $briefSettings.morningHour,
                minute: $briefSettings.morningMinute
            )
            SettingsHairline()
            briefTimeRow(
                icon: "sunset.fill",
                iconColor: Color.indigo,
                label: "Evening brief",
                hour: $briefSettings.eveningHour,
                minute: $briefSettings.eveningMinute
            )
        }
    }

    var accountKind: String {
        if store.session.authProvider == LocalDeviceAccount.provider { return "On this iPhone" }
        return store.session.authProvider.isEmpty ? "Session" : store.session.authProvider.capitalized
    }

    var accountGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Account")
            SectionCard {
                staticRow(
                    icon: "person.crop.circle.fill",
                    iconColor: .ember,
                    label: store.session.authEmail.isEmpty ? "Signed in" : store.session.authEmail,
                    trailingText: accountKind
                )
                SettingsHairline()
                staticRow(
                    icon: "checkmark.shield.fill",
                    iconColor: .vitality,
                    label: "Session",
                    trailingText: store.session.isAuthenticated ? "Active" : "None"
                )
                SettingsHairline()
                staticRow(
                    icon: "clock.arrow.circlepath",
                    iconColor: .steel,
                    label: cloudLive ? "Last sync" : "Last Health refresh",
                    trailingText: lastSyncText
                )
                SettingsHairline()
                settingsLink(
                    icon: "doc.plaintext.fill",
                    iconColor: .textSecondary,
                    label: "Terms & Conditions",
                    trailingText: "Local-first"
                ) { showTermsSheet = true }
                SettingsHairline()
                settingsLink(
                    icon: "creditcard.fill",
                    iconColor: .textSecondary,
                    label: "Subscription",
                    trailingText: "Ask ARIA"
                ) {
                    store.openChat(
                        with: "When can I subscribe to Forge? What does membership include?",
                        voice: false
                    )
                }
                SettingsHairline()
                settingsLink(
                    icon: "questionmark.circle.fill",
                    iconColor: .textSecondary,
                    label: "Help & Support",
                    trailingText: "Email us",
                    hint: "Opens a pre-addressed email"
                ) { openSupportEmail() }
                SettingsHairline()
                settingsLink(
                    icon: "info.circle.fill",
                    iconColor: .textSecondary,
                    label: "About Forge",
                    trailingText: ForgeAppInfo.shortVersion
                ) { showAbout = true }
                SettingsHairline()
                settingsLink(
                    icon: "text.bubble",
                    iconColor: .aurora,
                    label: "Meet ARIA again",
                    hint: "Replays the ARIA introduction"
                ) { store.replayAriaUseOnboarding() }
                SettingsHairline()
                settingsLink(
                    icon: "square.grid.2x2",
                    iconColor: .vitality,
                    label: "Replay the tour",
                    hint: "Shows a short card on each screen as you use it. Skip anytime."
                ) { store.replayMosaicTutorial() }
                if showsBackendURL {
                    SettingsHairline()
                    settingsLink(
                        icon: "server.rack",
                        iconColor: .steel,
                        label: "ARIA backend URL",
                        trailingText: "Bedrock"
                    ) { showBackendURL = true }
                }
            }
        }
    }

    var cloudLive: Bool {
        ForgeAuthClient.shared.config.awsLiveEnabled
    }

    var showsBackendURL: Bool {
        #if DEBUG
        true
        #else
        cloudLive
        #endif
    }

    var lastSyncText: String {
        let at = cloudLive
            ? (store.health.lastCloudSyncAt ?? store.health.lastMetricsRefresh)
            : store.health.lastMetricsRefresh
        if let at {
            return at.formatted(date: .omitted, time: .shortened)
        }
        return "Not yet"
    }

    // Log Out: the last, quietest group. Confirmation dialog fires the destructive haptic.
    var logOutButton: some View {
        ForgeSecondaryButton(
            title: "Log Out",
            icon: "rectangle.portrait.and.arrow.right",
            accent: Color.danger
        ) {
            confirmSignOut = true
        }
        .accessibilityHint("Asks you to confirm before logging out")
        .padding(.top, SettingsMetrics.sectionTop)
    }

    var deleteAccountButton: some View {
        ForgeSecondaryButton(
            title: "Delete my account",
            icon: "trash",
            accent: Color.danger
        ) {
            showDeparture = true
        }
        .accessibilityHint("Opens your options. You can save an encrypted file first, or just delete.")
        .padding(.top, ForgeLayout.rowGap)
    }

    // MARK: - Row builders
}
