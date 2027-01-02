import SwiftUI
import ForgeCore

// MARK: - Root

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Once per process — recreating this view must not put the splash back
    /// on top of Home and eat taps.
    @State private var showSplash = !Self.didFinishSplash
    @State private var splashBlocksHits = !Self.didFinishSplash
    /// Mount the app chrome on the next turn so the splash's first frame
    /// is only the matched launch field + strike, not AuthWelcome/Home.
    @State private var revealApp = Self.didFinishSplash
    /// Bound after first paint. Touching `AriaNeuralVoiceGate.shared` from
    /// `body` blocked the first frame on the voice catalog XPC.
    @State private var neuralVoiceGate: AriaNeuralVoiceGate?
    /// Same rule as the neural gate: do not touch the shared Kokoro gate from `body`.
    @State private var kokoroVoiceGate: AriaKokoroVoiceGate?
    /// First SwiftUI commit is the splash field only — except leftover /
    /// wedged prep, which must paint AriaForgePrep on that commit.
    /// AuthWelcome / interview / Home attach after that paint — every build,
    /// not a simulator env.
    @State private var revealRoot = Self.didFinishSplash
    /// Home builds under the splash, a beat after its first frame. Before
    /// this it was built only after the splash lifted, so the first Home
    /// build landed on a frozen ember square.
    @State private var mountHome = Self.didFinishSplash
    /// Set by MainTabView's first `onAppear` under the curtain — the real
    /// "Home is up" signal the splash waits on before it lifts.
    @State private var homeAppeared = Self.didFinishSplash
    /// The launch-time notification ask, kept so finishing onboarding can wait
    /// for an answer that is still on screen instead of stacking on it.
    @State private var notificationAsk: Task<Void, Never>?
    /// Holds ARIA's voice-download sheet while onboarding hands off to Home:
    /// notifications are asked first, then the sheet after `voicePromptSettle`.
    @State private var holdVoicePrompt = false
    private static var didFinishSplash = false

    var body: some View {
        let leftoverPrep = LaunchFirstCommit.leftoverPrepPending(
            needsForgePrep: store.needsForgePrep
        )
        ZStack {
            launchRoot(leftoverPrep: leftoverPrep)
                .animation(reduceMotion ? nil : ForgeMotion.crossfade, value: store.session.isAuthenticated)
                .animation(reduceMotion ? nil : ForgeMotion.crossfade, value: store.session.isOnboarded)

            if showSplash && LaunchFirstCommit.splashCoversFirstCommit(leftoverPrep: leftoverPrep) {
                ForgeSplashScreen(signedIn: store.session.isAuthenticated, onSkip: { dismissSplash() })
                    .transition(.opacity)
                    .zIndex(999)
                    // Decorative: keep VoiceOver off "FORGE" / "Forged." as it fades.
                    .accessibilityHidden(true)
                    // Tap skips. Hits pass through once the fade starts.
                    .allowsHitTesting(splashBlocksHits)
            }
        }
        .overlay {
            // After an erase or a staged restore, nothing else may show: the
            // next launch finishes the job before any store loads.
            if let notice = store.session.restartNotice {
                ForgeRestartNoticeView(notice: notice)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: neuralPromptBinding) {
            if let neuralVoiceGate {
                AriaNeuralVoiceSheet(gate: neuralVoiceGate)
            }
        }
        .sheet(isPresented: kokoroPromptBinding(
            blocked: LaunchPromptGate.blocksPresentation(leftoverPrep: leftoverPrep, splashVisible: showSplash)
                || holdVoicePrompt
        )) {
            if let kokoroVoiceGate {
                AriaKokoroVoiceSheet(gate: kokoroVoiceGate)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Unsigned welcome and leftover prep: catalog / on-device
                // model probes on this hop are Home work. Same onboarded
                // guard as didBecomeActive.
                guard store.session.isOnboarded, !store.needsForgePrep else { return }
                neuralVoiceGate?.refreshCatalog()
                store.refreshOnDeviceModel()
                // HealthKit mirror saves that never landed get another try.
                Task { await store.retryPendingHealthKitWorkouts() }
            } else if phase == .background {
                // Chat saves run on a background queue; land them before
                // iOS can suspend or terminate the process. Same for the
                // cycle vault's debounced write.
                store.flushChatPersistence()
                MenstrualHealthStore.shared.flushVaultPersistence()
            }
        }
        .onAppear {
            LaunchFirstFrame.noteRootPresented()
            if leftoverPrep {
                revealRoot = true
                mountHome = true
                showSplash = false
                splashBlocksHits = false
                Self.didFinishSplash = true
            }
            AriaContextStore.shared.releaseLaunchPersistAfterFirstFrame()
        }
        .task {
            let leftoverPrep = LaunchFirstCommit.leftoverPrepPending(
                needsForgePrep: store.needsForgePrep
            )
            if leftoverPrep {
                revealRoot = true
                mountHome = true
                showSplash = false
                splashBlocksHits = false
                Self.didFinishSplash = true
                AriaForgePrep.armLeftoverTimeout(store: store)
                AriaForgePrep.armWatchdogTimer(store: store)
                await LaunchFirstFrame.afterPaint()
                // AlarmKit silent sync waits for firstFrameSettle — never
                // during the prep first-frame window.
                Task { await SleepAlarmScheduler.releaseLaunchGateAndSync() }
                return
            }
            await LaunchFirstFrame.afterPaint()
            revealRoot = true
            // Cheap cache only. CFPreferencesAppSynchronize on this hop
            // pinned kill_relaunch sample 0 at 3.00s after SIGKILL.
            // Leftover miss is recovered on a background queue; the process
            // watchdog still fail-opens at leftoverFailOpen.
            if store.needsForgePrep {
                AriaForgePrep.armLeftoverTimeout(store: store)
                AriaForgePrep.armWatchdogTimer(store: store)
            } else if !store.session.isOnboarded {
                AriaForgePrep.refreshInterviewOffMainActor(store: store)
            }
            guard showSplash else {
                mountHome = true
                // Unsigned welcome is a static nest. Kokoro / neural catalog
                // XPC on this hop pinned kill_relaunch sample 0.
                if store.session.isAuthenticated {
                    attachVoiceGates(presentKokoroPrompt: false)
                }
                Task { await SleepAlarmScheduler.releaseLaunchGateAndSync() }
                return
            }
            let total = ForgeSplashTiming.hold(
                reduceMotion: reduceMotion,
                signedIn: store.session.isAuthenticated
            )
            let started = ContinuousClock.now
            let mountAt = min(ForgeSplashTiming.mountDelay, total / 2)
            try? await Task.sleep(nanoseconds: UInt64(mountAt * 1_000_000_000))
            mountHome = true
            // Lift on readiness: wait for Home's first appear under the
            // curtain (capped by freezeCeiling so it can never wedge), then
            // only what is left of the beat. Sign-in and onboarding never
            // mount Home, so they skip the wait and keep their own hold.
            while !homeAppeared,
                  ForgeSplashTiming.waitsForHomeAppear(root: store.launchRootDestination),
                  (ContinuousClock.now - started) / .seconds(1) < ForgeSplashTiming.freezeCeiling {
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            let remaining = total - (ContinuousClock.now - started) / .seconds(1)
            if remaining > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            dismissSplash()
            // AlarmKit / Live Activity after the splash lift — still deferred
            // until firstFrameSettle inside releaseLaunchGateAndSync.
            Task { await SleepAlarmScheduler.releaseLaunchGateAndSync() }
            // Unsigned welcome is a static nest. Kokoro / neural catalog XPC
            // on this hop pinned kill_relaunch sample 0 at 3.00s after SIGKILL.
            if store.session.isAuthenticated {
                attachVoiceGates(presentKokoroPrompt: false)
            }
            if store.session.isAuthenticated, !store.session.isOnboarded {
                let ask = Task { await presentDeferredNotifications() }
                notificationAsk = ask
                await ask.value
            }
        }
        .onChange(of: store.session.isOnboarded) { _, onboarded in
            if onboarded, !store.needsForgePrep {
                // One ask at a time. The voice sheet used to open in the same
                // beat as Home's first build and the notification alert, so
                // the alert, the sheet and the Home tutorial stacked on screen.
                // Presenting the sheet was 58% of the main-thread window that
                // went over budget (2.49s) in the launch gate's cold run.
                holdVoicePrompt = true
                attachVoiceGates(presentKokoroPrompt: true)
                Task {
                    await notificationAsk?.value
                    await presentDeferredNotifications()
                    try? await Task.sleep(for: .seconds(LaunchPromptGate.voicePromptSettle))
                    holdVoicePrompt = false
                }
            }
        }
    }

    @ViewBuilder
    private func launchRoot(leftoverPrep: Bool) -> some View {
        if leftoverPrep {
            OnboardingView()
        } else if !revealRoot {
            LaunchBrandField()
        } else {
            switch store.launchRootDestination {
            case .authWelcome:
                if showSplash {
                    LaunchBrandField()
                } else {
                    AuthWelcomeView()
                }
            case .onboarding:
                if showSplash {
                    LaunchBrandField()
                } else {
                    OnboardingView()
                }
            case .home:
                if mountHome {
                    MainTabView()
                        .onAppear { homeAppeared = true }
                } else {
                    LaunchBrandField()
                }
            }
        }
    }

    private func dismissSplash() {
        mountHome = true
        Self.didFinishSplash = true
        splashBlocksHits = false
        withAnimation(.easeOut(duration: ForgeSplashTiming.fadeOut)) {
            showSplash = false
        }
    }

    private func presentDeferredNotifications() async {
        let leftover = LaunchFirstCommit.leftoverPrepPending(needsForgePrep: store.needsForgePrep)
        guard !LaunchPromptGate.blocksPresentation(leftoverPrep: leftover, splashVisible: showSplash) else { return }
        let remain = max(0, LaunchPromptGate.firstFrameSettle - AriaForgePrep.elapsedSinceProcessStartForTests())
        if remain > 0 {
            try? await Task.sleep(nanoseconds: UInt64((remain * 1_000_000_000).rounded()))
        }
        guard LaunchPromptGate.allowsPresentation(
            leftoverPrep: LaunchFirstCommit.leftoverPrepPending(needsForgePrep: store.needsForgePrep),
            splashVisible: showSplash,
            elapsed: AriaForgePrep.elapsedSinceProcessStartForTests()
        ) else { return }
        await ForgeNotificationScheduler.promptAuthorization()
        await SleepAlarmScheduler.rearmAfterPromptGateIfNeeded()
    }

    private func attachVoiceGates(presentKokoroPrompt: Bool) {
        let neural = AriaNeuralVoiceGate.shared
        neuralVoiceGate = neural
        neural.refreshCatalog()
        let kokoro = AriaKokoroVoiceGate.shared
        kokoroVoiceGate = kokoro
        Task { await kokoro.refresh(presentPrompt: presentKokoroPrompt) }
    }

    private var neuralPromptBinding: Binding<Bool> {
        Binding(
            get: { neuralVoiceGate?.showPrompt ?? false },
            set: { neuralVoiceGate?.showPrompt = $0 }
        )
    }

    private func kokoroPromptBinding(blocked: Bool) -> Binding<Bool> {
        Binding(
            get: { !blocked && (kokoroVoiceGate?.showPrompt ?? false) },
            set: { kokoroVoiceGate?.showPrompt = $0 }
        )
    }
}

// MARK: - First-commit brand field

/// Cheap launch canvas. Matches `LaunchScreen.storyboard` so the storyboard
/// → first SwiftUI commit is two consecutive non-blank frames. No Metal,
/// no blur, no speech.
///
/// The mark is ARIA's nest in its still pose (`AriaNestCanvas` over
/// `AriaNestGeometry`, the frame Reduce Motion shows). The storyboard cannot
/// run that painter, so both show the same static export, rendered by
/// `scripts/render_launch_aria_mark.py`. Same pixels in both frames means the
/// hand-off cannot jump; the live nest stays procedural everywhere else.
struct LaunchBrandField: View {
    static let markSide: CGFloat = 220
    static let backgroundHex = ForgeDesignTokens.ColorHex.background
    static let background = Color(hex: backgroundHex)
    static let ariaMarkAsset = "LaunchAriaMark"

    var body: some View {
        ZStack {
            Self.background
            Image(Self.ariaMarkAsset)
                .frame(width: Self.markSide, height: Self.markSide)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Splash Screen

/// The launch beat: the storyboard's nest, turning as the loader, and the
/// FORGE wordmark. The spin is a `rotationEffect` on the same static image,
/// a render-server transform: no Canvas, so no Metal compile on the main
/// thread (a live Canvas here pinned cold sample 0).
struct ForgeSplashScreen: View {
    /// Same field as `LaunchScreen.storyboard` and `LaunchBrandField`.
    static let backdropHex = LaunchBrandField.backgroundHex
    static let launchColorName = "LaunchBackground"
    static let markAsset = LaunchBrandField.ariaMarkAsset
    /// One full turn of the loading nest.
    static let secondsPerTurn: Double = 1.6

    var signedIn: Bool = false
    var onSkip: (() -> Void)? = nil

    // The first commit shows the launch screen's still nest. Wordmark and
    // hairline ease in. Starting the nest at opacity 0 made the field blank.
    @State private var ignited = false
    @State private var spinning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var side: CGFloat { LaunchBrandField.markSide }

    var body: some View {
        ZStack {
            LaunchBrandField.background
                .ignoresSafeArea()

            VStack(spacing: FDS.Spacing.xl) {
                // Same static nest as the storyboard. A live Canvas
                // (`ForgeStrikeMark` or `AriaNestSplashMark`) compiles Metal
                // on this hop and pinned cold sample 0 at 2.03s.
                Image(Self.markAsset)
                    .frame(width: side, height: side)
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                    .accessibilityHidden(true)

                VStack(spacing: FDS.Spacing.md) {
                    Text("FORGE")
                        .font(ForgeType.display)
                        .tracking(8)
                        .foregroundColor(Color.paper)

                    Text("Built around you.")
                        .font(ForgeType.micro)
                        .tracking(ForgeType.eyebrowTracking)
                        .foregroundColor(.textTertiary)
                }
                .opacity(ignited ? 1 : 0)
                .offset(y: ignited ? 0 : 8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSkip?() }
        .accessibilityAction(.escape) { onSkip?() }
        .task {
            // One rigid tap as the wordmark arrives — first meeting only. Off
            // under Reduce Motion and for returning users (no tap per launch).
            guard !reduceMotion, !signedIn else { return }
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            ForgeHaptics.playStrike()
        }
        .onAppear {
            if reduceMotion {
                // The still nest is the whole beat under Reduce Motion.
                ignited = true
                return
            }
            withAnimation(.easeOut(duration: 0.8)) { ignited = true }
            withAnimation(.linear(duration: Self.secondsPerTurn).repeatForever(autoreverses: false)) {
                spinning = true
            }
        }
    }
}

#Preview("Forge splash") {
    ForgeSplashScreen()
        .preferredColorScheme(.dark)
}

// MARK: - Main Tab Container

struct MainTabView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var weeklyReview = WeeklyAriaReviewStore.shared
    @Namespace private var namespace
    /// Sole Cycle Health host. Home used to present a second cover on the same
    /// `pendingCycleHealthOpen` flag, which blanked or stuck the page.
    @State private var showCycleHealth = false
    @State private var showHydration = false
    @State private var showClinicalData = false
    @State private var cycleInitialPane: MenstrualHealthView.Pane = .me
    @ObservedObject private var wakeStore = SleepWakeStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The nav hides while the keyboard is up, as the system tab bar does.
    @State private var keyboardVisible = false

    private var waitingToMeetAria: Bool {
        // Only on the ARIA tab. Covering Home from launch left the splash
        // and meet sheet stacked and made the page look frozen.
        !store.session.hasMetAria && store.navigation.activeTab == .chat
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Shell canvas: the shared screen atmosphere (tabs paint their own on top).
            Color.clear
                .ignoresSafeArea()
                .forgeScreenBackground(accent: .ember)

            Group {
                switch store.navigation.activeTab {
                case .home:      HomeView()
                case .workout:   WorkoutView()
                case .chat:      ChatView()
                case .lifestyle: LifestyleView()
                case .sleep:     SleepView()
                case .progress:  ProgressPageView()
                case .profile:   ProfileTabView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            .animation(ForgeMotion.crossfade, value: store.navigation.activeTab)
            // The tour docks here, above the nav, so the real screen stays visible and usable.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if store.session.isOnboarded && !waitingToMeetAria && !keyboardVisible {
                    ForgeTutorialCoach()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !waitingToMeetAria && !keyboardVisible {
                    ForgeBottomNav(namespace: namespace)
                }
            }
            // iPad: a centred, readable column for every tab and the nav.
            .forgeReadableWidth()

            if waitingToMeetAria {
                AriaMeetView(
                    onTalk: {
                        store.meetAria()
                        store.navigation.activeTab = .chat
                    },
                    onSkip: {
                        store.meetAria()
                        store.navigation.activeTab = .home
                    }
                )
                .zIndex(40)
            }

        }
        // Workout and in-bed writes to Apple Health happen under the tab shell.
        .forgeHealthWriteToast()
        .onChange(of: store.navigation.activeTab) { old, tab in
            // A dismissed weekly review may auto-pop again only after the user
            // leaves the Chat tab (Akshith). Here, not in ChatView.onDisappear.
            WeeklyAriaReviewShownRecord.chatTab.activeTabChanged(wasChat: old == .chat, isChat: tab == .chat)
            switch tab {
            case .home: store.recordTutorial(.openedHome)
            case .sleep: store.recordTutorial(.openedSleep)
            case .progress: store.recordTutorial(.openedProgress)
            case .workout: store.recordTutorial(.openedTrain)
            case .lifestyle: store.recordTutorial(.openedLifestyle)
            case .profile: store.recordTutorial(.openedSettings)
            case .chat: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .onChange(of: store.navigation.pendingCycleHealthOpen) { _, open in
            guard open else { return }
            presentCycleHealth()
        }
        .onChange(of: store.navigation.pendingHydrationOpen) { _, open in
            guard open else { return }
            presentHydration()
        }
        .onChange(of: store.navigation.pendingClinicalOpen) { _, open in
            guard open else { return }
            presentClinical()
        }
        .onAppear {
            if store.navigation.pendingCycleHealthOpen {
                presentCycleHealth()
            }
            if store.navigation.pendingHydrationOpen {
                presentHydration()
            }
            if store.navigation.pendingClinicalOpen {
                presentClinical()
            }
        }
        .fullScreenCover(isPresented: $showCycleHealth) {
            NavigationStack {
                MenstrualHealthView(initialPane: cycleInitialPane)
                    .environmentObject(store)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            ShellCoverCloseButton(label: "Close Cycle Health") {
                                showCycleHealth = false
                            }
                        }
                    }
            }
            // Cycle logs are written to Apple Health from here.
            .forgeHealthWriteToast()
            .preferredColorScheme(.dark)
            .environmentObject(store)
        }
        .fullScreenCover(isPresented: $showClinicalData) {
            ClinicalDataNonPHIView()
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $showHydration) {
            NavigationStack {
                HydrationView()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            ShellCoverCloseButton(label: "Close Hydration") {
                                showHydration = false
                            }
                        }
                    }
            }
            .forgeHealthWriteToast()
            .preferredColorScheme(.dark)
            .environmentObject(store)
        }
        .fullScreenCover(isPresented: Binding(
            get: { wakeStore.isRinging },
            set: { if !$0 { wakeStore.dismiss() } }
        )) {
            SleepWakeScreen()
                .environmentObject(store)
        }
        .sheet(isPresented: $weeklyReview.showSheet) {
            WeeklyAriaReviewSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: Binding(
            get: { store.health.cardiacEmergencySheetPresented && store.health.activeCardiacEmergency != nil },
            set: { store.health.cardiacEmergencySheetPresented = $0 }
        )) {
            if let emergency = store.health.activeCardiacEmergency {
                AriaCardiacEmergencySheet(emergency: emergency)
                    .environmentObject(store)
            }
        }
    }

    private func presentHydration() {
        showHydration = true
        store.navigation.pendingHydrationOpen = false
    }

    private func presentClinical() {
        showClinicalData = true
        store.navigation.pendingClinicalOpen = false
    }

    private func presentCycleHealth() {
        if store.navigation.pendingCyclePane == "partner" {
            cycleInitialPane = .partner
        } else {
            cycleInitialPane = .me
        }
        showCycleHealth = true
        store.navigation.pendingCycleHealthOpen = false
        store.navigation.pendingCyclePane = nil
    }
    
}

// MARK: - Cover close button

/// One close control for the shell's full-screen covers: a 44 pt target
/// around the 22 pt glyph.
private struct ShellCoverCloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .forgeIconFont(FDS.Icon.xl)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.textSecondary)
                .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

// MARK: - Tab bar style

/// Shared look for all seven tabs: one fixed label font (the documented
/// tab-bar exception, with the Large Content Viewer standing in for scaling),
/// one inactive color, ember selection with no glow.
private enum ShellTabStyle {
    static var labelFont: Font { ForgeFont.sans(10, weight: .semibold) }
    static let labelTracking: CGFloat = 0.2
    static let rowHeight: CGFloat = 48
    static let iconSlotHeight: CGFloat = 26
    static let inactive = Color.textSecondary
    static let active = Color.ember
}

// MARK: - Bottom Navigation

struct ForgeBottomNav: View {
    @EnvironmentObject var store: AppStore
    var namespace: Namespace.ID

    /// Home · Train · Life · ARIA (center) · Sleep · Stats · You
    private let tabs: [TabItem] = [.home, .workout, .lifestyle, .chat, .sleep, .progress, .profile]

    private var barShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: FDS.Radius.xl,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: FDS.Radius.xl,
            style: .continuous
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                if tab == .chat {
                    ARIATabButton(namespace: namespace)
                        .frame(maxWidth: .infinity)
                } else {
                    RegularForgeTab(tab: tab, namespace: namespace)
                }
            }
        }
        // The home-indicator safe area already pads the bottom.
        .padding(.top, FDS.Spacing.xs)
        .padding(.bottom, 0)
        .accessibilityElement(children: .contain)
        .background { barBackground }
    }

    private var barBackground: some View {
        ZStack(alignment: .top) {
            ForgeMaterialFill(solid: .background).clipShape(barShape)
            barShape.fill(Color.background.opacity(0.62))
            Rectangle()
                .fill(Color.borderHairline)
                .frame(height: 0.5)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - Regular Tab Button

struct RegularForgeTab: View {
    let tab: TabItem
    var namespace: Namespace.ID
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isActive: Bool { store.navigation.activeTab == tab }
    private var tint: Color { isActive ? ShellTabStyle.active : ShellTabStyle.inactive }

    var body: some View {
        Button {
            ForgeHaptics.play(.selection)
            withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
                store.navigation.activeTab = tab
            }
        } label: {
            VStack(spacing: 3) {
                iconSlot
                Text(tab.shortLabel)
                    .font(ShellTabStyle.labelFont)
                    .tracking(ShellTabStyle.labelTracking)
                    .lineLimit(1)
                    .foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: ShellTabStyle.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.label)
        .accessibilityInputLabels([tab.shortLabel, tab.label])
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(tab.shortLabel, systemImage: isActive ? tab.systemImageFilled : tab.systemImage)
        }
    }

    /// Selection reads by color, the filled symbol and the sliding bar. No glow, no scale.
    private var iconSlot: some View {
        ZStack(alignment: .bottom) {
            Image(systemName: isActive ? tab.systemImageFilled : tab.systemImage)
                .font(.system(size: FDS.Icon.lg, weight: isActive ? .semibold : .regular))
                .foregroundStyle(tint)
                .symbolRenderingMode(.hierarchical)
                .frame(height: ShellTabStyle.iconSlotHeight)
            if isActive {
                Capsule()
                    .fill(Color.ember)
                    .frame(width: 14, height: 2.5)
                    .offset(y: 2)
                    .matchedGeometryEffect(id: "tab-dot", in: namespace)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - ARIA Center Button (Chat + Voice toggle)

struct ARIATabButton: View {
    var namespace: Namespace.ID
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isActive: Bool { store.navigation.activeTab == .chat }
    private var isVoiceMode: Bool { store.chat.ariaVoiceMode }
    private var title: String { isVoiceMode ? "Voice" : "ARIA" }

    var body: some View {
        Button {
            ForgeHaptics.play(.selection)
            withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
                store.navigation.activeTab = .chat
            }
        } label: {
            VStack(spacing: 3) {
                orb
                Text(title)
                    .font(ShellTabStyle.labelFont)
                    .tracking(ShellTabStyle.labelTracking)
                    .lineLimit(1)
                    .foregroundStyle(isActive ? ShellTabStyle.active : ShellTabStyle.inactive)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: ShellTabStyle.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(AriaNestPressStyle(haptic: false))
        .onLongPressGesture(minimumDuration: 0.55) {
            toggleVoiceMode()
        }
        .accessibilityLabel(isVoiceMode ? "ARIA Voice" : "ARIA")
        .accessibilityHint("Long-press to switch voice mode")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction(named: isVoiceMode ? "Switch to chat" : "Switch to voice") {
            toggleVoiceMode()
        }
        .accessibilityShowsLargeContentViewer {
            Label(title, systemImage: "text.bubble")
        }
    }

    /// 32 pt mark in the same 26 pt slot as the other tabs' icons, so every
    /// label sits on one baseline. No backdrop wash.
    private var orb: some View {
        ZStack {
            ARIAIdentityMark(
                state: isVoiceMode ? .listening : .idle,
                mood: isVoiceMode ? .focused : .energized,
                size: 32,
                amplitude: isVoiceMode ? 0.4 : 0.2
            )
            .environment(\.forgeMinimalAnimation, !isActive && !isVoiceMode)
        }
        .frame(height: ShellTabStyle.iconSlotHeight)
        .accessibilityHidden(true)
    }

    private func toggleVoiceMode() {
        ForgeHaptics.play(.press)
        withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
            store.chat.ariaVoiceMode.toggle()
            store.navigation.activeTab = .chat
            store.chat.ariaVoiceLaunch = store.chat.ariaVoiceMode
        }
    }
}

// MARK: - TabItem extensions
// Requires TabItem enum to have cases: .home, .chat, .workout, .lifestyle, .sleep, .profile
// Each needs: label: String, systemImage: String, systemImageFilled: String

extension TabItem {
    /// Short labels for the 7-tab bar so nothing clips on small phones.
    var shortLabel: String {
        switch self {
        case .home: return "Home"
        case .workout: return "Train"
        case .chat: return "ARIA"
        case .lifestyle: return "Life"
        case .sleep: return "Sleep"
        case .progress: return "Stats"
        case .profile: return "You"
        }
    }

    var systemImageFilled: String {
        switch self {
        case .home:      return "house.fill"
        case .chat:      return "message.fill"
        case .workout:   return "dumbbell.fill"
        case .lifestyle: return "leaf.fill"
        case .sleep:     return "moon.fill"
        case .progress:  return "chart.line.uptrend.xyaxis"
        case .profile:   return "person.fill"
        }
    }
}
