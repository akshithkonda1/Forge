import SwiftUI
import UIKit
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
    /// The five tabs on the system tab bar. `store.navigation.activeTab` still
    /// takes all seven `TabItem` values, so old deep links keep working:
    /// Stats opens over Train and You opens over the current tab.
    @State private var shellTab: TabItem = .home
    @State private var shellCover: ShellCover?
    /// Sole Cycle Health host. Home used to present a second cover on the same
    /// `pendingCycleHealthOpen` flag, which blanked or stuck the page.
    @State private var showCycleHealth = false
    @State private var showHydration = false
    @State private var showClinicalData = false
    @State private var cycleInitialPane: MenstrualHealthView.Pane = .me
    @ObservedObject private var wakeStore = SleepWakeStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The tour card hides while the keyboard is up.
    @State private var keyboardVisible = false

    private var waitingToMeetAria: Bool {
        // Only on the ARIA tab. Covering Home from launch left the splash
        // and meet sheet stacked and made the page look frozen.
        !store.session.hasMetAria && store.navigation.activeTab == .chat
    }

    var body: some View {
        // A view that already presents a cover can't present another. While
        // Stats or You is up, the other covers and sheets present from inside
        // that cover, on top of it, so a heart alert or a deep link still shows.
        shellPresentations(shell, live: shellCover == nil)
    }

    private var shell: some View {
        ZStack(alignment: .bottom) {
            // Shell canvas: the shared screen atmosphere (tabs paint their own on top).
            Color.clear
                .ignoresSafeArea()
                .forgeScreenBackground(accent: .ember)

            TabView(selection: tabSelection) {
                Tab(TabItem.home.shortLabel, systemImage: TabItem.home.systemImage, value: TabItem.home) {
                    shellTabContent { HomeView() }
                }
                Tab(TabItem.workout.shortLabel, systemImage: TabItem.workout.systemImage, value: TabItem.workout) {
                    shellTabContent { WorkoutView() }
                }
                Tab(TabItem.chat.shortLabel, systemImage: TabItem.chat.systemImage, value: TabItem.chat) {
                    shellTabContent { ChatView() }
                        // The meet screen covers the whole shell, bar included.
                        .toolbar(waitingToMeetAria ? .hidden : .automatic, for: .tabBar)
                }
                Tab(TabItem.lifestyle.shortLabel, systemImage: TabItem.lifestyle.systemImage, value: TabItem.lifestyle) {
                    shellTabContent { LifestyleView() }
                }
                Tab(TabItem.sleep.shortLabel, systemImage: TabItem.sleep.systemImage, value: TabItem.sleep) {
                    shellTabContent { SleepView() }
                }
            }
            // Hold the ARIA tab to switch voice mode, as the old center button did.
            .background {
                TabBarItemLongPress(
                    itemTitle: TabItem.chat.shortLabel,
                    actionName: store.chat.ariaVoiceMode ? "Switch to chat" : "Switch to voice"
                ) {
                    toggleVoiceMode()
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }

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
            route(tab)
        }
        .onChange(of: shellCover) { _, cover in
            // Closing Stats or You hands the shell back to the tab underneath,
            // so the same deep link can open the cover again later.
            if cover == nil, !TabItem.shellTabs.contains(store.navigation.activeTab) {
                store.navigation.activeTab = shellTab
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
            route(store.navigation.activeTab)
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
        .fullScreenCover(item: $shellCover) { cover in
            shellPresentations(shellCoverPage(cover), live: shellCover != nil)
        }
    }

    /// Stats or You, over the tab bar.
    private func shellCoverPage(_ cover: ShellCover) -> some View {
        NavigationStack {
            Group {
                switch cover {
                case .progress: ProgressPageView()
                case .profile: ProfileTabView()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if store.session.isOnboarded && !keyboardVisible {
                    ForgeTutorialCoach()
                }
            }
            .forgeReadableWidth()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShellCoverCloseButton(label: cover.closeLabel) {
                        shellCover = nil
                    }
                }
            }
        }
        .forgeHealthWriteToast()
        .preferredColorScheme(.dark)
        .environmentObject(store)
    }

    /// Cycle Health, clinical data, Hydration, the wake screen, the weekly
    /// review and the heart alert. They're attached to the shell and again
    /// inside the Stats or You cover, and only one host is live at a time.
    private func shellPresentations<Content: View>(_ content: Content, live: Bool) -> some View {
        content
            .fullScreenCover(isPresented: hosted($showCycleHealth, live: live)) {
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
            .fullScreenCover(isPresented: hosted($showClinicalData, live: live)) {
                ClinicalDataNonPHIView()
                    .environmentObject(store)
            }
            .fullScreenCover(isPresented: hosted($showHydration, live: live)) {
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
                get: { live && wakeStore.isRinging },
                set: { if !$0, live { wakeStore.dismiss() } }
            )) {
                SleepWakeScreen()
                    .environmentObject(store)
            }
            .sheet(isPresented: hosted($weeklyReview.showSheet, live: live)) {
                WeeklyAriaReviewSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: hosted(Binding(
                get: { store.health.cardiacEmergencySheetPresented && store.health.activeCardiacEmergency != nil },
                set: { store.health.cardiacEmergencySheetPresented = $0 }
            ), live: live)) {
                if let emergency = store.health.activeCardiacEmergency {
                    AriaCardiacEmergencySheet(emergency: emergency)
                        .environmentObject(store)
                }
            }
    }

    /// A presentation flag that only the live host shows. The other host
    /// ignores the system's dismissal, so moving hosts keeps the flag set
    /// and the page reappears on the live host.
    private func hosted(_ flag: Binding<Bool>, live: Bool) -> Binding<Bool> {
        Binding(
            get: { live && flag.wrappedValue },
            set: { newValue in
                if newValue {
                    flag.wrappedValue = true
                } else if live {
                    flag.wrappedValue = false
                }
            }
        )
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

    /// The bar shows `shellTab`; a tap writes the shared tab so stores,
    /// the tour and deep links all see the same selection.
    private var tabSelection: Binding<TabItem> {
        Binding(
            get: { shellTab },
            set: { tab in
                guard tab != store.navigation.activeTab else { return }
                ForgeHaptics.play(.selection)
                store.navigation.activeTab = tab
            }
        )
    }

    /// Hold the ARIA tab: voice on or off, and land on ARIA. Same steps the
    /// old center button ran on its long press.
    private func toggleVoiceMode() {
        ForgeHaptics.play(.press)
        withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
            store.chat.ariaVoiceMode.toggle()
            store.navigation.activeTab = .chat
            store.chat.ariaVoiceLaunch = store.chat.ariaVoiceMode
        }
    }

    /// Five tabs on the bar; Stats and You open as covers.
    private func route(_ tab: TabItem) {
        switch tab {
        case .progress:
            shellTab = .workout
            shellCover = .progress
        case .profile:
            shellCover = .profile
        default:
            shellTab = tab
            shellCover = nil
        }
    }

    /// What every tab shares: the tour card docked above the bar, and the
    /// readable column on iPad. The system tab bar keeps each tab alive, so
    /// a tab's place (segment, range, scroll) survives a switch.
    @ViewBuilder
    private func shellTabContent<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if store.session.isOnboarded && !waitingToMeetAria && !keyboardVisible && shellCover == nil {
                    ForgeTutorialCoach()
                }
            }
            .forgeReadableWidth()
    }
}

/// Press-and-hold on one item of the system tab bar. SwiftUI's `Tab` takes no
/// gestures, so this finds the window's `UITabBar` and adds one long-press
/// recognizer that runs only when the press starts on the item whose
/// accessibility label is `itemTitle` (the tab's own title). It doesn't cancel
/// touches, so an ordinary tap still selects the tab, and releasing a hold on
/// ARIA lands on ARIA, as the old button did. If the bar can't be found (iPad's
/// floating bar, for one), nothing is added and tabs work as usual.
/// VoiceOver can't hold, so the same item also gets a custom action named
/// `actionName` ("Switch to voice" or "Switch to chat"), as the old button had.
private struct TabBarItemLongPress: UIViewRepresentable {
    let itemTitle: String
    let actionName: String
    let onLongPress: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(itemTitle: itemTitle, actionName: actionName, onLongPress: onLongPress)
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        context.coordinator.onLongPress = onLongPress
        context.coordinator.actionName = actionName
        uiView.coordinator = context.coordinator
        uiView.installIfNeeded()
        // The bar can rebuild its item views, so the action goes back on
        // each update (tab change, voice on or off).
        context.coordinator.applyAccessibilityAction()
    }

    final class ProbeView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            installIfNeeded()
            // The bar can arrive a beat after this view does.
            Task { @MainActor [weak self] in self?.installIfNeeded() }
        }

        func installIfNeeded() {
            guard let coordinator, let root = window?.rootViewController,
                  let tabBar = Self.tabBar(in: root) else { return }
            coordinator.install(on: tabBar)
        }

        /// The shell's tab bar controller, searched through child controllers
        /// only, so a cover (Stats, You, Cycle Health) is never mistaken for it.
        private static func tabBar(in controller: UIViewController) -> UITabBar? {
            if let tabs = controller as? UITabBarController { return tabs.tabBar }
            for child in controller.children {
                if let bar = tabBar(in: child) { return bar }
            }
            return nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let itemTitle: String
        var actionName: String
        var onLongPress: () -> Void
        private weak var tabBar: UITabBar?
        private weak var recognizer: UILongPressGestureRecognizer?

        init(itemTitle: String, actionName: String, onLongPress: @escaping () -> Void) {
            self.itemTitle = itemTitle
            self.actionName = actionName
            self.onLongPress = onLongPress
        }

        func applyAccessibilityAction() {
            guard let bar = tabBar, let item = Self.itemView(titled: itemTitle, in: bar) else { return }
            if item.accessibilityCustomActions?.first?.name == actionName { return }
            let action = UIAccessibilityCustomAction(name: actionName) { [weak self] _ in
                MainActor.assumeIsolated { self?.onLongPress() }
                return true
            }
            item.accessibilityCustomActions = [action]
        }

        func install(on bar: UITabBar) {
            guard tabBar !== bar else {
                applyAccessibilityAction()
                return
            }
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            let press = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
            // Same hold as the old ARIA button.
            press.minimumPressDuration = 0.55
            press.cancelsTouchesInView = false
            press.delegate = self
            bar.addGestureRecognizer(press)
            tabBar = bar
            recognizer = press
            applyAccessibilityAction()
        }

        @objc private func handle(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let bar = tabBar,
                  let item = Self.itemView(titled: itemTitle, in: bar),
                  item.bounds.contains(press.location(in: item)) else { return }
            onLongPress()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }

        /// The bar's item view for a tab, found by its accessibility label
        /// (the tab's title) rather than by private view classes.
        private static func itemView(titled title: String, in view: UIView) -> UIView? {
            for subview in view.subviews {
                if subview.isAccessibilityElement, subview.accessibilityLabel == title {
                    return subview
                }
                if let found = itemView(titled: title, in: subview) { return found }
            }
            return nil
        }
    }
}

/// Surfaces that left the tab bar and open over it.
enum ShellCover: String, Identifiable {
    case progress
    case profile

    var id: String { rawValue }

    var closeLabel: String {
        switch self {
        case .progress: return "Close Stats"
        case .profile: return "Close You"
        }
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

// MARK: - TabItem extensions

extension TabItem {
    /// The five tabs on the system tab bar, in order. Stats (`.progress`)
    /// opens from Train and You (`.profile`) from Home's photo.
    static let shellTabs: [TabItem] = [.home, .workout, .chat, .lifestyle, .sleep]

    /// Short labels for the tab bar and covers so nothing clips on small phones.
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
