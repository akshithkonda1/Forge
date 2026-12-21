import SwiftUI
import UIKit
import ForgeCore

// MARK: - Auth Welcome — premium Day 0 (Oura / Whoop–class)

/// Soft first gate: calm carousel → identity → account → ARIA interview.
/// No rage-fire. Presence is light, typography, and negative space.
struct AuthWelcomeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var page = 0
    @State private var appeared = false
    @State private var revealWelcomeChrome = false
    @State private var showSignIn = false
    @State private var showSignUp = false
    @State private var showRestore = false
    @State private var autoAdvanceTask: Task<Void, Never>?

    private let pages = AuthHookPage.all

    var body: some View {
        ZStack {
            Color.background
                .ignoresSafeArea()

            if revealWelcomeChrome {
                PremiumAtmosphere(
                    accent: pages[safe: page]?.accent ?? .ember,
                    secondary: pages[safe: page]?.frost ?? ForgeProgressChrome.plate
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
                            AuthHookPageView(page: hook, isActive: page == index)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .forgeAnimation(ForgeMotion.smooth, value: page)
                    .onChange(of: page) { _, _ in
                        scheduleAutoAdvance()
                    }
                } else {
                    Spacer()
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
            // TabView / tessera pages / auto-advance compile Metal and
            // layout under splash-dismiss. Cheap first_frame (~2.5s) put
            // the second carousel hop in sample 3 at 2.41s. Header + Get
            // started stay up; the carousel waits out the sample budget.
            await LaunchFirstFrame.afterMainThreadSamples()
            guard !Task.isCancelled else { return }
            revealWelcomeChrome = true
            scheduleAutoAdvance()
        }
        .onDisappear {
            autoAdvanceTask?.cancel()
            AriaPresence.shared.stopSpeaking()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { AriaPresence.shared.stopSpeaking() }
        }
    }

    private var header: some View {
        HStack(spacing: FDS.Spacing.md) {
            HStack(spacing: FDS.Spacing.sm) {
                ForgeBrandMark(size: 18)
                Text("Forge")
                    .font(HomeType.status)
                    .foregroundColor(.textPrimary)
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
            showSignIn = true
        } label: {
            Text("Sign in")
                .font(HomeType.label)
                .foregroundColor(.textPrimary)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                .padding(.horizontal, FDS.Spacing.sm)
                .frame(minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.96))
        .layoutPriority(1)
        .accessibilityLabel("Sign in")
    }

    private var progress: some View {
        PremiumProgressDots(count: pages.count, current: page)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(page + 1) of \(pages.count)")
    }

    private var bottomDock: some View {
        VStack(spacing: ForgeLayout.blockGap) {
            progress
            ctaBlock
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.bottom, FDS.Spacing.sm)
    }

    private var ctaBlock: some View {
        VStack(spacing: ForgeLayout.tileGap) {
            ForgePrimaryButton(title: "Get started", icon: "arrow.right", variant: .paper) {
                showSignUp = true
            }

            if page < pages.count - 1 {
                Button {
                    withAnimation(reduceMotion ? nil : ForgeMotion.smooth) {
                        page = min(pages.count - 1, page + 1)
                    }
                } label: {
                    Text("See how it works")
                        .font(HomeType.body)
                        .foregroundColor(.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ForgeUX.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ForgePressStyle(scale: 0.985))
            }

            Button {
                showRestore = true
            } label: {
                Text("Restore from an export")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: ForgeUX.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.985))

            if !dynamicTypeSize.isAccessibilitySize {
                Text("Lifestyle fitness coaching · Live your best life")
                    .font(HomeType.micro)
                    .foregroundColor(.textTertiary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func scheduleAutoAdvance() {
        autoAdvanceTask?.cancel()
        guard !reduceMotion, !UIAccessibility.isVoiceOverRunning, page < pages.count - 1 else { return }
        autoAdvanceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_800_000_000)
            guard !Task.isCancelled else { return }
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
    let icon: String
    let accent: Color
    let frost: Color
    let reward: String

    static let all: [AuthHookPage] = [
        AuthHookPage(
            id: "aria",
            kicker: "Meet your coach",
            title: AriaOnboardingGuide.welcomeTitle,
            body: "ARIA is an adaptive lifestyle coach — present for readiness, sleep, and the session you'd skip. Small moves compound. You still decide.",
            icon: "text.bubble",
            accent: Color.ember,
            frost: ForgeProgressChrome.plate,
            reward: "A coach who already knows you"
        ),
        AuthHookPage(
            id: "readiness",
            kicker: "Train for today",
            title: "Know when to go hard, and when to ease off.",
            body: "ARIA turns last night and today's training into a plan that fits. Progress compounds day to day — each session intentional, never a burden.",
            icon: "waveform.path.ecg",
            accent: Color.steel,
            frost: ForgeProgressChrome.plate,
            reward: "Sessions that match how you feel"
        ),
        AuthHookPage(
            id: "life",
            kicker: "Built around your life",
            title: "Workouts, lifestyle, and cycle rhythm.",
            body: "Sleep, nutrition, free time, and how you show up for people you love — one private control center that respects the life you already have.",
            icon: "leaf.fill",
            accent: Color.success,
            frost: ForgeProgressChrome.plate,
            reward: "Private by design"
        ),
        AuthHookPage(
            id: "forge",
            kicker: "Start today",
            title: "Forge starts with one choice.",
            body: "Name your goal and how you want to train. Connect Health if you want. Walk out with a first plan and a coach that already knows you.",
            icon: "text.bubble",
            accent: Color.paper,
            frost: Color.ember,
            reward: "Meet ARIA →"
        ),
    ]
}

private struct AuthHookPageView: View {
    let page: AuthHookPage
    let isActive: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        pageLayout
            .opacity(isActive ? 1 : 0.4)
            .scaleEffect(isActive ? 1 : 0.97)
            .forgeAnimation(ForgeMotion.smooth, value: isActive)
            .onChange(of: isActive) { _, active in
                guard page.id == "aria", !active else { return }
                AriaPresence.shared.stopSpeaking()
            }
    }

    /// Full page when it fits, copy only when it does not, and a scrolling
    /// copy-only page at accessibility sizes or on the smallest phones.
    @ViewBuilder
    private var pageLayout: some View {
        if dynamicTypeSize.isAccessibilitySize {
            scrollingCopyPage
        } else {
            ViewThatFits(in: .vertical) {
                fullPage
                copyPage
                scrollingCopyPage
            }
        }
    }

    private var fullPage: some View {
        VStack(spacing: ForgeLayout.groupBreak) {
            Spacer(minLength: FDS.Spacing.sm)
            visual
                .frame(height: 220)
                .scaleEffect(isActive ? 1 : 0.96)
            copyBlock
            Spacer(minLength: FDS.Spacing.xs)
        }
    }

    private var copyPage: some View {
        VStack(spacing: ForgeLayout.groupBreak) {
            Spacer(minLength: FDS.Spacing.sm)
            copyBlock
            Spacer(minLength: FDS.Spacing.xs)
        }
    }

    private var scrollingCopyPage: some View {
        ScrollView(showsIndicators: false) {
            copyBlock
                .padding(.vertical, FDS.Spacing.lg)
        }
    }

    private var copyBlock: some View {
        VStack(spacing: ForgeLayout.blockGap) {
            VStack(spacing: ForgeLayout.pairGap) {
                Text(page.kicker)
                    .forgeSectionLabel()
                    .multilineTextAlignment(.center)

                Text(page.title)
                    .font(FDS.TypeScale.Dynamic.pageTitle)
                    .foregroundColor(.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
            }

            Text(page.body)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .forgeWrapping()

            Text(page.reward)
                .font(HomeType.label)
                .foregroundColor(page.id == "forge" ? Color.ember : Color.textTertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, ForgeLayout.screenInset)
    }

    @ViewBuilder
    private var visual: some View {
        if page.id == "aria" {
            ariaVisual
        } else {
            iconVisual
        }
    }

    private var ariaVisual: some View {
        Button {
            AriaPresence.shared.speak(AriaOnboardingGuide.welcomeSpokenLine, interrupt: true)
        } label: {
            VStack(spacing: FDS.Spacing.sm) {
                ZStack {
                    PremiumPresenceBloom(size: 170, accent: page.accent, frost: page.frost, live: false)
                    // Same still nest as the launch field. AuroraOrbView is a
                    // TimelineView Canvas; compiling that Metal pipeline on
                    // this hop pinned kill_relaunch sample 0 at 3.00s.
                    Image(LaunchBrandField.ariaMarkAsset)
                        .resizable()
                        .frame(width: 120, height: 120)
                        .accessibilityHidden(true)
                }
                .frame(width: 190, height: 190)

                Text("ARIA")
                    .forgeSectionLabel(tint: Color.paper.opacity(0.72))
                    .accessibilityHidden(true)
            }
            .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hear ARIA")
        .accessibilityHint("Plays her welcome line")
    }

    private var iconVisual: some View {
        VStack(spacing: ForgeLayout.blockGap) {
            ForgeTessera(
                lit: true,
                energy: visualEnergy,
                size: 72,
                systemImage: page.icon
            )
            ForgeMosaicStrip(
                lit: mosaicLit,
                energy: visualEnergy,
                size: 26
            )
        }
        .frame(width: 190, height: 190)
        .accessibilityHidden(true)
    }

    private var visualEnergy: Color {
        page.id == "forge" ? Color.ember : page.accent
    }

    private var mosaicLit: [Bool] {
        switch page.id {
        case "readiness": return [false, true, false, false, false]
        case "life": return [true, false, true, true, true]
        case "forge": return [true, true, true, true, true]
        default: return [false, false, false, false, false]
        }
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
