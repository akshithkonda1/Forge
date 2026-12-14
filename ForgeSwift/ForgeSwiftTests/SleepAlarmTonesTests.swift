import XCTest
@testable import ForgeSwift
import ForgeCore

final class SleepAlarmTonesTests: XCTestCase {

    // MARK: More sounds

    func testNewWakeTonesAreDistinctAndGrouped() {
        let added: [AlarmSoundOption] = [.morningBells, .marimba, .harpRise, .songbird, .creekside, .classicBuzz]
        for sound in added {
            XCTAssertTrue(AlarmSoundOption.allCases.contains(sound), sound.rawValue)
        }
        XCTAssertEqual(AlarmSoundOption.allCases.count, 36)
        for sound in AlarmSoundOption.allCases {
            XCTAssertTrue(AlarmSoundOption.categories.contains(sound.category), sound.rawValue)
            XCTAssertFalse(sound.icon.isEmpty, sound.rawValue)
        }
        // Every picker group has something in it, including Wake.
        for category in AlarmSoundOption.categories {
            XCTAssertFalse(AlarmSoundOption.allCases.filter { $0.category == category }.isEmpty, category)
        }
        let pairs = AlarmSoundOption.allCases.map { "\($0.wakeFrequencies.0)-\($0.wakeFrequencies.1)" }
        XCTAssertEqual(Set(pairs).count, pairs.count, "two tones share the same pitches")
    }

    func testEveryWakeToneIsAudibleAndInRange() {
        for sound in AlarmSoundOption.allCases {
            var dsp = WakeToneDSP()
            dsp.reset(rampSeconds: 0.4, sound: sound)
            var peak: Float = 0
            for _ in 0..<(22_050 * 2) {
                let sample = dsp.nextSample()
                XCTAssertGreaterThanOrEqual(sample, -1, sound.rawValue)
                XCTAssertLessThanOrEqual(sample, 1, sound.rawValue)
                peak = max(peak, abs(sample))
            }
            XCTAssertGreaterThan(peak, 0.02, "\(sound.rawValue) is silent")
        }
    }

    func testNewSleepSoundsAreAudible() {
        let added: [SleepSoundKind] = [.creek, .crickets, .wind, .heartbeat, .cabin]
        for kind in added {
            var dsp = SoundscapeDSP()
            dsp.reset(kind: kind)
            var peak: Float = 0
            for _ in 0..<(22_050 * 2) {
                peak = max(peak, abs(dsp.nextSample()))
            }
            XCTAssertGreaterThan(peak, 0.02, "\(kind.rawValue) is silent")
        }
    }

    // MARK: Song or file ringing over the synth

    func testSilentPrimaryStaysQuietUntilEscalation() {
        var dsp = WakeToneDSP()
        dsp.reset(rampSeconds: 0.4, sound: .classicBuzz, silentPrimary: true)
        for _ in 0..<22_050 {
            XCTAssertEqual(dsp.nextSample(), 0)
        }
        dsp.escalateToBackup()
        var peak: Float = 0
        // The backup beeps on a 0.6 s cycle with a 0.2 s gap; cover a full cycle.
        for _ in 0..<16_384 {
            peak = max(peak, abs(dsp.nextSample()))
        }
        XCTAssertGreaterThan(peak, 0.1, "the backup tone must take over from a song")
    }

    // MARK: System alarm files

    func testRenderedFileNamesAreStableAndUnique() {
        XCTAssertEqual(AlarmSoundOption.gentleRise.fileSlug, "gentle-rise")
        XCTAssertEqual(AlarmSoundOption.classicBuzz.fileSlug, "classic-buzz")
        XCTAssertEqual(
            SleepWakeToneLibrary.fileName(for: .gentleRise),
            "forge-wake-v\(SleepWakeToneLibrary.renderVersion)-gentle-rise.caf"
        )
        let names = AlarmSoundOption.allCases.map(SleepWakeToneLibrary.fileName(for:))
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testRenderedToneFadesInAndFillsThirtySeconds() {
        let samples = SleepWakeToneLibrary.samples(for: .marimba, seconds: SleepWakeToneLibrary.renderSeconds)
        XCTAssertEqual(samples.count, Int(30 * 22_050))
        XCTAssertLessThan(abs(samples[0]), 0.01)
        XCTAssertGreaterThan(samples.suffix(22_050).map(abs).max() ?? 0, 0.1)
    }

    func testSystemAlarmRingsTheChosenTone() {
        var alarm = ForgeAlarm()
        alarm.sound = .morningBells
        let builtIn = SleepWakeToneLibrary.fileName(for: .morningBells)

        XCTAssertEqual(SleepWakeToneLibrary.alertSoundName(for: alarm, exists: { _ in true }), builtIn)
        XCTAssertNil(
            SleepWakeToneLibrary.alertSoundName(for: alarm, exists: { _ in false }),
            "no file on disk means the iPhone default, never a missing sound"
        )

        alarm.customTone = AlarmCustomTone(source: .file, title: "Song", artist: nil, fileName: "forge-custom-a.caf", storeID: nil)
        XCTAssertEqual(SleepWakeToneLibrary.alertSoundName(for: alarm, exists: { _ in true }), "forge-custom-a.caf")
        XCTAssertEqual(
            SleepWakeToneLibrary.alertSoundName(for: alarm, exists: { $0 == builtIn }),
            builtIn,
            "a deleted song falls back to the backup tone"
        )

        alarm.customTone = AlarmCustomTone(source: .appleMusic, title: "Song", artist: nil, fileName: nil, storeID: "123")
        XCTAssertEqual(
            SleepWakeToneLibrary.alertSoundName(for: alarm, exists: { _ in true }),
            builtIn,
            "Apple Music cannot ring from the system, so the backup tone does"
        )
    }

    func testInAppPlanPicksSongFileOrSynth() {
        var alarm = ForgeAlarm()
        XCTAssertEqual(SleepWakeToneLibrary.inAppPlan(for: alarm, exists: { _ in true }), .synth)

        alarm.customTone = AlarmCustomTone(source: .file, title: "Song", artist: nil, fileName: "forge-custom-a.caf", storeID: nil)
        XCTAssertEqual(SleepWakeToneLibrary.inAppPlan(for: alarm, exists: { _ in true }), .file("forge-custom-a.caf"))
        XCTAssertEqual(SleepWakeToneLibrary.inAppPlan(for: alarm, exists: { _ in false }), .synth)

        alarm.customTone = AlarmCustomTone(source: .appleMusic, title: "Song", artist: nil, fileName: nil, storeID: "123")
        XCTAssertEqual(SleepWakeToneLibrary.inAppPlan(for: alarm, exists: { _ in false }), .appleMusic("123"))

        alarm.customTone = AlarmCustomTone(source: .appleMusic, title: "Song", artist: nil, fileName: nil, storeID: "")
        XCTAssertEqual(SleepWakeToneLibrary.inAppPlan(for: alarm, exists: { _ in true }), .synth)
    }

    func testCleanupTouchesOnlyForgeFiles() {
        let current = Set(AlarmSoundOption.allCases.map(SleepWakeToneLibrary.fileName(for:)))
        let keep = SleepWakeToneLibrary.fileName(for: .gentleRise)
        let names = [
            keep,
            "forge-wake-v0-gentle-rise.caf",
            "forge-custom-used.caf",
            "forge-custom-orphan.caf",
            "someone-elses.caf",
        ]
        XCTAssertEqual(
            SleepWakeToneLibrary.staleFiles(names, currentBuiltIns: current, keepingCustom: ["forge-custom-used.caf"]),
            ["forge-custom-orphan.caf", "forge-wake-v0-gentle-rise.caf"]
        )
    }

    // MARK: Songs and files

    func testPickedSongBecomesFileOrAppleMusic() {
        let url = URL(fileURLWithPath: "/tmp/song.m4a")
        XCTAssertEqual(AlarmToneImporter.choice(assetURL: url, hasProtectedAsset: false, storeID: "9"), .file(url))
        XCTAssertEqual(AlarmToneImporter.choice(assetURL: url, hasProtectedAsset: true, storeID: "9"), .appleMusic("9"))
        XCTAssertEqual(AlarmToneImporter.choice(assetURL: nil, hasProtectedAsset: false, storeID: "42"), .appleMusic("42"))
        XCTAssertEqual(AlarmToneImporter.choice(assetURL: nil, hasProtectedAsset: false, storeID: "0"), .unavailable)
        XCTAssertEqual(AlarmToneImporter.choice(assetURL: nil, hasProtectedAsset: false, storeID: " "), .unavailable)
    }

    func testImportedToneFadesSoTheLoopDoesNotClick() {
        var samples = [Float](repeating: 1, count: 44_100 * 3)
        AlarmToneImporter.applyFades(&samples)
        XCTAssertEqual(samples.first, 0)
        XCTAssertEqual(samples.last ?? 1, 0, accuracy: 0.0001)
        XCTAssertEqual(samples[44_100], 1, "the middle keeps full level")
    }

    // MARK: Saved alarms

    func testAlarmsSavedBeforeCustomTonesStillDecode() throws {
        let legacy = try JSONEncoder().encode(ForgeAlarm())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        object.removeValue(forKey: "customTone")
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ForgeAlarm.self, from: data)
        XCTAssertNil(decoded.customTone)
    }

    func testCustomToneRoundTrips() throws {
        var alarm = ForgeAlarm()
        alarm.customTone = AlarmCustomTone(source: .appleMusic, title: "Here Comes the Sun", artist: "The Beatles", fileName: nil, storeID: "1441164430")
        let decoded = try JSONDecoder().decode(ForgeAlarm.self, from: JSONEncoder().encode(alarm))
        XCTAssertEqual(decoded, alarm)
    }

    // MARK: 36 tones, peak volume and per-alarm ramp

    func testNineTonesInEveryGroup() {
        for category in AlarmSoundOption.categories {
            XCTAssertEqual(AlarmSoundOption.allCases.filter { $0.category == category }.count, 9, category)
        }
    }

    func testOnlyTheAddedTonesUseTheSharedRenderer() {
        let handWritten: [AlarmSoundOption] = [
            .gentleRise, .forestBirds, .oceanWaves, .windChimes, .tibetanBell, .sunriseGlow,
            .rainDrop, .softPiano, .radarSweep, .crystalRise, .analogPulse, .morningBells,
            .marimba, .harpRise, .songbird, .creekside, .classicBuzz,
        ]
        for sound in handWritten { XCTAssertNil(sound.wakeStyle, sound.rawValue) }
        let styled = AlarmSoundOption.allCases.filter { $0.wakeStyle != nil }
        XCTAssertEqual(styled.count, 19)
    }

    func testAlarmSavedBeforeVolumeAndRampStillDecodes() throws {
        var old = ForgeAlarm()
        old.label = "Old"
        let json = try JSONEncoder().encode(old)
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        dict.removeValue(forKey: "maxVolume")
        dict.removeValue(forKey: "rampCurve")
        let decoded = try JSONDecoder().decode(ForgeAlarm.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertEqual(decoded.label, "Old")
        XCTAssertNil(decoded.rampCurve)
        XCTAssertEqual(decoded.effectiveMaxVolume, 1)
    }

    func testPeakVolumeIsClampedSoAnAlarmCannotBeSilent() {
        var alarm = ForgeAlarm()
        alarm.maxVolume = 0
        XCTAssertEqual(alarm.effectiveMaxVolume, ForgeAlarm.minVolume)
        alarm.maxVolume = 4
        XCTAssertEqual(alarm.effectiveMaxVolume, 1)
        alarm.maxVolume = 0.6
        XCTAssertEqual(alarm.effectiveMaxVolume, 0.6, accuracy: 0.0001)
    }

    func testPerAlarmRampRoundTrips() throws {
        var alarm = ForgeAlarm()
        alarm.rampCurve = .deep
        alarm.maxVolume = 0.5
        let back = try JSONDecoder().decode(ForgeAlarm.self, from: JSONEncoder().encode(alarm))
        XCTAssertEqual(back.rampCurve, .deep)
        XCTAssertEqual(back.maxVolume, 0.5)
    }

}
