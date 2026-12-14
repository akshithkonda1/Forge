import AVFoundation
import MediaPlayer
import Observation
import os
import UIKit
import ForgeCore

/// Generated café / noise / lo-fi / nature beds. Observation (not Combine) so
/// Tonight and the library both redraw from the same singleton without
/// `@StateObject` on a shared instance.
@MainActor
@Observable
final class SleepWindDownPlayer {
    static let shared = SleepWindDownPlayer()

    private(set) var isPlaying = false
    private(set) var endsAt: Date?
    private(set) var openEnded = false
    private(set) var kind: SleepSoundKind = SleepSoundKind.stored ?? .brown
    private(set) var mix: [SleepSoundKind] = SleepSoundKind.stored.map { [$0] } ?? [.brown]
    var linksAppleMusic = false
    var volume: Double = 0.75 {
        didSet { applyOutputVolume() }
    }

    var remainingSeconds: Int {
        if openEnded { return -1 }
        if let pausedRemaining { return max(0, Int(pausedRemaining.rounded())) }
        guard let endsAt else { return 0 }
        return max(0, Int(endsAt.timeIntervalSinceNow.rounded()))
    }

    var remainingLabel: String {
        if openEnded { return "Until stop" }
        let s = remainingSeconds
        return String(format: "%d:%02d left", s / 60, s % 60)
    }

    /// Wall-clock range for `Text(timerInterval:)`. Nil while paused or open-ended
    /// so the UI does not tick every second through Observation.
    var countdownRange: ClosedRange<Date>? {
        guard isPlaying, !openEnded, pausedRemaining == nil, let endsAt, endsAt > Date() else {
            return nil
        }
        return Date()...endsAt
    }

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var countdown: Task<Void, Never>?
    @ObservationIgnored private var pausedRemaining: TimeInterval?
    /// iOS 27 `ObservationToken`s or iOS 26 `NSObjectProtocol` observers.
    @ObservationIgnored private var sessionObservers: [Any] = []
    @ObservationIgnored private var wasInterrupted = false
    @ObservationIgnored private let renderer = SoundscapeRenderer()

    private init() {}

    private func ensureSessionObservers() {
        guard sessionObservers.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        guard #available(iOS 27, *) else {
            // iOS 26: classic interruption notification.
            sessionObservers.append(
                NotificationCenter.default.addObserver(
                    forName: AVAudioSession.interruptionNotification,
                    object: session,
                    queue: .main
                ) { [weak self] note in
                    let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                    let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if type == AVAudioSession.InterruptionType.began.rawValue {
                            self.pauseForInterruption()
                            return
                        }
                        self.resumeIfRecommended(
                            shouldResume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                        )
                    }
                }
            )
            return
        }
        sessionObservers.append(
            NotificationCenter.default.addObserver(
                of: session,
                for: AVAudioSession.DidBecomeInactiveMessage.self
            ) { [weak self] _ in
                self?.pauseForInterruption()
            }
        )
        sessionObservers.append(
            NotificationCenter.default.addObserver(
                of: session,
                for: AVAudioSession.ResumptionRecommendationMessage.self
            ) { [weak self] message in
                self?.resumeIfRecommended(shouldResume: message.recommendation == .shouldResume)
            }
        )
    }

    func start(kind: SleepSoundKind? = nil, minutes: Int = 30) {
        ensureSessionObservers()
        if let kind {
            if isPlaying {
                if mix.contains(kind) {
                    mix.removeAll { $0 == kind }
                    if mix.isEmpty {
                        stop()
                        return
                    }
                } else if mix.count < 3 {
                    mix.append(kind)
                } else {
                    mix[mix.count - 1] = kind
                }
            } else {
                mix = [kind]
            }
        }
        startMix(kinds: mix, minutes: minutes)
    }

    func startMix(kinds: [SleepSoundKind], minutes: Int) {
        ensureSessionObservers()
        let layers = Array(kinds.prefix(3))
        mix = layers.isEmpty ? [.brown] : layers
        kind = mix[0]
        mix[0].persist()
        stop(deactivateSession: false)
        renderer.reset(kinds: mix)
        #if targetEnvironment(simulator)
        // Same RemoteIO 0 Hz abort as the welcome chime. Device still plays.
        return
        #else
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1) else { return }
        let engine = AVAudioEngine()
        let renderer = self.renderer
        let source = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                renderer.render(into: data, frames: Int(frameCount))
            }
            return noErr
        }
        engine.attach(source)
        applyOutputVolume(on: engine)
        do {
            try engine.forgeConnect(source, to: engine.mainMixerNode, format: format)
        } catch {
            return
        }
        let holdMinutes = minutes
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await ForgePlaybackSession.sleepMix.activate()
                try engine.start()
            } catch {
                return
            }
            self.engine = engine
            self.openEnded = holdMinutes <= 0
            self.pausedRemaining = nil
            if self.openEnded {
                self.endsAt = nil
            } else {
                self.endsAt = Date().addingTimeInterval(TimeInterval(max(1, holdMinutes) * 60))
            }
            self.isPlaying = true
            self.wasInterrupted = false
            self.startCountdown()
        }
        #endif
    }

    func stop(deactivateSession: Bool = true) {
        countdown?.cancel()
        countdown = nil
        wasInterrupted = false
        pausedRemaining = nil
        engine?.stop()
        engine = nil
        isPlaying = false
        openEnded = false
        endsAt = nil
        renderer.reset(kinds: mix)
        if linksAppleMusic {
            MPMusicPlayerController.systemMusicPlayer.pause()
        }
        if deactivateSession {
            ForgePlaybackSession.deactivate()
        }
    }

    private func applyOutputVolume(on engine: AVAudioEngine? = nil) {
        (engine ?? self.engine)?.mainMixerNode.outputVolume = Float(volume)
    }

    private func startCountdown() {
        countdown?.cancel()
        countdown = nil
        guard isPlaying, !openEnded, let endsAt else { return }
        let remaining = endsAt.timeIntervalSinceNow
        guard remaining > 0 else {
            stop()
            return
        }
        countdown = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(remaining))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.isPlaying else { return }
            self.stop()
        }
    }

    private func pauseForInterruption() {
        guard isPlaying else { return }
        wasInterrupted = true
        if let endsAt {
            pausedRemaining = max(0, endsAt.timeIntervalSinceNow)
        }
        self.endsAt = nil
        countdown?.cancel()
        countdown = nil
        engine?.pause()
    }

    private func resumeIfRecommended(shouldResume: Bool) {
        guard wasInterrupted, isPlaying else { return }
        wasInterrupted = false
        guard shouldResume else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await ForgePlaybackSession.sleepMix.activate()
                try self.engine?.start()
                if let leftover = self.pausedRemaining, leftover > 0 {
                    self.endsAt = Date().addingTimeInterval(leftover)
                }
                self.pausedRemaining = nil
                self.startCountdown()
            } catch {
                self.stop()
            }
        }
    }
}

/// Rising two-tone that escalates for heavy sleepers. Stops wind-down first
/// so the alarm is the only thing in the room. Session drops fail closed —
/// haptic keeps going, never a quiet `return`.
@MainActor
@Observable
final class SleepWakePlayer {
    static let shared = SleepWakePlayer()

    private(set) var isPlaying = false
    private(set) var fault: SleepWakeAudioFault = .none
    private(set) var stage: SleepWakeEscalation.Stage = .primary

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private let renderer = WakeToneRenderer()
    @ObservationIgnored private var currentAlarm: ForgeAlarm?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var escalateTask: Task<Void, Never>?
    @ObservationIgnored private var mixerRampTask: Task<Void, Never>?
    @ObservationIgnored private var hapticTask: Task<Void, Never>?
    @ObservationIgnored private var wasInterrupted = false
    /// Plays a converted song or file over the (silent) synth until escalation.
    @ObservationIgnored private var tonePlayer: AVAudioPlayerNode?
    /// Apple Music owns the speaker. The engine starts only on escalation.
    @ObservationIgnored private var musicActive = false
    @ObservationIgnored private var musicPending = false
    /// Changes on every start and stop, so a late Apple Music answer is dropped.
    @ObservationIgnored private var startToken = UUID()
    @ObservationIgnored private var currentRamp: VolumeRampCurve = .instant
    /// Peak mixer gain for the primary sound. The backup is always 1.
    @ObservationIgnored private var peakVolume: Float = 1
    /// iOS 27 `ObservationToken`s or iOS 26 `NSObjectProtocol` observers.
    @ObservationIgnored private var sessionObservers: [Any] = []

    private init() {
        let session = AVAudioSession.sharedInstance()
        guard #available(iOS 27, *) else {
            // iOS 26: classic interruption + route-change notifications.
            sessionObservers.append(
                NotificationCenter.default.addObserver(
                    forName: AVAudioSession.interruptionNotification,
                    object: session,
                    queue: .main
                ) { [weak self] note in
                    let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if type == AVAudioSession.InterruptionType.began.rawValue {
                            self.handleSessionDrop()
                            return
                        }
                        self.resumeAfterDrop()
                    }
                }
            )
            sessionObservers.append(
                NotificationCenter.default.addObserver(
                    forName: AVAudioSession.routeChangeNotification,
                    object: session,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.resumeAfterDrop() }
                }
            )
            return
        }
        sessionObservers.append(
            NotificationCenter.default.addObserver(
                of: session,
                for: AVAudioSession.DidBecomeInactiveMessage.self
            ) { [weak self] _ in
                self?.handleSessionDrop()
            }
        )
        sessionObservers.append(
            NotificationCenter.default.addObserver(
                of: session,
                for: AVAudioSession.ResumptionRecommendationMessage.self
            ) { [weak self] _ in
                self?.resumeAfterDrop()
            }
        )
    }

    func start(for alarm: ForgeAlarm) {
        stop(deactivateSession: false, clearFailsafe: false)
        SleepWindDownPlayer.shared.stop(deactivateSession: false)
        currentAlarm = alarm
        startedAt = Date()
        fault = .none
        stage = .primary
        let struggling = WakeStruggleStore.isRepeatStruggler()
        let ramp = SleepWakeEscalation.ramp(
            gradualVolume: alarm.gradualVolume,
            struggling: struggling,
            selected: alarm.rampCurve ?? ForgeAlarmStore.shared.volumeRamp
        )
        currentRamp = ramp
        // A struggling sleeper always gets full volume.
        peakVolume = struggling ? 1 : Float(alarm.effectiveMaxVolume)
        switch SleepWakeToneLibrary.inAppPlan(for: alarm) {
        case .appleMusic(let storeID):
            startWithMusic(alarm: alarm, ramp: ramp, struggling: struggling) {
                await SleepWakeMusicPlayer.shared.play(storeID: storeID)
            }
        case .musicPick(let pick):
            startWithMusic(alarm: alarm, ramp: ramp, struggling: struggling) {
                await SleepWakeMusicPlayer.shared.play(pick: pick)
            }
        case .file(let name):
            startEngine(alarm: alarm, ramp: ramp, struggling: struggling, toneFile: SleepWakeToneLibrary.url(for: name))
        case .synth:
            startEngine(alarm: alarm, ramp: ramp, struggling: struggling, toneFile: nil)
        }
    }

    /// Apple Music first. If it will not play (no access, no subscription,
    /// offline), the built-in tone rings at once instead.
    private func startWithMusic(
        alarm: ForgeAlarm,
        ramp: VolumeRampCurve,
        struggling: Bool,
        play: @escaping @MainActor () async -> Bool
    ) {
        let token = startToken
        musicPending = true
        Task { @MainActor [weak self] in
            let playing = await play()
            guard let self else { return }
            guard self.startToken == token else {
                if playing { SleepWakeMusicPlayer.shared.stop() }
                return
            }
            self.musicPending = false
            guard playing else {
                self.startEngine(alarm: alarm, ramp: ramp, struggling: struggling, toneFile: nil)
                return
            }
            self.musicActive = true
            self.isPlaying = true
            self.wasInterrupted = false
            self.startEscalation(rampSeconds: ramp.rampSeconds, struggling: struggling)
            self.syncHapticCadence()
        }
    }

    /// Escalation from a song: stop Apple Music and let the backup tone take the room.
    private func handOffFromMusic() {
        guard musicActive, let alarm = currentAlarm else { return }
        musicActive = false
        SleepWakeMusicPlayer.shared.stop()
        let struggling = WakeStruggleStore.isRepeatStruggler()
        startEngine(alarm: alarm, ramp: currentRamp, struggling: struggling, toneFile: nil)
    }

    private func startEngine(alarm: ForgeAlarm, ramp: VolumeRampCurve, struggling: Bool, toneFile: URL?) {
        var toneBuffer: AVAudioPCMBuffer?
        if let toneFile,
           let file = try? AVAudioFile(forReading: toneFile),
           let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
           (try? file.read(into: buffer)) != nil,
           buffer.frameLength > 0 {
            toneBuffer = buffer
        }
        renderer.reset(rampSeconds: ramp.rampSeconds, sound: alarm.sound, silentPrimary: toneBuffer != nil)
        if stage != .primary {
            renderer.escalateToBackup()
            toneBuffer = nil
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1) else {
            failClosed(.formatUnavailable)
            return
        }
        let engine = AVAudioEngine()
        let renderer = self.renderer
        let source = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                renderer.render(into: data, frames: Int(frameCount))
            }
            return noErr
        }
        engine.attach(source)
        do {
            try engine.forgeConnect(source, to: engine.mainMixerNode, format: format)
        } catch {
            failClosed(.engineStartFailed)
            return
        }
        var player: AVAudioPlayerNode?
        if let toneBuffer {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            do {
                try engine.forgeConnect(node, to: engine.mainMixerNode, format: toneBuffer.format)
                node.scheduleBuffer(toneBuffer, at: nil, options: .loops)
                player = node
            } catch {
                // The song would not connect. Ring the built-in tone instead.
                engine.detach(node)
                renderer.reset(rampSeconds: ramp.rampSeconds, sound: alarm.sound)
            }
        }
        let token = startToken
        let songNode = player
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.startToken == token else {
                engine.stop()
                return
            }
            do {
                try await SleepAlarmAppleAPI.playbackSession.activate()
                try engine.start()
            } catch {
                self.failClosed(.sessionActivateFailed)
                return
            }
            songNode?.play()
            self.tonePlayer = songNode
            self.engine = engine
            self.isPlaying = true
            self.wasInterrupted = false
            self.startMixerRamp(seconds: ramp.rampSeconds)
            self.startEscalation(rampSeconds: ramp.rampSeconds, struggling: struggling)
            self.syncHapticCadence()
        }
    }

    func ensurePlaying(for alarm: ForgeAlarm) {
        if musicPending { return }
        if isPlaying, !fault.isFailClosed { return }
        start(for: alarm)
    }

    func stop(deactivateSession: Bool = true, clearFailsafe: Bool = true) {
        escalateTask?.cancel()
        escalateTask = nil
        mixerRampTask?.cancel()
        mixerRampTask = nil
        hapticTask?.cancel()
        hapticTask = nil
        wasInterrupted = false
        if clearFailsafe, let id = currentAlarm?.id {
            SleepAlarmScheduler.cancelFailsafe(alarmID: id)
        }
        startToken = UUID()
        musicPending = false
        musicActive = false
        SleepWakeMusicPlayer.shared.stop()
        tonePlayer?.stop()
        tonePlayer = nil
        engine?.stop()
        engine = nil
        isPlaying = false
        stage = .primary
        fault = .none
        currentAlarm = nil
        renderer.reset(rampSeconds: 0.4)
        if deactivateSession {
            ForgePlaybackSession.deactivate()
        }
    }

    private func startMixerRamp(seconds: Double) {
        mixerRampTask?.cancel()
        // Once escalated, the backup plays at full volume with no ramp.
        guard stage == .primary else {
            engine?.mainMixerNode.outputVolume = 1
            return
        }
        let peak = peakVolume
        engine?.mainMixerNode.outputVolume = SleepVolumeRamp.gain(elapsed: 0, seconds: seconds) * peak
        guard seconds > 0.5 else { return }
        mixerRampTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying || self.fault.isFailClosed else { return }
                guard self.stage == .primary else { return }
                let elapsed = Date().timeIntervalSince(self.startedAt)
                self.engine?.mainMixerNode.outputVolume = SleepVolumeRamp.gain(
                    elapsed: elapsed,
                    seconds: seconds
                ) * peak
                if elapsed >= seconds { return }
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return
                }
            }
        }
    }

    private func startEscalation(rampSeconds: Double, struggling: Bool) {
        escalateTask?.cancel()
        escalateTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying || self.fault.isFailClosed else { return }
                let elapsed = Date().timeIntervalSince(self.startedAt)
                let next = SleepWakeEscalation.stage(
                    elapsed: elapsed,
                    rampSeconds: rampSeconds,
                    struggling: struggling
                )
                if next != self.stage {
                    self.stage = next
                    if next != .primary {
                        self.mixerRampTask?.cancel()
                        self.engine?.mainMixerNode.outputVolume = 1
                        self.renderer.escalateToBackup()
                        self.tonePlayer?.stop()
                        self.tonePlayer = nil
                        self.handOffFromMusic()
                    }
                    self.syncHapticCadence()
                }
                do {
                    try await Task.sleep(for: .milliseconds(400))
                } catch {
                    return
                }
            }
        }
    }

    private func syncHapticCadence() {
        hapticTask?.cancel()
        guard let interval = SleepWakeEscalation.hapticCadenceSeconds(
            stage: stage,
            faulted: fault.isFailClosed
        ) else { return }
        hapticTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying || self.fault.isFailClosed else { return }
                let heavy = UIImpactFeedbackGenerator(style: .heavy)
                heavy.prepare()
                heavy.impactOccurred()
                if self.fault.isFailClosed || self.stage == .insistent {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
            }
        }
    }

    private func failClosed(_ reason: SleepWakeAudioFault) {
        fault = reason
        isPlaying = false
        tonePlayer = nil
        engine?.stop()
        engine = nil
        if stage == .primary { stage = .backup }
        renderer.escalateToBackup()
        syncHapticCadence()
    }

    private func handleSessionDrop() {
        // Apple Music owns the speaker; Forge's own session is not active.
        guard !musicActive else { return }
        guard isPlaying || fault.isFailClosed else { return }
        wasInterrupted = true
        engine?.pause()
        failClosed(.sessionDropped)
    }

    private func resumeAfterDrop() {
        guard wasInterrupted || fault == .sessionDropped else { return }
        wasInterrupted = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await SleepAlarmAppleAPI.playbackSession.activate()
                if let engine = self.engine {
                    try engine.start()
                    self.fault = .none
                    self.isPlaying = true
                    self.syncHapticCadence()
                    return
                }
            } catch {
                self.failClosed(.sessionDropped)
                return
            }
            if let alarm = self.currentAlarm {
                self.start(for: alarm)
            } else {
                self.failClosed(.sessionDropped)
            }
        }
    }
}

// MARK: - Realtime DSP

/// One unfair lock per render quantum — not per sample — so the audio thread
/// does not bounce the lock thousands of times a callback.
final class SoundscapeRenderer: @unchecked Sendable {
    private struct State: Sendable {
        var layers: [SoundscapeDSP] = [SoundscapeDSP()]
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func reset(kind: SleepSoundKind) {
        reset(kinds: [kind])
    }

    func reset(kinds: [SleepSoundKind]) {
        let unique = Array(kinds.prefix(3))
        lock.withLock { state in
            let seeds = unique.isEmpty ? [SleepSoundKind.brown] : unique
            state.layers = seeds.map { kind in
                var dsp = SoundscapeDSP()
                dsp.reset(kind: kind)
                return dsp
            }
        }
    }

    func render(into data: UnsafeMutablePointer<Float>, frames: Int) {
        lock.withLockUnchecked { state in
            let n = Float(max(1, state.layers.count))
            for i in 0..<frames {
                var sample: Float = 0
                for index in state.layers.indices {
                    sample += state.layers[index].nextSample()
                }
                data[i] = max(-1, min(1, sample / n))
            }
        }
    }
}

final class WakeToneRenderer: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: WakeToneDSP())

    func reset(rampSeconds: Double, sound: AlarmSoundOption = .gentleRise, silentPrimary: Bool = false) {
        lock.withLock { $0.reset(rampSeconds: rampSeconds, sound: sound, silentPrimary: silentPrimary) }
    }

    func escalateToBackup() {
        lock.withLock { $0.escalateToBackup() }
    }

    func render(into data: UnsafeMutablePointer<Float>, frames: Int) {
        lock.withLockUnchecked { dsp in
            for i in 0..<frames {
                data[i] = dsp.nextSample()
            }
        }
    }
}

/// Deterministic LCG — `Float.random` can allocate and is not realtime-safe.
struct SoundscapeDSP: Sendable {
    var kind: SleepSoundKind = .brown
    var t: Double = 0
    var frames: Int = 0
    var brown: Float = 0
    var pink: [Float] = Array(repeating: 0, count: 7)
    var eventAt: Int = 8_000
    var eventAmp: Float = 0
    var lofiPhase: Int = 0
    var rng: UInt32 = 0xA5A5_1234

    private let sr: Double = 22_050

    mutating func reset(kind: SleepSoundKind) {
        self.kind = kind
        t = 0
        frames = 0
        brown = 0
        pink = Array(repeating: 0, count: 7)
        eventAt = 6_000
        eventAmp = 0
        lofiPhase = 0
        let idx = UInt32(SleepSoundKind.allCases.firstIndex(of: kind) ?? 0)
        rng = 0xA5A5_1234 &+ idx &* 97
    }

    mutating func nextSample() -> Float {
        max(-1, min(1, rawSample()))
    }

    private mutating func rawSample() -> Float {
        frames += 1
        t += 1 / sr
        if t > 64 { t -= 64 }
        let white = nextWhite()
        brown = (brown + (0.02 * white)) * 0.98
        let brownClamped = max(-1, min(1, brown * 0.45))
        let pinkVal = pinkNoise(white)
        switch kind {
        case .white:
            return white * 0.18
        case .brown:
            return brownClamped
        case .pink:
            return pinkVal * 0.28
        case .fan:
            let lfo = Float(0.72 + 0.28 * sin(t * 0.35))
            return brownClamped * lfo * 0.9
        case .rain:
            let drop = white * white > 0.92 ? white * 0.35 : white * 0.08
            return (pinkVal * 0.22) + drop * 0.15
        case .ocean:
            let swell = Float(0.45 + 0.55 * sin(t * 0.22))
            return brownClamped * swell * 0.85 + pinkVal * 0.08 * swell
        case .forest:
            let s = pinkVal * 0.16 + brownClamped * 0.12
            if frames == eventAt {
                eventAmp = 0.18
                eventAt = frames + boundedInt(12_000...40_000)
            }
            eventAmp *= 0.992
            let chirp = Float(sin(2 * Double.pi * 2400 * t)) * eventAmp
            return s + chirp
        case .thunder:
            var s = pinkVal * 0.14 + brownClamped * 0.2
            if frames >= eventAt {
                eventAmp = 0.55
                eventAt = frames + boundedInt(30_000...90_000)
            }
            eventAmp *= 0.9992
            s += brownClamped * eventAmp
            return s
        case .fireplace:
            let crack = white * white > 0.97 ? abs(white) * 0.4 : 0
            return brownClamped * 0.55 + crack
        case .cafe:
            let room = pinkVal * 0.22 + brownClamped * 0.12
            let murmur = Float(sin(2 * Double.pi * 180 * t) * 0.04 + sin(2 * Double.pi * 240 * t) * 0.03)
            if frames >= eventAt {
                eventAmp = boundedFloat(0.12...0.28)
                eventAt = frames + boundedInt(8_000...22_000)
            }
            eventAmp *= 0.96
            let cup = Float(sin(2 * Double.pi * 1800 * t)) * eventAmp
            return room + murmur + cup
        case .tibetan:
            let env = Float(0.5 + 0.5 * sin(t * 0.15))
            return Float(sin(2 * Double.pi * 220 * t) * 0.18 + sin(2 * Double.pi * 330 * t) * 0.08) * env
        case .chimes:
            if frames >= eventAt {
                eventAmp = 0.22
                eventAt = frames + boundedInt(14_000...36_000)
            }
            eventAmp *= 0.9994
            let freqs: [Double] = [523.25, 587.33, 659.25, 783.99]
            let f = freqs[(frames / 18_000) % freqs.count]
            return Float(sin(2 * Double.pi * f * t)) * eventAmp
        case .lofi:
            lofiPhase += 1
            let beat = 18_900
            let pos = lofiPhase % beat
            let kick = pos < 900 ? Float(sin(2 * Double.pi * 55 * t)) * (1 - Float(pos) / 900) * 0.45 : 0
            let snarePos = (lofiPhase + beat / 2) % beat
            let snare = snarePos < 500 ? white * (1 - Float(snarePos) / 500) * 0.18 : 0
            let pad = Float(sin(2 * Double.pi * 196 * t) * 0.07 + sin(2 * Double.pi * 246.94 * t) * 0.05)
            let vinyl = white * white > 0.995 ? white * 0.08 : white * 0.012
            return kick + snare + pad + vinyl
        case .binaural:
            return Float(sin(2 * Double.pi * 200 * t) * 0.14 + sin(2 * Double.pi * 206 * t) * 0.14)
        case .hz432:
            return Float(sin(2 * Double.pi * 432 * t)) * 0.12 + brownClamped * 0.08
        case .deepFocus:
            let pulse = Float(0.55 + 0.45 * sin(t * 0.4))
            return (Float(sin(2 * Double.pi * 110 * t)) * 0.12 + brownClamped * 0.1) * pulse
        case .creek:
            let ripple = Float(0.6 + 0.4 * sin(t * 1.7) * sin(t * 0.43))
            let bubble = white * white > 0.985 ? white * 0.09 : 0
            return pinkVal * 0.24 * ripple + bubble + brownClamped * 0.06
        case .crickets:
            let bed = brownClamped * 0.1 + pinkVal * 0.05
            if frames >= eventAt {
                eventAmp = 0.1
                lofiPhase = 0
                eventAt = frames + boundedInt(9_000...20_000)
            }
            lofiPhase += 1
            // Three short pulses per chirp, then quiet until the next one.
            let gate: Float = lofiPhase < 6_600 && (lofiPhase / 1_100) % 2 == 0 ? 1 : 0
            eventAmp *= 0.99985
            return bed + Float(sin(2 * Double.pi * 4_400 * t)) * eventAmp * gate
        case .wind:
            let slow = 0.5 + 0.5 * sin(t * 0.13)
            let gust = Float(0.35 + 0.65 * slow * (0.6 + 0.4 * sin(t * 0.37)))
            return (brownClamped * 0.7 + pinkVal * 0.12) * gust
        case .heartbeat:
            // 60 bpm: a "lub" on the beat and a softer "dub" 0.3 s later.
            lofiPhase += 1
            let pos = lofiPhase % 22_050
            var beat = brownClamped * 0.05
            if pos < 2_000 {
                beat += Float(sin(2 * Double.pi * 50 * t)) * (1 - Float(pos) / 2_000) * 0.5
            }
            let dub = pos - 6_600
            if dub >= 0, dub < 1_600 {
                beat += Float(sin(2 * Double.pi * 62 * t)) * (1 - Float(dub) / 1_600) * 0.35
            }
            return beat
        case .cabin:
            let hum = Float(sin(2 * Double.pi * 118 * t) * 0.05 + sin(2 * Double.pi * 236 * t) * 0.02)
            return brownClamped * 0.75 + pinkVal * 0.1 + hum
        }
    }

    private mutating func pinkNoise(_ white: Float) -> Float {
        pink[0] = 0.99886 * pink[0] + white * 0.0555179
        pink[1] = 0.99332 * pink[1] + white * 0.0750759
        pink[2] = 0.96900 * pink[2] + white * 0.1538520
        pink[3] = 0.86650 * pink[3] + white * 0.3104856
        pink[4] = 0.55000 * pink[4] + white * 0.5329522
        pink[5] = -0.7616 * pink[5] - white * 0.0168980
        let v = pink[0] + pink[1] + pink[2] + pink[3] + pink[4] + pink[5] + pink[6] + white * 0.5362
        pink[6] = white * 0.115926
        return v * 0.11
    }

    mutating func nextWhite() -> Float {
        rng = rng &* 1_664_525 &+ 1_013_904_223
        let bits = (rng >> 8) & 0x00FF_FFFF
        return Float(bits) / 16_777_216.0 * 2 - 1
    }

    private mutating func nextUnit() -> Float {
        rng = rng &* 1_664_525 &+ 1_013_904_223
        let bits = (rng >> 8) & 0x00FF_FFFF
        return Float(bits) / 16_777_216.0
    }

    private mutating func boundedInt(_ range: ClosedRange<Int>) -> Int {
        let span = range.upperBound - range.lowerBound + 1
        guard span > 0 else { return range.lowerBound }
        let offset = min(span - 1, Int(Double(nextUnit()) * Double(span)))
        return range.lowerBound + offset
    }

    private mutating func boundedFloat(_ range: ClosedRange<Float>) -> Float {
        range.lowerBound + nextUnit() * (range.upperBound - range.lowerBound)
    }
}

struct WakeToneDSP: Sendable {
    var t: Double = 0
    var frames: Int = 0
    var rampFrames: Int = 8_820
    var sound: AlarmSoundOption = .gentleRise
    var eventAt: Int = 6_000
    var eventAmp: Float = 0
    var rng: UInt32 = 0xA5A5_1234
    var escalated: Bool = false
    /// True while a song or file rings on top. The synth stays silent until
    /// escalation, so the backup tone still takes over for heavy sleepers.
    var silentPrimary: Bool = false

    mutating func reset(
        rampSeconds: Double,
        sound: AlarmSoundOption = .gentleRise,
        silentPrimary: Bool = false
    ) {
        self.silentPrimary = silentPrimary
        t = 0
        frames = 0
        rampFrames = max(1, Int(rampSeconds * 22_050))
        self.sound = sound
        eventAt = 4_000
        eventAmp = 0
        // `hashValue` is a full-width Int. A negative hash traps
        // ("Negative value is not representable"); a hash above UInt32.max
        // traps ("Not enough bits"). Truncating wraps both into the seed.
        rng = 0xA5A5_1234 &+ UInt32(truncatingIfNeeded: sound.rawValue.hashValue)
        escalated = false
    }

    mutating func escalateToBackup() {
        escalated = true
        rampFrames = 1
        sound = .gentleRise
    }

    mutating func nextSample() -> Float {
        frames += 1
        let env: Float = escalated ? 1 : min(1, Float(frames) / Float(rampFrames))
        let freqs = escalated ? SleepWakeEscalation.backupFrequencies : sound.wakeFrequencies
        t += 1 / 22_050
        if t > 8 { t -= 8 }
        if silentPrimary, !escalated { return 0 }
        if escalated {
            let cycle = frames % 13_230
            if cycle >= 8_820 { return 0 }
        }
        let s1 = sin(2 * Double.pi * freqs.0 * t)
        let s2 = sin(2 * Double.pi * freqs.1 * t)
        rng = rng &* 1_664_525 &+ 1_013_904_223
        let bits = (rng >> 8) & 0x00FF_FFFF
        let white = Float(bits) / 16_777_216.0 * 2 - 1
        let tone: Float
        switch sound {
        case .gentleRise, .sunriseGlow:
            tone = Float(s1 * 0.34 + s2 * 0.22)
        case .forestBirds:
            if frames >= eventAt {
                eventAmp = 0.22
                eventAt = frames + 8_000 + Int((rng >> 16) % 12_000)
            }
            eventAmp *= 0.995
            tone = Float(s1 * 0.12 + s2 * 0.10) * eventAmp + white * 0.02
        case .oceanWaves:
            let swell = Float(0.45 + 0.55 * sin(t * 0.22))
            tone = Float(s1 * 0.28 + s2 * 0.12) * swell
        case .windChimes, .tibetanBell:
            if frames >= eventAt {
                eventAmp = 0.28
                eventAt = frames + 14_000
            }
            eventAmp *= 0.9992
            tone = Float(s1 * 0.22 + s2 * 0.14) * eventAmp
        case .rainDrop:
            let drop = white * white > 0.92 ? white * 0.35 : white * 0.08
            tone = Float(s1 * 0.10) + drop * 0.18
        case .softPiano:
            tone = Float(s1 * 0.28 + s2 * 0.16) * Float(0.7 + 0.3 * sin(t * 0.5))
        case .radarSweep:
            let sweep = 0.5 + 0.5 * sin(t * 2.2)
            tone = Float(s1 * 0.26 + s2 * 0.18) * Float(sweep)
        case .crystalRise:
            tone = Float(s1 * 0.20 + s2 * 0.24) * Float(0.55 + 0.45 * sin(t * 0.35))
        case .analogPulse:
            let pulse = frames % 6_615 < 2_205 ? Float(1) : Float(0.15)
            tone = Float(s1 * 0.30 + s2 * 0.12) * pulse
        case .morningBells:
            // A bell every half second, alternating two pitches.
            let pos = frames % 11_025
            let decay = Float(max(0, 1 - Double(pos) / 11_025))
            let strike = (frames / 11_025) % 2 == 0 ? s1 : s2
            tone = Float(strike * 0.34) * decay * decay
        case .marimba:
            // Quick wooden notes: up, up, down, rest.
            let pos = frames % 5_512
            let step = (frames / 5_512) % 4
            let decay = Float(max(0, 1 - Double(pos) / 2_600))
            let note: Double = step == 3 ? 0 : (step == 1 ? s2 : s1)
            tone = Float(note * 0.36) * decay
        case .harpRise:
            let notes = [freqs.0, freqs.1, freqs.0 * 2, freqs.1 * 2]
            let pos = frames % 4_410
            let f = notes[(frames / 4_410) % notes.count]
            let decay = Float(max(0, 1 - Double(pos) / 4_410))
            tone = Float(sin(2 * Double.pi * f * t) * 0.3) * decay
        case .songbird:
            if frames >= eventAt {
                eventAmp = 0.26
                eventAt = frames + 6_000 + Int((rng >> 16) % 9_000)
            }
            eventAmp *= 0.9993
            let trill = sin(2 * Double.pi * freqs.0 * t + 3 * sin(2 * Double.pi * 11 * t))
            tone = Float(trill) * eventAmp
        case .creekside:
            let flow = Float(0.6 + 0.4 * sin(t * 0.6))
            let splash = white * white > 0.97 ? white * 0.2 : white * 0.04
            tone = Float(s1 * 0.16 + s2 * 0.09) * flow + splash
        case .classicBuzz:
            // Beep-beep, pause. Square-ish so it cuts through.
            let cycle = frames % 11_025
            let on = cycle < 2_756 || (cycle >= 4_410 && cycle < 7_166)
            let square: Double = s1 >= 0 ? 0.24 : -0.24
            tone = on ? Float(square + s2 * 0.08) : 0
        case .dawnHaze, .morningMist, .softGlow, .auroraDrift,
             .warmHorizon, .cloudFloat, .meadowLark, .gentleBreeze,
             .cricketDawn, .tidePool, .singingBowl, .musicBox,
             .glassBell, .beaconPing, .digitalChirp, .klaxonLite,
             .risingSiren, .morseBeep, .doubleBeep:
            tone = styledTone(sound.wakeStyle ?? .chord, s1: s1, s2: s2, white: white)
        }
        return max(-1, min(1, tone * env))
    }

    /// Renderer for the tones described by `AlarmSoundOption.wakeStyle`.
    private mutating func styledTone(_ style: WakeToneStyle, s1: Double, s2: Double, white: Float) -> Float {
        switch style {
        case .chord:
            return Float(s1 * 0.34 + s2 * 0.22)
        case .chirp:
            if frames >= eventAt {
                eventAmp = 0.22
                eventAt = frames + 8_000 + Int((rng >> 16) % 12_000)
            }
            eventAmp *= 0.995
            return Float(s1 * 0.12 + s2 * 0.10) * eventAmp + white * 0.02
        case .swell(let rate):
            return Float(s1 * 0.28 + s2 * 0.12) * Float(0.45 + 0.55 * sin(t * rate))
        case .strike(let every):
            if frames >= eventAt {
                eventAmp = 0.28
                eventAt = frames + every
            }
            eventAmp *= 0.9992
            return Float(s1 * 0.22 + s2 * 0.14) * eventAmp
        case .tremolo(let rate):
            return Float(s1 * 0.28 + s2 * 0.16) * Float(0.7 + 0.3 * sin(t * rate))
        case .sweep(let rate):
            return Float(s1 * 0.26 + s2 * 0.18) * Float(0.5 + 0.5 * sin(t * rate))
        case .shimmer(let rate):
            return Float(s1 * 0.20 + s2 * 0.24) * Float(0.55 + 0.45 * sin(t * rate))
        case .pulse(let period, let on):
            let gate: Float = frames % max(1, period) < on ? 1 : 0.15
            return Float(s1 * 0.30 + s2 * 0.12) * gate
        }
    }
}

extension SleepSoundKind {
    static var stored: SleepSoundKind? {
        SleepSoundKind(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "")
    }

    func persist() {
        UserDefaults.standard.set(rawValue, forKey: SleepSoundKind.storageKey)
    }
}

// MARK: - Alarm sound preview

/// Plays a few seconds of a wake sound from the alarm editor, at the alarm's
/// peak volume. Never runs while a real wake is ringing.
@MainActor
@Observable
final class SleepAlarmPreviewPlayer {
    static let shared = SleepAlarmPreviewPlayer()
    static let previewSeconds: Double = 5

    /// What is playing: a tone's raw value or a converted file name.
    private(set) var playingID: String?

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private let renderer = WakeToneRenderer()
    @ObservationIgnored private var stopTask: Task<Void, Never>?

    private init() {}

    func toggle(sound: AlarmSoundOption, volume: Double) {
        if playingID == sound.rawValue {
            stop()
            return
        }
        start(id: sound.rawValue, volume: volume, file: nil, sound: sound)
    }

    /// A converted song or file in Library/Sounds.
    func toggle(fileName name: String, volume: Double) {
        if playingID == name {
            stop()
            return
        }
        guard let url = SleepWakeToneLibrary.url(for: name),
              let file = try? AVAudioFile(forReading: url) else { return }
        start(id: name, volume: volume, file: file, sound: .gentleRise)
    }

    private func start(id: String, volume: Double, file: AVAudioFile?, sound: AlarmSoundOption) {
        stop()
        guard !SleepWakePlayer.shared.isPlaying,
              let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1) else { return }
        let engine = AVAudioEngine()
        var node: AVAudioPlayerNode?
        do {
            if let file {
                let seconds = Self.previewSeconds + 1
                let frames = AVAudioFrameCount(min(Double(file.length), seconds * file.processingFormat.sampleRate))
                guard frames > 0,
                      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return }
                try file.read(into: buffer, frameCount: frames)
                let player = AVAudioPlayerNode()
                engine.attach(player)
                try engine.forgeConnect(player, to: engine.mainMixerNode, format: file.processingFormat)
                player.scheduleBuffer(buffer, at: nil, options: [])
                node = player
            } else {
                renderer.reset(rampSeconds: 0.3, sound: sound)
                let renderer = self.renderer
                let source = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
                    let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
                    for buffer in buffers {
                        guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                        renderer.render(into: data, frames: Int(frameCount))
                    }
                    return noErr
                }
                engine.attach(source)
                try engine.forgeConnect(source, to: engine.mainMixerNode, format: format)
            }
        } catch {
            return
        }
        engine.mainMixerNode.outputVolume = Float(volume)
        self.engine = engine
        playingID = id
        let previewNode = node
        stopTask = Task { @MainActor [weak self] in
            do {
                // Playback category so the silent switch doesn't mute it,
                // as with the real wake.
                try await ForgePlaybackSession.chime.activate()
                guard !Task.isCancelled, self?.engine === engine else { return }
                try engine.start()
                previewNode?.play()
                try await Task.sleep(for: .seconds(Self.previewSeconds))
            } catch {
                // Fall through to stop.
            }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        let wasPlaying = engine != nil
        engine?.stop()
        engine = nil
        playingID = nil
        if wasPlaying, !SleepWakePlayer.shared.isPlaying {
            ForgePlaybackSession.deactivate()
        }
    }
}
