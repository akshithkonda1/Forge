import AVFoundation
import Foundation
import MediaPlayer
import SwiftUI
import UIKit

// ============================================================
// MARK: - System alarm tone files
// ============================================================

/// Sound files the system alarm can ring with Forge closed.
///
/// AlarmKit and UserNotifications ring only files in the app bundle or in
/// `Library/Sounds`. Forge's wake tones are synthesized, so each one is
/// rendered into `Library/Sounds` with the same `WakeToneDSP` the in-app ring
/// uses. Songs and files people add are converted into the same folder.
enum SleepWakeToneLibrary {
    /// Bump when `WakeToneDSP` changes so old renders are replaced.
    static let renderVersion = 1
    static let renderSeconds: Double = 30
    static let fadeInSeconds: Double = 3
    static let renderSampleRate: Double = 22_050
    static let builtInPrefix = "forge-wake-"
    static let customPrefix = "forge-custom-"

    static var soundsDirectory: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    static func fileName(for sound: AlarmSoundOption) -> String {
        "\(builtInPrefix)v\(renderVersion)-\(sound.fileSlug).caf"
    }

    static func url(for name: String) -> URL? {
        soundsDirectory?.appendingPathComponent(name)
    }

    static func fileExists(_ name: String) -> Bool {
        guard let url = url(for: name) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// The file the system alarm rings, or nil for the iPhone default.
    /// A converted song or file wins when it is on disk. Apple Music cannot
    /// ring from the system, so it falls back to the built-in tone.
    static func alertSoundName(
        for alarm: ForgeAlarm,
        exists: (String) -> Bool = SleepWakeToneLibrary.fileExists
    ) -> String? {
        if let tone = alarm.customTone, tone.source == .file,
           let name = tone.fileName, exists(name) {
            return name
        }
        let builtIn = fileName(for: alarm.sound)
        return exists(builtIn) ? builtIn : nil
    }

    /// What rings in the app when Forge is open at wake time.
    enum InAppPlan: Equatable, Sendable {
        case synth
        case file(String)
        case appleMusic(String)
        /// A playlist or album, played with MusicKit.
        case musicPick(MusicPick)
    }

    static func inAppPlan(
        for alarm: ForgeAlarm,
        exists: (String) -> Bool = SleepWakeToneLibrary.fileExists
    ) -> InAppPlan {
        guard let tone = alarm.customTone else { return .synth }
        switch tone.source {
        case .file:
            if let name = tone.fileName, exists(name) { return .file(name) }
            return .synth
        case .appleMusic:
            if let pick = tone.music { return .musicPick(pick) }
            if let id = tone.storeID, !id.isEmpty { return .appleMusic(id) }
            return .synth
        }
    }

    /// Before AlarmKit scheduling: render the built-in tones these alarms use,
    /// and delete converted files no alarm points at any more.
    static func prepare(for alarms: [ForgeAlarm]) async {
        let sounds = Set(alarms.map(\.sound))
        let keep = Set(alarms.compactMap { $0.customTone?.fileName })
        await Task.detached(priority: .utility) {
            SleepWakeToneLibrary.prepareFiles(sounds: sounds, keepingCustom: keep)
        }.value
    }

    private static func prepareFiles(sounds: Set<AlarmSoundOption>, keepingCustom keep: Set<String>) {
        guard let dir = soundsDirectory else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: dir, withIntermediateDirectories: true)
        let current = Set(AlarmSoundOption.allCases.map(fileName(for:)))
        let existing = (try? manager.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in staleFiles(existing, currentBuiltIns: current, keepingCustom: keep) {
            try? manager.removeItem(at: dir.appendingPathComponent(name))
        }
        for sound in sounds {
            let target = dir.appendingPathComponent(fileName(for: sound))
            guard !manager.fileExists(atPath: target.path) else { continue }
            try? render(sound, to: target)
        }
    }

    /// Forge-owned files to delete: old renders and orphaned conversions.
    /// Files Forge did not write are never touched.
    static func staleFiles(
        _ names: [String],
        currentBuiltIns: Set<String>,
        keepingCustom keep: Set<String>
    ) -> [String] {
        names.filter { name in
            if name.hasPrefix(builtInPrefix) { return !currentBuiltIns.contains(name) }
            if name.hasPrefix(customPrefix) { return !keep.contains(name) }
            return false
        }.sorted()
    }

    /// The tone as the system alarm will hear it: a short fade in, then the
    /// same waveform the in-app ring plays.
    static func samples(for sound: AlarmSoundOption, seconds: Double) -> [Float] {
        var dsp = WakeToneDSP()
        dsp.reset(rampSeconds: fadeInSeconds, sound: sound)
        let count = max(0, Int(seconds * renderSampleRate))
        var out = [Float](repeating: 0, count: count)
        for index in 0..<count {
            out[index] = dsp.nextSample()
        }
        return out
    }

    private static func render(_ sound: AlarmSoundOption, to target: URL) throws {
        let values = samples(for: sound, seconds: renderSeconds)
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: renderSampleRate,
            channels: 1,
            interleaved: false
        ),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(values.count)),
            let channel = buffer.floatChannelData?[0]
        else { throw AlarmToneImporter.ImportError.unreadable }
        buffer.frameLength = AVAudioFrameCount(values.count)
        values.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: values.count)
        }
        // Write beside the target, then move, so a half-written file is never rung.
        let partial = target.deletingLastPathComponent()
            .appendingPathComponent("partial-\(target.lastPathComponent)")
        try? FileManager.default.removeItem(at: partial)
        try writeCAF(buffer, to: partial, sampleRate: renderSampleRate)
        try FileManager.default.moveItem(at: partial, to: target)
    }

    /// 16-bit linear PCM CAF: a format AlarmKit and UserNotifications both ring.
    static func writeCAF(_ buffer: AVAudioPCMBuffer, to url: URL, sampleRate: Double) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: buffer.format.commonFormat,
            interleaved: buffer.format.isInterleaved
        )
        try file.write(from: buffer)
        file.close()
    }
}

// ============================================================
// MARK: - Songs and files people add
// ============================================================

/// Turns an audio file, or a song someone owns, into a system alarm tone:
/// the first 30 seconds, mono, with a short fade out so the loop does not click.
enum AlarmToneImporter {
    static let maxSeconds: Double = 30
    static let sampleRate: Double = 44_100
    static let fadeOutSeconds: Double = 1.5

    enum ImportError: Error, Equatable {
        case unreadable
        case protected
        case empty

        var message: String {
            switch self {
            case .unreadable:
                return "Couldn't read that audio. Try a different file or song."
            case .protected:
                return "That song is copy-protected, so it can't become a system alarm. It can still play when Forge is open."
            case .empty:
                return "That audio was empty. Try a different file or song."
            }
        }
    }

    /// What a picked library song can become.
    enum SongChoice: Equatable, Sendable {
        /// A song you own with a readable file. Becomes a system alarm tone.
        case file(URL)
        /// An Apple Music song. Plays in-app at wake.
        case appleMusic(String)
        case unavailable
    }

    static func choice(assetURL: URL?, hasProtectedAsset: Bool, storeID: String) -> SongChoice {
        if let assetURL, !hasProtectedAsset { return .file(assetURL) }
        let id = storeID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.isEmpty, id != "0" { return .appleMusic(id) }
        return .unavailable
    }

    /// Converts `source` into `Library/Sounds` and returns the tone to save.
    static func importTone(from source: URL, title: String, artist: String?) async throws -> AlarmCustomTone {
        guard let dir = SleepWakeToneLibrary.soundsDirectory else { throw ImportError.unreadable }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(SleepWakeToneLibrary.customPrefix)\(UUID().uuidString.lowercased()).caf"
        let target = dir.appendingPathComponent(name)
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            try await convert(source, to: target)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return AlarmCustomTone(
            source: .file,
            title: cleanTitle.isEmpty ? "Your sound" : cleanTitle,
            artist: artist,
            fileName: name,
            storeID: nil
        )
    }

    private static func convert(_ source: URL, to target: URL) async throws {
        let asset = AVURLAsset(url: source)
        if (try? await asset.load(.hasProtectedContent)) == true { throw ImportError.protected }
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            throw ImportError.unreadable
        }
        let duration = (try? await asset.load(.duration).seconds) ?? maxSeconds
        let keepSeconds = min(maxSeconds, duration.isFinite && duration > 0 ? duration : maxSeconds)
        let totalFrames = Int(keepSeconds * sampleRate)

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw ImportError.unreadable
        }
        reader.timeRange = CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: keepSeconds, preferredTimescale: 600)
        )
        let readSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: readSettings)
        guard reader.canAdd(output) else { throw ImportError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw ImportError.unreadable }

        var mono = [Float]()
        mono.reserveCapacity(totalFrames)
        while mono.count < totalFrames, let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
            }
            guard status == noErr else { throw ImportError.unreadable }
            mono.append(contentsOf: chunk.prefix(totalFrames - mono.count))
        }
        if reader.status == .failed { throw ImportError.unreadable }
        guard !mono.isEmpty else { throw ImportError.empty }

        applyFades(&mono)
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mono.count)),
            let channel = buffer.floatChannelData?[0]
        else { throw ImportError.unreadable }
        buffer.frameLength = AVAudioFrameCount(mono.count)
        mono.withUnsafeBufferPointer { values in
            guard let base = values.baseAddress else { return }
            channel.update(from: base, count: mono.count)
        }
        try SleepWakeToneLibrary.writeCAF(buffer, to: target, sampleRate: sampleRate)
    }

    /// 20 ms in, 1.5 s out, so the loop point is silent rather than a click.
    static func applyFades(_ samples: inout [Float]) {
        let fadeIn = min(samples.count, Int(0.02 * sampleRate))
        for index in 0..<fadeIn {
            samples[index] *= Float(index) / Float(max(1, fadeIn))
        }
        let fadeOut = min(samples.count, Int(fadeOutSeconds * sampleRate))
        let start = samples.count - fadeOut
        for offset in 0..<fadeOut {
            samples[start + offset] *= 1 - Float(offset + 1) / Float(max(1, fadeOut))
        }
    }
}

// ============================================================
// MARK: - Apple Music at wake
// ============================================================

/// Plays an Apple Music song when the alarm rings with Forge open.
/// Needs Music access and an Apple Music subscription. Any failure returns
/// false, and the caller rings the built-in tone instead.
@MainActor
final class SleepWakeMusicPlayer {
    static let shared = SleepWakeMusicPlayer()
    private(set) var isPlaying = false

    private init() {}

    func play(storeID: String) async -> Bool {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return false }
        let player = MPMusicPlayerController.applicationQueuePlayer
        player.setQueue(with: [storeID])
        player.repeatMode = .one
        do {
            try await player.prepareToPlay()
        } catch {
            return false
        }
        player.play()
        for _ in 0..<10 {
            if player.playbackState == .playing {
                isPlaying = true
                return true
            }
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                break
            }
        }
        player.stop()
        return false
    }

    /// A playlist or album. Same contract: false means ring the built-in tone.
    func play(pick: MusicPick) async -> Bool {
        let started = await ForgeMusicPlayback.shared.play(pick)
        if started { isPlaying = true }
        return started
    }

    func stop() {
        guard isPlaying else { return }
        MPMusicPlayerController.applicationQueuePlayer.stop()
        ForgeMusicPlayback.shared.stop()
        isPlaying = false
    }

    /// Asks for Music access the first time someone picks a song.
    static func requestAccess() async -> Bool {
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            let status = await withCheckedContinuation { continuation in
                MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0) }
            }
            return status == .authorized
        default:
            return false
        }
    }
}

// ============================================================
// MARK: - Song picker
// ============================================================

/// The system Music picker, one song at a time.
struct AlarmSongPicker: UIViewControllerRepresentable {
    var onPick: (MPMediaItem) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = false
        picker.showsCloudItems = true
        picker.prompt = "Choose a wake song"
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: MPMediaPickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        let onPick: (MPMediaItem) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (MPMediaItem) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func mediaPicker(_ mediaPicker: MPMediaPickerController, didPickMediaItems mediaItemCollection: MPMediaItemCollection) {
            if let item = mediaItemCollection.items.first {
                onPick(item)
            } else {
                onCancel()
            }
        }

        func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) {
            onCancel()
        }
    }
}
