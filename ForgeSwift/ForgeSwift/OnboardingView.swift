import SwiftUI
import ForgeCore

struct OnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @State private var coordinator = OnboardingCoordinator()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var coordinator = coordinator

        ZStack {
            ForgeAmbientBackground(step: coordinator.step.rawValue)
                .ignoresSafeArea()

            if coordinator.showAgeBlocked {
                AgeBlockedView { coordinator.resetAfterAgeBlock() }
                    .forgeTransition(.scale(scale: 0.96).combined(with: .opacity))
            } else if coordinator.isPrepping || store.needsForgePrep {
                AriaForgePrepView(coordinator: coordinator)
            } else {
                AriaInterviewLayout(coordinator: coordinator) {
                    coordinator.complete(in: store)
                }
            }

            #if DEBUG
            DevSkipButton(coordinator: coordinator)
            #endif
        }
        .animation(reduceMotion ? nil : ForgeMotion.gentle, value: coordinator.showAgeBlocked)
        .animation(reduceMotion ? nil : ForgeMotion.gentle, value: coordinator.isPrepping)
        .onAppear {
            coordinator.startIfNeeded(in: store)
        }
        .onDisappear { coordinator.stopInterviewVoice() }
    }
}

private struct AgeBlockedView: View {
    let onReset: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            ForgeEmptyStateCard(
                icon: "person.fill",
                title: AriaInterviewVoice.ageGateTitle,
                message: AriaInterviewVoice.ageGateMessage,
                accent: .steel,
                cta: AriaInterviewVoice.ageGateCTA,
                action: onReset
            )
            .forgeScreenInsets(top: ForgeLayout.screenTop)
        }
    }
}

#if DEBUG
private struct DevSkipButton: View {
    var coordinator: OnboardingCoordinator
    @EnvironmentObject private var store: AppStore
    @State private var expanded = false

    var body: some View {
        VStack {
            HStack {
                Spacer()
                if expanded {
                    HStack(spacing: FDS.Spacing.xs) {
                        Button {
                            withForgeMotion(ForgeMotion.snappy) { expanded = false }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: FDS.Icon.xs, weight: .semibold))
                                .foregroundStyle(Color.textSecondary)
                                .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                                .background(Circle().fill(Color.surfaceElevated).frame(width: 32, height: 32))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ForgePressStyle(scale: 0.94, pressHaptic: false))
                        .accessibilityLabel("Collapse dev actions")

                        Button(coordinator.isPrepping ? "Skip wait →" : "Skip All →") {
                            if coordinator.isPrepping {
                                coordinator.skipPrepHoldForDebug()
                            } else {
                                coordinator.devSkipToEnd(in: store)
                            }
                        }
                        .font(HomeType.label)
                        .foregroundStyle(Color.paper)
                        .padding(.horizontal, FDS.Spacing.lg)
                        .frame(minHeight: ForgeUX.minTap)
                        .background(Capsule().fill(Color.ember).frame(height: 34))
                        .contentShape(Rectangle())
                        .buttonStyle(ForgePressStyle(scale: 0.96, pressHaptic: false))
                    }
                } else {
                    Button {
                        withForgeMotion(ForgeMotion.snappy) { expanded = true }
                    } label: {
                        Text("DEV")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.background)
                            .padding(.horizontal, FDS.Spacing.sm)
                            .padding(.vertical, FDS.Spacing.xs)
                            .background(Color.warning)
                            .clipShape(Capsule())
                            .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ForgePressStyle(scale: 0.94, pressHaptic: false))
                    .accessibilityLabel("Developer onboarding shortcuts")
                }
            }
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.top, FDS.Spacing.sm)
            Spacer()
        }
    }
}
#endif

#Preview("ARIA Onboarding") {
    OnboardingView()
        .environmentObject(AppStore())
        .preferredColorScheme(.dark)
}

#Preview("Intro logo") {
    ZStack {
        Color.background.ignoresSafeArea()
        IntroComposer(coordinator: OnboardingCoordinator())
    }
    .preferredColorScheme(.dark)
}
