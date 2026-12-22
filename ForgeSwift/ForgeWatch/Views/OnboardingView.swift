import SwiftUI
import WatchKit
import ForgeCore

// MARK: - OnboardingView
//
// Three calm, guided wrist beats: meet ARIA (live Forge Nest mark),
// see what stays private on your wrist, and connect Health with honest
// skip / fallback paths. Supports both Digital Crown / swipe vertical
// paging and explicit Continue buttons.

struct OnboardingView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ContextEngine.self) private var contextEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var page = 0
    @State private var requestingAccess = false
    @State private var authorizationDenied = false
    @State private var nestAwake = false
    @State private var wakeTask: Task<Void, Never>?

    var body: some View {
        TabView(selection: $page) {
            welcomePage.tag(0)
            philosophyPage.tag(1)
            permissionsPage.tag(2)
        }
        .tabViewStyle(.verticalPage)
        .onDisappear {
            wakeTask?.cancel()
            wakeTask = nil
        }
    }

    private func stepBadge(current: Int) -> some View {
        HStack(spacing: ForgeDS.Spacing.xs) {
            ForEach(0..<3, id: \.self) { idx in
                Capsule()
                    .fill(idx == current ? ForgePalette.paper : ForgePalette.surfaceElevated)
                    .frame(width: idx == current ? 14 : 5, height: 3)
            }
            Text("\(current + 1) of 3")
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
                .monospacedDigit()
        }
        .accessibilityHidden(true)
    }

    private var welcomePage: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.sm) {
                stepBadge(current: 0)

                Button {
                    WKInterfaceDevice.current().play(.click)
                    wakeTask?.cancel()
                    withAnimation(reduceMotion ? nil : ForgeMotion.snappy) {
                        nestAwake = true
                    }
                    wakeTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1600))
                        guard !Task.isCancelled else { return }
                        withAnimation(reduceMotion ? nil : ForgeMotion.smooth) {
                            nestAwake = false
                        }
                    }
                } label: {
                    VStack(spacing: ForgeDS.Spacing.xs) {
                        ZStack {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            ForgePalette.ember.opacity(nestAwake ? 0.34 : 0.16),
                                            Color.clear
                                        ],
                                        center: .center,
                                        startRadius: 8,
                                        endRadius: 46
                                    )
                                )
                                .frame(width: 90, height: 90)
                                .scaleEffect(nestAwake && !reduceMotion ? 1.08 : 1.0)

                            AriaNestMarkWatch(
                                presence: nestAwake ? .speaking : .idle,
                                size: 72,
                                amplitude: nestAwake ? 0.65 : 0.32
                            )
                        }
                        Text(nestAwake ? "ARIA is ready" : "Tap ARIA")
                            .font(ForgeType.Compact.micro)
                            .foregroundStyle(nestAwake ? ForgePalette.ember : ForgePalette.textTertiary)
                    }
                    .padding(.vertical, ForgeDS.Spacing.xxs)
                }
                .buttonStyle(WatchCardPressStyle(scale: 0.94))
                .accessibilityLabel("ARIA")
                .accessibilityHint("Tap to preview ARIA's Forge Nest mark.")

                Text("Forge, on your wrist")
                    .font(ForgeType.title(17))
                    .foregroundStyle(ForgePalette.textPrimary)
                    .multilineTextAlignment(.center)

                Text("Readiness at a glance, honest coaching, and short resets built for your real day.")
                    .font(ForgeType.Compact.body)
                    .foregroundStyle(ForgePalette.textSecondary)
                    .multilineTextAlignment(.center)

                HapticButton(haptic: .click) {
                    withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { page = 1 }
                } label: {
                    Label("Continue", systemImage: "arrow.down")
                        .font(ForgeType.caption(13))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(ForgePalette.ember.opacity(0.85))
                .padding(.top, ForgeDS.Spacing.xs)
            }
            .padding(.horizontal, ForgeDS.Spacing.xs)
        }
        .accessibilityElement(children: .contain)
    }

    private var philosophyPage: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.sm) {
                stepBadge(current: 1)

                HStack(spacing: ForgeDS.Spacing.xs) {
                    pillarTile(icon: "moon.stars.fill", label: "Sleep", tint: ForgePalette.indigo)
                    pillarTile(icon: "heart.fill", label: "Ready", tint: ForgePalette.success)
                    pillarTile(icon: "leaf.fill", label: "Reset", tint: ForgePalette.steel)
                }
                .accessibilityHidden(true)

                Text("Live well, train smart.")
                    .font(ForgeType.title(16))
                    .foregroundStyle(ForgePalette.textPrimary)
                    .multilineTextAlignment(.center)

                Text("No streaks to break, no guilt. ARIA reads your signals and suggests the smallest step that helps.")
                    .font(ForgeType.Compact.body)
                    .foregroundStyle(ForgePalette.textSecondary)
                    .multilineTextAlignment(.center)

                HapticButton(haptic: .click) {
                    withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { page = 2 }
                } label: {
                    Label("Continue", systemImage: "arrow.down")
                        .font(ForgeType.caption(13))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(ForgePalette.steel.opacity(0.85))
                .padding(.top, ForgeDS.Spacing.xs)
            }
            .padding(.horizontal, ForgeDS.Spacing.xs)
        }
        .accessibilityElement(children: .contain)
    }

    private func pillarTile(icon: String, label: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.18))
                    .frame(width: 24, height: 24)
                Image(systemName: icon)
                    .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(label)
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, ForgeDS.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                .fill(ForgePalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [tint.opacity(0.38), ForgePalette.border],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                )
        )
    }

    private var permissionsPage: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.sm) {
                stepBadge(current: 2)

                HStack(spacing: ForgeDS.Spacing.xs) {
                    permissionBadge("Sleep", icon: "moon.stars.fill", tint: ForgePalette.indigo)
                    permissionBadge("Heart", icon: "waveform.path.ecg", tint: ForgePalette.ember)
                    permissionBadge("Move", icon: "figure.run", tint: ForgePalette.success)
                }
                .accessibilityHidden(true)

                Text("Your data stays yours")
                    .font(ForgeType.title(15))
                    .foregroundStyle(ForgePalette.textPrimary)
                    .multilineTextAlignment(.center)

                Text("Forge reads sleep, heart, and movement from Health on this watch. Nothing leaves unless you choose.")
                    .font(ForgeType.Compact.body)
                    .foregroundStyle(ForgePalette.textSecondary)
                    .multilineTextAlignment(.center)

                if authorizationDenied {
                    Text("Health access wasn't granted. Turn it on in the paired iPhone's Health app — Watch can't re-open the sheet once denied.")
                        .font(ForgeType.Compact.caption)
                        .foregroundStyle(ForgePalette.textSecondary)
                        .multilineTextAlignment(.center)

                    HapticButton(haptic: .success) {
                        contextEngine.completeOnboarding()
                    } label: {
                        Text("Continue anyway")
                            .font(ForgeType.caption(13))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ForgePalette.steel.opacity(0.85))
                    .accessibilityLabel("Continue anyway")
                    .accessibilityHint("Opens Forge with empty states until Health is connected from the paired iPhone.")
                } else {
                    HapticButton(haptic: .success) {
                        requestingAccess = true
                        Task {
                            await health.requestAuthorization()
                            if health.authorizationFailed {
                                requestingAccess = false
                                authorizationDenied = true
                            } else {
                                await health.refreshAll()
                                contextEngine.completeOnboarding()
                            }
                        }
                    } label: {
                        if requestingAccess {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("Connect Health & begin")
                                .font(ForgeType.caption(13))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ForgePalette.steel.opacity(0.85))
                    .disabled(requestingAccess)
                    .accessibilityLabel("Connect Health and begin")
                    .accessibilityHint("Shows the Health permission sheet, then opens Forge.")

                    HapticButton(haptic: .click) {
                        contextEngine.completeOnboarding()
                    } label: {
                        Text("Skip for now")
                            .font(ForgeType.Compact.caption)
                            .foregroundStyle(ForgePalette.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Skips permissions. Forge will show honest empty states until Health is connected.")
                }
            }
            .padding(.horizontal, ForgeDS.Spacing.xs)
        }
    }

    private func permissionBadge(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(ForgeType.Compact.micro)
                .foregroundStyle(tint)
        }
        .padding(.horizontal, ForgeDS.Spacing.sm)
        .padding(.vertical, ForgeDS.Spacing.xxs + 2)
        .background(
            Capsule()
                .fill(tint.opacity(0.14))
                .overlay(Capsule().stroke(tint.opacity(0.32), lineWidth: 0.5))
        )
    }
}
