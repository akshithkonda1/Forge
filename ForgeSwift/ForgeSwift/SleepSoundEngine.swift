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
    @ObservationIgnored private var filePlayer: AVAudioPlayerNode?
    @ObservationIgnored private var peakVolume: Float = 1
    @ObservationIgnored private let renderer = WakeToneRenderer()
    @ObservationIgnored private var currentAlarm: ForgeAlarm?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var escalateTask: Task<Void, Never>?
    @ObservationIgnored private var mixerRampTask: Task<Void, Never>?
    @ObservationIgnored private var hapticTask: Task<Void, Never>?
    @ObservationIgnored private var wasInterrupted = false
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
        // A struggling sleeper always gets full volume.
        peakVolume = struggling ? 1 : Float(alarm.effectiveMaxVolume)
        // An imported file that will not open falls back to the picked sound.
        let customFile = alarm.customSoundFile.flatMap(AlarmCustomSoundStore.audioFile(named:))
        renderer.reset(
            rampSeconds: ramp.rampSeconds,
            sound: alarm.sound,
            backupOnly: customFile != nil
        )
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
        var player: AVAudioPlayerNode?
        do {
            try engine.forgeConnect(source, to: engine.mainMixerNode, format: format)
            if let customFile {
                let node = AVAudioPlayerNode()
                engine.attach(node)
                try engine.forgeConnect(node, to: engine.mainMixerNode, format: customFile.processingFormat)
                player = node
            }
        } catch {
            failClosed(.engineStartFailed)
            return
        }
        let startedPlayer = player
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await SleepAlarmAppleAPI.playbackSession.activate()
                try engine.start()
            } catch {
                self.failClosed(.sessionActivateFailed)
                return
            }
            if let node = startedPlayer, let customFile {
                AlarmCustomSoundStore.loop(customFile, on: node)
                node.play()
            }
            self.engine = engine
            self.filePlayer = startedPlayer
            self.isPlaying = true
            self.wasInterrupted = false
            self.startMixerRamp(seconds: ramp.rampSeconds)
            self.startEscalation(rampSeconds: ramp.rampSeconds, struggling: struggling)
            self.syncHapticCadence()
        }
    }

    func ensurePlaying(for alarm: ForgeAlarm) {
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
        filePlayer?.stop()
        filePlayer = nil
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
        let peak = peakVolume
        engine?.mainMixerNode.outputVolume = SleepVolumeRamp.gain(elapsed: 0, seconds: seconds) * peak
        guard seconds > 0.5 else { return }
        mixerRampTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying || self.fault.isFailClosed else { return }
                let elapsed = Date().timeIntervalSince(self.startedAt)
                guard self.stage == .primary else { return }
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
                        // Backup ignores the picked volume and the imported
                        // file: it is the part that must wake them.
                        self.mixerRampTask?.cancel()
                        self.filePlayer?.stop()
                        self.engine?.mainMixerNode.outputVolume = 1
                        self.renderer.escalateToBackup()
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
        filePlayer?.stop()
        filePlayer = nil
        engine?.stop()
        engine = nil
        if stage == .primary { stage = .backup }
        renderer.escalateToBackup()
        syncHapticCadence()
    }

    private func handleSessionDrop() {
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

    func reset(rampSeconds: Double, sound: AlarmSoundOption = .gentleRise, backupOnly: Bool = false) {
        lock.withLock { $0.reset(rampSeconds: rampSeconds, sound: sound, backupOnly: backupOnly) }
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
    /// Silent until `escalateToBackup()`. Used when an imported file is the
    /// primary sound, so the synthesized backup still takes over.
    var backupOnly: Bool = false

    mutating func reset(
        rampSeconds: Double,
        sound: AlarmSoundOption = .gentleRise,
        backupOnly: Bool = false
    ) {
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
        self.backupOnly = backupOnly
    }

    mutating func escalateToBackup() {
        escalated = true
        rampFrames = 1
        sound = .gentleRise
    }

    mutating func nextSample() -> Float {
        frames += 1
        if backupOnly && !escalated { return 0 }
        let env: Float = escalated ? 1 : min(1, Float(frames) / Float(rampFrames))
        let freqs = escalated ? SleepWakeEscalation.backupFrequencies : sound.wakeFrequencies
        t += 1 / 22_050
        if t > 8 { t -= 8 }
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
        switch sound.wakeStyle {
        case .chord:
            tone = Float(s1 * 0.34 + s2 * 0.22)
        case .chirp:
            if frames >= eventAt {
                eventAmp = 0.22
                eventAt = frames + 8_000 + Int((rng >> 16) % 12_000)
            }
            eventAmp *= 0.995
            tone = Float(s1 * 0.12 + s2 * 0.10) * eventAmp + white * 0.02
        case .swell(let rate):
            let swell = Float(0.45 + 0.55 * sin(t * rate))
            tone = Float(s1 * 0.28 + s2 * 0.12) * swell
        case .strike(let every):
            if frames >= eventAt {
                eventAmp = 0.28
                eventAt = frames + every
            }
            eventAmp *= 0.9992
            tone = Float(s1 * 0.22 + s2 * 0.14) * eventAmp
        case .drops:
            let drop = white * white > 0.92 ? white * 0.35 : white * 0.08
            tone = Float(s1 * 0.10) + drop * 0.18
        case .tremolo(let rate):
            tone = Float(s1 * 0.28 + s2 * 0.16) * Float(0.7 + 0.3 * sin(t * rate))
        case .sweep(let rate):
            let sweep = 0.5 + 0.5 * sin(t * rate)
            tone = Float(s1 * 0.26 + s2 * 0.18) * Float(sweep)
        case .shimmer(let rate):
            tone = Float(s1 * 0.20 + s2 * 0.24) * Float(0.55 + 0.45 * sin(t * rate))
        case .pulse(let period, let on):
            let gate = frames % max(1, period) < on ? Float(1) : Float(0.15)
            tone = Float(s1 * 0.30 + s2 * 0.12) * gate
        }
        return max(-1, min(1, tone * env))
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

// MARK: - Imported wake sounds

/// Audio files the user imports for an alarm. Copied into Library/Sounds so
/// they survive the picker's temporary URL. Apple Music tracks are DRM
/// protected and can't be read, so only files (Files app, iCloud Drive,
/// AirDrop) are offered.
enum AlarmCustomSoundStore {
    static let filePrefix = "forge-alarm-"
    /// Larger files are refused: the whole loop is held in memory.
    static let maxBytes = 25 * 1_024 * 1_024
    /// Longest stretch looped, in seconds.
    static let maxLoopSeconds: Double = 600

    enum ImportError: Error, Equatable {
        case unreadable
        case tooLarge
        case notAudio
    }

    static var directory: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return library.appendingPathComponent("Sounds", isDirectory: true)
    }

    static func url(named name: String) -> URL? {
        // Only names this store wrote; never a path from elsewhere.
        guard name.hasPrefix(filePrefix), !name.contains("/") else { return nil }
        return directory.appendingPathComponent(name)
    }

    static func audioFile(named name: String) -> AVAudioFile? {
        guard let url = url(named: name) else { return nil }
        return try? AVAudioFile(forReading: url)
    }

    /// Copies a picked file in and checks it decodes. Returns the stored
    /// file name and a title from the original name.
    static func importFile(from source: URL) throws -> (file: String, title: String) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try? source.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > maxBytes { throw ImportError.tooLarge }
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension.lowercased()
        let name = "\(filePrefix)\(UUID().uuidString).\(ext)"
        guard let destination = url(named: name) else { throw ImportError.unreadable }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw ImportError.unreadable
        }
        guard let file = try? AVAudioFile(forReading: destination), file.length > 0 else {
            try? FileManager.default.removeItem(at: destination)
            throw ImportError.notAudio
        }
        let title = source.deletingPathExtension().lastPathComponent
        return (name, title.isEmpty ? "Imported sound" : title)
    }

    static func remove(named name: String) {
        guard let url = url(named: name) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes imported files no alarm points at any more.
    static func pruneUnused(keeping used: Set<String>) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix(filePrefix) && !used.contains(name) {
            remove(named: name)
        }
    }

    /// Schedules the file (up to `maxLoopSeconds`) to repeat until stopped.
    static func loop(_ file: AVAudioFile, on player: AVAudioPlayerNode) {
        let cap = AVAudioFrameCount(min(Double(file.length), maxLoopSeconds * file.processingFormat.sampleRate))
        guard cap > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: cap) else { return }
        file.framePosition = 0
        do {
            try file.read(into: buffer, frameCount: cap)
        } catch {
            return
        }
        player.scheduleBuffer(buffer, at: nil, options: .loops)
    }
}

// MARK: - Alarm sound preview

/// Plays a few seconds of a wake sound from the alarm editor. Never runs
/// while a real wake is ringing.
@MainActor
@Observable
final class SleepAlarmPreviewPlayer {
    static let shared = SleepAlarmPreviewPlayer()
    static let previewSeconds: Double = 5

    /// What is playing: a sound's raw value or an imported file name.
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

    func toggle(customFile name: String, volume: Double) {
        if playingID == name {
            stop()
            return
        }
        guard let file = AlarmCustomSoundStore.audioFile(named: name) else { return }
        start(id: name, volume: volume, file: file, sound: .gentleRise)
    }

    private func start(id: String, volume: Double, file: AVAudioFile?, sound: AlarmSoundOption) {
        stop()
        guard !SleepWakePlayer.shared.isPlaying,
              let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1) else { return }
        let engine = AVAudioEngine()
        var player: AVAudioPlayerNode?
        do {
            if let file {
                let node = AVAudioPlayerNode()
                engine.attach(node)
                try engine.forgeConnect(node, to: engine.mainMixerNode, format: file.processingFormat)
                AlarmCustomSoundStore.loop(file, on: node)
                player = node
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
        let previewNode = player
        engine.mainMixerNode.outputVolume = Float(volume)
        self.engine = engine
        playingID = id
        stopTask = Task { @MainActor [weak self] in
            do {
                // Playback category so the silent switch doesn't mute it,
                // the same as the real wake.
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
