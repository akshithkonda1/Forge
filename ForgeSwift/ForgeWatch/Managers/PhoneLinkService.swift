import Foundation
import Observation
import UserNotifications
import WatchConnectivity
import ForgeCore

// MARK: - WatchStreamTelemetry

@MainActor
@Observable
final class WatchStreamTelemetry {
    enum StreamPhase: String, Equatable {
        case standby
        case live
        case queued
        case offline
        case issue

        var label: String {
            switch self {
            case .standby: return "Standby"
            case .live:    return "Live"
            case .queued:  return "Context"
            case .offline: return "Watch only"
            case .issue:   return "Issue"
            }
        }
    }

    struct StreamEvent: Identifiable, Equatable {
        let id = UUID()
        let timestamp: Date
        let outbound: Bool
        let label: String
        let transport: String
        let succeeded: Bool
    }

    var phase: StreamPhase = .standby
    var activationState: WCSessionActivationState = .notActivated
    var isReachable: Bool = false
    var isCompanionInstalled: Bool = false
    var packetsSent: Int = 0
    var packetsReceived: Int = 0
    var contextUpdatesSent: Int = 0
    var userInfoFallbacks: Int = 0
    var lastPayloadLabel: String?
    var lastTransportLabel: String?
    var lastSentAt: Date?
    var lastAckAt: Date?
    var lastInboundAt: Date?
    var lastRoundTripMs: Int?
    var lastError: String?
    var isPinging: Bool = false
    var recentEvents: [StreamEvent] = []

    nonisolated init() {}

    func syncSessionState(
        activation: WCSessionActivationState,
        reachable: Bool,
        companionInstalled: Bool,
        error: String? = nil
    ) {
        activationState = activation
        isReachable = reachable
        isCompanionInstalled = companionInstalled
        if let error {
            lastError = error
            phase = .issue
            return
        }
        if !companionInstalled {
            phase = .offline
        } else if reachable {
            phase = .live
        } else if activation == .activated {
            phase = lastSentAt != nil || lastInboundAt != nil ? .queued : .standby
        } else {
            phase = .standby
        }
    }

    func recordOutbound(label: String, transport: String, acked: Bool = false, rttMs: Int? = nil, isFallback: Bool = false) {
        let now = Date()
        packetsSent += 1
        lastPayloadLabel = label
        lastTransportLabel = transport
        lastSentAt = now
        if isFallback {
            userInfoFallbacks += 1
        }
        if transport == "Context" {
            contextUpdatesSent += 1
        }
        if acked {
            lastAckAt = now
            lastError = nil
            phase = .live
        } else if isReachable {
            phase = .live
        } else {
            phase = .queued
        }
        if let rttMs {
            lastRoundTripMs = rttMs
        }
        appendEvent(outbound: true, label: label, transport: transport, succeeded: true)
    }

    func recordInbound(label: String, transport: String) {
        let now = Date()
        packetsReceived += 1
        lastInboundAt = now
        lastTransportLabel = transport
        if isReachable {
            phase = .live
        } else if phase == .standby {
            phase = .queued
        }
        appendEvent(outbound: false, label: label, transport: transport, succeeded: true)
    }

    func recordFailure(label: String, error: String) {
        lastError = error
        phase = isCompanionInstalled ? .issue : .offline
        appendEvent(outbound: true, label: label, transport: "Error", succeeded: false)
    }

    private func appendEvent(outbound: Bool, label: String, transport: String, succeeded: Bool) {
        recentEvents.insert(
            StreamEvent(timestamp: Date(), outbound: outbound, label: label, transport: transport, succeeded: succeeded),
            at: 0
        )
        if recentEvents.count > 8 {
            recentEvents.removeLast(recentEvents.count - 8)
        }
    }
}

// MARK: - PhoneLinkService
//
// Thin WCSession wrapper that:
//  1) Streams WorkoutLiveState → iPhone (Live Activity / Dynamic Island)
//  2) Receives companion config (base URL, user id, first name) from iPhone
//     so Xcode simulator pairs work even when App Groups do not share.
//  3) Publishes observable device-to-device stream telemetry (packets, fallbacks,
//     transport mode, and interactive ping/pong RTT) via `telemetry`.

final class PhoneLinkService: NSObject, WCSessionDelegate {

    static let shared = PhoneLinkService()

    static let workoutStateKey = WorkoutLinkKeys.state
    static let workoutEndedKey = WorkoutLinkKeys.ended

    /// Posted on the main queue when companion config is applied.
    static let companionConfigDidUpdate = Notification.Name("forge.watch.companionConfigDidUpdate")

    /// Posted on the main queue when WCSession reachability flips.
    static let companionReachabilityDidChange = Notification.Name("forge.watch.companionReachabilityDidChange")

    let telemetry = WatchStreamTelemetry()
    private var pingSeq: Int = 0
    private let secureStore: SecureStore = KeychainStore()

    /// Clears secrets earlier builds wrote to UserDefaults in the clear.
    static func migrateStoredSecrets(store: SecureStore = KeychainStore()) {
        let keys = Array(CompanionConfig.secretKeys)
        SecureStoreMigration.run(keys: keys, from: .standard, to: store)
        if let suite = UserDefaults(suiteName: WatchSnapshotStore.appGroupID) {
            SecureStoreMigration.run(keys: keys, from: suite, to: store)
        }
    }

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        syncTelemetry(from: session)
    }

    func send(_ state: WorkoutLiveState) {
        guard canTalkToPhone,
              let data = try? JSONEncoder().encode(state) else { return }
        let label = "Workout · \(state.workoutType.displayName)"
        let payload: [String: Any] = [Self.workoutStateKey: data]
        sendStreamPayload(payload, label: label)
    }

    func sendWorkoutEnded() {
        guard canTalkToPhone else { return }
        let payload: [String: Any] = [Self.workoutEndedKey: true]
        sendStreamPayload(payload, label: "Workout end")
    }

    private var deliveredCardiacEmergencyIDs: Set<String> = []

    func hasDeliveredCardiacEmergency(_ id: String) -> Bool {
        deliveredCardiacEmergencyIDs.contains(id)
    }

    func sendCardiacEmergency(_ emergency: AriaCardiacEmergency) {
        guard canTalkToPhone,
              let data = try? JSONEncoder().encode(emergency) else { return }
        let envelope: [String: Any] = [WorkoutLinkKeys.cardiacEmergency: data]
        let session = WCSession.default
        if session.isReachable {
            session.sendMessage(envelope, replyHandler: { [weak self] _ in
                Task { @MainActor in
                    self?.deliveredCardiacEmergencyIDs.insert(emergency.id)
                }
            }, errorHandler: { [weak self] _ in
                let delivered = self?.pushMergedApplicationContext(
                    envelope,
                    label: "Cardiac emergency",
                    isFallback: true
                ) ?? false
                if delivered {
                    Task { @MainActor in
                        self?.deliveredCardiacEmergencyIDs.insert(emergency.id)
                    }
                }
            })
        } else if pushMergedApplicationContext(envelope, label: "Cardiac emergency") {
            deliveredCardiacEmergencyIDs.insert(emergency.id)
        }
    }

    func sendCardiacCountdownEvent(_ event: AriaCardiacCountdownLinkEvent, expired: Bool) {
        guard canTalkToPhone,
              let data = try? JSONEncoder().encode(event) else { return }
        let key = expired ? WorkoutLinkKeys.cardiacCountdownExpired : WorkoutLinkKeys.cardiacCountdownCancel
        sendStreamPayload([key: data], label: expired ? "Cardiac countdown expired" : "Cardiac countdown cancel")
    }

    func sendVitals(_ payload: WatchVitalsPayload) {
        guard canTalkToPhone,
              let data = try? JSONEncoder().encode(payload) else { return }
        let envelope: [String: Any] = [WorkoutLinkKeys.vitals: data]
        sendStreamPayload(envelope, label: "Vitals sync")
    }

    func sendSleepSample(_ payload: WatchSleepSamplePayload) {
        guard canTalkToPhone,
              let data = try? JSONEncoder().encode(payload) else { return }
        let envelope: [String: Any] = [WorkoutLinkKeys.sleepSample: data]
        sendStreamPayload(envelope, label: "Sleep sync")
    }

    func sendMindfulnessCompleted(practice: String, minutes: Double) {
        guard canTalkToPhone else { return }
        let payload: [String: Any] = [
            WorkoutLinkKeys.mindfulnessCompleted: true,
            WorkoutLinkKeys.mindfulnessPractice: practice,
            WorkoutLinkKeys.mindfulnessMinutes: minutes,
        ]
        sendStreamPayload(payload, label: "Reset · \(practice)")
    }

    /// Sends a live round-trip heartbeat ping to iPhone and measures latency in ms.
    @MainActor
    func sendHeartbeatPing() {
        guard WCSession.isSupported() else {
            telemetry.recordFailure(label: "Ping", error: "WatchConnectivity unavailable")
            return
        }
        let session = WCSession.default
        syncTelemetry(from: session)
        guard canTalkToPhone else {
            telemetry.recordFailure(label: "Ping", error: "Companion not paired or activated")
            return
        }
        guard session.isReachable else {
            telemetry.recordFailure(label: "Ping", error: "Open Forge on iPhone for live ping")
            return
        }
        telemetry.isPinging = true
        pingSeq += 1
        let seq = pingSeq
        let startedAt = Date()
        let payload: [String: Any] = [
            WorkoutLinkKeys.ping: startedAt.timeIntervalSince1970,
            WorkoutLinkKeys.pingSeq: seq,
        ]
        session.sendMessage(payload, replyHandler: { [weak self] _ in
            let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.telemetry.isPinging = false
                self.telemetry.recordOutbound(label: "Heartbeat #\(seq)", transport: "Direct", acked: true, rttMs: elapsedMs)
            }
        }, errorHandler: { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.telemetry.isPinging = false
                self.telemetry.recordFailure(label: "Heartbeat #\(seq)", error: error.localizedDescription)
            }
        })
    }

    private func sendStreamPayload(_ payload: [String: Any], label: String) {
        let session = WCSession.default
        if session.isReachable {
            let startedAt = Date()
            session.sendMessage(payload, replyHandler: { [weak self] _ in
                let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
                Task { @MainActor [weak self] in
                    self?.telemetry.recordOutbound(label: label, transport: "Direct", acked: true, rttMs: elapsedMs)
                }
            }, errorHandler: { [weak self] error in
                Task { @MainActor [weak self] in
                    self?.telemetry.lastError = error.localizedDescription
                }
                self?.pushMergedApplicationContext(payload, label: label, isFallback: true)
            })
        } else {
            pushMergedApplicationContext(payload, label: label, isFallback: false)
        }
    }

    private var canTalkToPhone: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        #if os(watchOS)
        return PhoneDependency.watchMayTalkToPhone(
            isActivated: session.activationState == .activated,
            isCompanionAppInstalled: session.isCompanionAppInstalled
        )
        #else
        return PhoneDependency.phoneMayTalkToWatch(
            isActivated: session.activationState == .activated,
            isPaired: session.isPaired,
            isWatchAppInstalled: session.isWatchAppInstalled
        )
        #endif
    }

    /// Preserve companion config keys when streaming workout state so
    /// ARIA base URL / name survive a long session.
    @discardableResult
    private func pushMergedApplicationContext(_ payload: [String: Any], label: String = "Context", isFallback: Bool = false) -> Bool {
        guard canTalkToPhone else { return false }
        var merged = WorkoutLinkKeys.mergingCardiacContext(
            payload,
            into: WCSession.default.applicationContext
        )
        if payload[Self.workoutEndedKey] != nil {
            merged.removeValue(forKey: Self.workoutStateKey)
        } else if payload[Self.workoutStateKey] != nil {
            merged.removeValue(forKey: Self.workoutEndedKey)
        }
        do {
            try WCSession.default.updateApplicationContext(merged)
            Task { @MainActor [weak self] in
                self?.telemetry.recordOutbound(label: label, transport: "Context", acked: false, isFallback: isFallback)
            }
            return true
        } catch {
            Task { @MainActor [weak self] in
                self?.telemetry.recordFailure(label: label, error: error.localizedDescription)
            }
            return false
        }
    }

    private func syncTelemetry(from session: WCSession, error: Error? = nil) {
        let activation = session.activationState
        let reachable = session.isReachable
        #if os(watchOS)
        let installed = session.isCompanionAppInstalled
        #else
        let installed = session.isPaired && session.isWatchAppInstalled
        #endif
        let errText = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.telemetry.syncSessionState(
                activation: activation,
                reachable: reachable,
                companionInstalled: installed,
                error: errText
            )
        }
    }

    // MARK: Inbound companion config (from iPhone)

    private func handleCardiacLinkPayload(_ message: [String: Any]) -> Bool {
        let cancel = (message[WorkoutLinkKeys.cardiacCountdownCancel] as? Data)
            .flatMap { try? JSONDecoder().decode(AriaCardiacCountdownLinkEvent.self, from: $0) }
        let expiry = (message[WorkoutLinkKeys.cardiacCountdownExpired] as? Data)
            .flatMap { try? JSONDecoder().decode(AriaCardiacCountdownLinkEvent.self, from: $0) }
        let emergency = (message[WorkoutLinkKeys.cardiacEmergency] as? Data)
            .flatMap { try? JSONDecoder().decode(AriaCardiacEmergency.self, from: $0) }
        guard cancel != nil || expiry != nil || emergency != nil else { return false }
        Task { @MainActor in
            if let emergency {
                if cancel?.emergencyID == emergency.id {
                    WatchCardiacEmergencyBridge.handleRemoteCancel(emergencyID: emergency.id)
                    return
                }
                if expiry?.emergencyID == emergency.id {
                    WatchCardiacEmergencyBridge.handleRemoteExpiry(emergencyID: emergency.id)
                    return
                }
                WatchCardiacEmergencyBridge.present(emergency)
                return
            }
            if let cancel {
                WatchCardiacEmergencyBridge.handleRemoteCancel(emergencyID: cancel.emergencyID)
                return
            }
            if let expiry {
                WatchCardiacEmergencyBridge.handleRemoteExpiry(emergencyID: expiry.emergencyID)
            }
        }
        return true
    }

    private func ingest(_ message: [String: Any], transport: String = "Context") {
        let label: String
        if message[WorkoutLinkKeys.ping] != nil {
            label = "Phone ping"
        } else if CompanionConfig.parse(message) != nil {
            label = "ARIA config"
        } else {
            label = "Sleep policy"
        }
        Task { @MainActor [weak self] in
            self?.telemetry.recordInbound(label: label, transport: transport)
        }

        if handleCardiacLinkPayload(message) {
            return
        }

        let flags = SleepNudgePolicy.nudgeFlags(from: message)
        WatchSnapshotStore.applySleepNudgeFlags(
            quietWeek: flags.quietWeek,
            phoneWindDownScheduled: flags.phoneWindDownScheduled,
            phoneScheduledAt: flags.phoneScheduledAt
        )
        let snapshot = WatchSnapshotStore.load()
        let now = Date()
        if !SleepNudgePolicy.watchMayFire(
            windDownStart: snapshot?.tonightWindDown ?? now.addingTimeInterval(1),
            now: now,
            quietWeek: snapshot?.sleepQuietWeek == true,
            phoneWindDownScheduled: snapshot?.phoneWindDownScheduled,
            phoneScheduledAt: snapshot?.phoneWindDownScheduledAt
        ) {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(
                    withIdentifiers: [SleepNudgePolicy.watchWindDownIdentifier]
                )
        }

        guard let config = CompanionConfig.parse(message) else { return }
        let suite = UserDefaults(suiteName: WatchSnapshotStore.appGroupID)

        for (key, value) in config.secrets {
            try? secureStore.set(value, forKey: key)
            suite?.removeObject(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }

        for (key, value) in config.preferences {
            suite?.set(value, forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.companionConfigDidUpdate, object: nil)
            NotificationCenter.default.post(name: Self.companionReachabilityDidChange, object: nil)
        }
    }

    // MARK: WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        syncTelemetry(from: session, error: error)
        if activationState == .activated, !session.receivedApplicationContext.isEmpty {
            ingest(session.receivedApplicationContext, transport: "Context")
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.companionReachabilityDidChange, object: nil)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        syncTelemetry(from: session)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.companionReachabilityDidChange, object: nil)
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        syncTelemetry(from: session)
        ingest(applicationContext, transport: "Context")
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        syncTelemetry(from: session)
        ingest(message, transport: "Direct")
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        syncTelemetry(from: session)
        ingest(message, transport: "Direct")
        var reply: [String: Any] = [WorkoutLinkKeys.pong: Date().timeIntervalSince1970]
        if let seq = message[WorkoutLinkKeys.pingSeq] {
            reply[WorkoutLinkKeys.pingSeq] = seq
        }
        replyHandler(reply)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        syncTelemetry(from: session)
        ingest(userInfo, transport: "Queued")
    }

    #if os(watchOS)
    // watchOS does not require sessionDidBecomeInactive / Deactivate.
    #endif
}
