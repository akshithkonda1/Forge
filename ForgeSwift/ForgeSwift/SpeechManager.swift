import SwiftUI
import AVFoundation
import Speech
import os
import ForgeCore

/// Shared dictation engine for Chat + Onboarding.
/// Partial results stream into `recognizedText`; silence or stop finalizes.
@MainActor
final class SpeechManager: ObservableObject {
    @Published var recognizedText: String = ""
    @Published var amplitude: Float = 0.0
    @Published var voiceState: VoiceState = .idle
    @Published var authorizationDenied = false

    /// Built on first listen. Constructing these in `init` pinned the
    /// interview first commit (AVAudioEngine + speech framework).
    private lazy var audioEngine = AVAudioEngine()
    /// True from a successful tap install until teardown removes it.
    /// Cold `cancel()` (interview disappear before anyone listens) must not
    /// read `AVAudioEngine`. `inputNode` builds the microphone I/O unit — a
    /// synchronous audio-server round trip — just to remove a tap that is
    /// not there. PR #610's cold sample spent 232 of 569 main-thread hits
    /// in that `removeTap`.
    private var inputTapInstalled = false
    /// True only after `audioEngine.start()` succeeds. Stop the engine when
    /// this is set even if the tap flag was already cleared. Never-started
    /// and no tap is a no-op: do not touch the lazy engine at all.
    private var engineStarted = false
    /// Bumped on every teardown so a recognition callback cannot apply a
    /// result after `cancel()` / `stopListening()`. Captured in
    /// `startListening` before the speech-permission await.
    private var recognitionGeneration = 0
    /// Times `beginRecognition` got past the generation check. Stays zero
    /// when `cancel()` wins during the permission await.
    private(set) var recognitionAttempts = 0
    /// Times teardown actually touched `AVAudioEngine`. Stays zero when
    /// `cancel()` runs before any tap or `start()`.
    private(set) var audioEngineTeardownCount = 0
    /// Serial queue for `stop` / `removeTap` / session deactivate. The main
    /// thread only schedules that work. Deactivate runs in the same block as
    /// `stop`, after it, so the session cannot stay in `.record`.
    private let engineQueue = DispatchQueue(label: "com.forge.speech.engine", qos: .userInitiated)
    nonisolated private static let log = Logger(subsystem: "com.forge.speech", category: "dictation")
    nonisolated private let teardownMarks = OSAllocatedUnfairLock(initialState: [SpeechTeardownMark]())
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private lazy var speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var silenceTimer: Timer?
    private var levelTimer: Timer?
    /// Closes the mic when nothing at all is heard. `silenceTimer` only arms
    /// on a partial result, so without this a quiet room held it open.
    private var noSpeechTimer: Timer?
    static let noSpeechTimeout: TimeInterval = 8
    /// Audio-thread gate so amplitude does not hop to MainActor every quantum.
    nonisolated private let amplitudePublishLock = OSAllocatedUnfairLock(initialState: TimeInterval(0))
    nonisolated static let amplitudePublishInterval: TimeInterval = 0.12

    /// ARIA's current mood, mirrored in so dictation paces itself to the
    /// conversation. Calm/supportive moments mean the user is more likely to be
    /// thinking mid-sentence, so we wait longer before deciding they're done.
    var conversationalMood: ARIAMood = .focused

    /// Rolling average of how long the user's utterances run, in words. Someone
    /// who speaks in long thoughts gets a longer grace period than someone
    /// firing off three-word commands.
    private var averageUtteranceWords: Double = 0
    private var utteranceSampleCount: Int = 0

    private var silenceThreshold: TimeInterval {
        var threshold: TimeInterval = {
            switch conversationalMood {
            case .calm, .pushed: return 2.1
            case .focused:       return 1.7
            case .energized:     return 1.45
            }
        }()
        // Long-form speakers pause mid-thought; give them up to ~0.5s more.
        if averageUtteranceWords > 12 {
            threshold += min(0.5, (averageUtteranceWords - 12) * 0.04)
        }
        return min(2.6, threshold)
    }

    private func recordUtteranceLength(_ text: String) {
        let words = Double(text.split(separator: " ").count)
        guard words > 0 else { return }
        utteranceSampleCount += 1
        // Exponential moving average — recent speaking style dominates.
        averageUtteranceWords = utteranceSampleCount == 1
            ? words
            : (averageUtteranceWords * 0.7) + (words * 0.3)
    }

    /// When true, stopListening will not clear recognizedText (caller consumes it).
    private var preserveTranscriptOnStop = false

    var isListening: Bool { voiceState == .listening }
    /// True only after the input engine is running. `isListening` is set
    /// earlier, before permission and the audio graph.
    var isCapturingAudio: Bool { engineStarted }

    enum InputTeardown: Equatable, Sendable {
        /// Engine never started and no tap is installed. Do not touch `AVAudioEngine`.
        case noop
        /// `stop` and, when a tap exists, `removeTap` — off the main thread.
        case offMain
    }

    /// Cold cancel is `.noop`. A live session is `.offMain` so `removeTap`
    /// does not sit on the main thread the launch sample measures.
    static func inputTeardown(engineStarted: Bool, tapInstalled: Bool) -> InputTeardown {
        if engineStarted || tapInstalled { return .offMain }
        return .noop
    }

    /// Speak an ARIA reply when the chat orb is in voice mode.
    func speak(_ text: String) {
        AriaPresence.shared.setListening(false)
        AriaPresence.shared.speak(text)
    }

    func startListening() {
        guard speechRecognizer?.isAvailable != false else {
            voiceState = .error("Speech unavailable")
            return
        }

        // Playback and record cannot share the session. If ARIA is mid-line,
        // cut her off so the mic can take the hardware — that's a conversation.
        AriaPresence.shared.stopSpeaking()
        AriaPresence.shared.setThinking(false)

        // Tear down any prior session cleanly
        hardStop(clearText: true)
        recognizedText = ""
        authorizationDenied = false
        voiceState = .listening
        AriaPresence.shared.setListening(true)
        amplitude = 0.15

        // After `hardStop` bumped the generation, and before the permission
        // await. A `cancel()` during that await must not fall through into
        // `beginRecognition`.
        let generation = recognitionGeneration
        Task { [weak self] in
            let status = await Self.speechAuthorizationProvider()
            guard let self else { return }
            guard self.recognitionGeneration == generation else { return }
            switch status {
            case .authorized:
                await self.beginRecognition(generation: generation)
            case .denied, .restricted:
                self.authorizationDenied = true
                self.voiceState = .error("Mic / speech access needed")
            case .notDetermined:
                self.voiceState = .idle
            @unknown default:
                self.voiceState = .idle
            }
        }
    }

    /// Stop listening. If `submit` is true and text exists, leaves `recognizedText` set
    /// and briefly moves through `.processing` → `.idle` so UI can react.
    func stopListening(submit: Bool = true) {
        silenceTimer?.invalidate()
        silenceTimer = nil
        preserveTranscriptOnStop = submit && !recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if preserveTranscriptOnStop {
            recordUtteranceLength(recognizedText)
            voiceState = .processing
            hardStop(clearText: false)
            ForgeHaptics.play(.success)
            // Deliver final idle so overlays can fire onRecognized
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard let self else { return }
                self.voiceState = .idle
                self.preserveTranscriptOnStop = false
            }
        } else {
            hardStop(clearText: true)
            voiceState = .idle
            amplitude = 0
        }
    }

    func cancel() {
        hardStop(clearText: true)
        voiceState = .idle
        amplitude = 0
    }

    // MARK: - Private

    private func beginRecognition(generation: Int) async {
        await drainEngineTeardown()
        guard recognitionGeneration == generation else { return }
        recognitionAttempts += 1

        // Refuse before the record session exists. A later failure must not
        // leave the microphone hot, and audio must not leave the phone.
        guard let recognizer = speechRecognizer, recognizer.supportsOnDeviceRecognition else {
            voiceState = .error("On-device speech isn't available")
            hardStop(clearText: true)
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .record,
                mode: .measurement,
                options: [.duckOthers, ForgePlaybackSession.bluetoothHFP]
            )
            try await ForgePlaybackSession.setSessionActive(true, notifyOthers: true)
        } catch {
            guard recognitionGeneration == generation else { return }
            voiceState = .error("Microphone error")
            hardStop(clearText: true)
            return
        }
        guard recognitionGeneration == generation else {
            // Activate finished after cancel. Release the session on the
            // engine queue so the next listen cannot activate over it.
            enqueueSessionDeactivate()
            return
        }

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest else {
            voiceState = .error("Microphone error")
            hardStop(clearText: true)
            return
        }
        recognitionRequest.shouldReportPartialResults = true
        recognitionRequest.requiresOnDeviceRecognition = true

        // Main-thread engine access from here through `audioEngine.start()`
        // is safe only because this span does not await. A `cancel()` cannot
        // run until `start()` returns, so the generation checked above stays
        // current for the whole install.
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            voiceState = .error("No microphone input")
            hardStop(clearText: true)
            return
        }

        // Only remove a tap we installed. A fresh engine has none; calling
        // `removeTap` anyway builds the mic I/O unit on this thread.
        if inputTapInstalled {
            inputNode.removeTap(onBus: 0)
            inputTapInstalled = false
        }

        recognitionTask = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self else { return }
            Task { @MainActor in
                guard self.recognitionGeneration == generation else { return }
                if let result {
                    self.recognizedText = result.bestTranscription.formattedString
                    self.resetSilenceTimer()
                    if result.isFinal {
                        self.stopListening(submit: true)
                        return
                    }
                }
                if let error, (error as NSError).code != 1, (error as NSError).code != 216 {
                    // 1/216 often cancellation — ignore
                    if self.voiceState == .listening {
                        self.voiceState = .error("Couldn't hear that")
                        self.hardStop(clearText: false)
                    }
                }
            }
        }

        do {
            let tapFrames = AVAudioFrameCount(max(4096, (format.sampleRate * 0.15).rounded()))
            if #available(iOS 27, *) {
                try inputNode.installAudioTap(onBus: 0, bufferSize: tapFrames, format: format) { [weak self] buffer, _ in
                    recognitionRequest.append(AVAudioPCMBuffer(copying: buffer))
                    self?.updateAmplitude(from: buffer)
                }
            } else {
                // iOS 26: classic tap; SFSpeech copies the buffer on append.
                inputNode.installTap(onBus: 0, bufferSize: tapFrames, format: format) { [weak self] buffer, _ in
                    recognitionRequest.append(buffer)
                    self?.updateAmplitude(from: buffer)
                }
            }
            inputTapInstalled = true
            audioEngine.prepare()
            try audioEngine.start()
            engineStarted = true
            guard recognitionGeneration == generation else {
                hardStop(clearText: true)
                return
            }
            voiceState = .listening
            startLevelPulseFallback()
            startNoSpeechTimer()
        } catch {
            voiceState = .error("Microphone error")
            hardStop(clearText: true)
        }
    }

    /// Test seam for the speech-permission await. Production calls
    /// `SFSpeechRecognizer.requestAuthorization`.
    @MainActor
    static let defaultSpeechAuthorization: () async -> SFSpeechRecognizerAuthorizationStatus = {
        await requestSpeechAuthorization()
    }
    @MainActor
    static var speechAuthorizationProvider: () async -> SFSpeechRecognizerAuthorizationStatus = defaultSpeechAuthorization

    /// iOS 27 has no parameterless async `requestAuthorization()`; wrap the
    /// current callback API so callers stay `async` without a fake overload.
    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceThreshold, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.voiceState == .listening else { return }
                guard !self.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.stopListening(submit: true)
            }
        }
    }

    /// iOS 26 tap buffer. Same RMS as the iOS 27 overload below.
    nonisolated private func updateAmplitude(from buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        var sum: Float = 0
        if let samples = buffer.floatChannelData?[0] {
            for i in 0..<frames { sum += samples[i] * samples[i] }
        } else if let samples = buffer.int16ChannelData?[0] {
            for i in 0..<frames {
                let f = Float(samples[i]) / Float(Int16.max)
                sum += f * f
            }
        } else if let samples = buffer.int32ChannelData?[0] {
            for i in 0..<frames {
                let f = Float(samples[i]) / Float(Int32.max)
                sum += f * f
            }
        } else {
            return
        }
        pushAmplitude(sqrt(sum / Float(frames)))
    }

    @available(iOS 27, *)
    nonisolated private func updateAmplitude(from buffer: AVReadOnlyAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let rms: Float
        // ChannelData holds a ~Escapable Span — not a Sequence. Index it.
        switch buffer.channelData(0) {
        case .float(let samples):
            let n = min(samples.count, frames)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n {
                let s = samples[i]
                sum += s * s
            }
            rms = sqrt(sum / Float(n))
        case .int16(let samples):
            let n = min(samples.count, frames)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n {
                let f = Float(samples[i]) / Float(Int16.max)
                sum += f * f
            }
            rms = sqrt(sum / Float(n))
        case .int32(let samples):
            let n = min(samples.count, frames)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n {
                let f = Float(samples[i]) / Float(Int32.max)
                sum += f * f
            }
            rms = sqrt(sum / Float(n))
        @unknown default:
            return
        }
        pushAmplitude(rms)
    }

    nonisolated private func pushAmplitude(_ rms: Float) {
        let level = min(1, max(0.08, rms * 12))
        let now = CFAbsoluteTimeGetCurrent()
        let shouldPublish = amplitudePublishLock.withLock { last -> Bool in
            guard now - last >= Self.amplitudePublishInterval else { return false }
            last = now
            return true
        }
        guard shouldPublish else { return }
        Task { @MainActor in
            self.amplitude = level
        }
    }

    private func startNoSpeechTimer() {
        noSpeechTimer?.invalidate()
        noSpeechTimer = Timer.scheduledTimer(withTimeInterval: Self.noSpeechTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.voiceState == .listening else { return }
                guard self.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.stopListening(submit: false)
            }
        }
    }

    /// Gentle pulse when audio level taps are quiet
    private func startLevelPulseFallback() {
        levelTimer?.invalidate()
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.voiceState == .listening else { return }
                if self.amplitude < 0.12 {
                    self.amplitude = Float.random(in: 0.12...0.28)
                }
            }
        }
    }

    /// Previous stop / removeTap is queued on `engineQueue`. Suspend until it
    /// finishes before the next install. `await` (not `sync`) leaves the main
    /// actor free if speech cancellation hops back onto it.
    private func drainEngineTeardown() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            engineQueue.async {
                continuation.resume()
            }
        }
    }

    private func hardStop(clearText: Bool) {
        silenceTimer?.invalidate()
        silenceTimer = nil
        levelTimer?.invalidate()
        levelTimer = nil
        noSpeechTimer?.invalidate()
        noSpeechTimer = nil
        recognitionGeneration &+= 1

        switch Self.inputTeardown(engineStarted: engineStarted, tapInstalled: inputTapInstalled) {
        case .noop:
            // Never started and no tap. Do not read `audioEngine` — that
            // lazy load plus `inputNode.removeTap` is the main-thread stall.
            recognitionRequest?.endAudio()
            recognitionTask?.cancel()
            recognitionRequest = nil
            recognitionTask = nil
            enqueueSessionDeactivate()
        case .offMain:
            let handoff = SpeechEngineTeardown(
                engine: audioEngine,
                removeInstalledTap: inputTapInstalled,
                request: recognitionRequest,
                task: recognitionTask,
                marks: teardownMarks
            )
            inputTapInstalled = false
            engineStarted = false
            recognitionRequest = nil
            recognitionTask = nil
            audioEngineTeardownCount += 1
            engineQueue.async {
                handoff.perform()
            }
        }
        amplitude = 0
        if clearText { recognizedText = "" }
        AriaPresence.shared.setListening(false)
    }

    private func enqueueSessionDeactivate() {
        let marks = teardownMarks
        engineQueue.async {
            Self.finishSessionDeactivate(marks: marks)
        }
    }

    nonisolated fileprivate static func finishSessionDeactivate(
        marks: OSAllocatedUnfairLock<[SpeechTeardownMark]>
    ) {
        do {
            try ForgePlaybackSession.deactivateAfterEngineStop()
        } catch {
            log.error("Speech session deactivate failed after engine stop: \(String(describing: error), privacy: .public)")
        }
        marks.withLock { $0.append(.sessionDeactivate) }
    }

    func testing_armEngineStarted() {
        engineStarted = true
        _ = audioEngine
    }

    func testing_teardownMarks() -> [SpeechTeardownMark] {
        teardownMarks.withLock { $0 }
    }

    func testing_flushEngineQueue() async {
        await drainEngineTeardown()
    }
}

enum SpeechTeardownMark: Equatable, Sendable {
    case engineStop
    case sessionDeactivate
}

/// `AVAudioEngine` and the speech request/task are not Sendable. After
/// `hardStop` drops its main-actor references, this value is the only owner.
/// Only the serial queue `com.forge.speech.engine` calls `perform()`, which
/// is why the wrapper is `@unchecked Sendable`.
private struct SpeechEngineTeardown: @unchecked Sendable {
    let engine: AVAudioEngine
    let removeInstalledTap: Bool
    let request: SFSpeechAudioBufferRecognitionRequest?
    let task: SFSpeechRecognitionTask?
    let marks: OSAllocatedUnfairLock<[SpeechTeardownMark]>

    func perform() {
        engine.stop()
        marks.withLock { $0.append(.engineStop) }
        if removeInstalledTap {
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        SpeechManager.finishSessionDeactivate(marks: marks)
    }
}
