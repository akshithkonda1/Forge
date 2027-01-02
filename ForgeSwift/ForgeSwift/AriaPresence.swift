import AVFoundation
import CoreGraphics
import Foundation
import Observation
import os
import ForgeCore

enum AROrbState: Equatable, Sendable {
    case idle, listening, processing, speaking
}

/// Clips ARIA's spoken lines before they hit the synthesizer. Pure so tests
/// can pin empty input and the 900-character ceiling without spinning audio.
enum AriaSpeechPrep: Sendable {
    static let characterLimit = 900

    static func clipped(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(characterLimit))
    }
}

/// Playback categories used by ARIA speech, sleep soundscapes, and the wake alarm.
/// One place so those three cannot drift into incompatible session options.
enum ForgePlaybackSession: Equatable, Sendable {
    case spoken
    /// Workout mic stays live. Chat uses `.spoken` (playback-only).
    case spokenHandsFree
    case sleepMix
    case alarm
    case chime

    /// Hands-free Bluetooth bit. iOS 26's Swift overlay still names this
    /// `allowBluetooth` (deprecated); iOS 27 names it `allowBluetoothHFP`.
    /// Same raw value either way — never emit the deprecated symbol.
    /// The raw bit works on the iOS 26 floor and on 27.
    static var bluetoothHFP: AVAudioSession.CategoryOptions {
        AVAudioSession.CategoryOptions(rawValue: 0x4)
    }

    func activate() async throws {
        let session = AVAudioSession.sharedInstance()
        switch self {
        case .spoken:
            try session.setCategory(
                .playback,
                mode: .spokenAudio,
                options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
            )
        case .spokenHandsFree:
            try session.setCategory(
                .playAndRecord,
                mode: .spokenAudio,
                options: [.defaultToSpeaker, Self.bluetoothHFP, .allowBluetoothA2DP, .duckOthers]
            )
        case .sleepMix, .chime:
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        case .alarm:
            try session.setCategory(.playback, mode: .default, options: [])
        }
        try await Self.setSessionActive(true)
    }

    private static let sessionLog = Logger(subsystem: "com.forge.aria", category: "audio.session")

    static func deactivate() {
        Task {
            do {
                try await setSessionActive(false, notifyOthers: true)
            } catch {
                sessionLog.error("AVAudioSession deactivate failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Blocks until the session is deactivated. Call only off the main thread,
    /// and only after `AVAudioEngine.stop()`, so a still-running `.record`
    /// graph cannot make deactivate fail and leave `.duckOthers` in place.
    static func deactivateAfterEngineStop() throws {
        let failure = OSAllocatedUnfairLock<String?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            do {
                try await setSessionActive(false, notifyOthers: true)
            } catch {
                failure.withLock { $0 = String(describing: error) }
            }
            done.signal()
        }
        done.wait()
        if let message = failure.withLock({ $0 }) {
            throw SessionDeactivateFailure(message: message)
        }
    }

    struct SessionDeactivateFailure: Error, Sendable {
        let message: String
    }

    /// iOS 26/27: `setActive` on the main thread hangs the UI. Use the async
    /// activate/deactivate overlay instead.
    static func setSessionActive(_ active: Bool, notifyOthers: Bool = false) async throws {
        let session = AVAudioSession.sharedInstance()
        if #available(iOS 27, *) {
            if active {
                _ = try await session.activate(options: [])
            } else {
                let options: AVAudioSessionDeactivationOptions = notifyOthers
                    ? [.notifyOthersOnDeactivation]
                    : []
                _ = try await session.deactivate(options: options)
            }
        } else {
            // iOS 26: no async overlay. Keep the blocking setActive off the
            // main thread.
            try await Task.detached(priority: .userInitiated) {
                let session = AVAudioSession.sharedInstance()
                if active {
                    try session.setActive(true)
                } else if notifyOthers {
                    try session.setActive(false, options: .notifyOthersOnDeactivation)
                } else {
                    try session.setActive(false)
                }
            }.value
        }
    }
}

// MARK: - iOS 26 / 27 audio graph shims

extension AVAudioEngine {
    /// iOS 27's throwing `connectNode`, or the classic `connect` on iOS 26.
    func forgeConnect(_ node: AVAudioNode, to destination: AVAudioNode, format: AVAudioFormat?) throws {
        if #available(iOS 27, *) {
            try connectNode(node, to: destination, format: format)
        } else {
            connect(node, to: destination, format: format)
        }
    }
}

extension AVAudioPlayerNode {
    /// iOS 27's throwing `playAudio`, or the classic `play` on iOS 26.
    func forgePlay() throws {
        if #available(iOS 27, *) {
            try playAudio()
        } else {
            play()
        }
    }
}

/// App-wide ARIA voice presence. Welcome, chat, Train “show me how”, and the
/// tab mark all read this so the same Aurora orb moves when she talks.
/// Playback is Kokoro only. There is no `AVSpeechSynthesizer`.
@MainActor
@Observable
final class AriaPresence {
    static let shared = AriaPresence()

    /// Kokoro-82M is ARIA's only voice. `AVSpeechSynthesizer` is never a
    /// fallback mouth and never receives `speak(_:)`.
    static let appleFallbackPlaybackEnabled = false

    private(set) var isSpeaking = false
    private(set) var isListening = false
    private(set) var isThinking = false
    private(set) var didPlayWelcomeChime = false
    var amplitude: Float = 0.18

    /// ARIA's own output level, normalized to 0...1, published at most at
    /// `AriaNestGeometry.paintHz` (12 Hz) while Kokoro (or the live voice
    /// stream) is playing. `nil` means no real output level is available, so
    /// the orb falls back to `SpeechEnvelopeClock`'s phrase drive. `0` is a
    /// real level: silence inside speech. Never `SpeechManager.amplitude`.
    private(set) var outputLevel: Double? = nil

    var orbState: AROrbState {
        if isSpeaking { return .speaking }
        if isListening { return .listening }
        if isThinking { return .processing }
        return .idle
    }

    /// Held only so a leftover Apple engine from an older session can be
    /// stopped. Nothing in this type allocates or calls `speak(_:)` on it.
    @ObservationIgnored
    private var synthesizerStorage: AVSpeechSynthesizer?
    @ObservationIgnored
    private var kokoroGeneration = 0

    private init() {}

    func setListening(_ on: Bool) { isListening = on }
    func setThinking(_ on: Bool) { isThinking = on }
    func markSpeaking(_ on: Bool) { isSpeaking = on }

    /// Measured playback loudness. `nil` clears the level. Any other value
    /// is clamped to `0.0...1.0`, and `0` stays `0`.
    func setOutputLevel(_ level: Double?) {
        guard let level else {
            outputLevel = nil
            return
        }
        guard level.isFinite else {
            outputLevel = 0
            return
        }
        outputLevel = min(1, max(0, level))
    }

    /// Hero marks call this on appear. Tab-sized marks never chime.
    func playWelcomeChimeIfNeeded(size: CGFloat, reduceMotion: Bool) {
        let quiet = AriaContextStore.shared.context.lifestyleTags.contains("quiet_mode:true")
            || AriaContextStore.shared.context.constraints.contains("quiet_mode:true")
        guard AriaWelcomeChime.shouldPlay(
            size: size,
            reduceMotion: reduceMotion,
            quietMode: quiet,
            alreadyPlayed: didPlayWelcomeChime,
            isSpeaking: isSpeaking
        ) else { return }
        didPlayWelcomeChime = true
        Task { @MainActor in
            await Task.yield()
            AriaWelcomeChime.play()
        }
    }

    /// Speaks `text` with on-device Kokoro. There is no cloud mouth and no
    /// Apple fallback. If the engine cannot load, the text stays on screen.
    ///
    /// Pass `interrupt: false` to queue behind a line that is already playing.
    func speak(
        _ text: String,
        interrupt: Bool = true,
        stopAt: AVSpeechBoundary = .immediate,
        session: ForgePlaybackSession = .spoken
    ) {
        _ = stopAt
        guard AriaSpokenMute.allowsSpeech else { return }
        // Say the prepared line, not the raw text: the prep drops markdown and
        // emoji, says units in words and ends on a sentence. It used to be
        // computed only to check there was something to say, then discarded.
        guard let line = AriaSpeechPrep.spokenLine(in: text) else { return }
        guard AriaVoiceMouth.shouldEnqueueKokoro(
            isMuted: false,
            sessionActive: AriaVoiceSession.shared.isActive
        ) || AriaVoiceSession.shared.isActive == false else { return }
        // Settings preview and onboarding may speak without a voice session.
        let sessionActive = AriaVoiceSession.shared.isActive
        if sessionActive && !AriaVoiceMouth.shouldEnqueueKokoro(isMuted: false, sessionActive: true) {
            return
        }
        if interrupt {
            synthesizerStorage?.stopSpeaking(at: .immediate)
            AriaKokoroEngine.stop()
        }
        kokoroGeneration += 1
        let generation = kokoroGeneration
        // Resolve the engine through the registry and load the runtime
        // before marking ARIA as speaking or activating the session.
        // A failed load is silence plus the shown text — no fallback voice.
        AriaKokoroEngine.registerDefaultEngine()
        let engine = AriaVoiceEngineRegistry.shared.engine(
            for: AriaVoiceEngineRegistry.shared.selectedEngineID
        )
        guard engine != nil, AriaKokoroRuntimeLoader.engine() != nil else {
            isSpeaking = false
            AriaOutputLevelGate.bump()
            outputLevel = nil
            AriaVoiceProfileStore.shared.noteBusy(true)
            AriaVoiceSession.shared.mouthDidFinish()
            return
        }
        isSpeaking = true
        let config = AriaVoiceMouth.currentKokoroConfig()
        Task { @MainActor in
            try? await session.activate()
            // An interruption during activation already stopped this line.
            guard generation == kokoroGeneration else { return }
            let started = await AriaKokoroEngine.speak(
                line,
                voiceID: config.voiceID,
                speed: config.speed
            )
            guard generation == kokoroGeneration else { return }
            if started {
                AriaVoiceSession.shared.noteAudiblePlayback()
                return
            }
            // Kokoro failed: leave the text on screen. Never allocate or
            // speak() AVSpeechSynthesizer — Apple TTS is not a fallback.
            AriaOutputLevelGate.bump()
            outputLevel = nil
            isSpeaking = false
            if !started {
                AriaVoiceProfileStore.shared.noteBusy(true)
            }
            AriaVoiceSession.shared.mouthDidFinish()
        }
    }

    func stopSpeaking() {
        kokoroGeneration += 1
        AriaOutputLevelGate.bump()
        outputLevel = nil
        AriaKokoroEngine.stop()
        synthesizerStorage?.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    /// `AVSpeechSynthesizer.isSpeaking` without allocating. Nil storage is
    /// a Kokoro-only session — never create the Apple engine to ask.
    var appleSynthesizerIsSpeaking: Bool {
        synthesizerStorage?.isSpeaking ?? false
    }

    /// XCTest: a Kokoro-only session must leave this nil after stop / isSpeaking.
    var synthesizerStorageForTests: AVSpeechSynthesizer? { synthesizerStorage }

    func resetSynthesizerStorageForTests() {
        synthesizerStorage?.stopSpeaking(at: .immediate)
        synthesizerStorage?.delegate = nil
        synthesizerStorage = nil
        AriaOutputLevelGate.bump()
        outputLevel = nil
        isSpeaking = false
    }
}
