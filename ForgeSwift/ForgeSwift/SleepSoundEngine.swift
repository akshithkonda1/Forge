import AVFoundation
import MediaPlayer
import Observation
import os
import SwiftUI
import UIKit
import ForgeCore

/// Generated café / noise / lo-fi / nature / mindfulness / binaural beds.
/// Observation (not Combine) so Tonight, Mindfulness, and the Sound Library all
/// redraw from the same singleton without `@StateObject` on a shared instance.
@MainActor
@Observable
final class SleepWindDownPlayer {
    static let shared = SleepWindDownPlayer()

    private(set) var isPlaying = false
    private(set) var endsAt: Date?
    private(set) var openEnded = false
    private(set) var kind: SleepSoundKind = SleepSoundKind.stored ?? .brown
    private(set) var mix: [SleepSoundKind] = SleepSoundKind.stored.map { [$0] } ?? [.brown]
    private(set) var activeTracks: [PremiumSoundTrack] = {
        let initialKind = SleepSoundKind.stored ?? .brown
        return [SoundLibraryCatalog.track(for: initialKind)]
    }()
    var linksAppleMusic = false
    var fadeOutSeconds: Double = 15
    var volume: Double = 0.75 {
        didSet { applyOutputVolume() }
    }

    var activeTrack: PremiumSoundTrack? { activeTracks.first }

    var activeMixTitle: String {
        if !activeTracks.isEmpty {
            return activeTracks.map(\.title).joined(separator: " + ")
        }
        return mix.map(\.displayName).joined(separator: " + ")
    }

    var remainingSeconds: Int {
        if openEnded { return -1 }
        if let pausedRemaining { return max(0, pausedRemaining.forgeRoundedInt) }
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSinceNow.forgeRoundedInt)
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
    @ObservationIgnored private let stereoRenderer = PremiumSoundscapeRenderer()
    @ObservationIgnored private var startGeneration = UUID()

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

    // MARK: - Legacy SleepSoundKind API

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
        let layers = Array(kinds.prefix(3))
        let resolvedKinds = layers.isEmpty ? [.brown] : layers
        let tracks = resolvedKinds.map(SoundLibraryCatalog.track(for:))
        startMix(tracks: tracks, minutes: minutes)
    }

    // MARK: - Premium Sound Library API

    func isTrackActive(_ track: PremiumSoundTrack) -> Bool {
        isPlaying && activeTracks.contains(where: { $0.id == track.id })
    }

    func toggleTrack(_ track: PremiumSoundTrack, minutes: Int = 30) {
        start(track: track, minutes: minutes)
    }

    func start(track: PremiumSoundTrack, minutes: Int = 30) {
        ensureSessionObservers()
        var next = activeTracks
        if isPlaying {
            if next.contains(where: { $0.id == track.id }) {
                next.removeAll { $0.id == track.id }
                if next.isEmpty {
                    stop()
                    return
                }
            } else if next.count < 3 {
                next.append(track)
            } else {
                next[next.count - 1] = track
            }
        } else {
            next = [track]
        }
        startMix(tracks: next, minutes: minutes)
    }

    func startPreset(_ preset: SoundMixPreset, minutes: Int? = nil) {
        let tracks = preset.tracks
        guard !tracks.isEmpty else { return }
        startMix(tracks: tracks, minutes: minutes ?? preset.defaultMinutes)
    }

    func startForPractice(_ practice: PracticeType, minutes: Int = 10) {
        let track = SoundLibraryCatalog.recommendedTrack(for: practice)
        startMix(tracks: [track], minutes: minutes)
    }

    func startMix(tracks: [PremiumSoundTrack], minutes: Int) {
        ensureSessionObservers()
        let capped = Array(tracks.prefix(3))
        let resolvedTracks = capped.isEmpty ? [SoundLibraryCatalog.track(for: .brown)] : capped
        let resolvedKinds: [SleepSoundKind] = resolvedTracks.map(\.resolvedLegacyKind)
        activeTracks = resolvedTracks
        mix = resolvedKinds
        kind = resolvedKinds[0]
        resolvedKinds[0].persist()
        stop(deactivateSession: false, stopLinkedMusic: false)
        let profiles = resolvedTracks.map(\.synthesis)
        renderer.reset(kinds: mix)
        stereoRenderer.reset(profiles: profiles)
        let generation = UUID()
        startGeneration = generation

        #if targetEnvironment(simulator)
        // Avoid Simulator RemoteIO 0 Hz abort while keeping UI timer & mix state interactive.
        openEnded = minutes <= 0
        pausedRemaining = nil
        endsAt = openEnded ? nil : Date().addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        isPlaying = true
        wasInterrupted = false
        startCountdown()
        return
        #else
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 2) else { return }
        let engine = AVAudioEngine()
        let stereo = self.stereoRenderer
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            if buffers.count >= 2,
               let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
               let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) {
                stereo.renderStereo(left: left, right: right, frames: frames)
            } else {
                for buffer in buffers {
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    stereo.renderMono(into: data, frames: frames)
                }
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
            guard self.startGeneration == generation else {
                engine.stop()
                return
            }
            do {
                try await ForgePlaybackSession.sleepMix.activate()
                guard self.startGeneration == generation else {
                    engine.stop()
                    return
                }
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

    func stop(deactivateSession: Bool = true, stopLinkedMusic: Bool = true) {
        startGeneration = UUID()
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
        stereoRenderer.reset(profiles: activeTracks.map(\.synthesis))
        if stopLinkedMusic && linksAppleMusic {
            MPMusicPlayerController.systemMusicPlayer.pause()
            SleepMusicSession.shared.stop()
        }
        if deactivateSession {
            ForgePlaybackSession.deactivate()
        }
    }

    private func applyOutputVolume(on engine: AVAudioEngine? = nil, gainMultiplier: Double = 1.0) {
        let clamped = max(0, min(1, volume * gainMultiplier))
        (engine ?? self.engine)?.mainMixerNode.outputVolume = Float(clamped)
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
        let fadeWindow = min(max(0, fadeOutSeconds), max(0, remaining * 0.4))
        countdown = Task { @MainActor [weak self] in
            let holdBeforeFade = max(0, remaining - fadeWindow)
            if holdBeforeFade > 0 {
                do {
                    try await Task.sleep(for: .seconds(holdBeforeFade))
                } catch {
                    return
                }
            }
            guard let self, !Task.isCancelled, self.isPlaying else { return }
            if fadeWindow > 0.5 {
                let steps = max(1, Int(fadeWindow * 4))
                let stepDuration = fadeWindow / Double(steps)
                for step in 1...steps {
                    guard !Task.isCancelled, self.isPlaying else { return }
                    let progress = Double(step) / Double(steps)
                    let smoothGain = max(0, 1.0 - progress * progress)
                    self.applyOutputVolume(gainMultiplier: smoothGain)
                    do {
                        try await Task.sleep(for: .seconds(stepDuration))
                    } catch {
                        return
                    }
                }
            }
            guard !Task.isCancelled, self.isPlaying else { return }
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
                self.applyOutputVolume()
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

// ============================================================
// MARK: - Premium Sleep & Mindfulness Sound Library
// ============================================================

enum SoundLibraryCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case sleep       = "Sleep"
    case mindfulness = "Mindfulness"
    case focus       = "Focus"
    case nature      = "Nature"
    case binaural    = "Binaural"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .sleep:       return "moon.stars.fill"
        case .mindfulness: return "sparkles"
        case .focus:       return "brain.head.profile"
        case .nature:      return "leaf.fill"
        case .binaural:    return "headphones"
        }
    }

    var subtitle: String {
        switch self {
        case .sleep:       return "Warm low-frequency beds for deep wind-down"
        case .mindfulness: return "Resonant bowls, breath-paced drones, and stillness"
        case .focus:       return "Steady room tone and alpha beds for calm flow"
        case .nature:      return "Rain, ocean swells, alpine wind, and forest air"
        case .binaural:    return "True stereo frequency offsets — best with headphones"
        }
    }

    var accent: Color {
        switch self {
        case .sleep:       return .indigo
        case .mindfulness: return .aurora
        case .focus:       return .steel
        case .nature:      return .vitality
        case .binaural:    return .ember
        }
    }
}

/// Real-time procedural synthesis voice. Every option renders on-device via
/// `AVAudioEngine` with zero missing bundle files.
enum SoundSynthesisProfile: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    // Sleep & Noise
    case brownNoise
    case pinkNoise
    case whiteNoise
    case hearthFire
    case bedroomFan
    case nightCabin
    case restingHeartbeat
    case velvetSubDrone
    // Mindfulness
    case tibetanBowls
    case breathPacedDrone
    case zenChimes
    case stillness432
    case sanctuaryRainBell
    case bodyScanPad
    // Nature
    case rainOnCedar
    case nightOcean
    case mountainWind
    case forestDawn
    case distantThunder
    case mossCreek
    case nightCrickets
    // Binaural (stereo split)
    case binauralTheta6Hz
    case binauralDelta2Hz
    case alpha10HzFocus
    case schumann783Hz
    // Focus
    case quietCafe
    case lofiStudy
    case deepFocusPulse
    case clarityPinkAlpha
}

struct PremiumSoundTrack: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let category: SoundLibraryCategory
    let categories: [SoundLibraryCategory]
    let icon: String
    let tint: Color
    let synthesis: SoundSynthesisProfile
    let legacyKind: SleepSoundKind?
    let isStereoBinaural: Bool
    let recommendedForPractices: [PracticeType]

    var isMindfulness: Bool { categories.contains(.mindfulness) }
    var isSleep: Bool { categories.contains(.sleep) }

    /// Closest `SleepSoundKind` so legacy playlists and Tonight dock stay in sync.
    var resolvedLegacyKind: SleepSoundKind {
        if let legacyKind { return legacyKind }
        switch synthesis {
        case .velvetSubDrone: return .brown
        case .breathPacedDrone, .bodyScanPad: return .tibetan
        case .sanctuaryRainBell: return .rain
        case .binauralDelta2Hz, .alpha10HzFocus, .schumann783Hz: return .binaural
        case .clarityPinkAlpha: return .pink
        default: return .brown
        }
    }

    static func == (lhs: PremiumSoundTrack, rhs: PremiumSoundTrack) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct SoundMixPreset: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let category: SoundLibraryCategory
    let icon: String
    let tint: Color
    let trackIDs: [String]
    let defaultMinutes: Int

    var tracks: [PremiumSoundTrack] {
        trackIDs.compactMap(SoundLibraryCatalog.track(id:))
    }

    static func == (lhs: SoundMixPreset, rhs: SoundMixPreset) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

enum SoundLibraryCatalog {
    static let allTracks: [PremiumSoundTrack] = [
        // MARK: Sleep
        PremiumSoundTrack(
            id: "brown-noise",
            title: "Brown Noise",
            subtitle: "Deep warm rumble that masks traffic and racing thoughts without harsh highs.",
            category: .sleep,
            categories: [.sleep, .focus],
            icon: "waveform.path",
            tint: SleepPalette.cafe,
            synthesis: .brownNoise,
            legacyKind: .brown,
            isStereoBinaural: false,
            recommendedForPractices: [.windDown]
        ),
        PremiumSoundTrack(
            id: "pink-noise",
            title: "Pink Noise",
            subtitle: "Octave-balanced shimmer — softer than white, brighter than brown.",
            category: .sleep,
            categories: [.sleep, .focus],
            icon: "waveform.path.ecg",
            tint: SleepPalette.pink,
            synthesis: .pinkNoise,
            legacyKind: .pink,
            isStereoBinaural: false,
            recommendedForPractices: [.windDown, .focusReset]
        ),
        PremiumSoundTrack(
            id: "white-noise",
            title: "White Noise",
            subtitle: "Full-spectrum acoustic blanket for blocking sudden room sounds.",
            category: .sleep,
            categories: [.sleep],
            icon: "waveform",
            tint: .textSecondary,
            synthesis: .whiteNoise,
            legacyKind: .white,
            isStereoBinaural: false,
            recommendedForPractices: []
        ),
        PremiumSoundTrack(
            id: "hearth-fire",
            title: "Hearth Fire",
            subtitle: "Warm ember glow with soft cedar crackles for a quiet late evening.",
            category: .sleep,
            categories: [.sleep, .nature],
            icon: "flame.fill",
            tint: .ember,
            synthesis: .hearthFire,
            legacyKind: .fireplace,
            isStereoBinaural: false,
            recommendedForPractices: [.windDown, .stressRelease]
        ),
        PremiumSoundTrack(
            id: "velvet-sub-drone",
            title: "Velvet Sub-Drone",
            subtitle: "Ultra-low harmonic warmth with slow breathing amplitude for lights-out.",
            category: .sleep,
            categories: [.sleep, .mindfulness],
            icon: "moon.zzz.fill",
            tint: .indigo,
            synthesis: .velvetSubDrone,
            legacyKind: nil,
            isStereoBinaural: false,
            recommendedForPractices: [.windDown, .bodyScan]
        ),
        PremiumSoundTrack(
            id: "bedroom-fan",
            title: "Bedroom Fan",
            subtitle: "Even, oscillating airflow that keeps the room steady through light sleep.",
            category: .sleep,
            categories: [.sleep],
            icon: "fan.fill",
            tint: .textSecondary,
            synthesis: .bedroomFan,
            legacyKind: .fan,
            isStereoBinaural: false,
            recommendedForPractices: []
        ),
        PremiumSoundTrack(
            id: "night-cabin",
            title: "Night Cabin",
            subtitle: "Pressurized low engine hum like a quiet overnight flight.",
            category: .sleep,
            categories: [.sleep, .focus],
            icon: "airplane",
            tint: .steel,
            synthesis: .nightCabin,
            legacyKind: .cabin,
            isStereoBinaural: false,
            recommendedForPractices: []
        ),
        PremiumSoundTrack(
            id: "resting-heartbeat",
            title: "Resting Pulse",
            subtitle: "Steady 58 BPM resting cadence to anchor attention and slow down.",
            category: .sleep,
            categories: [.sleep, .mindfulness],
            icon: "heart.fill",
            tint: SleepPalette.pink,
            synthesis: .restingHeartbeat,
            legacyKind: .heartbeat,
            isStereoBinaural: false,
            recommendedForPractices: [.bodyScan, .stressRelease]
        ),

        // MARK: Mindfulness
        PremiumSoundTrack(
            id: "tibetan-bowls",
            title: "Tibetan Singing Bowls",
            subtitle: "Resonant hand-hammered overtones that bloom slowly and fade into stillness.",
            category: .mindfulness,
            categories: [.mindfulness, .sleep],
            icon: "bell.fill",
            tint: .aurora,
            synthesis: .tibetanBowls,
            legacyKind: .tibetan,
            isStereoBinaural: false,
            recommendedForPractices: [.bodyScan, .morningGrounding, .windDown]
        ),
        PremiumSoundTrack(
            id: "breath-paced-drone",
            title: "Breath-Paced Drone",
            subtitle: "10-second respiratory swell (4s inhale rise, 6s exhale release) over a warm fifth.",
            category: .mindfulness,
            categories: [.mindfulness, .sleep],
            icon: "wind",
            tint: .aurora,
            synthesis: .breathPacedDrone,
            legacyKind: nil,
            isStereoBinaural: false,
            recommendedForPractices: [.physiologicalSigh, .boxBreathing, .stressRelease, .windDown]
        ),
        PremiumSoundTrack(
            id: "sanctuary-rain-bell",
            title: "Sanctuary Rain & Bell",
            subtitle: "Soft courtyard rain punctuated by distant, warm temple harmonics.",
            category: .mindfulness,
            categories: [.mindfulness, .nature, .sleep],
            icon: "cloud.drizzle.fill",
            tint: .steel,
            synthesis: .sanctuaryRainBell,
            legacyKind: nil,
            isStereoBinaural: false,
            recommendedForPractices: [.stressRelease, .bodyScan]
        ),
        PremiumSoundTrack(
            id: "body-scan-pad",
            title: "Body Scan Warmth",
            subtitle: "Slow-breathing harmonic chord designed for head-to-toe progressive relaxation.",
            category: .mindfulness,
            categories: [.mindfulness, .sleep],
            icon: "sparkles",
            tint: .indigo,
            synthesis: .bodyScanPad,
            legacyKind: nil,
            isStereoBinaural: false,
            recommendedForPractices: [.bodyScan, .windDown]
        ),
        PremiumSoundTrack(
            id: "zen-chimes",
            title: "Zen Wind Chimes",
            subtitle: "Sparse pentatonic shimmer drifting across a quiet open breeze.",
            category: .mindfulness,
            categories: [.mindfulness, .nature],
            icon: "bell.and.waves.left.and.right.fill",
            tint: SleepPalette.chimes,
            synthesis: .zenChimes,
            legacyKind: .chimes,
            isStereoBinaural: false,
            recommendedForPractices: [.morningGrounding]
        ),
        PremiumSoundTrack(
            id: "stillness-432",
            title: "432 Hz Stillness",
            subtitle: "Pure 432 Hz grounding resonance resting gently over warm brown velvet.",
            category: .mindfulness,
            categories: [.mindfulness, .sleep],
            icon: "tuningfork",
            tint: .vitality,
            synthesis: .stillness432,
            legacyKind: .hz432,
            isStereoBinaural: false,
            recommendedForPractices: [.morningGrounding, .boxBreathing]
        ),

        // MARK: Nature
        PremiumSoundTrack(
            id: "rain-on-cedar",
            title: "Rain on Cedar",
            subtitle: "Steady soft rainfall on wood and eaves — calm drops, no sharp static.",
            category: .nature,
            categories: [.nature, .sleep],
            icon: "cloud.rain.fill",
            tint: .steel,
            synthesis: .rainOnCedar,
            legacyKind: .rain,
            isStereoBinaural: false,
            recommendedForPractices: [.windDown, .stressRelease]
        ),
        PremiumSoundTrack(
            id: "night-ocean",
            title: "Night Ocean",
            subtitle: "Long coastal swells rolling in and receding over deep warm surf.",
            category: .nature,
            categories: [.nature, .sleep, .mindfulness],
            icon: "water.waves",
            tint: SleepPalette.ocean,
            synthesis: .nightOcean,
            legacyKind: .ocean,
            isStereoBinaural: false,
            recommendedForPractices: [.physiologicalSigh, .windDown]
        ),
        PremiumSoundTrack(
            id: "mountain-wind",
            title: "Mountain Wind",
            subtitle: "Slow alpine gusts moving through tall pines, rising and settling.",
            category: .nature,
            categories: [.nature, .sleep],
            icon: "leaf.fill",
            tint: SleepPalette.chimes,
            synthesis: .mountainWind,
            legacyKind: .wind,
            isStereoBinaural: false,
            recommendedForPractices: [.stressRelease]
        ),
        PremiumSoundTrack(
            id: "forest-dawn",
            title: "Forest Dawn",
            subtitle: "Rustling canopy breeze with soft, distant early-morning birdsong.",
            category: .nature,
            categories: [.nature, .mindfulness],
            icon: "tree.fill",
            tint: .vitality,
            synthesis: .forestDawn,
            legacyKind: .forest,
            isStereoBinaural: false,
            recommendedForPractices: [.morningGrounding]
        ),
        PremiumSoundTrack(
            id: "distant-thunder",
            title: "Distant Thunder",
            subtitle: "Night rain layered with occasional low, rolling far-off rumbles.",
            category: .nature,
            categories: [.nature, .sleep],
            icon: "cloud.bolt.rain.fill",
            tint: .indigo,
            synthesis: .distantThunder,
            legacyKind: .thunder,
            isStereoBinaural: false,
            recommendedForPractices: []
        ),
        PremiumSoundTrack(
            id: "moss-creek",
            title: "Mountain Creek",
            subtitle: "Clear water flowing over smooth stones — brighter than surf, steadier than rain.",
            category: .nature,
            categories: [.nature, .mindfulness, .focus],
            icon: "drop.fill",
            tint: SleepPalette.ocean,
            synthesis: .mossCreek,
            legacyKind: .creek,
            isStereoBinaural: false,
            recommendedForPractices: [.morningGrounding, .focusReset]
        ),
        PremiumSoundTrack(
            id: "night-crickets",
            title: "Summer Crickets",
            subtitle: "Warm evening meadow chorus layered over a gentle dusk breeze.",
            category: .nature,
            categories: [.nature, .sleep],
            icon: "moon.stars.fill",
            tint: .success,
            synthesis: .nightCrickets,
            legacyKind: .crickets,
            isStereoBinaural: false,
            recommendedForPractices: []
        ),

        // MARK: Binaural
        PremiumSoundTrack(
            id: "binaural-theta-6hz",
            title: "Binaural Theta 6 Hz",
            subtitle: "True stereo 200 Hz / 206 Hz theta drift for deep meditation and wind-down.",
            category: .binaural,
            categories: [.binaural, .mindfulness, .sleep],
            icon: "headphones",
            tint: SleepPalette.binaural,
            synthesis: .binauralTheta6Hz,
            legacyKind: .binaural,
            isStereoBinaural: true,
            recommendedForPractices: [.bodyScan, .windDown, .stressRelease]
        ),
        PremiumSoundTrack(
            id: "alpha-10hz-focus",
            title: "Alpha 10 Hz Focus",
            subtitle: "Stereo 220 Hz / 230 Hz alpha clarity resting on a velvet pink-noise floor.",
            category: .binaural,
            categories: [.binaural, .focus, .mindfulness],
            icon: "waveform.and.magnifyingglass",
            tint: .steel,
            synthesis: .alpha10HzFocus,
            legacyKind: nil,
            isStereoBinaural: true,
            recommendedForPractices: [.focusReset, .boxBreathing]
        ),
        PremiumSoundTrack(
            id: "binaural-delta-2hz",
            title: "Binaural Delta 2.5 Hz",
            subtitle: "Stereo 160 Hz / 162.5 Hz slow-wave delta bed crafted for lights-out.",
            category: .binaural,
            categories: [.binaural, .sleep],
            icon: "moon.fill",
            tint: .indigo,
            synthesis: .binauralDelta2Hz,
            legacyKind: nil,
            isStereoBinaural: true,
            recommendedForPractices: [.windDown]
        ),
        PremiumSoundTrack(
            id: "schumann-783hz",
            title: "Schumann 7.83 Hz Ground",
            subtitle: "Stereo 192 Hz / 199.83 Hz grounding harmonic bed for calm presence.",
            category: .binaural,
            categories: [.binaural, .mindfulness],
            icon: "globe.americas.fill",
            tint: .aurora,
            synthesis: .schumann783Hz,
            legacyKind: nil,
            isStereoBinaural: true,
            recommendedForPractices: [.morningGrounding, .physiologicalSigh]
        ),

        // MARK: Focus
        PremiumSoundTrack(
            id: "quiet-cafe",
            title: "Corner Café",
            subtitle: "Soft room warmth, distant murmur, and occasional ceramic clinks.",
            category: .focus,
            categories: [.focus],
            icon: "cup.and.saucer.fill",
            tint: SleepPalette.cafe,
            synthesis: .quietCafe,
            legacyKind: .cafe,
            isStereoBinaural: false,
            recommendedForPractices: [.focusReset]
        ),
        PremiumSoundTrack(
            id: "lofi-study",
            title: "Lo-Fi Study",
            subtitle: "Dusty vinyl crackle, slow pulse, and warm chord pad for unhurried flow.",
            category: .focus,
            categories: [.focus],
            icon: "music.note.list",
            tint: SleepPalette.lofi,
            synthesis: .lofiStudy,
            legacyKind: .lofi,
            isStereoBinaural: false,
            recommendedForPractices: [.focusReset]
        ),
        PremiumSoundTrack(
            id: "deep-focus-pulse",
            title: "Deep Focus Pulse",
            subtitle: "Low harmonic anchor with a gentle breathing swell for sustained attention.",
            category: .focus,
            categories: [.focus, .mindfulness],
            icon: "brain.fill",
            tint: SleepPalette.deepFocus,
            synthesis: .deepFocusPulse,
            legacyKind: .deepFocus,
            isStereoBinaural: false,
            recommendedForPractices: [.focusReset, .boxBreathing]
        ),
        PremiumSoundTrack(
            id: "clarity-pink-alpha",
            title: "Clarity Bed",
            subtitle: "Balanced pink acoustic mask layered with subtle alpha harmonic warmth.",
            category: .focus,
            categories: [.focus],
            icon: "sparkles.rectangle.stack.fill",
            tint: .steel,
            synthesis: .clarityPinkAlpha,
            legacyKind: nil,
            isStereoBinaural: false,
            recommendedForPractices: [.focusReset]
        ),
    ]

    static let presets: [SoundMixPreset] = [
        SoundMixPreset(
            id: "deep-drift",
            title: "Deep Drift",
            subtitle: "Brown Noise + Rain on Cedar + Theta 6 Hz",
            category: .sleep,
            icon: "moon.stars.fill",
            tint: .indigo,
            trackIDs: ["brown-noise", "rain-on-cedar", "binaural-theta-6hz"],
            defaultMinutes: 45
        ),
        SoundMixPreset(
            id: "mindful-exhale",
            title: "Mindful Exhale",
            subtitle: "Breath-Paced Drone + Tibetan Singing Bowls",
            category: .mindfulness,
            icon: "sparkles",
            tint: .aurora,
            trackIDs: ["breath-paced-drone", "tibetan-bowls"],
            defaultMinutes: 15
        ),
        SoundMixPreset(
            id: "coastal-lights-out",
            title: "Coastal Lights-Out",
            subtitle: "Night Ocean + Pink Noise + Delta 2.5 Hz",
            category: .sleep,
            icon: "water.waves",
            tint: SleepPalette.ocean,
            trackIDs: ["night-ocean", "pink-noise", "binaural-delta-2hz"],
            defaultMinutes: 60
        ),
        SoundMixPreset(
            id: "alpine-hearth",
            title: "Alpine Hearth",
            subtitle: "Hearth Fire + Mountain Wind",
            category: .nature,
            icon: "flame.fill",
            tint: .ember,
            trackIDs: ["hearth-fire", "mountain-wind"],
            defaultMinutes: 30
        ),
        SoundMixPreset(
            id: "sanctuary-reset",
            title: "Sanctuary Reset",
            subtitle: "Sanctuary Rain & Bell + Schumann 7.83 Hz",
            category: .mindfulness,
            icon: "bell.fill",
            tint: .steel,
            trackIDs: ["sanctuary-rain-bell", "schumann-783hz"],
            defaultMinutes: 15
        ),
        SoundMixPreset(
            id: "calm-flow",
            title: "Calm Flow",
            subtitle: "Alpha 10 Hz Focus + Corner Café",
            category: .focus,
            icon: "brain.head.profile",
            tint: .steel,
            trackIDs: ["alpha-10hz-focus", "quiet-cafe"],
            defaultMinutes: 45
        ),
    ]

    static var sleepTracks: [PremiumSoundTrack] { tracks(for: .sleep) }
    static var mindfulnessTracks: [PremiumSoundTrack] { tracks(for: .mindfulness) }
    static var focusTracks: [PremiumSoundTrack] { tracks(for: .focus) }
    static var natureTracks: [PremiumSoundTrack] { tracks(for: .nature) }
    static var binauralTracks: [PremiumSoundTrack] { tracks(for: .binaural) }

    static func tracks(for category: SoundLibraryCategory?) -> [PremiumSoundTrack] {
        guard let category else { return allTracks }
        let primary = allTracks.filter { $0.category == category }
        let secondary = allTracks.filter { $0.category != category && $0.categories.contains(category) }
        return primary + secondary
    }

    static func grouped(for category: SoundLibraryCategory?) -> [(category: SoundLibraryCategory, tracks: [PremiumSoundTrack])] {
        if let category {
            let list = tracks(for: category)
            return list.isEmpty ? [] : [(category, list)]
        }
        return SoundLibraryCategory.allCases.compactMap { cat in
            let list = allTracks.filter { $0.category == cat }
            return list.isEmpty ? nil : (cat, list)
        }
    }

    static func track(id: String) -> PremiumSoundTrack? {
        allTracks.first { $0.id == id }
    }

    static func track(for kind: SleepSoundKind) -> PremiumSoundTrack {
        allTracks.first { $0.legacyKind == kind } ?? allTracks[0]
    }

    static func recommendedTracks(for practice: PracticeType) -> [PremiumSoundTrack] {
        let matched = allTracks.filter { $0.recommendedForPractices.contains(practice) }
        return matched.isEmpty ? Array(mindfulnessTracks.prefix(3)) : matched
    }

    static func recommendedTrack(for practice: PracticeType) -> PremiumSoundTrack {
        recommendedTracks(for: practice).first ?? allTracks[0]
    }

    struct AriaRecommendation: Equatable, Sendable {
        let track: PremiumSoundTrack
        let preset: SoundMixPreset
        let headline: String
        let reason: String
    }

    static func ariaRecommendation(
        hour: Int = Calendar.current.component(.hour, from: Date()),
        isMindfulness: Bool = false,
        readiness: Int? = nil,
        sleepDebtHours: Double = 0
    ) -> AriaRecommendation {
        if isMindfulness {
            let track = track(id: "breath-paced-drone") ?? allTracks[0]
            let preset = presets.first { $0.id == "mindful-exhale" } ?? presets[0]
            return AriaRecommendation(
                track: track,
                preset: preset,
                headline: "Breath-paced stillness",
                reason: "A 4-second inhale and 6-second exhale drone paired with singing bowls helps quiet mental noise."
            )
        }
        if hour >= 20 || hour < 5 {
            if sleepDebtHours >= 2.0 {
                let track = track(id: "binaural-delta-2hz") ?? allTracks[0]
                let preset = presets.first { $0.id == "coastal-lights-out" } ?? presets[0]
                return AriaRecommendation(
                    track: track,
                    preset: preset,
                    headline: "Gentle lights-out",
                    reason: "After a short stretch, slow ocean swells and a 2.5 Hz delta bed ease the landing into sleep."
                )
            }
            let track = track(id: "rain-on-cedar") ?? allTracks[0]
            let preset = presets.first { $0.id == "deep-drift" } ?? presets[0]
            return AriaRecommendation(
                track: track,
                preset: preset,
                headline: "Evening wind-down",
                reason: "Brown noise layered under cedar rain masks stray room sounds while theta 6 Hz slows evening tempo."
            )
        }
        if let readiness, readiness < 60 {
            let track = track(id: "sanctuary-rain-bell") ?? allTracks[0]
            let preset = presets.first { $0.id == "sanctuary-reset" } ?? presets[0]
            return AriaRecommendation(
                track: track,
                preset: preset,
                headline: "Low-strain reset",
                reason: "A lighter day pairs well with gentle courtyard rain and Schumann 7.83 Hz grounding."
            )
        }
        let track = track(id: "alpha-10hz-focus") ?? allTracks[0]
        let preset = presets.first { $0.id == "calm-flow" } ?? presets[0]
        return AriaRecommendation(
            track: track,
            preset: preset,
            headline: "Calm daytime focus",
            reason: "Alpha 10 Hz over soft corner-café warmth holds steady attention without midday fatigue."
        )
    }
}

// MARK: - Stereo Realtime Procedural DSP

final class PremiumSoundscapeRenderer: @unchecked Sendable {
    private struct State: Sendable {
        var layers: [PremiumSoundscapeDSP] = [PremiumSoundscapeDSP()]
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func reset(profiles: [SoundSynthesisProfile]) {
        let unique = Array(profiles.prefix(3))
        lock.withLock { state in
            let seeds = unique.isEmpty ? [SoundSynthesisProfile.brownNoise] : unique
            state.layers = seeds.enumerated().map { offset, profile in
                var dsp = PremiumSoundscapeDSP()
                dsp.reset(profile: profile, seedOffset: UInt32(offset))
                return dsp
            }
        }
    }

    func renderStereo(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        frames: Int
    ) {
        lock.withLockUnchecked { state in
            let n = Float(max(1, state.layers.count))
            for i in 0..<frames {
                var l: Float = 0
                var r: Float = 0
                for idx in state.layers.indices {
                    let pair = state.layers[idx].nextStereoSample()
                    l += pair.left
                    r += pair.right
                }
                left[i] = max(-1, min(1, l / n))
                right[i] = max(-1, min(1, r / n))
            }
        }
    }

    func renderMono(into data: UnsafeMutablePointer<Float>, frames: Int) {
        lock.withLockUnchecked { state in
            let n = Float(max(1, state.layers.count))
            for i in 0..<frames {
                var sample: Float = 0
                for idx in state.layers.indices {
                    let pair = state.layers[idx].nextStereoSample()
                    sample += (pair.left + pair.right) * 0.5
                }
                data[i] = max(-1, min(1, sample / n))
            }
        }
    }
}

/// Lock-free, allocation-free stereo LCG synthesizer for every `SoundSynthesisProfile`.
struct PremiumSoundscapeDSP: Sendable {
    var profile: SoundSynthesisProfile = .brownNoise
    var t: Double = 0
    var frames: Int = 0
    var brownL: Float = 0
    var brownR: Float = 0
    var pinkL: [Float] = Array(repeating: 0, count: 7)
    var pinkR: [Float] = Array(repeating: 0, count: 7)
    var eventAt: Int = 8_000
    var eventAmp: Float = 0
    var phaseCounter: Int = 0
    var rngL: UInt32 = 0xA5A5_1234
    var rngR: UInt32 = 0x5A5A_9876

    private let sr: Double = 22_050
    private let fadeInFrames: Int = 26_460 // 1.2 s smooth fade-in

    mutating func reset(profile: SoundSynthesisProfile, seedOffset: UInt32 = 0) {
        self.profile = profile
        t = 0
        frames = 0
        brownL = 0
        brownR = 0
        pinkL = Array(repeating: 0, count: 7)
        pinkR = Array(repeating: 0, count: 7)
        eventAt = 6_000
        eventAmp = 0
        phaseCounter = 0
        let idx = UInt32(SoundSynthesisProfile.allCases.firstIndex(of: profile) ?? 0) &+ seedOffset &* 31
        rngL = 0xA5A5_1234 &+ idx &* 97
        rngR = 0x5A5A_9876 &+ idx &* 131
    }

    mutating func nextStereoSample() -> (left: Float, right: Float) {
        let raw = rawStereoSample()
        let fade: Float = frames < fadeInFrames
            ? Float(frames) / Float(fadeInFrames)
            : 1.0
        let smoothFade = fade * fade * (3 - 2 * fade)
        return (
            max(-1, min(1, raw.left * smoothFade)),
            max(-1, min(1, raw.right * smoothFade))
        )
    }

    private mutating func rawStereoSample() -> (left: Float, right: Float) {
        frames += 1
        t += 1.0 / sr
        if t > 120 { t -= 120 }

        let wL = Self.nextWhite(&rngL)
        let wR = Self.nextWhite(&rngR)
        brownL = (brownL + (0.02 * wL)) * 0.98
        brownR = (brownR + (0.02 * wR)) * 0.98
        let bL = max(-1, min(1, brownL * 0.45))
        let bR = max(-1, min(1, brownR * 0.45))
        let pL = Self.pinkNoise(wL, state: &pinkL)
        let pR = Self.pinkNoise(wR, state: &pinkR)

        switch profile {
        case .whiteNoise:
            return (wL * 0.17, wR * 0.17)
        case .brownNoise:
            return (bL * 0.92 + bR * 0.08, bR * 0.92 + bL * 0.08)
        case .pinkNoise:
            return (pL * 0.27, pR * 0.27)
        case .bedroomFan:
            let lfoL = Float(0.72 + 0.28 * sin(t * 0.35))
            let lfoR = Float(0.72 + 0.28 * sin(t * 0.35 + 0.4))
            return (bL * lfoL * 0.9, bR * lfoR * 0.9)
        case .nightCabin:
            let hum = Float(sin(2 * Double.pi * 118 * t) * 0.045 + sin(2 * Double.pi * 236 * t) * 0.018)
            return (bL * 0.75 + pL * 0.10 + hum, bR * 0.75 + pR * 0.10 + hum)
        case .velvetSubDrone:
            let sway = Float(0.68 + 0.32 * sin(t * 0.18))
            let sub = Float(sin(2 * Double.pi * 65.41 * t) * 0.18 + sin(2 * Double.pi * 98.0 * t) * 0.10)
            let fifthL = Float(sin(2 * Double.pi * 130.81 * t) * 0.05)
            let fifthR = Float(sin(2 * Double.pi * 131.1 * t) * 0.05)
            return ((sub + fifthL) * sway + bL * 0.24, (sub + fifthR) * sway + bR * 0.24)
        case .hearthFire:
            let crackL: Float = wL * wL > 0.97 ? abs(wL) * 0.38 : 0
            let crackR: Float = wR * wR > 0.975 ? abs(wR) * 0.35 : 0
            return (bL * 0.54 + crackL, bR * 0.54 + crackR)
        case .restingHeartbeat:
            phaseCounter += 1
            let period = 22_810 // ~58 BPM
            let pos = phaseCounter % period
            var beat: Float = 0
            if pos < 2_000 {
                beat += Float(sin(2 * Double.pi * 50 * t)) * (1 - Float(pos) / 2_000) * 0.48
            }
            let dub = pos - 6_500
            if dub >= 0, dub < 1_600 {
                beat += Float(sin(2 * Double.pi * 62 * t)) * (1 - Float(dub) / 1_600) * 0.32
            }
            return (beat + bL * 0.06, beat + bR * 0.06)

        // MARK: Mindfulness
        case .tibetanBowls:
            if frames >= eventAt {
                eventAmp = 0.26
                eventAt = frames + boundedInt(42_000...88_000)
            }
            eventAmp *= 0.99993
            let shimmerL = Float(0.62 + 0.38 * sin(t * 0.23))
            let shimmerR = Float(0.62 + 0.38 * sin(t * 0.23 + 0.6))
            let fundamental = Float(sin(2 * Double.pi * 216 * t) * 0.16)
            let overtone1 = Float(sin(2 * Double.pi * 432.5 * t) * 0.07)
            let overtone2 = Float(sin(2 * Double.pi * 649 * t) * 0.035)
            let strike = Float(sin(2 * Double.pi * 324 * t)) * eventAmp
            return (
                (fundamental + overtone1) * shimmerL + overtone2 + strike + bL * 0.04,
                (fundamental + overtone1) * shimmerR + overtone2 * 0.9 + strike + bR * 0.04
            )
        case .breathPacedDrone:
            // 10-second parasympathetic breath cycle: 4s smooth inhale, 6s gentle exhale.
            let cyclePos = t.truncatingRemainder(dividingBy: 10.0)
            let breathEnv: Double
            if cyclePos < 4.0 {
                let x = cyclePos / 4.0
                breathEnv = 0.25 + 0.75 * (0.5 - 0.5 * cos(Double.pi * x))
            } else {
                let x = (cyclePos - 4.0) / 6.0
                breathEnv = 0.25 + 0.75 * (0.5 + 0.5 * cos(Double.pi * x))
            }
            let env = Float(breathEnv)
            let root = Float(sin(2 * Double.pi * 136.1 * t) * 0.17)
            let fifth = Float(sin(2 * Double.pi * 204.15 * t) * 0.09)
            let airL = pL * 0.09 * env
            let airR = pR * 0.09 * env
            return ((root + fifth) * env + airL, (root + fifth * 0.95) * env + airR)
        case .sanctuaryRainBell:
            let dropL = wL * wL > 0.93 ? wL * 0.28 : wL * 0.05
            let dropR = wR * wR > 0.93 ? wR * 0.28 : wR * 0.05
            if frames >= eventAt {
                eventAmp = 0.22
                eventAt = frames + boundedInt(55_000...110_000)
            }
            eventAmp *= 0.99991
            let bell = Float(sin(2 * Double.pi * 288 * t) * 0.7 + sin(2 * Double.pi * 576 * t) * 0.3) * eventAmp
            return (pL * 0.18 + dropL * 0.12 + bell, pR * 0.18 + dropR * 0.12 + bell * 0.92)
        case .bodyScanPad:
            let swell = Float(0.55 + 0.45 * sin(t * 0.14))
            let c3 = Float(sin(2 * Double.pi * 130.81 * t) * 0.13)
            let g3 = Float(sin(2 * Double.pi * 196.0 * t) * 0.09)
            let d4L = Float(sin(2 * Double.pi * 293.66 * t) * 0.05)
            let d4R = Float(sin(2 * Double.pi * 294.1 * t) * 0.05)
            return ((c3 + g3 + d4L) * swell + bL * 0.08, (c3 + g3 + d4R) * swell + bR * 0.08)
        case .zenChimes:
            if frames >= eventAt {
                eventAmp = 0.22
                eventAt = frames + boundedInt(14_000...36_000)
            }
            eventAmp *= 0.9994
            let freqs: [Double] = [523.25, 587.33, 659.25, 783.99, 880.0]
            let f = freqs[(frames / 18_000) % freqs.count]
            let note = Float(sin(2 * Double.pi * f * t)) * eventAmp
            return (note + pL * 0.04, note * 0.88 + pR * 0.04)
        case .stillness432:
            let tone = Float(sin(2 * Double.pi * 432 * t)) * 0.11
            return (tone + bL * 0.10, tone + bR * 0.10)

        // MARK: Nature
        case .rainOnCedar:
            let dropL = wL * wL > 0.92 ? wL * 0.34 : wL * 0.07
            let dropR = wR * wR > 0.92 ? wR * 0.34 : wR * 0.07
            return (pL * 0.22 + dropL * 0.14 + bL * 0.06, pR * 0.22 + dropR * 0.14 + bR * 0.06)
        case .nightOcean:
            let swellL = Float(0.42 + 0.58 * sin(t * 0.21))
            let swellR = Float(0.42 + 0.58 * sin(t * 0.21 + 0.35))
            return (
                bL * swellL * 0.85 + pL * 0.09 * swellL,
                bR * swellR * 0.85 + pR * 0.09 * swellR
            )
        case .mountainWind:
            let slow = 0.5 + 0.5 * sin(t * 0.13)
            let gustL = Float(0.35 + 0.65 * slow * (0.6 + 0.4 * sin(t * 0.37)))
            let gustR = Float(0.35 + 0.65 * slow * (0.6 + 0.4 * sin(t * 0.37 + 0.5)))
            return ((bL * 0.68 + pL * 0.13) * gustL, (bR * 0.68 + pR * 0.13) * gustR)
        case .forestDawn:
            if frames >= eventAt {
                eventAmp = 0.16
                eventAt = frames + boundedInt(14_000...42_000)
            }
            eventAmp *= 0.992
            let chirp = Float(sin(2 * Double.pi * 2400 * t)) * eventAmp
            return (pL * 0.15 + bL * 0.12 + chirp, pR * 0.15 + bR * 0.12 + chirp * 0.7)
        case .distantThunder:
            if frames >= eventAt {
                eventAmp = 0.55
                eventAt = frames + boundedInt(34_000...95_000)
            }
            eventAmp *= 0.9992
            return (
                pL * 0.14 + bL * (0.20 + eventAmp),
                pR * 0.14 + bR * (0.20 + eventAmp * 0.9)
            )
        case .mossCreek:
            let rippleL = Float(0.6 + 0.4 * sin(t * 1.7) * sin(t * 0.43))
            let rippleR = Float(0.6 + 0.4 * sin(t * 1.7 + 0.6) * sin(t * 0.43))
            let bubbleL: Float = wL * wL > 0.985 ? wL * 0.09 : 0
            let bubbleR: Float = wR * wR > 0.985 ? wR * 0.09 : 0
            return (pL * 0.23 * rippleL + bubbleL + bL * 0.06, pR * 0.23 * rippleR + bubbleR + bR * 0.06)
        case .nightCrickets:
            if frames >= eventAt {
                eventAmp = 0.10
                phaseCounter = 0
                eventAt = frames + boundedInt(9_000...20_000)
            }
            phaseCounter += 1
            let gate: Float = phaseCounter < 6_600 && (phaseCounter / 1_100) % 2 == 0 ? 1 : 0
            eventAmp *= 0.99985
            let chirp = Float(sin(2 * Double.pi * 4_400 * t)) * eventAmp * gate
            return (bL * 0.10 + pL * 0.05 + chirp, bR * 0.10 + pR * 0.05 + chirp * 0.85)

        // MARK: Binaural (true stereo split + gentle warm floor)
        case .binauralTheta6Hz:
            let lTone = Float(sin(2 * Double.pi * 200.0 * t)) * 0.16
            let rTone = Float(sin(2 * Double.pi * 206.0 * t)) * 0.16
            return (lTone + bL * 0.08, rTone + bR * 0.08)
        case .binauralDelta2Hz:
            let lTone = Float(sin(2 * Double.pi * 160.0 * t)) * 0.16
            let rTone = Float(sin(2 * Double.pi * 162.5 * t)) * 0.16
            return (lTone + bL * 0.10, rTone + bR * 0.10)
        case .alpha10HzFocus:
            let lTone = Float(sin(2 * Double.pi * 220.0 * t)) * 0.14
            let rTone = Float(sin(2 * Double.pi * 230.0 * t)) * 0.14
            return (lTone + pL * 0.12, rTone + pR * 0.12)
        case .schumann783Hz:
            let lTone = Float(sin(2 * Double.pi * 192.0 * t)) * 0.14
            let rTone = Float(sin(2 * Double.pi * 199.83 * t)) * 0.14
            let pad = Float(sin(2 * Double.pi * 96.0 * t)) * 0.06
            return (lTone + pad + bL * 0.06, rTone + pad + bR * 0.06)

        // MARK: Focus
        case .quietCafe:
            let murmur = Float(sin(2 * Double.pi * 180 * t) * 0.035 + sin(2 * Double.pi * 240 * t) * 0.025)
            if frames >= eventAt {
                eventAmp = boundedFloat(0.10...0.24)
                eventAt = frames + boundedInt(9_000...24_000)
            }
            eventAmp *= 0.96
            let cup = Float(sin(2 * Double.pi * 1800 * t)) * eventAmp
            return (pL * 0.21 + bL * 0.11 + murmur + cup, pR * 0.21 + bR * 0.11 + murmur + cup * 0.75)
        case .lofiStudy:
            phaseCounter += 1
            let beat = 18_900
            let pos = phaseCounter % beat
            let kick = pos < 900 ? Float(sin(2 * Double.pi * 55 * t)) * (1 - Float(pos) / 900) * 0.42 : 0
            let snarePos = (phaseCounter + beat / 2) % beat
            let snare = snarePos < 500 ? wL * (1 - Float(snarePos) / 500) * 0.16 : 0
            let pad = Float(sin(2 * Double.pi * 196 * t) * 0.07 + sin(2 * Double.pi * 246.94 * t) * 0.05)
            let vinylL: Float = wL * wL > 0.995 ? wL * 0.07 : wL * 0.01
            let vinylR: Float = wR * wR > 0.995 ? wR * 0.07 : wR * 0.01
            return (kick + snare + pad + vinylL, kick + snare * 0.9 + pad + vinylR)
        case .deepFocusPulse:
            let pulse = Float(0.55 + 0.45 * sin(t * 0.4))
            let drone = Float(sin(2 * Double.pi * 110 * t)) * 0.12
            return ((drone + bL * 0.10) * pulse, (drone + bR * 0.10) * pulse)
        case .clarityPinkAlpha:
            let shimmer = Float(0.75 + 0.25 * sin(t * 0.25))
            let lAlpha = Float(sin(2 * Double.pi * 240.0 * t)) * 0.06 * shimmer
            let rAlpha = Float(sin(2 * Double.pi * 252.0 * t)) * 0.06 * shimmer
            return (pL * 0.20 + lAlpha, pR * 0.20 + rAlpha)
        }
    }

    private static func pinkNoise(_ white: Float, state: inout [Float]) -> Float {
        state[0] = 0.99886 * state[0] + white * 0.0555179
        state[1] = 0.99332 * state[1] + white * 0.0750759
        state[2] = 0.96900 * state[2] + white * 0.1538520
        state[3] = 0.86650 * state[3] + white * 0.3104856
        state[4] = 0.55000 * state[4] + white * 0.5329522
        state[5] = -0.7616 * state[5] - white * 0.0168980
        let v = state[0] + state[1] + state[2] + state[3] + state[4] + state[5] + state[6] + white * 0.5362
        state[6] = white * 0.115926
        return v * 0.11
    }

    private static func nextWhite(_ rng: inout UInt32) -> Float {
        rng = rng &* 1_664_525 &+ 1_013_904_223
        let bits = (rng >> 8) & 0x00FF_FFFF
        return Float(bits) / 16_777_216.0 * 2 - 1
    }

    private mutating func nextUnit() -> Float {
        rngL = rngL &* 1_664_525 &+ 1_013_904_223
        let bits = (rngL >> 8) & 0x00FF_FFFF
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

