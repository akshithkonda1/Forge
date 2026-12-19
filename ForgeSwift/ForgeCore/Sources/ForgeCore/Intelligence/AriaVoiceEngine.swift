import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Stable ids for registered mouths. Kokoro is the only shipping engine.
public enum AriaVoiceEngineID: Sendable {
    public static let kokoro = "kokoro"
}

/// One mouth. Call sites never name a concrete engine.
///
/// A later engine registers under its own id. There is no speak-time
/// fallback: if the selected engine is missing or returns false, ARIA
/// stays silent and the text stays on screen.
public protocol AriaVoiceEngine: AnyObject {
    var id: String { get }
    func speak(_ text: String, voiceID: String, speed: Double) async -> Bool
    func stop()
}

/// Hugging Face hydrate lives on the dynamically loaded runtime so the
/// app never imports KokoroTTS. Default is a closed no-op.
public protocol AriaKokoroHydrating: AnyObject {
    func hydrateHuggingFace(cacheDirectory: URL) async -> Bool
}

/// In-memory selection. Empty / unknown values resolve to Kokoro.
public enum AriaVoiceEngineSelection: Sendable {
    public static let defaultsKey = "aria.voice.engine"
    public static let defaultID = AriaVoiceEngineID.kokoro

    public static func sanitize(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? defaultID : trimmed
    }
}

/// Single registry. Swapping or removing an engine does not change speak
/// call sites. Removing the selected engine restores Kokoro when it is
/// still registered. Speak never walks the remaining engines.
public final class AriaVoiceEngineRegistry: @unchecked Sendable {
    public static let shared = AriaVoiceEngineRegistry()
    public static let defaultEngineID = AriaVoiceEngineSelection.defaultID

    private let lock = NSLock()
    private var engines: [String: any AriaVoiceEngine] = [:]
    private var selectedID: String = defaultEngineID

    public init() {}

    public var selectedEngineID: String {
        lock.lock()
        defer { lock.unlock() }
        return selectedID
    }

    public var registeredIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return engines.keys.sorted()
    }

    public func register(_ engine: any AriaVoiceEngine) {
        let id = AriaVoiceEngineSelection.sanitize(engine.id)
        lock.lock()
        engines[id] = engine
        lock.unlock()
    }

    public func unregister(_ id: String) {
        let key = AriaVoiceEngineSelection.sanitize(id)
        lock.lock()
        engines[key] = nil
        if selectedID == key {
            selectedID = engines[Self.defaultEngineID] != nil
                ? Self.defaultEngineID
                : key
        }
        lock.unlock()
    }

    /// Point at an id. The id may be unregistered — speak then fails closed.
    public func select(_ id: String) {
        lock.lock()
        selectedID = AriaVoiceEngineSelection.sanitize(id)
        lock.unlock()
    }

    public func engine(for id: String) -> (any AriaVoiceEngine)? {
        let key = AriaVoiceEngineSelection.sanitize(id)
        lock.lock()
        defer { lock.unlock() }
        return engines[key]
    }

    /// Selected engine only. Missing or a `false` return is silence.
    public func speak(
        _ text: String,
        voiceID: String,
        speed: Double
    ) async -> Bool {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return false }
        let engine = lockedSelectedEngine()
        guard let engine else { return false }
        return await engine.speak(line, voiceID: voiceID, speed: speed)
    }

    public func stop() {
        lockedSelectedEngine()?.stop()
    }

    public func resetForTests() {
        lock.lock()
        engines = [:]
        selectedID = Self.defaultEngineID
        lock.unlock()
    }

    private func lockedSelectedEngine() -> (any AriaVoiceEngine)? {
        lock.lock()
        defer { lock.unlock() }
        return engines[selectedID]
    }
}

/// Optional loudness stream. `AriaVoiceEngine` itself is unchanged, so
/// existing mouths and test doubles stay valid without adopting this.
///
/// `nil` means playback stopped and no real level is available. `0` is a
/// measured level: silence inside speech.
public protocol AriaVoiceOutputLevelProviding: AnyObject {
    func setOutputLevelHandler(_ handler: (@Sendable (Double?) -> Void)?)
}

/// Normalized 0...1 RMS loudness for ARIA's own playback.
///
/// Windows match `AriaNestGeometry.paintHz` (12 Hz, about 83.3 ms). Kokoro
/// hands the helper 24 kHz `Float` PCM. The live voice stream hands it
/// 16 kHz `Int16` chunks. Digital silence is `0`. A full-scale sine clamps
/// to `1`. Spoken levels in between land in roughly `0.15...0.95`.
public struct AriaSpeechLevelEnvelope: Sendable {
    /// RMS at or below this is silence. -42 dBFS.
    public static let silenceFloorDB: Double = -42
    /// RMS at or above this is full output. -6 dBFS. A 0 dBFS sine clamps to 1.
    public static let speechCeilingDB: Double = -6

    public static var publishIntervalNanoseconds: UInt64 {
        UInt64((1_000_000_000.0 / AriaNestGeometry.paintHz).rounded())
    }

    /// One normalized level per 12 Hz window. Empty input or a non-positive
    /// sample rate returns an empty array.
    public static func floatWindows(samples: [Float], sampleRate: Double) -> [Double] {
        guard sampleRate.isFinite, sampleRate > 0, !samples.isEmpty else { return [] }
        let rawCount = Double(samples.count) / sampleRate * AriaNestGeometry.paintHz
        guard rawCount.isFinite, rawCount > 0, rawCount < Double(Int.max) else { return [] }
        let count = min(samples.count, max(1, Int(rawCount.rounded(.up))))
        var levels: [Double] = []
        levels.reserveCapacity(count)
        let total = samples.count
        for index in 0..<count {
            let start = (index * total) / count
            var end = ((index + 1) * total) / count
            if end <= start { end = min(total, start + 1) }
            levels.append(normalize(rms: rms(samples[start..<end])))
        }
        return levels
    }

    /// One RMS level for a live-voice chunk. Empty input or a non-positive
    /// sample rate returns `0`.
    public static func int16Level(samples: [Int16], sampleRate: Double) -> Double {
        guard sampleRate.isFinite, sampleRate > 0, !samples.isEmpty else { return 0 }
        var sum = 0.0
        let scale = Double(Int16.max)
        for sample in samples {
            let unit = Double(sample) / scale
            sum += unit * unit
        }
        let mean = sum / Double(samples.count)
        guard mean > 0 else { return 0 }
        return normalize(rms: mean.squareRoot())
    }

    /// Level of the window that contains `elapsed` seconds of playback.
    /// An empty window list returns `0`. Time past the last window holds
    /// that last level until the caller publishes `nil` for end of playback.
    public static func level(atElapsed elapsed: Double, windows: [Double]) -> Double {
        guard !windows.isEmpty else { return 0 }
        guard elapsed.isFinite, elapsed > 0 else { return windows[0] }
        let index = Int(elapsed * AriaNestGeometry.paintHz)
        if index >= windows.count { return windows[windows.count - 1] }
        if index < 0 { return windows[0] }
        return windows[index]
    }

    /// Player timeline when `AVAudioPlayerNode` can report one. Otherwise
    /// the wall-clock seconds since playback started. A missing or
    /// non-positive node clock does not invent a negative time.
    public static func playbackElapsed(
        playerSampleTime: Int64?,
        playerSampleRate: Double,
        wallElapsed: Double
    ) -> Double {
        if let playerSampleTime, playerSampleRate.isFinite, playerSampleRate > 0 {
            let elapsed = Double(playerSampleTime) / playerSampleRate
            if elapsed.isFinite, elapsed >= 0 { return elapsed }
        }
        guard wallElapsed.isFinite, wallElapsed > 0 else { return 0 }
        return wallElapsed
    }

    /// True when a publisher may emit again without exceeding 12 Hz.
    /// The first sample (`lastPublish == nil`) is always allowed. A clock
    /// that jumps backwards is allowed, so a stall cannot stick shut.
    public static func shouldPublish(now: Double, lastPublish: Double?) -> Bool {
        guard now.isFinite else { return false }
        guard let lastPublish, lastPublish.isFinite else { return true }
        if now < lastPublish { return true }
        return now - lastPublish >= (1.0 / AriaNestGeometry.paintHz)
    }

    private static func rms(_ samples: ArraySlice<Float>) -> Double {
        var sum = 0.0
        var count = 0
        for sample in samples {
            guard sample.isFinite else { continue }
            let value = Double(sample)
            sum += value * value
            count += 1
        }
        guard count > 0, sum > 0 else { return 0 }
        return (sum / Double(count)).squareRoot()
    }

    private static func normalize(rms: Double) -> Double {
        guard rms.isFinite, rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        guard db.isFinite else { return 0 }
        if db <= silenceFloorDB { return 0 }
        if db >= speechCeilingDB { return 1 }
        return (db - silenceFloorDB) / (speechCeilingDB - silenceFloorDB)
    }
}
