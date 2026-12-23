import SwiftUI
import UIKit
import ForgeCore

// MARK: - Auth Welcome — editorial showcase & Day-0 presence

/// First gate before sign-up or sign-in:
/// - Sample 0 renders a calm, non-Metal ARIA centerpiece immediately so there
///   is never a blank screen behind the header and primary CTA.
/// - Once `LaunchFirstFrame.afterMainThreadSamples()` completes, the 4-chapter
///   showcase deck reveals smoothly with zero layout jump.
struct AuthWelcomeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let presence = AriaPresence.shared

    @State private var page = 0
    @State private var appeared = false
    @State private var revealWelcomeChrome = false
    @State private var autoAdvancePaused = false
    @State private var showSignIn = false
    @State private var showSignUp = false
    @State private var showRestore = false
    @State private var autoAdvanceTask: Task<Void, Never>?

    private let pages = AuthHookPage.all

    private var activePage: AuthHookPage {
        pages[safe: page] ?? pages[0]
    }

    var body: some View {
        ZStack {
            Color.background
                .ignoresSafeArea()

            if revealWelcomeChrome {
                PremiumAtmosphere(
                    accent: activePage.accent,
                    secondary: activePage.frost
                )
            }

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, ForgeLayout.screenInset)
                    .padding(.top, ForgeLayout.screenTop)
                    .premiumEntrance(index: 0, appeared: appeared)

                if revealWelcomeChrome {
                    TabView(selection: $page) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { index, hook in
                            AuthHookPageView(
                                page: hook,
                                isActive: page == index,
                                isSpeaking: presence.isSpeaking,
                                onToggleSpeak: toggleWelcomeSpeech,
                                onUserInteraction: {
                                    autoAdvancePaused = true
                                    autoAdvanceTask?.cancel()
                                }
                            )
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .forgeAnimation(ForgeMotion.smooth, value: page)
                    .onChange(of: page) { oldValue, newValue in
                        // Manual swipe backward or away from page 0 pauses surprises.
                        if newValue < oldValue {
                            autoAdvancePaused = true
                        }
                        if newValue != 0 && presence.isSpeaking {
                            AriaPresence.shared.stopSpeaking()
                        }
                        scheduleAutoAdvance()
                    }
                } else {
                    // Launch-safe static stage on sample 0 — identical spatial anchor
                    // to Page 0 so revealing the showcase never shifts the layout.
                    AuthHookPageView(
                        page: pages[0],
                        isActive: true,
                        isSpeaking: presence.isSpeaking,
                        onToggleSpeak: toggleWelcomeSpeech,
                        allowInteractiveChrome: false
                    )
                }

                bottomDock
                    .premiumEntrance(index: 2, appeared: appeared)
            }
        }
        .sheet(isPresented: $showSignIn) {
            AuthSignInView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $showSignUp) {
            AuthSignUpFlowView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showRestore) {
            AccountRestoreSheet()
                .environmentObject(store)
        }
        .task {
            await Task.yield()
            withAnimation(reduceMotion ? nil : ForgeMotion.gentle.delay(0.05)) { appeared = true }
            // TabView + nested cards wait out the sample windows so sample 0..3 stay fast.
            await LaunchFirstFrame.afterMainThreadSamples()
            guard !Task.isCancelled else { return }
            revealWelcomeChrome = true
            scheduleAutoAdvance()
        }
        .onChange(of: presence.isSpeaking) { _, speaking in
            if speaking {
                autoAdvanceTask?.cancel()
            } else {
                scheduleAutoAdvance()
            }
        }
        .onDisappear {
            autoAdvanceTask?.cancel()
            AriaPresence.shared.stopSpeaking()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                autoAdvanceTask?.cancel()
                AriaPresence.shared.stopSpeaking()
            } else {
                scheduleAutoAdvance()
            }
        }
    }

    private func toggleWelcomeSpeech() {
        autoAdvancePaused = true
        autoAdvanceTask?.cancel()
        if presence.isSpeaking {
            AriaPresence.shared.stopSpeaking()
        } else {
            AriaPresence.shared.speak(AriaOnboardingGuide.welcomeSpokenLine, interrupt: true)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: FDS.Spacing.md) {
            HStack(spacing: FDS.Spacing.sm) {
                ForgeBrandMark(size: 20)
                Text("Forge")
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            }
            Spacer(minLength: FDS.Spacing.sm)
            AriaSpokenMuteButton()
            // Nothing to sign back into while Cognito isn't configured;
            // Get started is the way in.
            if ForgeAuthClient.shared.offersSignIn {
                signInButton
            }
        }
    }

    private var signInButton: some View {
        Button {
            autoAdvanceTask?.cancel()
            AriaPresence.shared.stopSpeaking()
            showSignIn = true
        } label: {
            Text("Sign in")
                .font(HomeType.label)
                .foregroundStyle(Color.textPrimary)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                .padding(.horizontal, FDS.Spacing.md)
                .frame(minHeight: ForgeUX.minTap)
                .background(
                    Capsule()
                        .fill(Color.wellFill)
                        .frame(height: 34)
                )
                .overlay(
                    Capsule()
                        .stroke(Color.wellBorder, lineWidth: ForgeUX.hairline)
                        .frame(height: 34)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.96, pressHaptic: false))
        .layoutPriority(1)
        .accessibilityLabel("Sign in")
        .accessibilityHint("Sign in to an existing Forge account")
    }

    // MARK: - Progress & Bottom Dock

    private var interactiveProgress: some View {
        HStack(spacing: FDS.Spacing.xs) {
            ForEach(0..<pages.count, id: \.self) { i in
                Button {
                    ForgeHaptics.play(.selection)
                    autoAdvancePaused = true
                    autoAdvanceTask?.cancel()
                    withForgeMotion(ForgeMotion.snappy) {
                        page = i
                    }
                } label: {
                    Capsule()
                        .fill(i == page ? Color.paper : Color.trackFill)
                        .frame(width: i == page ? 26 : 8, height: 4)
                        .frame(minWidth: 28, minHeight: ForgeUX.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ForgePressStyle(scale: 0.94, pressHaptic: false))
                .accessibilityLabel(pages[i].kicker)
                .accessibilityValue(i == page ? "Current, \(i + 1) of \(pages.count)" : "\(i + 1) of \(pages.count)")
                .accessibilityAddTraits(i == page ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var bottomDock: some View {
        VStack(spacing: ForgeLayout.rowGap) {
            interactiveProgress

            VStack(spacing: ForgeLayout.tileGap) {
                ForgePrimaryButton(title: "Get started", icon: "arrow.right", variant: .paper) {
                    autoAdvanceTask?.cancel()
                    AriaPresence.shared.stopSpeaking()
                    showSignUp = true
                }

                utilityActionsRow

                if !dynamicTypeSize.isAccessibilitySize {
                    Text("Lifestyle fitness coaching · Built around real life")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.bottom, FDS.Spacing.sm)
    }

    private var utilityActionsRow: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            if page < pages.count - 1 {
                Button {
                    ForgeHaptics.play(.press)
                    autoAdvancePaused = true
                    autoAdvanceTask?.cancel()
                    withForgeMotion(ForgeMotion.smooth) {
                        page = min(pages.count - 1, page + 1)
                    }
                } label: {
                    HStack(spacing: FDS.Spacing.xs) {
                        Text(page == 0 ? "See how it works" : "Next")
                        Image(systemName: "chevron.right")
                            .font(.system(size: FDS.Icon.xs, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .font(HomeType.label)
                    .foregroundStyle(Color.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
                    .background(
                        RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                            .fill(Color.wellFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                            .stroke(Color.wellBorder, lineWidth: ForgeUX.hairline)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(ForgePressStyle(scale: 0.98, pressHaptic: false))
                .accessibilityLabel("See how it works")
                .accessibilityHint("Shows the next feature overview")
            }

            Button {
                autoAdvanceTask?.cancel()
                AriaPresence.shared.stopSpeaking()
                showRestore = true
            } label: {
                HStack(spacing: FDS.Spacing.xs) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: FDS.Icon.xs, weight: .medium))
                        .accessibilityHidden(true)
                    Text(page < pages.count - 1 ? "Restore" : "Restore from an export")
                }
                .font(HomeType.label)
                .foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
                .background(
                    RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                        .fill(Color.wellFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                        .stroke(Color.wellBorder, lineWidth: ForgeUX.hairline)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.98, pressHaptic: false))
            .accessibilityLabel("Restore from an export")
        }
    }

    private func scheduleAutoAdvance() {
        autoAdvanceTask?.cancel()
        guard revealWelcomeChrome,
              !autoAdvancePaused,
              !presence.isSpeaking,
              !reduceMotion,
              !UIAccessibility.isVoiceOverRunning,
              page < pages.count - 1 else { return }
        autoAdvanceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(5200))
            guard !Task.isCancelled, !autoAdvancePaused, !presence.isSpeaking else { return }
            withForgeMotion(ForgeMotion.smooth) {
                page = min(pages.count - 1, page + 1)
            }
        }
    }
}

// MARK: - Hook content

private struct AuthHookPage: Identifiable {
    let id: String
    let kicker: String
    let title: String
    let body: String
    let accent: Color
    let frost: Color
    let reward: String

    static let all: [AuthHookPage] = [
        AuthHookPage(
            id: "aria",
            kicker: "Meet your coach",
            title: AriaOnboardingGuide.welcomeTitle,
            body: "Turn Apple Watch, Oura, and Apple Health into one calm daily readiness call — ARIA explains what shifted and what to do today.",
            accent: Color.ember,
            frost: ForgeProgressChrome.plate,
            reward: "Apple Watch · HealthKit · ARIA"
        ),
        AuthHookPage(
            id: "readiness",
            kicker: "Your health mosaic",
            title: "Know when to push, and when to recover.",
            body: "Last night’s sleep, HRV, resting heart rate, and recent training load become a personal 30-day baseline — no extra hardware required.",
            accent: Color.steel,
            frost: ForgeProgressChrome.plate,
            reward: "Personal baseline · No hardware lock-in"
        ),
        AuthHookPage(
            id: "life",
            kicker: "Cycle-aware & connected",
            title: "Training that adapts — and consent-gated partner sync.",
            body: "Switch between AI-Powered and Clinical cycle views that tune your training, with private partner updates shared only when you invite them.",
            accent: Color.success,
            frost: ForgeProgressChrome.plate,
            reward: "AI + Clinical · Shared by consent only"
        ),
        AuthHookPage(
            id: "forge",
            kicker: "On-device privacy",
            title: "AI coaching that stays on your iPhone.",
            body: "Your HealthKit samples, cycle logs, and photos never leave your device. Connect Apple Health when ready and get your first plan in 90 seconds.",
            accent: Color.paper,
            frost: Color.ember,
            reward: "On-device first · Zero ad-tech"
        ),
    ]
}

// MARK: - Showcase Slide Views

private struct AuthHookPageView: View {
    let page: AuthHookPage
    let isActive: Bool
    let isSpeaking: Bool
    let onToggleSpeak: () -> Void
    var onUserInteraction: () -> Void = {}
    var allowInteractiveChrome: Bool = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var readinessHigh = true
    @State private var waterLogged = false
    @State private var waterPulse = false
    @State private var chatScenario = 0

    var body: some View {
        pageLayout
            .opacity(isActive ? 1 : 0.45)
            .scaleEffect(isActive ? 1 : 0.97)
            .forgeAnimation(ForgeMotion.smooth, value: isActive)
    }

    /// Showcase card + editorial copy when vertical space fits; copy + visual
    /// compactly above fold, and scrolling at Accessibility text sizes.
    @ViewBuilder
    private var pageLayout: some View {
        if dynamicTypeSize.isAccessibilitySize {
            scrollingCopyPage
        } else {
            ViewThatFits(in: .vertical) {
                fullPage
                compactShowcasePage
                scrollingCopyPage
            }
        }
    }

    private var fullPage: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            Spacer(minLength: FDS.Spacing.xs)
            showcaseArtifact
            copyBlock
            Spacer(minLength: FDS.Spacing.xs)
        }
    }

    private var compactShowcasePage: some View {
        VStack(spacing: ForgeLayout.rowGap) {
            Spacer(minLength: FDS.Spacing.xs)
            if page.id == "aria" && allowInteractiveChrome {
                hearAriaPill
            }
            copyBlock
            Spacer(minLength: FDS.Spacing.xs)
        }
    }

    private var scrollingCopyPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: ForgeLayout.sectionGap) {
                if page.id == "aria" && allowInteractiveChrome {
                    hearAriaPill
                        .padding(.horizontal, ForgeLayout.screenInset)
                }
                copyBlock
            }
            .padding(.vertical, FDS.Spacing.lg)
        }
    }

    private var copyBlock: some View {
        VStack(spacing: ForgeLayout.rowGap) {
            VStack(spacing: ForgeLayout.pairGap) {
                Text(page.kicker)
                    .forgeSectionLabel(tint: page.id == "forge" ? Color.ember : page.accent)
                    .multilineTextAlignment(.center)

                Text(page.title)
                    .font(FDS.TypeScale.Dynamic.pageTitle)
                    .foregroundStyle(Color.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
            }

            Text(page.body)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .forgeWrapping()

            Text(page.reward)
                .font(HomeType.label)
                .foregroundStyle(page.id == "forge" ? Color.ember : Color.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.top, FDS.Spacing.xxs)
        }
        .padding(.horizontal, ForgeLayout.screenInset)
    }

    // MARK: - Crafted Visual Artifacts

    @ViewBuilder
    private var showcaseArtifact: some View {
        if page.id == "aria" {
            ariaVisual
        } else {
            iconVisual
        }
    }

    /// Architectural Forge Nest centerpiece on static `LaunchBrandField.ariaMarkAsset`
    /// cradled in pure-SwiftUI `AriaNestGeometry` rings + interactive voice audition capsule.
    private var ariaVisual: some View {
        let outerRing: CGFloat = 204
        let markSize: CGFloat = 112

        return VStack(spacing: ForgeLayout.rowGap) {
            Button {
                guard allowInteractiveChrome else { return }
                ForgeHaptics.play(.press)
                onToggleSpeak()
            } label: {
                ZStack {
                    ForEach(0..<AriaNestGeometry.ringCount, id: \.self) { idx in
                        let pose = AriaNestGeometry.livingHex(
                            index: idx,
                            time: isSpeaking ? AriaNestGeometry.stillPose + 0.35 : AriaNestGeometry.stillPose,
                            presence: isSpeaking ? .speaking : .idle,
                            amplitude: isSpeaking ? 0.65 : 0.28,
                            reduceMotion: reduceMotion
                        )
                        ForgeWelcomeNestRingShape(wavePhase: pose.wavePhase, waveAmp: pose.waveAmp)
                            .stroke(
                                Color(forgeHex: AriaNestGeometry.ringHex(at: idx))
                                    .opacity(isSpeaking ? min(0.92, pose.opacity) : pose.opacity * 0.45),
                                lineWidth: isSpeaking ? ForgeUX.stroke : ForgeUX.hairline
                            )
                            .frame(
                                width: outerRing * CGFloat(pose.rx),
                                height: outerRing * CGFloat(pose.ry)
                            )
                            .rotationEffect(.radians(pose.rotation))
                            .scaleEffect(isSpeaking && !reduceMotion ? 1.05 : 1)
                            .animation(reduceMotion ? nil : ForgeMotion.smooth, value: isSpeaking)
                    }

                    // Static mark matches splash dismissal frame with zero Metal pipeline hit.
                    Image(LaunchBrandField.ariaMarkAsset)
                        .resizable()
                        .frame(width: markSize, height: markSize)
                        .accessibilityHidden(true)
                }
                .frame(width: outerRing, height: outerRing)
                .contentShape(Circle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.97, pressHaptic: false))
            .allowsHitTesting(allowInteractiveChrome)
            .accessibilityLabel(isSpeaking ? "Stop ARIA" : "Hear ARIA")
            .accessibilityHint("Plays her welcome line")

            if allowInteractiveChrome {
                hearAriaPill
            }
        }
    }

    @ViewBuilder
    private var iconVisual: some View {
        switch page.id {
        case "readiness":
            readinessPreviewCard
        case "life":
            lifeMosaicPreviewCard
        default:
            firstChatPreviewCard
        }
    }

    private var hearAriaPill: some View {
        Button {
            ForgeHaptics.play(.press)
            onToggleSpeak()
        } label: {
            HStack(spacing: FDS.Spacing.sm) {
                Image(systemName: isSpeaking ? "waveform" : "play.fill")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(isSpeaking ? Color.ember : Color.paper)
                    .accessibilityHidden(true)
                Text(isSpeaking ? "ARIA is speaking · Tap to stop" : "Hear ARIA introduce herself")
                    .font(HomeType.label)
                    .foregroundStyle(isSpeaking ? Color.textPrimary : Color.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(ForgeLayout.labelMinScale)
            }
            .padding(.horizontal, FDS.Spacing.lg)
            .frame(minHeight: ForgeUX.minTap)
            .background(
                Capsule()
                    .fill(isSpeaking ? Color.ember.opacity(0.16) : Color.wellFill)
                    .frame(height: 36)
            )
            .overlay(
                Capsule()
                    .stroke(isSpeaking ? Color.ember.opacity(0.42) : Color.wellBorder, lineWidth: ForgeUX.hairline)
                    .frame(height: 36)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.97, pressHaptic: false))
        .accessibilityLabel(isSpeaking ? "ARIA is speaking. Tap to stop." : "Hear ARIA introduce herself")
    }

    /// Interactive readiness card: tap to feel how Forge scales today's brief.
    private var readinessPreviewCard: some View {
        let score = readinessHigh ? 86 : 54
        let accent: Color = readinessHigh ? .vitality : .amber
        let status = readinessHigh ? "Green light" : "Ease off"
        let sessionTitle = readinessHigh ? "Upper strength · 45 min" : "Active recovery · 25 min"
        let sessionBody = readinessHigh
            ? "7h 42m sleep and steady HRV — cleared for heavy compounds, accessories optional."
            : "5h 18m sleep and elevated strain — heavy loads swapped for mobility and walk."

        return VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader("TODAY'S BRIEF", meta: status, metaColor: accent, tint: Color.steel)

            HStack(spacing: ForgeLayout.rowGap) {
                ForgeProgressRing(
                    progress: score,
                    energy: accent,
                    size: 78,
                    stroke: 7,
                    animate: true
                ) {
                    VStack(spacing: 0) {
                        Text("\(score)")
                            .font(ForgeType.title)
                            .foregroundStyle(Color.textPrimary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("READY")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                    }
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(sessionTitle)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                    Text(sessionBody)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(3)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ForgeProgressBar(fraction: Double(score) / 100.0, tint: accent, height: 4)
                .accessibilityHidden(true)

            HStack(spacing: FDS.Spacing.sm) {
                previewStatePill(title: "86 · Green light", active: readinessHigh, tint: .vitality) {
                    onUserInteraction()
                    ForgeHaptics.play(.selection)
                    withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { readinessHigh = true }
                }
                previewStatePill(title: "54 · Low sleep", active: !readinessHigh, tint: .amber) {
                    onUserInteraction()
                    ForgeHaptics.play(.selection)
                    withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { readinessHigh = false }
                }
            }
        }
        .forgeContentCard(accent: Color.steel, padding: ForgeLayout.compactCardPadding)
        .padding(.horizontal, ForgeLayout.screenInset)
    }

    /// Interactive Day Mosaic card: tap Water to see a tessera light up.
    private var lifeMosaicPreviewCard: some View {
        let litCount = waterLogged ? 5 : 4
        return VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader("YOUR DAY MOSAIC", meta: "\(litCount) of 5 lit", metaColor: Color.success, tint: Color.success)

            ForgeMosaicStrip(
                lit: [true, true, waterLogged, true, true],
                pulseIndex: waterPulse ? 2 : nil,
                energy: Color.success,
                size: 30
            )

            Button {
                onUserInteraction()
                ForgeHaptics.play(.selection)
                withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
                    waterLogged.toggle()
                    if waterLogged { waterPulse = true }
                }
                if waterLogged {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(360))
                        withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
                            waterPulse = false
                        }
                    }
                }
            } label: {
                HStack(spacing: ForgeLayout.rowGap) {
                    ForgeIconWell(
                        systemImage: waterLogged ? "checkmark.circle.fill" : "drop.fill",
                        tint: waterLogged ? Color.success : Color.steel,
                        diameter: 32
                    )
                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        Text(waterLogged ? "Water logged · full day lit" : "Tap to log Water")
                            .font(HomeType.status)
                            .foregroundStyle(Color.textPrimary)
                        Text("2 busy windows today — evening lift moved to 5:30 PM.")
                            .font(HomeType.body)
                            .foregroundStyle(Color.textTertiary)
                            .lineLimit(2)
                            .forgeWrapping()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .forgeWell()
                .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.98, pressHaptic: false))
            .accessibilityLabel(waterLogged ? "Water logged, 5 of 5 complete" : "Tap to preview logging water")
        }
        .forgeContentCard(accent: Color.success, padding: ForgeLayout.compactCardPadding)
        .padding(.horizontal, ForgeLayout.screenInset)
    }

    /// Interactive First Session preview showing ARIA tone across different mornings.
    private var firstChatPreviewCard: some View {
        let userText = chatScenario == 0
            ? "Slept 5h and only have 35 mins today."
            : "Slept 8h, feeling great — let’s push."
        let ariaText = chatScenario == 0
            ? "Got it. Heavy doubles off — crisp 30-min push and an earlier wind-down tonight."
            : "Green light. Adding a top backoff set on bench and keeping accessories clean."

        return VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader("FIRST SESSION", meta: "Adaptive", metaColor: Color.ember, tint: Color.ember)

            HStack(spacing: FDS.Spacing.sm) {
                previewStatePill(title: "Short night", active: chatScenario == 0, tint: .ember) {
                    onUserInteraction()
                    ForgeHaptics.play(.selection)
                    withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { chatScenario = 0 }
                }
                previewStatePill(title: "Peak day", active: chatScenario == 1, tint: .vitality) {
                    onUserInteraction()
                    ForgeHaptics.play(.selection)
                    withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { chatScenario = 1 }
                }
            }

            VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
                HStack {
                    Spacer(minLength: 36)
                    Text(userText)
                        .font(HomeType.body)
                        .foregroundStyle(Color.background)
                        .padding(.horizontal, FDS.Spacing.md)
                        .padding(.vertical, FDS.Spacing.sm)
                        .background(Color.paper)
                        .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
                }

                HStack {
                    Text(ariaText)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                        .lineSpacing(2)
                        .padding(.horizontal, FDS.Spacing.md)
                        .padding(.vertical, FDS.Spacing.sm)
                        .forgeWell()
                    Spacer(minLength: 20)
                }
            }

            ForgeMosaicStrip(
                lit: Array(repeating: true, count: ForgeMosaicTracks.count),
                energy: Color.ember,
                size: 24
            )
            .accessibilityHidden(true)
        }
        .forgeContentCard(accent: Color.ember, padding: ForgeLayout.compactCardPadding)
        .padding(.horizontal, ForgeLayout.screenInset)
    }

    private func previewStatePill(
        title: String,
        active: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(active ? Color.textPrimary : Color.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(ForgeLayout.labelMinScale)
                .padding(.horizontal, FDS.Spacing.md)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                    Capsule()
                        .fill(active ? tint.opacity(0.18) : Color.wellFill)
                )
                .overlay(
                    Capsule()
                        .stroke(active ? tint.opacity(0.45) : Color.wellBorder, lineWidth: ForgeUX.hairline)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.96, pressHaptic: false))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct ForgeWelcomeNestRingShape: Shape {
    var wavePhase: Double
    var waveAmp: Double

    func path(in rect: CGRect) -> Path {
        let points = AriaNestGeometry.nestRingPoints(
            roundness: AriaNestGeometry.cornerRoundness,
            wavePhase: wavePhase,
            waveAmp: waveAmp
        )
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let halfW = rect.width * 0.5
        let halfH = rect.height * 0.5
        var path = Path()
        for (i, pt) in points.enumerated() {
            let mapped = CGPoint(
                x: center.x + CGFloat(pt.x) * halfW,
                y: center.y + CGFloat(pt.y) * halfH
            )
            if i == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        path.closeSubpath()
        return path
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

#Preview("Auth welcome") {
    AuthWelcomeView()
        .environmentObject(AppStore())
        .preferredColorScheme(.dark)
}
