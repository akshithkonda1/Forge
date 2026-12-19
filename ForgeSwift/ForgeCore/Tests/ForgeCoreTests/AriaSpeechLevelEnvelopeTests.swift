import Foundation
import XCTest
import ForgeCore

final class AriaSpeechLevelEnvelopeTests: XCTestCase {

    func testSilenceWindowsAreZero() {
        let rate = 24_000.0
        let samples = [Float](repeating: 0, count: Int(rate))
        let windows = AriaSpeechLevelEnvelope.floatWindows(samples: samples, sampleRate: rate)
        XCTAssertEqual(windows.count, Int(AriaNestGeometry.paintHz))
        XCTAssertFalse(windows.isEmpty)
        for level in windows {
            XCTAssertEqual(level, 0, accuracy: 0.000_000_1)
        }
    }

    func testLoudSineIsHighAndClamped() {
        let windows = AriaSpeechLevelEnvelope.floatWindows(
            samples: sine(amplitude: 1, seconds: 1, sampleRate: 24_000),
            sampleRate: 24_000
        )
        XCTAssertEqual(windows.count, 12)
        for level in windows {
            XCTAssertGreaterThanOrEqual(level, 0.95)
            XCTAssertLessThanOrEqual(level, 1)
        }
    }

    func testMidLevelSineSitsInTheSpokenBand() {
        let windows = AriaSpeechLevelEnvelope.floatWindows(
            samples: sine(amplitude: 0.1, seconds: 0.5, sampleRate: 24_000),
            sampleRate: 24_000
        )
        XCTAssertEqual(windows.count, 6)
        for level in windows {
            XCTAssertGreaterThanOrEqual(level, 0.15)
            XCTAssertLessThanOrEqual(level, 0.95)
        }
    }

    func testWindowCountMatchesTwelveHertzDuration() {
        let rate = 24_000.0
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.floatWindows(
                samples: sine(amplitude: 0.2, seconds: 2, sampleRate: rate),
                sampleRate: rate
            ).count,
            24
        )
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.floatWindows(
                samples: sine(amplitude: 0.2, seconds: 0.5, sampleRate: rate),
                sampleRate: rate
            ).count,
            6
        )
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.floatWindows(
                samples: [0.2],
                sampleRate: rate
            ).count,
            1
        )
    }

    func testEmptyAndInvalidInputIsSafe() {
        XCTAssertEqual(AriaSpeechLevelEnvelope.floatWindows(samples: [], sampleRate: 24_000), [])
        XCTAssertEqual(AriaSpeechLevelEnvelope.floatWindows(samples: [0.2, -0.2], sampleRate: 0), [])
        XCTAssertEqual(AriaSpeechLevelEnvelope.floatWindows(samples: [0.2], sampleRate: -16_000), [])
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.floatWindows(samples: [0.2], sampleRate: .nan),
            []
        )
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.floatWindows(samples: [.nan, .infinity, -.infinity], sampleRate: 24_000),
            [0]
        )
        XCTAssertEqual(AriaSpeechLevelEnvelope.int16Level(samples: [], sampleRate: 16_000), 0)
        XCTAssertEqual(AriaSpeechLevelEnvelope.int16Level(samples: [1000], sampleRate: 0), 0)
        XCTAssertEqual(AriaSpeechLevelEnvelope.int16Level(samples: [1000], sampleRate: -1), 0)
        XCTAssertEqual(AriaSpeechLevelEnvelope.level(atElapsed: 0.5, windows: []), 0)
    }

    func testInt16ChunkRMSSilenceAndLoudness() {
        let silent = [Int16](repeating: 0, count: 1600)
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.int16Level(samples: silent, sampleRate: 16_000),
            0,
            accuracy: 0.000_000_1
        )

        let loud = int16Sine(amplitude: 1, count: 1600, sampleRate: 16_000)
        let loudLevel = AriaSpeechLevelEnvelope.int16Level(samples: loud, sampleRate: 16_000)
        XCTAssertGreaterThanOrEqual(loudLevel, 0.95)
        XCTAssertLessThanOrEqual(loudLevel, 1)

        let spoken = int16Sine(amplitude: 8_000 / 32_767, count: 1600, sampleRate: 16_000)
        let spokenLevel = AriaSpeechLevelEnvelope.int16Level(samples: spoken, sampleRate: 16_000)
        XCTAssertGreaterThanOrEqual(spokenLevel, 0.15)
        XCTAssertLessThanOrEqual(spokenLevel, 0.95)
    }

    func testElapsedPicksTheTwelveHertzWindow() {
        let windows = [0.1, 0.4, 0.8]
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.level(atElapsed: 0, windows: windows),
            0.1,
            accuracy: 0.000_000_1
        )
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.level(atElapsed: 1.0 / AriaNestGeometry.paintHz, windows: windows),
            0.4,
            accuracy: 0.000_000_1
        )
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.level(atElapsed: 10, windows: windows),
            0.8,
            accuracy: 0.000_000_1
        )
    }

    func testPlaybackElapsedPrefersPlayerTime() {
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.playbackElapsed(
                playerSampleTime: 24_000,
                playerSampleRate: 24_000,
                wallElapsed: 9
            ),
            1,
            accuracy: 0.000_000_1
        )
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.playbackElapsed(
                playerSampleTime: nil,
                playerSampleRate: 24_000,
                wallElapsed: 0.4
            ),
            0.4,
            accuracy: 0.000_000_1
        )
        XCTAssertEqual(
            AriaSpeechLevelEnvelope.playbackElapsed(
                playerSampleTime: nil,
                playerSampleRate: 0,
                wallElapsed: -1
            ),
            0,
            accuracy: 0.000_000_1
        )
    }

    func testPublishGateStaysAtOrBelowTwelveHertz() {
        let interval = 1.0 / AriaNestGeometry.paintHz
        XCTAssertTrue(AriaSpeechLevelEnvelope.shouldPublish(now: 10, lastPublish: nil))
        XCTAssertFalse(AriaSpeechLevelEnvelope.shouldPublish(now: 10 + interval * 0.5, lastPublish: 10))
        XCTAssertTrue(AriaSpeechLevelEnvelope.shouldPublish(now: 10 + interval, lastPublish: 10))
        XCTAssertTrue(AriaSpeechLevelEnvelope.shouldPublish(now: 9, lastPublish: 10))
        XCTAssertFalse(AriaSpeechLevelEnvelope.shouldPublish(now: .nan, lastPublish: nil))
    }

    func testOutputLevelProtocolIsOptionalForExistingEngines() {
        let plain = EnvelopeFakeEngine(id: "plain")
        XCTAssertNil(plain as? any AriaVoiceOutputLevelProviding)

        let leveled = EnvelopeLevelEngine()
        let seen = LevelCapture()
        leveled.setOutputLevelHandler { seen.append($0) }
        leveled.emit(0)
        leveled.emit(nil)
        leveled.setOutputLevelHandler(nil)
        leveled.emit(1)
        let values = seen.snapshot()
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values[0], 0)
        XCTAssertNil(values[1])
    }

    private func sine(amplitude: Float, seconds: Double, sampleRate: Double) -> [Float] {
        let count = Int(seconds * sampleRate)
        return (0..<count).map { index in
            let t = Double(index) / sampleRate
            return amplitude * Float(sin(2 * Double.pi * 440 * t))
        }
    }

    private func int16Sine(amplitude: Double, count: Int, sampleRate: Double) -> [Int16] {
        (0..<count).map { index in
            let t = Double(index) / sampleRate
            let unit = sin(2 * Double.pi * 440 * t) * amplitude
            return Int16(max(-1, min(1, unit)) * Double(Int16.max))
        }
    }
}

private final class LevelCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double?] = []

    func append(_ level: Double?) {
        lock.lock()
        values.append(level)
        lock.unlock()
    }

    func snapshot() -> [Double?] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private final class EnvelopeFakeEngine: AriaVoiceEngine {
    let id: String
    init(id: String) { self.id = id }
    func speak(_ text: String, voiceID: String, speed: Double) async -> Bool {
        _ = (text, voiceID, speed)
        return false
    }
    func stop() {}
}

private final class EnvelopeLevelEngine: AriaVoiceEngine, AriaVoiceOutputLevelProviding {
    let id = "level"
    private var handler: (@Sendable (Double?) -> Void)?
    func speak(_ text: String, voiceID: String, speed: Double) async -> Bool {
        _ = (text, voiceID, speed)
        return false
    }
    func stop() {}
    func setOutputLevelHandler(_ handler: (@Sendable (Double?) -> Void)?) {
        self.handler = handler
    }
    func emit(_ level: Double?) {
        handler?(level)
    }
}
