import SwiftUI
import UIKit
import ForgeCore

private enum ForgeLegalConfig {
    /// Public page. GitHub Pages serves `docs/privacy.html` after the
    /// privacy-pages workflow is the Pages source. Settings shows the
    /// in-app sections from ForgePrivacyPolicy on the phone.
    static let privacyPolicyURLString = "https://akshithkonda1.github.io/Forge/privacy.html"
    static var privacyPolicyURL: URL? { URL(string: privacyPolicyURLString) }
}

struct SettingsPageView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openURL) private var openURL
    @ObservedObject private var health = HealthKitManager.shared

    @State private var ariaRunPreference: AriaRunPreference = AriaOfflineStore.shared.state.preference
    @State private var offlineWindow: AriaOfflineWindow? = AriaOfflineStore.shared.state.window
    @State private var showDevicesSheet = false
    @State private var showStandBySheet = false
    @State private var showWatchStreamSheet = false
    @State private var catalogRevision = 0
    @State private var showWhatIKnow = false
    @State private var showPatterns = false
    @State private var showPrivacyLog = false
    @State private var showProfileEditor = false
    @State private var showCoachingStylePicker = false
    @State private var showCoachingPersonalityPicker = false
    @State private var showSoulPicker = false
    @State private var showVoicePicker = false
    @State private var showTrainingThemePicker = false
    @State private var showNutritionTargetsEditor = false
    @State private var showTermsSheet = false
    @State private var showDataPermissions = false
    @State private var showGoalsEditor = false
    @State private var showScheduleEditor = false
    @State private var showEquipmentPicker = false
    @State private var showWorkoutsEditor = false
    @State private var showBackendURL = false
    @State private var showShareSheet = false
    @State private var showAbout = false
    @State private var showLocalPrivacy = false
    @State private var showDataExport = false
    @State private var confirmSignOut = false
    @State private var showMyData = false
    @State private var showDeparture = false
    @State private var showRestore = false
    @State private var backendURLDraft = AriaService.shared.baseURL.absoluteString
    @State private var briefSettings: BriefNotificationSettings
    @ObservedObject private var weeklyReview = WeeklyAriaReviewStore.shared
    // The Cycle controls read this store directly; observing it keeps them in step with changes.
    @ObservedObject private var cycleStore = MenstrualHealthStore.shared
    @ObservedObject private var soul = AriaSoulStore.shared
    @ObservedObject private var voiceProfiles = AriaVoiceProfileStore.shared

    let dayLabels = ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]

    init() {
        _briefSettings = State(initialValue: ForgePersistence.loadBriefNotificationSettings())
    }

    var scheduleDays: String {
        let split = store.profile.userProfile.weeklySplit
        if split.isEmpty {
            return store.profile.userProfile.weeklySchedule.map { dayLabels[$0] }.joined(separator: " / ")
        }
        return WeeklySplit.summary(mode: store.profile.userProfile.schedulePlanningMode, split: split)
    }

    // Mirrors NutritionTargetsEditorView.load()'s own useCustom check.
    var nutritionTargetsAreCustom: Bool {
        let prefs = store.profile.nutritionPreferences
        return prefs.proteinGrams != nil || prefs.calorieTarget != nil
            || prefs.stepTarget != nil || prefs.waterGlassesTarget != nil
            || prefs.hydrationTargetMl != nil
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                // Context at a glance: who you are, and how Forge should behave.
                ProfileHeroHeader(
                    onEdit: { showProfileEditor = true },
                    onShare: { showShareSheet = true }
                )

                aboutYouGroup
                ariaCoachGroup
                dataAndPrivacyGroup
                preferencesGroup
                accountGroup
                logOutButton
                deleteAccountButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeScreenInsets(top: ForgeLayout.screenTop, bottom: ForgeLayout.scrollBottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showProfileEditor) {
            ProfileEditorView()
        }
        .sheet(isPresented: $showShareSheet) {
            ShareProgressView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showCoachingStylePicker) {
            CoachingStylePickerView()
        }
        .sheet(isPresented: $showCoachingPersonalityPicker) {
            CoachingPersonalityPickerView()
        }
        .sheet(isPresented: $showSoulPicker) {
            AriaSoulPickerView()
        }
        .sheet(isPresented: $showVoicePicker) {
            AriaVoicePickerView()
        }
        .sheet(isPresented: $showWhatIKnow) {
            NavigationStack {
                WhatIKnowView()
            }
        }
        .sheet(isPresented: $showPatterns) {
            NavigationStack {
                AriaPersonalPatternsView()
            }
        }
        .sheet(isPresented: $showPrivacyLog) {
            NavigationStack {
                AriaPrivacyLogView()
            }
        }
        .sheet(isPresented: $showTrainingThemePicker) {
            TrainingThemePickerView()
        }
        .sheet(isPresented: $showNutritionTargetsEditor) {
            NutritionTargetsEditorView()
        }
        .sheet(isPresented: $showStandBySheet) {
            StandByCustomizationView()
        }
        .sheet(isPresented: $showWatchStreamSheet) {
            WatchStreamMonitorSheet()
        }
        .sheet(isPresented: $showDevicesSheet) {
            ConnectedDevicesLibraryView()
                .environmentObject(store)
        }
        .onReceive(NotificationCenter.default.publisher(for: .healthDeviceCatalogDidChange)) { _ in
            catalogRevision += 1
        }
        .sheet(isPresented: $showLocalPrivacy) {
            localPrivacySheet
        }
        .sheet(isPresented: $showTermsSheet) {
            ForgeTermsAndConditionsView()
        }
        .sheet(isPresented: $showAbout) {
            ForgeAboutView()
        }
        .sheet(isPresented: $showDataPermissions) {
            DataPermissionsView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showDataExport) {
            DataExportView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showGoalsEditor) {
            FitnessGoalsEditorView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showScheduleEditor) {
            TrainingScheduleEditorView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showEquipmentPicker) {
            EquipmentPickerView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showWorkoutsEditor) {
            PreferredWorkoutsEditorView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showBackendURL) {
            backendURLSheet
        }
        .confirmationDialog("Log out of Forge?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Log Out", role: .destructive) {
                ForgeHaptics.play(.warning)
                store.signOut()
            }
            Button("Cancel", role: .cancel) { }
        }         message: {
            Text(ForgePrivacyCopy.healthStaysOnDevice)
        }
        .sheet(isPresented: $showMyData) {
            AccountDataView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showDeparture) {
            AccountDepartureView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showRestore) {
            AccountRestoreSheet()
                .environmentObject(store)
        }
        .onChange(of: briefSettings) { _, updated in
            ForgePersistence.saveBriefNotificationSettings(updated)
            store.updateBriefNotificationSchedule(
                morningHour: updated.morningHour,
                morningMinute: updated.morningMinute,
                eveningHour: updated.eveningHour,
                eveningMinute: updated.eveningMinute
            )
        }
        .onAppear { weeklyReview.refreshDue() }
    }

    // MARK: - Sheets

    private var localPrivacySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    ForEach(Array(ForgePrivacyPolicy.sections.enumerated()), id: \.offset) { _, section in
                        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                            Text(section.title)
                                .font(HomeType.status)
                                .foregroundStyle(Color.textPrimary)
                                .forgeWrapping()
                            Text(section.body)
                                .font(HomeType.body)
                                .foregroundStyle(Color.textSecondary)
                                .forgeWrapping()
                        }
                    }
                    if let privacyPolicyURL = ForgeLegalConfig.privacyPolicyURL {
                        Link(destination: privacyPolicyURL) {
                            Text("Public policy")
                                .font(HomeType.body)
                                .foregroundStyle(Color.ember)
                        }
                        .accessibilityHint("Opens the public privacy policy")
                    }
                    ForgeTextLink(title: "What left your phone today", accent: .ember) {
                        showLocalPrivacy = false
                        showPrivacyLog = true
                    }
                    .accessibilityAddTraits(.isButton)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeScreenInsets(top: FDS.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.background)
            .navigationTitle("Privacy")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showLocalPrivacy = false }
                }
            }
        }
    }

    private var backendURLSheet: some View {
        NavigationStack {
            Form {
                Section("Backend (Bedrock path)") {
                    TextField("https://…", text: $backendURLDraft)
                        .submitLabel(.done)
                        .accessibilityLabel("Backend URL")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                Section {
                    Button("Save") {
                        AriaService.shared.setBaseURL(backendURLDraft)
                        showBackendURL = false
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Color.background)
            .navigationTitle("ARIA backend")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { showBackendURL = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Groups

    private var aboutYouGroup: some View {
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

    private var ariaCoachGroup: some View {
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
    private var leadCoachBlock: some View {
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
    private var ariaRunBlock: some View {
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
    private var debugCoachModeBlock: some View {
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

    private var dataAndPrivacyGroup: some View {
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

    private var preferredTypesRow: some View {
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

    private var preferencesGroup: some View {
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

    private var unitsBlock: some View {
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
    private var connectedDeviceRows: some View {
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

    private func connectedDeviceRow(_ raw: String) -> some View {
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
    private var appleHealthRows: some View {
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
    private var ingestErrorBanner: some View {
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
    private var cyclePrivacyGroup: some View {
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

    private var cycleVaultBlock: some View {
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

    private var discretionBinding: Binding<CycleDiscretionMode> {
        Binding(
            get: { cycleStore.settings.discretionMode },
            set: { mode in cycleStore.updateSettings { $0.discretionMode = mode } }
        )
    }

    private var discretionOptions: [ForgeSegmentOption<CycleDiscretionMode>] {
        CycleDiscretionMode.allCases.map { mode in
            ForgeSegmentOption(value: mode, title: mode.label)
        }
    }

    private var discretionBlock: some View {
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

    private var predictionAccuracyText: String {
        if let mae = cycleStore.accuracyReport.maeDays {
            return String(format: "MAE %.1fd", mae)
        }
        return "Learning"
    }

    @ViewBuilder
    private var briefTimeRows: some View {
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

    private var accountKind: String {
        if store.session.authProvider == LocalDeviceAccount.provider { return "On this iPhone" }
        return store.session.authProvider.isEmpty ? "Session" : store.session.authProvider.capitalized
    }

    private var accountGroup: some View {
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

    private var cloudLive: Bool {
        ForgeAuthClient.shared.config.awsLiveEnabled
    }

    private var showsBackendURL: Bool {
        #if DEBUG
        true
        #else
        cloudLive
        #endif
    }

    private var lastSyncText: String {
        let at = cloudLive
            ? (store.health.lastCloudSyncAt ?? store.health.lastMetricsRefresh)
            : store.health.lastMetricsRefresh
        if let at {
            return at.formatted(date: .omitted, time: .shortened)
        }
        return "Not yet"
    }

    // Log Out: the last, quietest group. Confirmation dialog fires the destructive haptic.
    private var logOutButton: some View {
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

    private var deleteAccountButton: some View {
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

    /// A tappable settings row. Press feedback and the haptic come from the
    /// row button style; a footnote sits under the label, inside the tap target.
    private func settingsLink(
        icon: String,
        iconColor: Color,
        label: String,
        trailingText: String? = nil,
        footnote: String? = nil,
        showChevron: Bool = true,
        hint: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let resolvedHint: String = hint ?? (showChevron ? "Opens \(label)" : "")
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                SettingsRow(
                    icon: icon,
                    iconColor: iconColor,
                    label: label,
                    trailingText: trailingText,
                    showChevron: showChevron
                )
                if let footnote, !footnote.isEmpty {
                    rowFootnote(footnote)
                }
            }
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityHint(resolvedHint)
    }

    /// A non-interactive row read as one VoiceOver stop (label and value).
    private func staticRow(
        icon: String,
        iconColor: Color,
        label: String,
        trailingText: String? = nil
    ) -> some View {
        SettingsRow(icon: icon, iconColor: iconColor, label: label, trailingText: trailingText)
            .accessibilityElement(children: .combine)
    }

    /// A switch row. The switch carries the row's name for VoiceOver.
    private func toggleRow(
        icon: String,
        iconColor: Color,
        label: String,
        isOn: Binding<Bool>
    ) -> some View {
        SettingsRow(icon: icon, iconColor: iconColor, label: label) {
            ForgeToggle(isOn: isOn)
                .accessibilityLabel(label)
        }
    }

    /// Sentence under a row, aligned to the label column.
    private func rowFootnote(_ text: String) -> some View {
        Text(text)
            .font(HomeType.body)
            .foregroundStyle(Color.textSecondary)
            .forgeWrapping()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, SettingsMetrics.labelInset)
            .padding(.trailing, SettingsMetrics.rowInset)
            .padding(.top, -FDS.Spacing.sm)
            .padding(.bottom, FDS.Spacing.md)
    }

    private func coachPinChip(_ agent: AriaCoachAgent?, title: String) -> some View {
        ForgeChipButton(
            label: title,
            energy: .ember,
            selected: store.chat.pinnedCoachAgent == agent
        ) {
            store.chat.pinnedCoachAgent = agent
            if let agent { store.chat.lastRoutedCoachAgent = agent }
        }
    }

    /// Opens the user's mail client with a support draft already addressed and stamped
    /// with build info, so a bug report arrives with the context we'd otherwise ask for.
    private func openSupportEmail() {
        let subject = "Forge support request"
        let body = """


        ---
        App: Forge \(ForgeAppInfo.fullVersion)
        Device: \(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)
        """
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = ForgeAppInfo.supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        if let url = components.url {
            openURL(url)
        }
    }

    private var clinicalTrailingText: String {
        if let summary = health.clinicalSummary, summary.hasData {
            return "\(summary.totalRecordCount)"
        }
        return health.hasStructuredRecordsAccess ? "Open" : "Connect"
    }

    private func notificationBinding(_ keyPath: WritableKeyPath<AppNotificationSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.profile.notificationSettings[keyPath: keyPath] },
            set: { newValue in
                var settings = store.profile.notificationSettings
                settings[keyPath: keyPath] = newValue
                store.updateNotificationSettings(settings)
            }
        )
    }

    private func briefTimeRow(
        icon: String,
        iconColor: Color,
        label: String,
        hour: Binding<Int>,
        minute: Binding<Int>
    ) -> some View {
        SettingsRow(icon: icon, iconColor: iconColor, label: label) {
            DatePicker(
                label,
                selection: Binding(
                    get: { Self.clockDate(hour: hour.wrappedValue, minute: minute.wrappedValue) },
                    set: { date in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                        hour.wrappedValue = min(23, max(0, parts.hour ?? 0))
                        minute.wrappedValue = min(59, max(0, parts.minute ?? 0))
                    }
                ),
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.compact)
            .labelsHidden()
            .tint(.ember)
            .accessibilityLabel(label)
        }
    }

    /// Fixed calendar day so DST cannot flip 6:00 into 5:00 when the picker
    /// is bound to "today".
    private static func clockDate(hour: Int, minute: Int) -> Date {
        var parts = DateComponents()
        parts.calendar = Calendar.current
        parts.year = 2026
        parts.month = 1
        parts.day = 15
        parts.hour = min(23, max(0, hour))
        parts.minute = min(59, max(0, minute))
        return parts.date ?? Date()
    }

    func sectionHeader(_ title: String, subtitle: String? = nil) -> some View {
        ForgeSectionHeader(title: title, subtitle: subtitle)
            .padding(.top, SettingsMetrics.sectionTop)
            .padding(.bottom, SettingsMetrics.headerBottom)
    }
}

// MARK: - Apple Watch Link & Stream Monitor

private struct WatchStreamMonitorRow: View {
    let action: () -> Void
    @State private var monitor = WorkoutActivityCoordinator.shared.monitor

    private var statusColor: Color {
        if monitor.lastError != nil { return .amber }
        if monitor.isReachable { return .vitality }
        if monitor.isPaired && monitor.isWatchAppInstalled { return .steel }
        return .textTertiary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SettingsMetrics.rowGap) {
                ARIAIdentityMark(
                    state: monitor.isReachable ? .speaking : .idle,
                    mood: .energized,
                    size: 24,
                    amplitude: monitor.isReachable ? 0.55 : 0.24
                )
                .frame(width: ForgeLayout.iconWell, height: ForgeLayout.iconWell)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Watch stream")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                    Text(monitor.lastInboundAt.map { "Last packet \($0.formatted(.relative(presentation: .named)))" } ?? "Live link, latency, and sync monitor")
                        .font(HomeType.caption)
                        .foregroundStyle(Color.textSecondary)
                }

                Spacer(minLength: 0)

                HStack(spacing: FDS.Spacing.xs) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(monitor.statusLabel)
                        .font(HomeType.label)
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, FDS.Spacing.md)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .onAppear { WorkoutActivityCoordinator.shared.refreshMonitorSnapshot() }
    }
}

private struct WatchStreamMonitorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var monitor = WorkoutActivityCoordinator.shared.monitor

    private var linkTint: Color {
        if monitor.lastError != nil { return .amber }
        if monitor.isReachable { return .vitality }
        if monitor.isPaired && monitor.isWatchAppInstalled { return .steel }
        return .textTertiary
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                ForgeScreenStack(top: ForgeLayout.screenTop) {
                    heroCard
                    metricsGrid
                    actionsCard
                    streamLogCard
                }
            }
            .forgeScreenBackground(accent: linkTint)
            .navigationTitle("Watch Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Color.ember)
                }
            }
            .onAppear { WorkoutActivityCoordinator.shared.refreshMonitorSnapshot() }
        }
        .preferredColorScheme(.dark)
    }

    private var heroCard: some View {
        HStack(spacing: ForgeLayout.blockGap) {
            ARIAIdentityMark(
                state: monitor.isPinging ? .processing : (monitor.isReachable ? .speaking : .idle),
                mood: .energized,
                size: 52,
                amplitude: monitor.isReachable ? 0.65 : 0.28
            )

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(monitor.statusLabel)
                    .font(HomeType.title)
                    .foregroundStyle(Color.textPrimary)
                Text(monitor.isPaired
                     ? (monitor.isWatchAppInstalled ? "Bidirectional WatchConnectivity transport ready." : "Install Forge on your paired Apple Watch.")
                     : "Pair an Apple Watch in the Watch app to enable wrist streaming.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard(tint: linkTint)
    }

    private var metricsGrid: some View {
        HStack(spacing: ForgeLayout.tileGap) {
            streamStatTile("\(monitor.packetsReceived)", "Inbound", .steel)
            streamStatTile("\(monitor.configPushesSent)", "Config Push", .ember)
            streamStatTile(monitor.lastRoundTripMs.map { "\($0)ms" } ?? "—", "Ping RTT", .vitality)
            streamStatTile(monitor.isLiveActivityActive ? "Live" : "Idle", "Activity", .aurora)
        }
    }

    private func streamStatTile(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: ForgeLayout.pairGap) {
            Text(value)
                .font(HomeType.metric)
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            Text(label)
                .font(HomeType.label)
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, FDS.Spacing.md)
        .forgeInsetTile(radius: FDS.Radius.md)
    }

    private var actionsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Transport Diagnostics", tint: linkTint)
            if let err = monitor.lastError {
                Text(err)
                    .font(HomeType.body)
                    .foregroundStyle(Color.amber)
                    .forgeWrapping()
            }
            HStack(spacing: ForgeLayout.tileGap) {
                ForgePrimaryButton(title: monitor.isPinging ? "Pinging…" : "Ping Watch") {
                    WorkoutActivityCoordinator.shared.sendPingToWatch()
                }
                .disabled(monitor.isPinging)

                ForgeSecondaryButton(title: "Sync Config", accent: ForgeProgressChrome.emberSteel) {
                    WatchAriaConfigBridge.sync(force: true)
                }
            }
        }
        .forgeContentCard(tint: linkTint)
    }

    private var streamLogCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Recent Packets", tint: .steel)
            if monitor.recentEvents.isEmpty {
                Text("No Watch ↔ iPhone packets observed in this session yet.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
            } else {
                ForEach(monitor.recentEvents) { event in
                    HStack(spacing: ForgeLayout.rowGap) {
                        Image(systemName: event.inbound ? "arrow.down.left" : "arrow.up.right")
                            .font(.system(size: FDS.Icon.xs, weight: .semibold))
                            .foregroundStyle(event.succeeded ? (event.inbound ? Color.steel : Color.ember) : Color.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.label)
                                .font(HomeType.status)
                                .foregroundStyle(Color.textPrimary)
                            Text(event.timestamp.formatted(date: .omitted, time: .standard))
                                .font(HomeType.caption)
                                .foregroundStyle(Color.textTertiary)
                        }
                        Spacer(minLength: 0)
                        ForgeVibeChip(label: event.transport, energy: event.succeeded ? .steel : .ember)
                    }
                }
            }
        }
        .forgeContentCard()
    }
}

// MARK: - Settings layout helpers

/// Named rhythm for the Settings page. The section top and header bottom match
/// the headers that Your people and Life Context draw for themselves.
private enum SettingsMetrics {
    static let sectionTop: CGFloat = FDS.Spacing.xl
    static let headerBottom: CGFloat = FDS.Spacing.md
    static let rowInset: CGFloat = FDS.Spacing.lg
    /// Leading edge of a row label: row inset + 32 pt icon well + 12 pt gap.
    static let labelInset: CGFloat = 60
}

/// Inset hairline between rows of a settings card, aligned to the label column.
private struct SettingsHairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.borderHairline)
            .frame(height: ForgeUX.hairline)
            .padding(.leading, SettingsMetrics.labelInset)
            .accessibilityHidden(true)
    }
}

/// Plain row button with a quiet pressed state. Rows navigate, so they stay
/// silent, like system Settings. It never animates, so Reduce Motion needs no
/// special case.
private struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

/// A connected-device row: the product photo leads (36 pt), the name takes the
/// width, and a trailing caption names the source. The live dot only appears
/// while Apple Health is actually live.
private struct SettingsDeviceRow: View {
    let device: HealthDevice?
    let fallbackName: String
    let live: Bool

    private var title: String { device?.name ?? fallbackName }
    private var sourceText: String { device?.writesToAppleHealth == true ? "Health" : "iOS" }
    private var spokenLabel: String {
        live ? "\(title), \(sourceText), live" : "\(title), \(sourceText)"
    }

    @ViewBuilder
    private var leading: some View {
        if let device {
            DeviceProductImage(device: device, size: ForgeLayout.iconWell, cornerRadius: FDS.Radius.sm)
        } else {
            ForgeIconWell(systemImage: "sensor.tag.radiowaves.forward", tint: .steel)
        }
    }

    private var status: some View {
        HStack(spacing: FDS.Spacing.xs) {
            if live {
                Circle()
                    .fill(Color.vitality)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
            Text(sourceText)
                .font(HomeType.label)
                .foregroundStyle(Color.textSecondary)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
        }
    }

    var body: some View {
        HStack(spacing: FDS.Spacing.md) {
            leading
            Text(title)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            status
            Image(systemName: "chevron.right")
                .font(ForgeType.caption)
                .foregroundStyle(Color.textMuted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .frame(minHeight: ForgeUX.minTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel)
    }
}
