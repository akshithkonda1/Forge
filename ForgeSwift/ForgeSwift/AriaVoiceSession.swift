import AVFoundation
import Combine
import Foundation
import ForgeCore

/// Character voice session. Unmute / the voice orb start this.
///
/// Transport uses the same two gates as `AriaService.sendMessage`, in the same
/// order, and never silently upgrades dummy → cloud. Dummy and local testing
/// stay on-device (SpeechManager STT + dummy/local brain via chat). The
/// mouth is always Kokoro on this iPhone. A 911 / triage session is the
/// exception for the brain: it is always on-device (`keepingOnDevice`),
/// so ARIA's own copy is what is said.
@MainActor
@Observable
final class AriaVoiceSession {
    static let shared = AriaVoiceSession()

    enum Phase: Equatable, Sendable {
        case idle, listening, thinking, speaking
    }

    private(set) var isActive = false
    private(set) var transport: AriaVoiceTransport?
    private(set) var phase: Phase = .idle
    private(set) var lastError: String?

    @ObservationIgnored
    private weak var store: AppStore?
    @ObservationIgnored
    private weak var speech: SpeechManager?
    @ObservationIgnored
    private var liveSocket: AriaLiveConvAIClient?
    @ObservationIgnored
    private var startGeneration = 0
    @ObservationIgnored
    private var capturesMic = false
    /// Set by `speakAndEnd`: the session stops once this line is spoken.
    @ObservationIgnored
    private var endsAfterSpeaking = false
    /// The system owns the audio session. Do not open the mic until it ends.
    /// A newer reply may retire the resume turn without clearing this.
    @ObservationIgnored
    private var sessionInterrupted = false
    @ObservationIgnored
    private var micHeldForInterruption = false
    /// `markListening()` was asked for while the interruption still owned
    /// the session. Open the mic when the interruption ends, unless a new
    /// Kokoro line is already playing.
    @ObservationIgnored
    private var listenAfterInterruption = false
    /// Bumped when a newer turn replaces the interrupted one, so the end
    /// event cannot open the mic over that newer line.
    @ObservationIgnored
    private var interruptionTurn = 0
    @ObservationIgnored
    private var pendingInterruptionTurn = 0

    var activeTransport: AriaVoiceTransport? { isActive ? transport : nil }

    private init() {}

    /// `onDevice`: a safety session. Never ConvAI; a live session running
    /// when one begins restarts on this iPhone's own voice.
    func start(store: AppStore, speech: SpeechManager, captureMic: Bool = true, onDevice: Bool = false) {
        let resuming = isActive && self.store === store && self.speech === speech
            && !(onDevice && transport?.requiresNetwork == true)
        if AriaSpokenMute.shouldUnmuteForNewSession(isResumingExistingSession: resuming) {
            AriaSpokenMute.unmuteBecauseVoiceSessionStarted()
        }
        if resuming {
            if captureMic { capturesMic = true }
            if captureMic, transport?.usesOnDeviceBrain == true {
                speech.startListening()
            }
            return
        }
        stop()
        self.store = store
        self.speech = speech
        capturesMic = captureMic
        let chosen = AriaVoiceTransport.resolveCurrent().keepingOnDevice(onDevice)
        transport = chosen
        isActive = true
        lastError = nil
        startGeneration += 1
        applyPhase(captureMic ? .listening : .thinking)

        // Session start already unmuted. Kokoro is the mouth via
        // speakChatReply. Mic stays on-device for every transport.
        if captureMic {
            speech.startListening()
        }
    }

    func stop() {
        endsAfterSpeaking = false
        sessionInterrupted = false
        micHeldForInterruption = false
        listenAfterInterruption = false
        pendingInterruptionTurn = 0
        startGeneration += 1
        liveSocket?.close()
        liveSocket = nil
        capturesMic = false
        speech?.cancel()
        isActive = false
        transport = nil
        applyPhase(.idle)
        AriaPresence.shared.setListening(false)
        AriaPresence.shared.setThinking(false)
        AriaPresence.shared.stopSpeaking()
    }

    func mute() {
        liveSocket?.close()
        liveSocket = nil
        AriaPresence.shared.stopSpeaking()
        // Cutting the mouth fires no didFinish, so hand the turn back here:
        // phase, orb copy and (on-device) the mic all return to listening.
        markListening()
    }

    func unmute() {
        guard isActive, let transport else { return }
        guard AriaSpokenMute.allowsSpeech else { return }
        if transport.usesOnDeviceBrain || transport.requiresNetwork {
            markListening()
        }
    }

    /// After chat lands a trainer reply, play the on-device Kokoro line.
    func speakChatReply(_ reply: AriaResponse) {
        guard isActive else { return }
        retireInterruptionResume()
        // Muted or nothing to say: no mouth callback is coming, so leave
        // "Thinking…" now and take the next turn.
        guard AriaSpokenMute.allowsSpeech else { markListening(); return }
        let line = AriaVoiceMouth.spokenLine(from: reply)
        guard !line.isEmpty else { markListening(); return }
        applyPhase(.speaking)
        speech?.voiceState = .speaking
        AriaPresence.shared.speak(line)
        if !AriaPresence.shared.isSpeaking {
            markListening()
        }
    }

    /// Triage: ARIA asks first, then the mic opens for the answer
    /// (`mouthDidFinish` → `markListening`). Opening it before the question
    /// would cut her off mid-line: recording takes the audio session.
    func listenAfterSpeaking() {
        guard isActive, transport?.usesOnDeviceBrain == true else { return }
        capturesMic = true
    }

    /// Speak the last line of a safety session, then end voice. ARIA's voice
    /// turns off once a responsible resolution is reached.
    func speakAndEnd(_ reply: AriaResponse) {
        guard isActive else { return }
        capturesMic = false
        endsAfterSpeaking = true
        speakChatReply(reply)
        // Muted or empty line: no didFinish callback is coming, so end now
        // rather than leave the session open.
        if !AriaPresence.shared.isSpeaking {
            stop()
        }
    }

    /// Dummy fill-in finished (or was silent). Resume listening for the next turn.
    func mouthDidFinish() {
        if endsAfterSpeaking {
            endsAfterSpeaking = false
            stop()
            return
        }
        guard isActive, phase == .speaking else { return }
        markListening()
    }

    /// The system took the audio session while ARIA was speaking.
    /// A safety line that should end the session still ends it. Any other
    /// turn keeps the speaking affordance and does not open the mic until
    /// `mouthInterruptionEnded`.
    func mouthInterrupted() {
        if endsAfterSpeaking {
            endsAfterSpeaking = false
            stop()
            return
        }
        guard isActive, phase == .speaking else { return }
        sessionInterrupted = true
        interruptionTurn += 1
        pendingInterruptionTurn = interruptionTurn
        micHeldForInterruption = capturesMic && transport?.usesOnDeviceBrain == true
    }

    /// The interruption released the session. The interrupted Kokoro line
    /// stays stopped. This turn leaves `.speaking` unless a newer reply or
    /// thinking state already replaced it. `shouldResume` is the system's
    /// advice about that interrupted audio, which this mouth does not restart.
    func mouthInterruptionEnded(shouldResume: Bool) {
        _ = shouldResume
        sessionInterrupted = false
        micHeldForInterruption = false
        let pending = pendingInterruptionTurn
        let deferredListen = listenAfterInterruption
        pendingInterruptionTurn = 0
        listenAfterInterruption = false
        guard isActive, !AriaPresence.shared.isSpeaking, phase != .thinking else { return }
        if phase == .listening {
            // A tap may already be capturing. Restarting would clear that text.
            guard deferredListen, speech?.isCapturingAudio != true else { return }
            if capturesMic, transport?.usesOnDeviceBrain == true {
                speech?.startListening()
            }
            return
        }
        let sameTurn = pending != 0 && pending == interruptionTurn && phase == .speaking
        guard sameTurn || deferredListen else { return }
        markListening()
    }

    func markThinking() {
        guard isActive else { return }
        retireInterruptionResume()
        applyPhase(.thinking)
        speech?.voiceState = .processing
    }

    private func retireInterruptionResume() {
        interruptionTurn += 1
        pendingInterruptionTurn = 0
        listenAfterInterruption = false
    }

    /// Kokoro produced audio, so later listens are not stuck behind a missed
    /// end event. The pending voice-turn resume stays until that event.
    func noteAudiblePlayback() {
        sessionInterrupted = false
        micHeldForInterruption = false
    }

    func markListening(userInitiated: Bool = false) {
        guard isActive else { return }
        if !userInitiated && (sessionInterrupted || micHeldForInterruption) {
            listenAfterInterruption = true
            return
        }
        // Drop the block so a missed end event cannot freeze later listens.
        // A user tap keeps one retry for the end event, used only if capture
        // never started.
        sessionInterrupted = false
        micHeldForInterruption = false
        if userInitiated {
            listenAfterInterruption = true
        } else {
            listenAfterInterruption = false
            pendingInterruptionTurn = 0
        }
        applyPhase(.listening)
        speech?.voiceState = .listening
        if capturesMic, transport?.usesOnDeviceBrain == true {
            speech?.startListening()
        }
    }

    private func applyPhase(_ phase: Phase) {
        self.phase = phase
        switch phase {
        case .idle:
            AriaPresence.shared.setListening(false)
            AriaPresence.shared.setThinking(false)
        case .listening:
            AriaPresence.shared.setThinking(false)
            AriaPresence.shared.setListening(true)
        case .thinking:
            AriaPresence.shared.setListening(false)
            AriaPresence.shared.setThinking(true)
        case .speaking:
            AriaPresence.shared.setListening(false)
            AriaPresence.shared.setThinking(false)
            AriaPresence.shared.markSpeaking(true)
        }
    }

    private func startLive(generation: Int) async {
        guard generation == startGeneration else { return }
        applyPhase(capturesMic ? .listening : .thinking)
        if capturesMic {
            speech?.startListening()
        }
    }

    private func handleLiveEvent(_ event: AriaLiveConvAIClient.Event, generation: Int) {
        guard generation == startGeneration, isActive else { return }
        switch event {
        case .userTranscript(let text):
            speech?.recognizedText = text
        case .agentTranscript:
            applyPhase(.speaking)
            speech?.voiceState = .speaking
        case .audio:
            applyPhase(.speaking)
            speech?.voiceState = .speaking
            AriaPresence.shared.markSpeaking(true)
        case .interrupted:
            AriaPresence.shared.stopSpeaking()
            applyPhase(.listening)
            speech?.voiceState = .listening
        case .toolCall(let call):
            Task { await self.runLiveTool(call, generation: generation) }
        case .ping:
            break
        case .closed:
            if generation == startGeneration {
                applyPhase(.idle)
                speech?.voiceState = .idle
                AriaPresence.shared.markSpeaking(false)
                AriaPresence.shared.setOutputLevel(nil)
            }
        }
    }

    private func runLiveTool(_ call: AriaLiveConvAIClient.ToolCall, generation: Int) async {
        // A 911 / triage turn is never left to the live agent. Close it and
        // hand the words to chat: the safety flow speaks ARIA's copy verbatim
        // on-device and resolves the answer case by case.
        if let store, AriaService.shared.decidesSafetyOnDevice(call.message, store: store) {
            stop()
            store.openChat(with: call.message)
            return
        }
        applyPhase(.thinking)
        speech?.voiceState = .processing
        do {
            let result = try await Self.postVoiceTool(message: call.message)
            guard generation == startGeneration else { return }
            liveSocket?.sendToolResult(callID: call.id, result: result, isError: false)
            applyPhase(.speaking)
        } catch {
            guard generation == startGeneration else { return }
            liveSocket?.sendToolResult(callID: call.id, result: "unavailable", isError: true)
            applyPhase(.listening)
            speech?.voiceState = .listening
        }
    }

    static func fetchLiveBootstrap() async throws -> AriaVoiceLiveBootstrap {
        let url = AriaService.shared.baseURL.appendingPathComponent("ai/voice/bootstrap")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, _) = try await ForgeAPI.send(request)
        let decoded = try JSONDecoder().decode(AriaVoiceLiveBootstrap.self, from: data)
        if decoded.signedURL.isEmpty {
            throw AriaVoiceSessionError.invalidSignedURL
        }
        return decoded
    }

    static func postVoiceTool(message: String) async throws -> String {
        let url = AriaService.shared.baseURL.appendingPathComponent("ai/voice/tool")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(VoiceToolRequest(message: message))
        let (data, _) = try await ForgeAPI.send(request)
        let payload = try JSONDecoder().decode(VoiceToolResponse.self, from: data)
        let result = payload.result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !result.isEmpty { return result }
        return payload.proseSummary ?? payload.message ?? ""
    }
}

enum AriaVoiceSessionError: Error {
    case leakedAPIKey
    case invalidSignedURL
}

private struct VoiceToolRequest: Encodable {
    var message: String
}

private struct VoiceToolResponse: Decodable {
    var result: String?
    var proseSummary: String?
    var message: String?

    enum CodingKeys: String, CodingKey {
        case result
        case proseSummary = "prose_summary"
        case message
    }
}

/// Selected Fish voice. Independent of ``AriaSoul`` personality. Next speak
/// reads this — no restart. Live catalog I/O stays in this file so
/// ``AriaCharacterVoice`` remains network-free.
@MainActor
final class AriaVoiceProfileStore: ObservableObject {
    static let shared = AriaVoiceProfileStore()

    @Published private(set) var selection: AriaVoiceCatalog.Selection
    @Published private(set) var catalog: AriaVoiceCatalog.Envelope?
    @Published private(set) var lastBusy = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.selection = AriaVoiceCatalog.Selection.load(from: defaults)
    }

    var featured: [AriaVoiceCatalog.Profile] {
        catalog?.featured ?? AriaVoiceCatalog.recipes
    }

    var selectedLabel: String {
        if let id = selection.profileID, let row = featured.first(where: { $0.id == id }) {
            return row.label
        }
        if let title = catalog?.voices.first(where: { $0.id == selection.voiceID })?.title {
            return title
        }
        return "Warm"
    }

    func select(_ profile: AriaVoiceCatalog.Profile) {
        selection = AriaVoiceCatalog.apply(selection: selection, to: profile)
        persist()
        Task { await saveToAccount() }
    }

    func select(voice: AriaVoiceCatalog.Voice) {
        selection = AriaVoiceCatalog.Selection(profileID: nil, voiceID: voice.id, speed: 1.0)
        persist()
        Task { await saveToAccount() }
    }

    func refreshCatalog() async {
        guard let request = AriaKokoroVoice.makeCatalogRequest(baseURL: AriaService.shared.baseURL) else {
            return
        }
        guard let (data, _) = try? await ForgeAPI.send(request),
              let decoded = try? JSONDecoder().decode(AriaVoiceCatalog.Envelope.self, from: data) else {
            return
        }
        catalog = decoded
        if selection.voiceID == nil, let incoming = decoded.selected.voiceID {
            selection = decoded.selected
            persist()
        }
    }

    func persist() {
        selection.persist(to: defaults)
    }

    func saveToAccount() async {
        guard let request = AriaKokoroVoice.makePersistRequest(
            baseURL: AriaService.shared.baseURL,
            selection: selection
        ) else { return }
        _ = try? await ForgeAPI.send(request)
    }

    func noteBusy(_ busy: Bool) {
        lastBusy = busy
    }
}

/// Sends ConvAI mic frames off the main actor so each audio quantum does not
/// hop to MainActor for base64 + JSON.
enum ConvAIMicChunkCodec: Sendable {
    static func websocketText(fromPCM data: Data) -> String? {
        let b64 = data.base64EncodedString()
        guard let payload = try? JSONSerialization.data(withJSONObject: ["user_audio_chunk": b64]),
              let text = String(data: payload, encoding: .utf8) else { return nil }
        return text
    }
}

private actor ConvAIMicSender {
    private weak var task: URLSessionWebSocketTask?

    func attach(_ task: URLSessionWebSocketTask?) {
        self.task = task
    }

    func sendPCM(_ data: Data) async {
        guard let text = ConvAIMicChunkCodec.websocketText(fromPCM: data),
              let task else { return }
        try? await task.send(.string(text))
    }
}

/// ElevenLabs ConvAI WebSocket. Lives here so `AriaCharacterVoice` stays
/// network-free. Dummy transport never constructs this.
@MainActor
final class AriaLiveConvAIClient: NSObject, URLSessionWebSocketDelegate {
    enum Event {
        case userTranscript(String)
        case agentTranscript(String)
        case audio
        case interrupted
        case toolCall(ToolCall)
        case ping
        case closed
    }

    struct ToolCall {
        var id: String
        var message: String
    }

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var onEvent: ((Event) -> Void)?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var livePlaybackChunks = 0
    private var livePlaybackGeneration = 0
    private var lastLiveOutputPublish: TimeInterval?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)
    private let micSender = ConvAIMicSender()

    func connect(
        signedURL: URL,
        promptContext: String?,
        onEvent: @escaping (Event) -> Void
    ) async throws {
        self.onEvent = onEvent
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.webSocketTask(with: signedURL)
        self.task = task
        await micSender.attach(task)
        task.resume()
        try await sendJSON([
            "type": "conversation_initiation_client_data",
            "conversation_config_override": [
                "agent": [
                    "prompt": [
                        "prompt": promptContext ?? ""
                    ]
                ]
            ]
        ])
        listen()
        try await startMic()
    }

    func sendToolResult(callID: String, result: String, isError: Bool) {
        Task {
            try? await sendJSON([
                "type": "client_tool_result",
                "tool_call_id": callID,
                "result": result,
                "is_error": isError
            ])
        }
    }

    func close() {
        stopMic()
        Task { await micSender.attach(nil) }
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        onEvent?(.closed)
        onEvent = nil
        AriaPresence.shared.markSpeaking(false)
    }

    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        Task { @MainActor in
            self.player?.stop()
            self.clearLiveOutputLevel()
            self.onEvent?(.closed)
        }
    }

    private func listen() {
        task?.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .failure:
                    self.onEvent?(.closed)
                case .success(let message):
                    self.handle(message)
                    self.listen()
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .data(let d): data = d
        case .string(let s): data = Data(s.utf8)
        @unknown default: return
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let type = obj["type"] as? String ?? ""
        switch type {
        case "ping":
            if let event = obj["ping_event"] as? [String: Any], let eventID = event["event_id"] {
                Task { try? await sendJSON(["type": "pong", "event_id": eventID]) }
            }
            onEvent?(.ping)
        case "user_transcript":
            let text = ((obj["user_transcription_event"] as? [String: Any])?["user_transcript"] as? String) ?? ""
            if !text.isEmpty { onEvent?(.userTranscript(text)) }
        case "agent_response":
            let text = ((obj["agent_response_event"] as? [String: Any])?["agent_response"] as? String) ?? ""
            if !text.isEmpty { onEvent?(.agentTranscript(text)) }
        case "audio":
            if let event = obj["audio_event"] as? [String: Any],
               let b64 = event["audio_base_64"] as? String {
                playBase64Audio(b64)
            }
            onEvent?(.audio)
        case "interruption":
            player?.stop()
            clearLiveOutputLevel()
            onEvent?(.interrupted)
        case "client_tool_call":
            if let call = obj["client_tool_call"] as? [String: Any] {
                let id = call["tool_call_id"] as? String ?? UUID().uuidString
                let params = call["parameters"] as? [String: Any] ?? [:]
                let message = params["message"] as? String
                    ?? params["query"] as? String
                    ?? ""
                onEvent?(.toolCall(ToolCall(id: id, message: message)))
            }
        default:
            break
        }
    }

    private func sendJSON(_ payload: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: payload)
        guard let text = String(data: data, encoding: .utf8), let task else { return }
        try await task.send(.string(text))
    }

    private func startMic() async throws {
        let engine = AVAudioEngine()
        try await ForgePlaybackSession.spokenHandsFree.activate()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            throw AriaVoiceSessionError.invalidSignedURL
        }
        input.removeTap(onBus: 0)
        // Capture the actor here. The tap is off the main actor, and
        // `sendBase64Chunk` does not exist — Xcode 27 CI failed with
        // "has no member 'sendBase64Chunk'". PCM + base64 lives on
        // ConvAIMicSender so each quantum skips MainActor.
        let sender = micSender
        if #available(iOS 27, *) {
            try input.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                let pcm = AVAudioPCMBuffer(copying: buffer)
                guard let data = AriaLiveConvAIClient.int16MonoData(from: pcm) else { return }
                Task { await sender.sendPCM(data) }
            }
        } else {
            // iOS 26: classic tap. The buffer is only valid inside the block,
            // and int16MonoData copies it out before returning.
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                guard let data = AriaLiveConvAIClient.int16MonoData(from: buffer) else { return }
                Task { await sender.sendPCM(data) }
            }
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        if let outFormat {
            try engine.forgeConnect(player, to: engine.mainMixerNode, format: outFormat)
        } else {
            try engine.forgeConnect(player, to: engine.mainMixerNode, format: nil)
        }
        engine.prepare()
        try engine.start()
        try player.forgePlay()
        self.engine = engine
        self.player = player
    }

    private func stopMic() {
        engine?.inputNode.removeTap(onBus: 0)
        player?.stop()
        engine?.stop()
        engine = nil
        player = nil
        clearLiveOutputLevel()
    }

    private func playBase64Audio(_ b64: String) {
        guard let data = Data(base64Encoded: b64), let outFormat, let player else { return }
        let frameCount = AVAudioFrameCount(data.count / 2)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        let frames = Int(frameCount)
        let samples: [Int16] = data.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Int16.self).prefix(frames))
        }
        data.withUnsafeBytes { raw in
            if let dst = buffer.int16ChannelData?[0], let src = raw.bindMemory(to: Int16.self).baseAddress {
                dst.update(from: src, count: frames)
            }
        }
        if livePlaybackChunks == 0 {
            AriaOutputLevelGate.bump()
        }
        publishLiveChunk(samples)
        livePlaybackChunks += 1
        let generation = livePlaybackGeneration
        player.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in
                guard let self, self.livePlaybackGeneration == generation else { return }
                self.livePlaybackChunks = max(0, self.livePlaybackChunks - 1)
                if self.livePlaybackChunks == 0 {
                    self.finishLiveOutputLevel(generation: generation)
                }
            }
        }
        AriaPresence.shared.markSpeaking(true)
    }

    private func publishLiveChunk(_ samples: [Int16]) {
        let level = AriaSpeechLevelEnvelope.int16Level(samples: samples, sampleRate: 16_000)
        // Wall clock, not system boot time. This file opens URLSession, and
        // 35F9.1 forbids boot time leaving the device.
        let now = Date().timeIntervalSinceReferenceDate
        guard AriaSpeechLevelEnvelope.shouldPublish(now: now, lastPublish: lastLiveOutputPublish) else { return }
        lastLiveOutputPublish = now
        AriaPresence.shared.setOutputLevel(level)
    }

    /// Queue drained on its own. A newer playback (`livePlaybackGeneration`)
    /// is left alone.
    private func finishLiveOutputLevel(generation: Int) {
        guard livePlaybackGeneration == generation else { return }
        lastLiveOutputPublish = nil
        AriaPresence.shared.setOutputLevel(nil)
    }

    /// Stop, socket close, or interruption. Stale buffer completions no-op.
    private func clearLiveOutputLevel() {
        livePlaybackGeneration += 1
        livePlaybackChunks = 0
        lastLiveOutputPublish = nil
        AriaPresence.shared.setOutputLevel(nil)
    }

    nonisolated private static func int16MonoData(from buffer: AVAudioPCMBuffer) -> Data? {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return nil }
        if let ch = buffer.int16ChannelData {
            return Data(bytes: ch[0], count: frames * 2)
        }
        if let ch = buffer.floatChannelData {
            var out = [Int16](repeating: 0, count: frames)
            let src = ch[0]
            for i in 0..<frames {
                let clamped = max(-1, min(1, src[i]))
                out[i] = Int16(clamped * Float(Int16.max))
            }
            return out.withUnsafeBytes { Data($0) }
        }
        return nil
    }
}
