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
    @Environment(\.openURL) var openURL
    @ObservedObject var health = HealthKitManager.shared

    @State var ariaRunPreference: AriaRunPreference = AriaOfflineStore.shared.state.preference
    @State var offlineWindow: AriaOfflineWindow? = AriaOfflineStore.shared.state.window
    @State var showDevicesSheet = false
    @State var showStandBySheet = false
    @State var showWatchStreamSheet = false
    @State var catalogRevision = 0
    @State var showWhatIKnow = false
    @State var showPatterns = false
    @State var showPrivacyLog = false
    @State var showProfileEditor = false
    @State var showCoachingStylePicker = false
    @State var showCoachingPersonalityPicker = false
    @State var showSoulPicker = false
    @State var showVoicePicker = false
    @State var showTrainingThemePicker = false
    @State var showNutritionTargetsEditor = false
    @State var showTermsSheet = false
    @State var showDataPermissions = false
    @State var showGoalsEditor = false
    @State var showScheduleEditor = false
    @State var showEquipmentPicker = false
    @State var showWorkoutsEditor = false
    @State var showBackendURL = false
    @State var showShareSheet = false
    @State var showAbout = false
    @State var showLocalPrivacy = false
    @State var showDataExport = false
    @State var confirmSignOut = false
    @State var showMyData = false
    @State var showDeparture = false
    @State var showRestore = false
    @State var backendURLDraft = AriaService.shared.baseURL.absoluteString
    @State var briefSettings: BriefNotificationSettings
    @ObservedObject var weeklyReview = WeeklyAriaReviewStore.shared
    // The Cycle controls read this store directly; observing it keeps them in step with changes.
    @ObservedObject var cycleStore = MenstrualHealthStore.shared
    @ObservedObject var soul = AriaSoulStore.shared
    @ObservedObject var voiceProfiles = AriaVoiceProfileStore.shared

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
            LazyVStack(alignment: .leading, spacing: 0) {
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

    var localPrivacySheet: some View {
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

    var backendURLSheet: some View {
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

    /// A tappable settings row. Press feedback and the haptic come from the
    /// row button style; a footnote sits under the label, inside the tap target.
    func settingsLink(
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
    func staticRow(
        icon: String,
        iconColor: Color,
        label: String,
        trailingText: String? = nil
    ) -> some View {
        SettingsRow(icon: icon, iconColor: iconColor, label: label, trailingText: trailingText)
            .accessibilityElement(children: .combine)
    }

    /// A switch row. The switch carries the row's name for VoiceOver.
    func toggleRow(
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
    func rowFootnote(_ text: String) -> some View {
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

    func coachPinChip(_ agent: AriaCoachAgent?, title: String) -> some View {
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
    func openSupportEmail() {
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

    var clinicalTrailingText: String {
        if let summary = health.clinicalSummary, summary.hasData {
            return "\(summary.totalRecordCount)"
        }
        return health.hasStructuredRecordsAccess ? "Open" : "Connect"
    }

    func notificationBinding(_ keyPath: WritableKeyPath<AppNotificationSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.profile.notificationSettings[keyPath: keyPath] },
            set: { newValue in
                var settings = store.profile.notificationSettings
                settings[keyPath: keyPath] = newValue
                store.updateNotificationSettings(settings)
            }
        )
    }

    func briefTimeRow(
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
    static func clockDate(hour: Int, minute: Int) -> Date {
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

struct WatchStreamMonitorRow: View {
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
            HStack(spacing: ForgeLayout.rowGap) {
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
                        .font(HomeType.micro)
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
                    .font(HomeType.sessionTitle)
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
                                .font(HomeType.micro)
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
enum SettingsMetrics {
    static let sectionTop: CGFloat = FDS.Spacing.xl
    static let headerBottom: CGFloat = FDS.Spacing.md
    static let rowInset: CGFloat = FDS.Spacing.lg
    /// Leading edge of a row label: row inset + 32 pt icon well + 12 pt gap.
    static let labelInset: CGFloat = 60
}

/// Inset hairline between rows of a settings card, aligned to the label column.
struct SettingsHairline: View {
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
struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

/// A connected-device row: the product photo leads (36 pt), the name takes the
/// width, and a trailing caption names the source. The live dot only appears
/// while Apple Health is actually live.
struct SettingsDeviceRow: View {
    let device: HealthDevice?
    let fallbackName: String
    let live: Bool

    private var displayTitle: String { device?.name ?? fallbackName }
    private var sourceText: String { device?.writesToAppleHealth == true ? "Health" : "iOS" }
    private var spokenLabel: String {
        live ? "\(displayTitle), \(sourceText), live" : "\(displayTitle), \(sourceText)"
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
            Text(displayTitle)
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
