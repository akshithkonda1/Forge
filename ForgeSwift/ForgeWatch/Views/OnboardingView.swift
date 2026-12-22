import SwiftUI
import ForgeCore

// MARK: - OnboardingView
//
// Three short pages, shown exactly once: what Forge on the wrist is, the
// philosophy that shapes every interaction, and the permissions ask
// framed honestly (what's read, where it stays). No marketing crescendo —
// the calm starts here.

struct OnboardingView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ContextEngine.self) private var contextEngine

    @State private var page = 0
    @State private var requestingAccess = false
    @State private var authorizationDenied = false

    var body: some View {
        TabView(selection: $page) {
            welcomePage.tag(0)
            philosophyPage.tag(1)
            permissionsPage.tag(2)
        }
        .tabViewStyle(.verticalPage)
    }

    private var welcomePage: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.md) {
                AriaNestMarkWatch(presence: .idle, size: 64, amplitude: 0.32)
                Text("Forge, on your wrist")
                    .font(ForgeType.title(17))
                    .foregroundStyle(ForgePalette.textPrimary)
                Text("Readiness at a glance, workouts with honest coaching, and short resets that fit between the things you already do.")
                    .font(ForgeType.Compact.body)
                    .foregroundStyle(ForgePalette.textSecondary)
                    .multilineTextAlignment(.center)
                Text("Scroll for more")
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(ForgePalette.textTertiary)
            }
            .padding(.horizontal, ForgeDS.Spacing.xs)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Scroll down to continue onboarding.")
    }

    private var philosophyPage: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.md) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: ForgeDS.Icon.xl))
                    .foregroundStyle(ForgePalette.success)
                Text("You can live your best life and still be healthy.")
                    .font(ForgeType.title(15))
                    .foregroundStyle(ForgePalette.textPrimary)
                    .multilineTextAlignment(.center)
                Text("No streaks to break, no guilt, no all-or-nothing. Forge reads your signals and suggests the smallest thing that genuinely helps.")
                    .font(ForgeType.Compact.body)
                    .foregroundStyle(ForgePalette.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, ForgeDS.Spacing.xs)
        }
        .accessibilityElement(children: .combine)
    }

    private var permissionsPage: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.md) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: ForgeDS.Icon.xl))
                    .foregroundStyle(ForgePalette.steel)
                Text("Your data stays yours")
                    .font(ForgeType.title(15))
                    .foregroundStyle(ForgePalette.textPrimary)
                Text("Forge reads sleep, heart, and activity from Health to compute readiness on this watch. Nothing leaves the device unless you connect deeper coaching.")
                    .font(ForgeType.Compact.body)
                    .foregroundStyle(ForgePalette.textSecondary)
                    .multilineTextAlignment(.center)

                if authorizationDenied {
                    Text("Health access wasn't granted. Forge will show honest empty states here until it's turned on from the paired iPhone's Health app — Watch can't show the permission sheet again once denied.")
                        .font(ForgeFont.sans(11.5))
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

                    Button("Skip") {
                        contextEngine.completeOnboarding()
                    }
                    .buttonStyle(.plain)
                    .font(ForgeType.Compact.caption)
                    .foregroundStyle(ForgePalette.textTertiary)
                    .accessibilityHint("Skips permissions. Forge will show honest empty states until Health is connected.")
                }
            }
            .padding(.horizontal, ForgeDS.Spacing.xs)
        }
    }
}
