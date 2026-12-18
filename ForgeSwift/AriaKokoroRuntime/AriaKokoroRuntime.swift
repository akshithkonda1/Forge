import AVFoundation
import Foundation
import ForgeCore
import KokoroTTS
import os

/// Dynamic framework mouth. The app embeds this image and does not link it.
/// `AriaVoiceEngineRegistry` loads it on first speak via `Bundle.load`.
@objc(AriaKokoroRuntimePrincipal)
public final class AriaKokoroRuntimePrincipal: NSObject, AriaVoiceEngine, AriaKokoroHydrating, AriaVoiceOutputLevelProviding {
    public let id = AriaVoiceEngineID.kokoro
    private static let logger = Logger(subsystem: "com.forge.aria", category: "kokoro.runtime")

    private var tts: KokoroTTS?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var playGeneration = 0
    private let playbackLock = NSLock()
    private let outputLevels = AriaKokoroOutputLevelTap()
    private let interruptionStop = AriaKokoroStopHook()
    private var interruptionObserver: Any?

    public override init() {
        super.init()
    }

    public func speak(_ text: String, voiceID: String, speed: Double) async -> Bool {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else {
            outputLevels.end()
            return false
        }
        guard await loadEngine() else {
            outputLevels.end()
            return false
        }
        let samples = await renderPCM(line, voiceID: voiceID, speed: speed)
        guard AriaKokoroAudioPolicy.shouldPlay(samples) else {
            outputLevels.end()
            return false
        }
        return await play(samples: samples, sampleRate: 24_000)
    }

    public func setOutputLevelHandler(_ handler: (@Sendable (Double?) -> Void)?) {
        outputLevels.setHandler(handler)
    }

    public func stop() {
        playbackLock.lock()
        playGeneration += 1
        let player = self.player
        let engine = self.engine
        self.player = nil
        self.engine = nil
        playbackLock.unlock()
        outputLevels.end()
        player?.stop()
        engine?.stop()
    }

    public func hydrateHuggingFace(cacheDirectory: URL) async -> Bool {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            _ = try await KokoroResourceProvider.huggingFace(cacheDirectory: cacheDirectory)
            return true
        } catch {
            Self.logger.error("Kokoro download failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func loadEngine() async -> Bool {
        if tts != nil { return true }
        guard let root = runtimeRoot() else { return false }
        let compiled = applicationSupportRoot().appendingPathComponent("compiled", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
            let resources = KokoroResourceProvider.directory(
                root,
                compiledModelsDirectory: compiled
            )
            tts = try await KokoroTTS.load(resources: resources)
            return tts != nil
        } catch {
            Self.logger.error("Kokoro load failed: \(error.localizedDescription, privacy: .public)")
            tts = nil
            return false
        }
    }

    private func renderPCM(_ text: String, voiceID: String, speed: Double) async -> [Float] {
        guard let tts else { return [] }
        let voice = KokoroVoiceID(AriaKokoroVoice.sanitizePreset(voiceID))
        let options = KokoroSynthesisOptions(
            speed: Float(speed),
            maxChunkSeconds: AriaKokoroDelivery.maxChunkSeconds
        )
        do {
            let audio = try await synthesizeWithFallback(
                tts: tts,
                text: text,
                voice: voice,
                options: options
            )
            return AriaKokoroAudioPolicy.playableSamples(from: audio.samples)
        } catch {
            Self.logger.error("Kokoro synthesize failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func synthesizeWithFallback(
        tts: KokoroTTS,
        text: String,
        voice: KokoroVoiceID,
        options: KokoroSynthesisOptions
    ) async throws -> KokoroAudio {
        do {
            return try await tts.synthesize(text, voice: voice, options: options)
        } catch {
            let fallback = KokoroVoiceID.afHeart
            guard voice != fallback else { throw error }
            return try await tts.synthesize(text, voice: fallback, options: options)
        }
    }

    private func play(samples: [Float], sampleRate: Double) async -> Bool {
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
            outputLevels.end()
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
        // iOS 27 adds throwing connect/play and deprecates the old pair.
        // The install floor is iOS 26, so fall back below 27.
        if #available(iOS 27, *) {
            do {
                try engine.connectNode(player, to: engine.mainMixerNode, format: format)
            } catch {
                outputLevels.end()
                return false
            }
        } else {
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            outputLevels.end()
            return false
        }
        ensureInterruptionObserver()
        playbackLock.lock()
        playGeneration += 1
        let playID = playGeneration
        self.engine = engine
        self.player = player
        playbackLock.unlock()
        let probe = AriaKokoroPlaybackProbe(player: player)
        let levelID = outputLevels.begin(windows: windows, probe: probe)
        let resumeGate = OSAllocatedUnfairLock(initialState: false)
        let played = OSAllocatedUnfairLock(initialState: true)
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
            if #available(iOS 27, *) {
                do {
                    try player.playAudio()
                } catch {
                    played.withLock { $0 = false }
                    resumeOnce()
                }
            } else {
                player.play()
            }
        }
        playbackLock.lock()
        let stillCurrent = playID == playGeneration
        playbackLock.unlock()
        let didPlay = played.withLock { $0 }
        if stillCurrent {
            outputLevels.finish(levelID)
            player.stop()
            engine.stop()
            playbackLock.lock()
            if self.player === player {
                self.player = nil
                self.engine = nil
            }
            playbackLock.unlock()
        }
        return stillCurrent && didPlay
    }

    private func ensureInterruptionObserver() {
        interruptionStop.set { [weak self] in
            self?.stop()
        }
        if interruptionObserver != nil { return }
        interruptionObserver = Self.makeInterruptionObserver(interruptionStop)
    }

    private static func makeInterruptionObserver(_ hook: AriaKokoroStopHook) -> Any {
        let session = AVAudioSession.sharedInstance()
        if #available(iOS 27, *) {
            return NotificationCenter.default.addObserver(
                of: session,
                for: AVAudioSession.DidBecomeInactiveMessage.self
            ) { @MainActor _ in
                hook.fire()
            }
        }
        return NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: nil
        ) { note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
            hook.fire()
        }
    }

    private func runtimeRoot() -> URL? {
        var roots: [URL] = []
        if let bundled = bundledRuntimeURL() { roots.append(bundled) }
        roots.append(applicationSupportRoot())
        return AriaKokoroRuntimeLocator(roots: roots).resolvedRoot { url in
            FileManager.default.fileExists(atPath: url.path)
        }
    }

    private func bundledRuntimeURL() -> URL? {
        if let url = Bundle.main.url(
            forResource: AriaKokoroDelivery.bundleResourceName,
            withExtension: AriaKokoroDelivery.bundleResourceExtension
        ) {
            return url
        }
        if let manifest = Bundle.main.url(
            forResource: "KokoroRuntimeManifest",
            withExtension: "json"
        ) {
            return manifest.deletingLastPathComponent()
        }
        return nil
    }

    private func applicationSupportRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return AriaKokoroDelivery.applicationSupportRoot(base: base)
    }
}

/// Holds the interruption callback without making the principal `Sendable`.
private final class AriaKokoroStopHook: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (() -> Void)?

    func set(_ handler: @escaping () -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    func fire() {
        lock.lock()
        let handler = self.handler
        lock.unlock()
        handler?()
    }
}

/// Thread-safe read of the player timeline. `playerTime(forNodeTime:)` is
/// documented as safe to call from any thread.
private final class AriaKokoroPlaybackProbe: @unchecked Sendable {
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

/// Precomputed 12 Hz windows, polled while the player is running.
/// Publishes through the installed handler and sends `nil` when playback ends.
private final class AriaKokoroOutputLevelTap: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.forge.aria.kokoro.outputLevel")
    private var handler: (@Sendable (Double?) -> Void)?
    private var generation = 0
    private var task: Task<Void, Never>?

    func setHandler(_ handler: (@Sendable (Double?) -> Void)?) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    func begin(windows: [Double], probe: AriaKokoroPlaybackProbe) -> Int {
        lock.lock()
        generation += 1
        let playID = generation
        let previous = task
        task = nil
        lock.unlock()
        previous?.cancel()

        let task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let level = AriaSpeechLevelEnvelope.level(atElapsed: probe.elapsed(), windows: windows)
                self.publish(level, playID: playID)
                try? await Task.sleep(nanoseconds: AriaSpeechLevelEnvelope.publishIntervalNanoseconds)
            }
        }
        lock.lock()
        if generation == playID {
            self.task = task
        } else {
            task.cancel()
        }
        lock.unlock()
        return playID
    }

    func finish(_ playID: Int) {
        lock.lock()
        guard generation == playID else {
            lock.unlock()
            return
        }
        generation += 1
        let silenceID = generation
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
        publishSilence(silenceID)
    }

    func end() {
        lock.lock()
        generation += 1
        let silenceID = generation
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
        publishSilence(silenceID)
    }

    private func publish(_ level: Double, playID: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.generation == playID
            let handler = self.handler
            self.lock.unlock()
            if current { handler?(level) }
        }
    }

    private func publishSilence(_ playID: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let still = self.generation == playID
            let handler = self.handler
            self.lock.unlock()
            if still { handler?(nil) }
        }
    }
}
