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
                                onToggleSpeak: toggleWelcomeSpeech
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
            body: "ARIA adapts to your sleep, readiness, and real week — never loud, never nagging. Small moves compound, and you always call the shots.",
            accent: Color.ember,
            frost: ForgeProgressChrome.plate,
            reward: "Sleep · Readiness · Lifestyle"
        ),
        AuthHookPage(
            id: "readiness",
            kicker: "Train for today",
            title: "Know when to push, and when to ease off.",
            body: "Last night and recent training become one clear daily brief — heavier work when recovery is green, crisp edits when life runs late.",
            accent: Color.steel,
            frost: ForgeProgressChrome.plate,
            reward: "Plans shaped around your morning"
        ),
        AuthHookPage(
            id: "life",
            kicker: "Built around your life",
            title: "Workouts, habits, and your real week.",
            body: "Sleep, hydration, movement, calendar rhythm, and cycle tracking live in one private space designed for the schedule you already keep.",
            accent: Color.success,
            frost: ForgeProgressChrome.plate,
            reward: "Private by design · on your iPhone"
        ),
        AuthHookPage(
            id: "forge",
            kicker: "Start today",
            title: "Ninety seconds to a coach who gets you.",
            body: "Share what you want to work on, connect Apple Health if you choose, and step into a first plan built for tonight and tomorrow.",
            accent: Color.paper,
            frost: Color.ember,
            reward: "Ready for your first chat"
        ),
    ]
}

// MARK: - Showcase Slide Views

private struct AuthHookPageView: View {
    let page: AuthHookPage
    let isActive: Bool
    let isSpeaking: Bool
    let onToggleSpeak: () -> Void
    var allowInteractiveChrome: Bool = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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

    /// Architectural orbital centerpiece on static `LaunchBrandField.ariaMarkAsset`
    /// plus an interactive voice audition capsule (zero Metal / TimelineView).
    private var ariaVisual: some View {
        let outerRing: CGFloat = 204
        let markSize: CGFloat = 120

        return VStack(spacing: ForgeLayout.rowGap) {
            Button {
                guard allowInteractiveChrome else { return }
                ForgeHaptics.play(.press)
                onToggleSpeak()
            } label: {
                ZStack {
                    // Outer subtle orbital ring
                    Circle()
                        .stroke(Color.wellBorder, lineWidth: ForgeUX.hairline)
                        .frame(width: outerRing, height: outerRing)

                    // Inner accent cadence ring — lights when speaking
                    Circle()
                        .stroke(
                            isSpeaking ? Color.ember.opacity(0.65) : Color.ember.opacity(0.24),
                            lineWidth: isSpeaking ? ForgeUX.stroke : ForgeUX.hairline
                        )
                        .frame(width: markSize + 38, height: markSize + 38)
                        .forgeAnimation(ForgeMotion.snappy, value: isSpeaking)

                    PremiumPresenceBloom(
                        size: outerRing * 0.86,
                        accent: page.accent,
                        frost: page.frost,
                        live: false
                    )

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

    /// Real `ForgeProgressRing` + daily readiness preview plate using exact app card anatomy.
    private var readinessPreviewCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader("TODAY'S BRIEF", meta: "Green light", metaColor: Color.vitality, tint: Color.steel)

            HStack(spacing: ForgeLayout.rowGap) {
                ForgeProgressRing(
                    progress: 86,
                    energy: Color.vitality,
                    size: 78,
                    stroke: 7,
                    animate: false
                ) {
                    VStack(spacing: 0) {
                        Text("86")
                            .font(ForgeType.title)
                            .foregroundStyle(Color.textPrimary)
                            .monospacedDigit()
                        Text("READY")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                    }
                }

                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Upper strength · 45 min")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                    Text("7h 42m sleep and steady HRV — cleared for heavy compounds, accessories optional.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(3)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ForgeProgressBar(fraction: 0.86, tint: Color.vitality, height: 4)
        }
        .forgeContentCard(accent: Color.steel, padding: ForgeLayout.compactCardPadding)
        .padding(.horizontal, ForgeLayout.screenInset)
        .accessibilityHidden(true)
    }

    /// Real `ForgeMosaicStrip` with labeled tiles + real-life calendar fit preview.
    private var lifeMosaicPreviewCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader("YOUR DAY MOSAIC", meta: "4 of 5 lit", metaColor: Color.success, tint: Color.success)

            ForgeMosaicStrip(
                lit: [true, true, false, true, true],
                energy: Color.success,
                size: 30
            )

            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "calendar", tint: Color.steel, diameter: 32)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("2 busy windows today")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                    Text("Moved evening lift to 5:30 PM with a 10:15 PM wind-down.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(2)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .forgeWell()
        }
        .forgeContentCard(accent: Color.success, padding: ForgeLayout.compactCardPadding)
        .padding(.horizontal, ForgeLayout.screenInset)
        .accessibilityHidden(true)
    }

    /// Authentic first exchange preview showing ARIA adapting immediately to constraints.
    private var firstChatPreviewCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader("FIRST SESSION", meta: "Ready", metaColor: Color.ember, tint: Color.ember)

            VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
                HStack {
                    Spacer(minLength: 36)
                    Text("Slept 5h and only have 35 mins today.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.background)
                        .padding(.horizontal, FDS.Spacing.md)
                        .padding(.vertical, FDS.Spacing.sm)
                        .background(Color.paper)
                        .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
                }

                HStack {
                    Text("Got it. Heavy doubles off — crisp 30-min push and an earlier wind-down tonight.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                        .lineSpacing(2)
                        .padding(.horizontal, FDS.Spacing.md)
                        .padding(.vertical, FDS.Spacing.sm)
                        .forgeWell()
                    Spacer(minLength: 24)
                }
            }

            ForgeMosaicStrip(
                lit: Array(repeating: true, count: ForgeMosaicTracks.count),
                energy: Color.ember,
                size: 24
            )
        }
        .forgeContentCard(accent: Color.ember, padding: ForgeLayout.compactCardPadding)
        .padding(.horizontal, ForgeLayout.screenInset)
        .accessibilityHidden(true)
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
