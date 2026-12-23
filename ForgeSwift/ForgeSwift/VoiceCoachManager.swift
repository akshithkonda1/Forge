import Foundation
import Observation
import AVFoundation
import Speech

// MARK: - Voice Coach Manager

@MainActor
@Observable
final class VoiceCoachManager {

    // MARK: - State

    var isListening: Bool = false
    var isSpeaking: Bool { AriaPresence.shared.isSpeaking }
    var isThinking: Bool = false
    var lastCoachMessage: String = ""
    var transcribedText: String = ""
    var error: String? = nil
    var isVoiceEnabled: Bool = AriaTrainVoice.isEnabled
    
    // MARK: - Private
    
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var hasTapInstalled = false
    
    // Silence detection
    private var silenceTimer: Timer?
    private let silenceThreshold: TimeInterval = 1.8
    
    // Context passed in from ActiveWorkoutView
    private var workoutContext: WorkoutContext = .empty
    
    // Forge's own backend. This used to be a direct POST to api.anthropic.com
    // with a key read from Info.plist — an extractable secret in any build that
    // set one, and a request that skipped auth, sanitization, the model router
    // and every cost control. ActiveWorkoutView instantiates this manager and
    // speaks start / set-complete / rest / end / HR cues on the phone session.
    
    // MARK: - Init
    
    init() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        #if !targetEnvironment(simulator)
        Task { await self.setupAudioSession() }
        #endif
    }
    
    // MARK: - Public API
    
    /// Update workout context so Claude always has fresh data
    func updateContext(_ context: WorkoutContext) {
        self.workoutContext = context
    }
    
    /// Speak a proactive message at a key workout moment
    func announceWorkoutStart() {
        var msg = workoutContext.workoutName.isEmpty
            ? "First up is \(workoutContext.exerciseName)."
            : "\(workoutContext.workoutName). First up is \(workoutContext.exerciseName)."
        if workoutContext.sets > 0 {
            msg += " \(workoutContext.sets) sets"
            if !workoutContext.reps.isEmpty { msg += " of \(workoutContext.reps)" }
            if !workoutContext.weight.isEmpty { msg += " at \(workoutContext.weight)" }
            msg += "."
        }
        speak(msg)
    }
    
    func announceSetComplete(setNumber: Int, totalSets: Int, restSeconds: Int) {
        let isLast = setNumber >= totalSets
        if isLast {
            speak("Last set's done. Rest up.")
        } else {
            let remaining = totalSets - setNumber
            speak("Set \(setNumber) down. \(remaining) to go. \(restSeconds) seconds.")
        }
    }
    
    func announceRestOver(nextExerciseName: String) {
        speak("Rest's over. \(nextExerciseName) next.")
    }
    
    func announceWorkoutComplete(duration: String, calories: Int) {
        speak("That's a wrap. \(duration) of work, \(calories) calories. Nice work.")
    }
    
    func announceHRWarning(hr: Int) {
        speak("Heart rate's at \(hr). Take an extra thirty seconds.")
    }
    
    /// Start listening for user voice input
    func startListening() {
        guard isVoiceEnabled else { return }
        guard !audioEngine.isRunning else { return }

        Task {
            let status = await Self.requestSpeechAuthorization()
            guard status == .authorized else { return }
            await beginRecognition()
        }
    }
    
    /// Stop listening
    func stopListening() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if hasTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasTapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isListening = false
        transcribedText = ""
    }
    
    /// Ask Claude anything with current workout context
    func askClaude(_ userMessage: String) async {
        guard isVoiceEnabled else { return }
        isThinking = true

        do {
            let response = try await askForge(userMessage)
            lastCoachMessage = response
            isThinking = false
            speak(response)
        } catch {
            isThinking = false
            self.error = error.localizedDescription
        }
    }
    
    func setVoiceEnabled(_ enabled: Bool) {
        isVoiceEnabled = enabled
        AriaTrainVoice.isEnabled = enabled
        if !enabled { silence() }
    }

    func interruptSpeech() {
        AriaPresence.shared.stopSpeaking()
    }

    func silence() {
        stopListening()
        interruptSpeech()
    }

    // MARK: - Private: Speech Recognition
    
    private func beginRecognition() async {
        // Cancel any existing task
        recognitionTask?.cancel()
        recognitionTask = nil

        // Check before opening the session. stopListening() reads inputNode,
        // which builds the microphone I/O unit, so a refusal must not call it.
        guard let recognizer = speechRecognizer, recognizer.supportsOnDeviceRecognition else {
            error = "On-device speech isn't available"
            return
        }

        await setupAudioSession()

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let request = recognitionRequest else { return }
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        
        let inputNode = audioEngine.inputNode
        
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            let latestText = result?.bestTranscription.formattedString
            let isFinished = error != nil || (result?.isFinal == true)
            Task { @MainActor in
                if let latestText {
                    self.transcribedText = latestText
                    if !isFinished {
                        self.resetSilenceTimer()
                    }
                }
                if isFinished {
                    let captured = self.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.stopListening()
                    if !captured.isEmpty {
                        await self.askClaude(captured)
                    }
                }
            }
        }
        
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            self.error = "No microphone input"
            request.endAudio()
            recognitionTask?.cancel()
            self.recognitionRequest = nil
            recognitionTask = nil
            return
        }
        if hasTapInstalled {
            inputNode.removeTap(onBus: 0)
            hasTapInstalled = false
        }
        do {
            let tapFrames = AVAudioFrameCount(max(4096, (format.sampleRate * 0.15).rounded()))
            if #available(iOS 27, *) {
                try inputNode.installAudioTap(onBus: 0, bufferSize: tapFrames, format: format) { buffer, _ in
                    request.append(AVAudioPCMBuffer(copying: buffer))
                }
            } else {
                // iOS 26: classic tap; SFSpeech copies the buffer on append.
                inputNode.installTap(onBus: 0, bufferSize: tapFrames, format: format) { buffer, _ in
                    request.append(buffer)
                }
            }
            hasTapInstalled = true
            try audioEngine.start()
            isListening = true
        } catch {
            stopListening()
            self.error = "Microphone error: \(error.localizedDescription)"
        }
    }

    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }
    
    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceThreshold, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.transcribedText.isEmpty else { return }
                let captured = self.transcribedText
                self.stopListening()
                await self.askClaude(captured)
            }
        }
    }
    
    // MARK: - Private: TTS
    
    private func speak(_ text: String) {
        lastCoachMessage = text
        guard isVoiceEnabled else { return }
        #if targetEnvironment(simulator)
        return
        #else
        AriaPresence.shared.speak(text)
        #endif
    }
    
    // MARK: - Private: ARIA backend

    /// One authenticated chat turn against Forge's own API.
    ///
    /// The system prompt is deliberately no longer sent from here. ARIA's
    /// persona and the security law live server-side in `live_system_prompt()`,
    /// so a client cannot define — or quietly drift from — the rules the model
    /// answers under. Conversation continuity is the server's job too, via the
    /// relationship/context engine.
    private func askForge(_ message: String) async throws -> String {
        guard let url = URL(string: "ai/chat", relativeTo: AriaService.shared.baseURL) else {
            throw CoachError.apiError("This build isn't pointed at a Forge server.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "message": message,
            "voice_mode": true,
            "context": ["workout": workoutContext.contextLine],
        ])

        if AriaService.shouldUseTestReadyDummy || AriaOperatingMode.current.isLocalTesting {
            return localWorkoutReply(message)
        }
        do {
            let (data, _) = try await ForgeAPI.send(request)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return localWorkoutReply(message)
            }
            let text = (json["message"] as? String) ?? (json["prose_summary"] as? String) ?? ""
            return text.isEmpty ? localWorkoutReply(message) : text
        } catch {
            return localWorkoutReply(message)
        }
    }

    /// On-device set coach so the mic always has a job, even without a server.
    private func localWorkoutReply(_ message: String) -> String {
        let lower = message.lowercased()
        let lift = workoutContext.exerciseName.isEmpty ? "this lift" : workoutContext.exerciseName
        if lower.contains("tired") || lower.contains("hard") || lower.contains("heavy") {
            return "Stay with \(lift). Set \(workoutContext.currentSet) of \(workoutContext.sets) — quality over ego. Rest \(workoutContext.restSeconds)s if you need it."
        }
        if lower.contains("form") || lower.contains("how") {
            return workoutContext.notes.isEmpty
                ? "Own \(lift). Brace, full range, no bounce. Set \(workoutContext.currentSet) of \(workoutContext.sets)."
                : workoutContext.notes
        }
        if lower.contains("rest") || lower.contains("how long") {
            return "\(workoutContext.restSeconds) seconds, then \(lift). Breathe down."
        }
        return "You're on \(lift), set \(workoutContext.currentSet) of \(workoutContext.sets). \(workoutContext.contextLine). Ask me about the next set, rest, or form."
    }

    
    // MARK: - Audio Session
    
    private func setupAudioSession() async {
        try? AVAudioSession.sharedInstance().setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, ForgePlaybackSession.bluetoothHFP, .allowBluetoothA2DP, .duckOthers]
        )
        try? await ForgePlaybackSession.setSessionActive(true)
    }
    
    // MARK: - Errors
    
    enum CoachError: Error {
        case apiError(String)
        case parseError
    }
}

// MARK: - Workout Context

extension WorkoutContext {
    /// Facts for the server to reason over — not instructions for the model.
    ///
    /// The client used to send a full system prompt telling ARIA who to be. That
    /// belongs server-side with the security law, so all that travels now is the
    /// state of the set in front of the athlete.
    var contextLine: String {
        var parts: [String] = []
        if !workoutName.isEmpty { parts.append("Workout: \(workoutName)") }
        if !exerciseName.isEmpty { parts.append("Exercise: \(exerciseName)") }
        parts.append("Set \(currentSet) of \(sets)")
        if !weight.isEmpty || !reps.isEmpty { parts.append("\(weight) × \(reps)") }
        if !elapsedTime.isEmpty { parts.append("Elapsed \(elapsedTime)") }
        if let heartRate, let hrZone { parts.append("HR \(heartRate) bpm (Zone \(hrZone))") }
        if restSeconds > 0 { parts.append("Rest \(restSeconds)s") }
        if !notes.isEmpty { parts.append("Notes: \(notes)") }
        return parts.joined(separator: " · ")
    }
}

struct WorkoutContext {
    var workoutName: String
    var exerciseName: String
    var currentSet: Int
    var sets: Int
    var reps: String
    var weight: String
    var elapsedTime: String
    /// Live sample only; nil until one arrives.
    var heartRate: Int?
    var hrZone: Int?
    var calories: Int
    var restSeconds: Int
    var notes: String
    
    static let empty = WorkoutContext(
        workoutName: "",
        exerciseName: "",
        currentSet: 1,
        sets: 1,
        reps: "",
        weight: "",
        elapsedTime: "00:00",
        heartRate: nil,
        hrZone: nil,
        calories: 0,
        restSeconds: 90,
        notes: ""
    )
}
