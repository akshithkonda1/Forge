import Foundation
import Observation
import ActivityKit
import WatchConnectivity
import ForgeCore

// MARK: - PhoneStreamMonitor (iOS app target)

@MainActor
@Observable
final class PhoneStreamMonitor {
    struct StreamEvent: Identifiable, Equatable {
        let id = UUID()
        let timestamp: Date
        let inbound: Bool
        let label: String
        let transport: String
        let succeeded: Bool
    }

    var activationState: WCSessionActivationState = .notActivated
    var isPaired: Bool = false
    var isWatchAppInstalled: Bool = false
    var isReachable: Bool = false
    var isLiveActivityActive: Bool = false
    var packetsReceived: Int = 0
    var configPushesSent: Int = 0
    var pongsSent: Int = 0
    var lastInboundKind: String?
    var lastTransport: String?
    var lastInboundAt: Date?
    var lastConfigPushAt: Date?
    var lastConfigTransport: String?
    var lastRoundTripMs: Int?
    var lastError: String?
    var isPinging: Bool = false
    var recentEvents: [StreamEvent] = []

    var statusLabel: String {
        if let _ = lastError { return "Attention" }
        if !isPaired { return "No Watch paired" }
        if !isWatchAppInstalled { return "Watch app missing" }
        if isReachable { return "Live · Direct" }
        if activationState == .activated { return "Connected · Background" }
        return "Standby"
    }

    nonisolated init() {}

    func syncSession(
        activation: WCSessionActivationState,
        paired: Bool,
        watchInstalled: Bool,
        reachable: Bool,
        error: String? = nil
    ) {
        activationState = activation
        isPaired = paired
        isWatchAppInstalled = watchInstalled
        isReachable = reachable
        if let error {
            lastError = error
        }
    }

    func recordInbound(kind: String, transport: String, isPing: Bool = false) {
        let now = Date()
        packetsReceived += 1
        if isPing { pongsSent += 1 }
        lastInboundKind = kind
        lastTransport = transport
        lastInboundAt = now
        lastError = nil
        appendEvent(inbound: true, label: kind, transport: transport, succeeded: true)
    }

    func recordConfigPush(transport: String, error: String? = nil) {
        if let error {
            lastError = error
            appendEvent(inbound: false, label: "ARIA config", transport: "Error", succeeded: false)
            return
        }
        configPushesSent += 1
        lastConfigPushAt = Date()
        lastConfigTransport = transport
        lastError = nil
        appendEvent(inbound: false, label: "ARIA config", transport: transport, succeeded: true)
    }

    func recordPingResult(rttMs: Int?, error: String? = nil) {
        isPinging = false
        if let error {
            lastError = error
            appendEvent(inbound: false, label: "Ping Watch", transport: "Error", succeeded: false)
            return
        }
        if let rttMs {
            lastRoundTripMs = rttMs
            lastError = nil
            appendEvent(inbound: false, label: "Heartbeat", transport: "Direct", succeeded: true)
        }
    }

    private func appendEvent(inbound: Bool, label: String, transport: String, succeeded: Bool) {
        recentEvents.insert(
            StreamEvent(timestamp: Date(), inbound: inbound, label: label, transport: transport, succeeded: succeeded),
            at: 0
        )
        if recentEvents.count > 8 {
            recentEvents.removeLast(recentEvents.count - 8)
        }
    }
}

// MARK: - WorkoutActivityCoordinator (iOS app target)
//
// Receives WorkoutLiveState from the watch (PhoneLinkService) over
// WatchConnectivity and drives the lock-screen / Dynamic Island Live
// Activity. State arrives either as low-latency messages (phone
// reachable) or via application context (latest-wins fallback), so the
// handler is idempotent: start if needed, update otherwise, end on the
// ended signal or an .ended phase.

final class WorkoutActivityCoordinator: NSObject, WCSessionDelegate {

    static let shared = WorkoutActivityCoordinator()

    let monitor = PhoneStreamMonitor()
    private var activity: Activity<ForgeWorkoutActivityAttributes>?
    private var pingSeq: Int = 0

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        #if targetEnvironment(simulator)
        let companion = ProcessInfo.processInfo.environment["FORGE_LAUNCH_WATCH_COMPANION"] == "1"
        guard PhoneDependency.shouldActivatePhoneSession(
            isSupported: true,
            isSimulator: true,
            companionLaunchRequested: companion
        ) else { return }
        #endif
        let session = WCSession.default
        session.delegate = self
        session.activate()
        syncMonitor(from: session)
        if session.activationState == .activated {
            Task { @MainActor in
                WatchAriaConfigBridge.sync()
            }
        }
    }

    @MainActor
    func refreshMonitorSnapshot() {
        guard WCSession.isSupported() else { return }
        #if targetEnvironment(simulator)
        let companion = ProcessInfo.processInfo.environment["FORGE_LAUNCH_WATCH_COMPANION"] == "1"
        guard companion else { return }
        #endif
        syncMonitor(from: WCSession.default)
    }

    @MainActor
    func sendCardiacCountdownEvent(_ event: AriaCardiacCountdownLinkEvent, expired: Bool) {
        guard WCSession.isSupported(),
              let data = try? JSONEncoder().encode(event) else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let key = expired ? WorkoutLinkKeys.cardiacCountdownExpired : WorkoutLinkKeys.cardiacCountdownCancel
        let payload: [String: Any] = [key: data]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: { _ in }, errorHandler: { _ in
                try? session.updateApplicationContext(
                    WorkoutLinkKeys.mergingCardiacContext(payload, into: session.applicationContext)
                )
            })
        } else {
            try? session.updateApplicationContext(
                WorkoutLinkKeys.mergingCardiacContext(payload, into: session.applicationContext)
            )
        }
    }

    private var deliveredCardiacEmergencyIDs: Set<String> = []

    @MainActor
    func hasDeliveredCardiacEmergency(_ id: String) -> Bool {
        deliveredCardiacEmergencyIDs.contains(id)
    }

    @MainActor
    func sendCardiacEmergencyToWatch(_ emergency: AriaCardiacEmergency) {
        guard WCSession.isSupported(),
              let data = try? JSONEncoder().encode(emergency) else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let payload: [String: Any] = [WorkoutLinkKeys.cardiacEmergency: data]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: { [weak self] _ in
                Task { @MainActor in
                    self?.deliveredCardiacEmergencyIDs.insert(emergency.id)
                }
            }, errorHandler: { [weak self] _ in
                do {
                    try session.updateApplicationContext(
                        WorkoutLinkKeys.mergingCardiacContext(payload, into: session.applicationContext)
                    )
                    Task { @MainActor in
                        self?.deliveredCardiacEmergencyIDs.insert(emergency.id)
                    }
                } catch {
                    // Leave undelivered so a later sample can retry.
                }
            })
        } else {
            do {
                try session.updateApplicationContext(
                    WorkoutLinkKeys.mergingCardiacContext(payload, into: session.applicationContext)
                )
                deliveredCardiacEmergencyIDs.insert(emergency.id)
            } catch {
                // Leave undelivered so a later sample can retry.
            }
        }
    }

    @MainActor
    func sendPingToWatch() {
        guard WCSession.isSupported() else {
            monitor.recordPingResult(rttMs: nil, error: "WatchConnectivity unavailable")
            return
        }
        let session = WCSession.default
        syncMonitor(from: session)
        guard PhoneDependency.phoneMayTalkToWatch(
            isActivated: session.activationState == .activated,
            isPaired: session.isPaired,
            isWatchAppInstalled: session.isWatchAppInstalled
        ) else {
            monitor.recordPingResult(rttMs: nil, error: "Watch is not paired or installed")
            return
        }
        guard session.isReachable else {
            monitor.recordPingResult(rttMs: nil, error: "Open Forge Watch for live ping")
            return
        }
        monitor.isPinging = true
        pingSeq += 1
        let startedAt = Date()
        let payload: [String: Any] = [
            WorkoutLinkKeys.ping: startedAt.timeIntervalSince1970,
            WorkoutLinkKeys.pingSeq: pingSeq,
        ]
        session.sendMessage(payload, replyHandler: { [weak self] _ in
            let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            Task { @MainActor [weak self] in
                self?.monitor.recordPingResult(rttMs: elapsedMs)
            }
        }, errorHandler: { [weak self] error in
            Task { @MainActor [weak self] in
                self?.monitor.recordPingResult(rttMs: nil, error: error.localizedDescription)
            }
        })
    }

    @MainActor
    func recordConfigPush(transport: String, error: String? = nil) {
        monitor.recordConfigPush(transport: transport, error: error)
    }

    @MainActor
    func startOrUpdate(_ state: WorkoutLiveState) async {
        await apply(state)
    }

    @MainActor
    func finishActivity() async {
        await endActivity()
    }

    // MARK: Payload handling

    private func handleCardiacLinkPayload(_ payload: [String: Any]) -> Bool {
        let cancel = (payload[WorkoutLinkKeys.cardiacCountdownCancel] as? Data)
            .flatMap { try? JSONDecoder().decode(AriaCardiacCountdownLinkEvent.self, from: $0) }
        let expiry = (payload[WorkoutLinkKeys.cardiacCountdownExpired] as? Data)
            .flatMap { try? JSONDecoder().decode(AriaCardiacCountdownLinkEvent.self, from: $0) }
        let emergency = (payload[WorkoutLinkKeys.cardiacEmergency] as? Data)
            .flatMap { try? JSONDecoder().decode(AriaCardiacEmergency.self, from: $0) }
        guard cancel != nil || expiry != nil || emergency != nil else { return false }
        Task { @MainActor in
            guard let host = AppStore.cardiacEmergencyHost else { return }
            if let emergency {
                if cancel?.emergencyID == emergency.id {
                    AriaCardiacEmergencyCountdownRunner.shared.handleRemoteCancel(
                        store: host,
                        emergencyID: emergency.id
                    )
                    return
                }
                if expiry?.emergencyID == emergency.id {
                    AriaCardiacEmergencyCountdownRunner.shared.handleRemoteExpiry(
                        store: host,
                        emergency: emergency,
                        emergencyID: emergency.id
                    )
                    return
                }
                AriaCardiacEmergencyCoordinator.activate(emergency, store: host)
                return
            }
            if let cancel {
                AriaCardiacEmergencyCountdownRunner.shared.handleRemoteCancel(
                    store: host,
                    emergencyID: cancel.emergencyID
                )
                return
            }
            if let expiry {
                AriaCardiacEmergencyCountdownRunner.shared.handleRemoteExpiry(
                    store: host,
                    emergency: host.health.activeCardiacEmergency,
                    emergencyID: expiry.emergencyID
                )
            }
        }
        return true
    }

    private func handle(_ payload: [String: Any], transport: String = "Context") {
        let kind: String = {
            if payload[WorkoutLinkKeys.ping] != nil { return "Watch heartbeat" }
            if payload[WorkoutLinkKeys.mindfulnessCompleted] != nil { return "Mindfulness reset" }
            if payload[WorkoutLinkKeys.ended] != nil { return "Workout end" }
            if payload[WorkoutLinkKeys.state] != nil { return "Workout tick" }
            if payload[WorkoutLinkKeys.vitals] != nil { return "Vitals snapshot" }
            if payload[WorkoutLinkKeys.sleepSample] != nil { return "Sleep sample" }
            if payload[WorkoutLinkKeys.cardiacEmergency] != nil { return "Cardiac emergency" }
            if payload[WorkoutLinkKeys.cardiacCountdownCancel] != nil { return "Cardiac countdown cancel" }
            if payload[WorkoutLinkKeys.cardiacCountdownExpired] != nil { return "Cardiac countdown expired" }
            return "Payload"
        }()
        let isPing = payload[WorkoutLinkKeys.ping] != nil
        Task { @MainActor [weak self] in
            self?.monitor.recordInbound(kind: kind, transport: transport, isPing: isPing)
        }

        if isPing { return }

        if payload[WorkoutLinkKeys.mindfulnessCompleted] != nil {
            let practice = payload[WorkoutLinkKeys.mindfulnessPractice] as? String ?? "mindfulness"
            let minutes = payload[WorkoutLinkKeys.mindfulnessMinutes] as? Double ?? 0
            var comps = URLComponents(string: "forge://aria")
            comps?.queryItems = [
                URLQueryItem(
                    name: "prompt",
                    value: "I just finished a \(practice) session on my Watch (\(minutes.forgeRoundedInt) min). Help me carry that calm into the rest of today."
                )
            ]
            if let url = comps?.url {
                NotificationCenter.default.post(name: ForgeAppDelegate.openURLNotification, object: url)
            }
            return
        }
        if handleCardiacLinkPayload(payload) {
            return
        }
        if let data = payload[WorkoutLinkKeys.vitals] as? Data,
           let vitals = try? JSONDecoder().decode(WatchVitalsPayload.self, from: data) {
            Task { @MainActor in
                AriaHealthRiskBridge.consider(
                    vitals,
                    quietMode: UserDefaults.standard.bool(forKey: "forge.quiet.mode.v1")
                )
                if let host = AppStore.cardiacEmergencyHost {
                    await AriaCardiacEmergencyCoordinator.refreshFromHealthKit(store: host)
                }
            }
        }
        if let data = payload[WorkoutLinkKeys.sleepSample] as? Data,
           let sample = try? JSONDecoder().decode(WatchSleepSamplePayload.self, from: data) {
            Task { @MainActor in
                await SleepAlarmScheduler.considerWatchSleep(sample)
            }
        }
        if payload[WorkoutLinkKeys.ended] != nil {
            Task { await self.endActivity() }
            return
        }
        guard
            let data = payload[WorkoutLinkKeys.state] as? Data,
            let state = try? JSONDecoder().decode(WorkoutLiveState.self, from: data)
        else { return }

        Task { await self.apply(state) }
    }

    @MainActor
    private func apply(_ state: WorkoutLiveState) async {
        if state.phase == .ended {
            await endActivity()
            return
        }
        let content = ActivityContent(
            state: ForgeWorkoutActivityAttributes.ContentState(live: state),
            staleDate: Date().addingTimeInterval(90)
        )
        if let activity {
            await activity.update(content)
            monitor.isLiveActivityActive = true
        } else {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            activity = try? Activity.request(
                attributes: ForgeWorkoutActivityAttributes(startedAt: state.startedAt),
                content: content
            )
            monitor.isLiveActivityActive = (activity != nil)
        }
    }

    @MainActor
    private func endActivity() async {
        guard let activity else {
            monitor.isLiveActivityActive = false
            return
        }
        let finalContent = ActivityContent(
            state: activity.content.state,
            staleDate: Date()
        )
        await activity.end(finalContent, dismissalPolicy: .after(Date().addingTimeInterval(10 * 60)))
        self.activity = nil
        monitor.isLiveActivityActive = false
    }

    private func syncMonitor(from session: WCSession, error: Error? = nil) {
        let activation = session.activationState
        let paired = session.isPaired
        let installed = session.isWatchAppInstalled
        let reachable = session.isReachable
        let errText = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.monitor.syncSession(
                activation: activation,
                paired: paired,
                watchInstalled: installed,
                reachable: reachable,
                error: errText
            )
        }
    }

    // MARK: WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        syncMonitor(from: session, error: error)
        let context = session.receivedApplicationContext
        if !context.isEmpty {
            handle(context, transport: "Context")
        }
        if activationState == .activated {
            Task { @MainActor in
                WatchAriaConfigBridge.sync()
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        syncMonitor(from: session)
        handle(message, transport: "Direct")
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        syncMonitor(from: session)
        handle(message, transport: "Direct")
        var reply: [String: Any] = [WorkoutLinkKeys.pong: Date().timeIntervalSince1970]
        if let seq = message[WorkoutLinkKeys.pingSeq] {
            reply[WorkoutLinkKeys.pingSeq] = seq
        }
        replyHandler(reply)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        syncMonitor(from: session)
        handle(applicationContext, transport: "Context")
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        syncMonitor(from: session)
        guard session.isReachable else { return }
        Task { @MainActor in
            WatchAriaConfigBridge.sync()
        }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        syncMonitor(from: session)
        Task { @MainActor in
            WatchAriaConfigBridge.sync()
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        guard session.isPaired else { return }
        session.activate()
    }
}
