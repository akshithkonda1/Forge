import SwiftUI
import UIKit
import ForgeCore

@main
struct ForgeSwiftApp: App {
    /// Pin leftover fail-open before `@StateObject` constructs AppStore.
    /// `ProcessInfo.systemUptime` is machine awake time; we only store it
    /// as the origin so later remaining is process-relative.
    private static let _pinPrepClock: Bool = {
        AriaForgePrep.markProcessStart()
        return true
    }()

    @StateObject private var store = ForgePerf.measure("AppStoreInit", category: .launch) {
        _ = ForgeSwiftApp._pinPrepClock
        return AppStore()
    }

    // Exists so iOS has somewhere to hand a CloudKit share when a supporter
    // accepts a cycle invite; SwiftUI's App lifecycle exposes no other hook.
    @UIApplicationDelegateAdaptor(ForgeAppDelegate.self) private var appDelegate

    init() {
        // Finish an erase or a restore the last session started (Delete
        // local data, restoring a departure export) before any store reads
        // its data.
        ForgeLocalData.finishPendingAtLaunch()
        // Drop a stale or corrupt Siri hand-off. Do not execute it.
        PendingSiriRoute.purgeExpiredOrCorrupt()
        AriaForgePrep.markProcessStart()
        // One launch interval for the synchronous start work; AppStore's
        // init carries its own span. Durations only — see ForgePerf.
        ForgePerf.measure("appInit", category: .launch) {
            SecureStoreMigration.run(from: .standard, to: KeychainStore())
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environment(AriaPresence.shared)
                .environment(SleepWindDownPlayer.shared)
                .preferredColorScheme(.dark)
                .onAppear {
                    // WCSession companion sync is owned by
                    // WorkoutActivityCoordinator.activationDidCompleteWith.
                    Task {
                        await LaunchFirstFrame.afterPaint()
                        await Task.yield()
                        // Un-onboarded / leftover prep: do not probe HealthKit
                        // on the first sample window (kill-relaunch main-thread
                        // was a 3s busy HK source catalog after first frame).
                        guard store.session.isOnboarded, !store.needsForgePrep else { return }
                        WorkoutActivityCoordinator.shared.activate()
                        HealthDeviceCatalogSync.shared.loadCached()
                        guard !store.needsForgePrep else { return }
                        let sources = await HealthKitManager.shared.knownHealthSources()
                        await HealthDeviceCatalogSync.shared.refresh(healthSources: sources)
                    }
                    Task {
                        // After first paint. Background Assets / speech
                        // catalog work on appear pinned kill_relaunch samples.
                        try? await Task.sleep(for: .seconds(2))
                        guard store.session.isOnboarded, !store.needsForgePrep else { return }
                        await AriaKokoroModelStore.shared.discover()
                        if AriaKokoroModelStore.shared.hasVerifiedRuntime {
                            AriaKokoroEngine.noteRuntimeBecameAvailable()
                        }
                    }
                    Task {
                        // Cold launch: a phrase may store the route before or
                        // after this first paint. Pickup waits for paint, then
                        // reads once off the main thread. The stored
                        // notification covers a route that lands later.
                        await SiriRoutePickup.deliver(to: store)
                    }
                }
                .onChange(of: store.profile.userProfile.name) { _, name in
                    WatchAriaConfigBridge.sync(
                        firstName: name.split(separator: " ").first.map(String.init),
                        force: true
                    )
                }
                .onChange(of: store.session.isAuthenticated) { _, signedIn in
                    // A Siri route that arrived while signed out is still
                    // waiting. Deliver it once now, if it has not expired.
                    guard signedIn else { return }
                    Task { await SiriRoutePickup.deliver(to: store) }
                }
                .onChange(of: store.session.isOnboarded) { _, onboarded in
                    // Pickup leaves the route while onboarding or leftover
                    // prep is still up. Finishing either one sets onboarded,
                    // and that is the moment to deliver if the route is fresh.
                    guard onboarded, store.session.isAuthenticated, !store.needsForgePrep else { return }
                    Task { await SiriRoutePickup.deliver(to: store) }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    // Leftover / first-run: widget, hydration, cycle, and
                    // Watch sync on this hop pinned prep_wedge sample 3 at
                    // 2.05s. Same onboarded guard as onAppear — shipping app,
                    // not a harness skip.
                    guard store.session.isOnboarded, !store.needsForgePrep else { return }
                    WatchAriaConfigBridge.sync(
                        firstName: store.profile.userProfile.name
                            .split(separator: " ").first.map(String.init)
                    )
                    // Facts the Share extension sealed while Forge was closed.
                    MessageContextStore.shared.drainShareInbox()
                    Task {
                        await store.flushPendingWidgetWater(openHydrationOnSuccess: true)
                        store.publishHomeWidgets()
                        await MenstrualHealthStore.shared.syncSharedPeriodFinished()
                        await AriaHealthRiskBridge.evaluateFromHealthKit(quietMode: store.profile.quietMode)
                        AriaCardiacEmergencyCoordinator.start(store: store)
                        await AriaCardiacEmergencyCoordinator.refreshFromHealthKit(store: store)
                    }
                    Task {
                        // Later activations: same off-main, read-once pickup.
                        // No UserDefaults on this notification's main-thread turn.
                        await SiriRoutePickup.deliver(to: store)
                    }
                }
                .onOpenURL { url in
                    store.handleDeepLink(url)
                }
                .onReceive(NotificationCenter.default.publisher(for: PartnerShareAcceptance.didAcceptNotification)) { _ in
                    // A supporter just accepted an invite. Land them on the
                    // Support pane, which is where the digest they were given
                    // renders — otherwise accepting drops them on Home with no
                    // sign anything happened.
                    store.openCycleHealth(pane: "partner")
                }
                .onReceive(NotificationCenter.default.publisher(for: WeeklyAriaReviewStore.openNotification)) { _ in
                    store.handleDeepLink(URL(string: "forge://aria/weekly")!)
                }
                .onReceive(
                    NotificationCenter.default.publisher(for: PendingSiriRoute.storedNotification)
                        .receive(on: DispatchQueue.main)
                ) { _ in
                    // Forge was already running, or the phrase stored the route
                    // just after launch. One notification read, off main.
                    Task { await SiriRoutePickup.deliver(to: store) }
                }
                .onReceive(NotificationCenter.default.publisher(for: ForgeAppDelegate.openURLNotification)) { note in
                    if let url = note.object as? URL {
                        store.handleDeepLink(url)
                    }
                }
        }
    }
}
