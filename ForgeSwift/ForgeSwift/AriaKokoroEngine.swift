import AVFoundation
import Darwin
import Foundation
import ForgeCore
import os

/// Lazy on-device Kokoro mouth. The only registered `AriaVoiceEngine`.
///
/// Package: `mattmireles/kokoro-coreml` v2.0 / `KokoroTTS` (Apache-2.0),
/// G2P MisakiSwift (Apache-2.0, no eSpeak), weights `hexgrad/Kokoro-82M`.
/// The app embeds `AriaKokoroRuntime.framework` and does not link KokoroTTS
/// or MisakiSwift. First `speak` through `AriaVoiceEngineRegistry` loads
/// that image with `Bundle.load`. If load fails, ARIA stays silent and the
/// text stays on screen — no other engine. WatchOS cannot build
/// MisakiSwift/MLX. Speak never opens a socket.
@MainActor
enum AriaKokoroEngine {
    static func resetForTests() {
        AriaKokoroRuntimeLoader.resetForTests()
        AriaKokoroRuntimeSynthesizer.shared.resetForTests()
        AriaVoiceEngineRegistry.shared.resetForTests()
        registerDefaultEngine()
    }

    static func registerDefaultEngine() {
        AriaVoiceEngineRegistry.shared.register(AriaKokoroVoiceEngine.shared)
        AriaVoiceEngineRegistry.shared.select(AriaVoiceEngineID.kokoro)
    }

    static func speak(
        _ text: String,
        voiceID: String = AriaKokoroVoice.ariaPreset,
        speed: Double = 1.0
    ) async -> Bool {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return false }
        guard !AriaKokoroVoice.allowsNetworkAtSpeakTime else { return false }
        registerDefaultEngine()
        ensurePlaybackInterruptionObserver()
        return await AriaVoiceEngineRegistry.shared.speak(
            line,
            voiceID: AriaKokoroVoice.sanitizePreset(voiceID),
            speed: speed
        )
    }

    static func stop() {
        AriaVoiceEngineRegistry.shared.stop()
    }

    static func noteRuntimeBecameAvailable() {
        AriaKokoroRuntimeSynthesizer.shared.allowRetryAfterLoad()
    }

    /// System interruptions only. An app-requested session deactivation,
    /// including speech recognition releasing the session, must not cut off
    /// a Kokoro line. The mic stays closed until the interruption ends and
    /// the system says listening may resume.
    private static var interruptionObservers: [Any] = []

    private static func ensurePlaybackInterruptionObserver() {
        guard interruptionObservers.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        if #available(iOS 27, *) {
            interruptionObservers.append(
                NotificationCenter.default.addObserver(
                    of: session,
                    for: AVAudioSession.DidBecomeInactiveMessage.self
                ) { message in
                    if case .systemInterruption = message.deactivationResult {
                        Self.noteSystemInterruption()
                    }
                }
            )
            interruptionObservers.append(
                NotificationCenter.default.addObserver(
                    of: session,
                    for: AVAudioSession.ResumptionRecommendationMessage.self
                ) { message in
                    AriaVoiceSession.shared.mouthInterruptionEnded(
                        shouldResume: message.recommendation == .shouldResume
                    )
                }
            )
        } else {
            interruptionObservers.append(
                NotificationCenter.default.addObserver(
                    forName: AVAudioSession.interruptionNotification,
                    object: session,
                    queue: .main
                ) { note in
                    let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                    let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    MainActor.assumeIsolated {
                        if type == AVAudioSession.InterruptionType.began.rawValue {
                            Self.noteSystemInterruption()
                            return
                        }
                        guard type == AVAudioSession.InterruptionType.ended.rawValue else { return }
                        AriaVoiceSession.shared.mouthInterruptionEnded(
                            shouldResume: AVAudioSession.InterruptionOptions(rawValue: options)
                                .contains(.shouldResume)
                        )
                    }
                }
            )
        }
    }

    private static func noteSystemInterruption() {
        AriaPresence.shared.stopSpeaking()
        AriaVoiceSession.shared.mouthInterrupted()
    }
}

/// Kokoro's registry entry. Call sites go through `AriaVoiceEngineRegistry`.
/// Qualify the protocol — the app already has `enum AriaVoiceEngine` for
/// speech composition, which would otherwise shadow this conformance.
@MainActor
final class AriaKokoroVoiceEngine: ForgeCore.AriaVoiceEngine {
    static let shared = AriaKokoroVoiceEngine()
    let id = AriaVoiceEngineID.kokoro

    private init() {}

    func speak(_ text: String, voiceID: String, speed: Double) async -> Bool {
        if AriaKokoroRuntimeSynthesizer.shared.hasTestBackend {
            return await AriaKokoroRuntimeSynthesizer.shared.speak(
                text,
                voiceID: voiceID,
                speed: speed
            )
        }
        guard let runtime = AriaKokoroRuntimeLoader.engine() else {
            AriaKokoroRuntimeSynthesizer.logLoadFailure()
            return false
        }
        return await runtime.speak(text, voiceID: voiceID, speed: speed)
    }

    func stop() {
        AriaKokoroRuntimeSynthesizer.shared.stop()
        AriaKokoroRuntimeLoader.stopIfLoaded()
    }
}

/// Drops playback levels that were already queued when speech stops.
/// The runtime publishes from a background queue; a level captured before
/// the bump is ignored once it reaches the main actor.
enum AriaOutputLevelGate {
    private static let epoch = OSAllocatedUnfairLock(initialState: 0)

    static func bump() {
        epoch.withLock { $0 += 1 }
    }

    static func current() -> Int {
        epoch.withLock { $0 }
    }
}

/// Injected only by tests. Production speaks through the loaded runtime image.
struct AriaKokoroEngineTestBackend {
    var modelPresent: Bool
    var load: () async -> Bool
    var render: (String, String, Double) async -> [Float]
    var play: ([Float]) async -> Bool
}

@MainActor
final class AriaKokoroRuntimeSynthesizer {
    static let shared = AriaKokoroRuntimeSynthesizer()
    static let logger = Logger(subsystem: "com.forge.aria", category: "kokoro")

    private var path = AriaKokoroEnginePath()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var playGeneration = 0
    private var speakGeneration = 0
    private var levelTask: Task<Void, Never>?
    private var testBackend: AriaKokoroEngineTestBackend?

    private init() {}

    var loadState: AriaKokoroLoadState { path.loadState }
    var hasTestBackend: Bool { testBackend != nil }

    func resetForTests() {
        path = AriaKokoroEnginePath()
        testBackend = nil
        stop()
    }

    func installTestBackend(_ backend: AriaKokoroEngineTestBackend) {
        testBackend = backend
        path = AriaKokoroEnginePath()
    }

    func allowRetryAfterLoad() {
        path.allowRetryAfterLoad()
    }

    func prepare() async -> Bool {
        var enginePath = path
        let ready = await enginePath.prepare(modelPresent: modelIsPresent, load: { [self] in
            await self.loadRuntime()
        })
        path = enginePath
        return ready
    }

    func speak(_ text: String, voiceID: String, speed: Double) async -> Bool {
        speakGeneration += 1
        let generation = speakGeneration
        var enginePath = path
        let spoken = await enginePath.speak(
            text,
            voiceID: voiceID,
            speed: speed,
            modelPresent: modelIsPresent,
            load: { [self] in
                await self.loadRuntime()
            },
            render: { [self] segment, voice, rate in
                await self.renderPCM(segment, voiceID: voice, speed: rate)
            },
            play: { [self] samples in
                guard generation == self.speakGeneration else { return false }
                return await self.play(samples: samples, sampleRate: 24_000, generation: generation)
            }
        )
        path = enginePath
        if !spoken, !path.loadState.isReady {
            Self.logLoadFailure()
            AriaKokoroVoiceGate.shared.noteFirstSpeakWithoutRuntime()
        }
        return spoken
    }

    func renderPCM(_ text: String, voiceID: String, speed: Double) async -> [Float] {
        if let testBackend {
            return AriaKokoroAudioPolicy.playableSamples(
                from: await testBackend.render(text, voiceID, speed)
            )
        }
        _ = text
        _ = voiceID
        _ = speed
        return []
    }

    func stop() {
        speakGeneration += 1
        playGeneration += 1
        levelTask?.cancel()
        levelTask = nil
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        AriaPresence.shared.setOutputLevel(nil)
    }

    static func logLoadFailure() {
        logger.error("Kokoro-82M failed to load. Text stays on screen. No fallback voice.")
    }

    private var modelIsPresent: Bool {
        testBackend?.modelPresent ?? AriaKokoroModelStore.shared.hasVerifiedRuntime
    }

    private func loadRuntime() async -> Bool {
        if let testBackend {
            return await testBackend.load()
        }
        return false
    }

    private func play(samples: [Float], sampleRate: Double, generation: Int) async -> Bool {
        guard generation == speakGeneration else { return false }
        guard AriaKokoroAudioPolicy.shouldPlay(samples) else {
            AriaPresence.shared.setOutputLevel(nil)
            return false
        }
        if let testBackend {
            return await testBackend.play(samples)
        }
        let windows = AriaSpeechLevelEnvelope.floatWindows(samples: samples, sampleRate: sampleRate)
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ), let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(samples.count)
        ) else {
            AriaPresence.shared.setOutputLevel(nil)
            return false
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            if let dst = buffer.floatChannelData?[0], let base = src.baseAddress {
                dst.update(from: base, count: src.count)
            }
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        do {
            try engine.forgeConnect(player, to: engine.mainMixerNode, format: format)
        } catch {
            AriaPresence.shared.setOutputLevel(nil)
            return false
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            AriaPresence.shared.setOutputLevel(nil)
            return false
        }
        self.engine = engine
        self.player = player
        playGeneration += 1
        let playID = playGeneration
        beginOutputLevelTicks(windows: windows, player: player, playID: playID)

        let resumeGate = OSAllocatedUnfairLock(initialState: false)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeOnce: @Sendable () -> Void = {
                let first = resumeGate.withLock { flag -> Bool in
                    if flag { return false }
                    flag = true
                    return true
                }
                if first { continuation.resume() }
            }
            player.scheduleBuffer(buffer) {
                resumeOnce()
            }
            do {
                try player.forgePlay()
            } catch {
                resumeOnce()
            }
        }
        levelTask?.cancel()
        levelTask = nil
        if playID == playGeneration {
            player.stop()
            engine.stop()
            if self.player === player {
                self.player = nil
                self.engine = nil
            }
            AriaPresence.shared.setOutputLevel(nil)
        }
        return generation == speakGeneration && playID == playGeneration
    }

    private func beginOutputLevelTicks(windows: [Double], player: AVAudioPlayerNode, playID: Int) {
        levelTask?.cancel()
        let probe = AriaPlaybackLevelProbe(player: player)
        levelTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.playGeneration == playID else { return }
                let level = AriaSpeechLevelEnvelope.level(atElapsed: probe.elapsed(), windows: windows)
                guard self.playGeneration == playID else { return }
                AriaPresence.shared.setOutputLevel(level)
                try? await Task.sleep(nanoseconds: AriaSpeechLevelEnvelope.publishIntervalNanoseconds)
            }
        }
    }
}

/// Embeds `AriaKokoroRuntime.framework` without linking it. First speak
/// `Bundle.load`s the image and takes its `AriaVoiceEngine` principal class.
enum AriaKokoroRuntimeLoader {
    /// Tests point this at a missing or garbage framework URL.
    static var testingBundleURL: URL?
    private static var cached: (any ForgeCore.AriaVoiceEngine)?

    static func engine() -> (any ForgeCore.AriaVoiceEngine)? {
        if let cached { return cached }
        let url = testingBundleURL ?? Bundle.main.bundleURL
            .appendingPathComponent("Frameworks/AriaKokoroRuntime.framework")
        guard let bundle = Bundle(url: url) else { return nil }
        do {
            try bundle.loadAndReturnError()
        } catch {
            let dylib = url.appendingPathComponent("AriaKokoroRuntime").path
            guard dlopen(dylib, RTLD_NOW) != nil else { return nil }
        }
        guard let principal = bundle.principalClass as? NSObject.Type else { return nil }
        let object = principal.init()
        guard let engine = object as? any ForgeCore.AriaVoiceEngine else { return nil }
        installOutputLevelHandler(on: engine)
        cached = engine
        return engine
    }

    /// Stops a runtime that is already loaded. Does not `Bundle.load` just to stop.
    static func stopIfLoaded() {
        cached?.stop()
    }

    static func resetForTests() {
        cached = nil
        testingBundleURL = nil
    }

    private static func installOutputLevelHandler(on engine: any ForgeCore.AriaVoiceEngine) {
        guard let provider = engine as? any ForgeCore.AriaVoiceOutputLevelProviding else { return }
        provider.setOutputLevelHandler { level in
            let token = AriaOutputLevelGate.current()
            Task { @MainActor in
                guard token == AriaOutputLevelGate.current() else { return }
                AriaPresence.shared.setOutputLevel(level)
            }
        }
    }
}

/// Reads `AVAudioPlayerNode` time off the render clock, or wall time when
/// the node has not rendered yet. `playerTime(forNodeTime:)` is thread-safe.
private final class AriaPlaybackLevelProbe: @unchecked Sendable {
    private let player: AVAudioPlayerNode
    private let started = Date()

    init(player: AVAudioPlayerNode) {
        self.player = player
    }

    func elapsed() -> Double {
        let playerTime = player.lastRenderTime.flatMap { player.playerTime(forNodeTime: $0) }
        return AriaSpeechLevelEnvelope.playbackElapsed(
            playerSampleTime: playerTime.map(\.sampleTime),
            playerSampleRate: playerTime?.sampleRate ?? 0,
            wallElapsed: Date().timeIntervalSince(started)
        )
    }
}
