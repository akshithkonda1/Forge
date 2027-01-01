import AppIntents
import ForgeCore
import UIKit

// MARK: - iPhone Siri and Shortcuts
//
// The Watch app and the widgets already have their own intents. The iPhone app
// had none, so "Hey Siri, log water in Forge" only worked from a wrist.
//
// Each intent that needs the app leaves a `forge://` route for it and opens
// Forge. The app's single deep-link handler does the opening, so Siri can only
// reach places a link already reaches. Starting a workout deliberately stops at
// Train: a session begins with the person's own tap, after the warm-up.
//
// This file is for the iPhone app target only. The Watch target has its own
// `AppShortcutsProvider`; two providers for one bundle would duplicate phrases.

private func leaveRoute(_ route: SiriRoute) {
    PendingSiriRoute.store(route.url)
    NotificationCenter.default.post(name: PendingSiriRoute.storedNotification, object: nil)
}

/// Session and route decisions for a Siri hand-off. Tests call these
/// without waiting on first paint or UIApplication.
enum SiriRouteDecision {
    /// Checked before `PendingSiriRoute.consume()`. A signed-out, prep,
    /// or restart-notice session must leave the route pending or discard
    /// it elsewhere — never execute it.
    static func mayConsume(
        isAuthenticated: Bool,
        isOnboarded: Bool,
        needsForgePrep: Bool,
        hasRestartNotice: Bool
    ) -> Bool {
        isAuthenticated && isOnboarded && !needsForgePrep && !hasRestartNotice
    }

    /// `forge://aria` with no prompt, or a whitespace-only prompt.
    static func isBlankARIAQuestion(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "forge",
              url.host?.lowercased() == "aria" else { return false }
        let path = url.path
        guard path.isEmpty || path == "/" else { return false }
        let prompt = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name.lowercased() == "prompt" })?
            .value ?? ""
        return prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The live session gate. Read on the main actor immediately before a
    /// consumed route is applied, including a blank ARIA route.
    @MainActor
    static func mayApply(to store: AppStore) -> Bool {
        mayConsume(
            isAuthenticated: store.session.isAuthenticated,
            isOnboarded: store.session.isOnboarded,
            needsForgePrep: store.needsForgePrep,
            hasRestartNotice: store.session.restartNotice != nil
        )
    }

    /// Apply a Siri-delivered route. A blank ARIA question only opens Chat.
    /// External `forge://aria` links still go through `handleDeepLink`.
    /// Both paths use the same session gate, so a signed-out or restarting
    /// session cannot switch tabs or log water.
    @MainActor
    static func apply(_ url: URL, to store: AppStore) {
        guard mayApply(to: store) else { return }
        if isBlankARIAQuestion(url) {
            store.navigation.activeTab = .chat
            return
        }
        store.handleDeepLink(url)
    }
}

/// Hands a waiting Siri route to the existing deep-link handler.
/// UserDefaults and JSON stay off the first-frame main-thread path:
/// wait for first paint, then consume on a background queue.
enum SiriRoutePickup {
    /// Tests suspend here after the route is consumed and before it is applied,
    /// so a sign-out or restart notice can land in that window.
    @MainActor
    static var suspendAfterConsumeForTests: (() async -> Void)?

    @MainActor
    static func deliver(to store: AppStore) async {
        // Keep the route while signed out, onboarding, leftover prep, or a
        // restart notice is up. Consuming here would drop it before the
        // session can use it, and handleDeepLink would refuse the work anyway.
        guard SiriRouteDecision.mayConsume(
            isAuthenticated: store.session.isAuthenticated,
            isOnboarded: store.session.isOnboarded,
            needsForgePrep: store.needsForgePrep,
            hasRestartNotice: store.session.restartNotice != nil
        ) else { return }
        await LaunchFirstFrame.afterPaint()
        guard SiriRouteDecision.mayConsume(
            isAuthenticated: store.session.isAuthenticated,
            isOnboarded: store.session.isOnboarded,
            needsForgePrep: store.needsForgePrep,
            hasRestartNotice: store.session.restartNotice != nil
        ) else { return }
        // A phrase that lands while Forge is in the background stays pending
        // until the next activation.
        guard UIApplication.shared.applicationState == .active else { return }
        guard let route = await PendingSiriRoute.consumeOffMain() else { return }
        if let suspendAfterConsumeForTests {
            await suspendAfterConsumeForTests()
        }
        // consumeOffMain yields the main actor. Sign-out or a restart notice
        // can land in that gap. The route is already taken, so a failed gate
        // drops it and does not store it again — same as the sign-out purge.
        guard SiriRouteDecision.mayApply(to: store) else { return }
        SiriRouteDecision.apply(route, to: store)
    }
}

struct ForgeLogWaterSiriIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a glass of water"
    static var description = IntentDescription("Opens Forge and adds one glass to today's water.")
    static var openAppWhenRun: Bool = true
    /// Queues work or a prompt that runs as the signed-in person, so the phone must be unlocked.
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        leaveRoute(.logWater)
        return .result(dialog: "Opening Forge to log a glass.")
    }
}

struct ForgeOpenWorkoutSiriIntent: AppIntent {
    static var title: LocalizedStringResource = "Open today's workout"
    static var description = IntentDescription("Opens Train on today's plan. You start it yourself.")
    static var openAppWhenRun: Bool = true
    /// Queues work or a prompt that runs as the signed-in person, so the phone must be unlocked.
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        leaveRoute(.openTodaysWorkout)
        return .result(dialog: "Here's today's session.")
    }
}

struct ForgeReadinessSiriIntent: AppIntent {
    static var title: LocalizedStringResource = "How ready am I"
    static var description = IntentDescription("Tells you today's readiness, from what Forge already knows.")
    /// Answers out loud when it has a recent number; opens Forge only when it does not.
    static var openAppWhenRun: Bool = false
    /// Speaks readiness and sleep, so the phone must be unlocked first.
    /// Apple's AppIntent requirement is `static var authenticationPolicy`.
    /// Akshith can relax this if a lock-screen answer is wanted.
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Speak only for a signed-in, onboarded session. The generic dialog
        // carries no readiness number. Lock-screen policy is unchanged.
        let maySpeak = await MainActor.run {
            ForgeAuthClient.shared.session != nil
                && UserDefaults.standard.bool(forKey: AppStore.onboardedDefaultsKey)
        }
        guard maySpeak else {
            return .result(dialog: "Open Forge to continue.")
        }
        // App Group read + decode off the intent thread. No health-store access, no network.
        if let line = await SiriReadinessAnswer.spokenLineOffMain() {
            return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: line)))
        }
        // Siri does not open Forge for this intent, so leave no route behind: a
        // stored "tonight" route would later jump to Sleep instead of readiness.
        return .result(dialog: "I don't have today's number yet. Open Forge and it will catch up.")
    }
}

struct ForgeAskARIASiriIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask ARIA"
    static var description = IntentDescription("Opens ARIA with your question already asked.")
    static var openAppWhenRun: Bool = true
    /// Queues work or a prompt that runs as the signed-in person, so the phone must be unlocked.
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask ARIA?")
    var question: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        leaveRoute(.askARIA(question))
        return .result(dialog: "Asking ARIA.")
    }
}

struct ForgeTonightSiriIntent: AppIntent {
    static var title: LocalizedStringResource = "Tonight's wind-down"
    static var description = IntentDescription("Opens Sleep on tonight.")
    static var openAppWhenRun: Bool = true
    /// Queues work or a prompt that runs as the signed-in person, so the phone must be unlocked.
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        leaveRoute(.openTonight)
        return .result(dialog: "Opening tonight.")
    }
}

/// Every phrase carries the app name, which App Intents requires, so a bare
/// "log water" never collides with another app.
struct ForgeSiriShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ForgeLogWaterSiriIntent(),
            phrases: [
                "Log water in \(.applicationName)",
                "Log a glass in \(.applicationName)",
            ],
            shortTitle: "Log water",
            systemImageName: "drop.fill"
        )
        AppShortcut(
            intent: ForgeOpenWorkoutSiriIntent(),
            phrases: [
                "Open today's workout in \(.applicationName)",
                "Show my \(.applicationName) workout",
            ],
            shortTitle: "Today's workout",
            systemImageName: "dumbbell.fill"
        )
        AppShortcut(
            intent: ForgeReadinessSiriIntent(),
            phrases: [
                "How ready am I in \(.applicationName)",
                "My \(.applicationName) readiness",
            ],
            shortTitle: "Readiness",
            systemImageName: "gauge.with.dots.needle.67percent"
        )
        AppShortcut(
            intent: ForgeAskARIASiriIntent(),
            phrases: [
                "Ask ARIA in \(.applicationName)",
                "Ask \(.applicationName) a question",
            ],
            shortTitle: "Ask ARIA",
            systemImageName: "bubble.left.fill"
        )
        AppShortcut(
            intent: ForgeTonightSiriIntent(),
            phrases: [
                "Open tonight in \(.applicationName)",
                "\(.applicationName) wind-down",
            ],
            shortTitle: "Tonight",
            systemImageName: "moon.fill"
        )
    }
}
