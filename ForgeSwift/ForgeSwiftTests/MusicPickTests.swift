import XCTest
@testable import ForgeSwift

final class MusicPickTests: XCTestCase {

    private func pick(_ kind: MusicPick.Kind = .playlist, _ source: MusicPick.Source = .library, shuffle: Bool = false) -> MusicPick {
        MusicPick(kind: kind, source: source, itemID: "p.123", title: "Morning Run", subtitle: "Akira", shuffle: shuffle)
    }

    func testPickRoundTripsWithShuffle() throws {
        let original = pick(.album, .catalog, shuffle: true)
        let decoded = try JSONDecoder().decode(MusicPick.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.shuffle)
    }

    func testIdsSeparateLibraryFromCatalogAndKinds() {
        let ids = Set([
            pick(.playlist, .library).id,
            pick(.playlist, .catalog).id,
            pick(.album, .library).id,
            pick(.album, .catalog).id,
        ])
        XCTAssertEqual(ids.count, 4)
    }

    func testAPlaylistOrAlbumWinsOverASingleSong() {
        var alarm = ForgeAlarm()
        alarm.customTone = AlarmCustomTone(
            source: .appleMusic, title: "Morning Run", artist: nil,
            fileName: nil, storeID: "9", music: pick(shuffle: true)
        )
        XCTAssertEqual(SleepWakeToneLibrary.inAppPlan(for: alarm, exists: { _ in true }), .musicPick(pick(shuffle: true)))
        XCTAssertEqual(alarm.customTone?.icon, "music.note.list")
    }

    func testSystemAlarmStillRingsTheBackupToneForAPlaylist() {
        var alarm = ForgeAlarm()
        alarm.sound = .marimba
        alarm.customTone = AlarmCustomTone(
            source: .appleMusic, title: "Morning Run", artist: nil,
            fileName: nil, storeID: nil, music: pick()
        )
        XCTAssertEqual(
            SleepWakeToneLibrary.alertSoundName(for: alarm, exists: { _ in true }),
            SleepWakeToneLibrary.fileName(for: .marimba)
        )
    }

    func testTonesSavedBeforePlaylistsStillDecode() throws {
        let legacy = Data(#"{"source":"appleMusic","title":"Song","storeID":"42"}"#.utf8)
        let tone = try JSONDecoder().decode(AlarmCustomTone.self, from: legacy)
        XCTAssertNil(tone.music)
        XCTAssertEqual(tone.storeID, "42")
    }

    func testBrowseErrorsSayWhatToDo() {
        XCTAssertTrue(MusicPickBrowser.BrowseError.noAccess.message.contains("Settings"))
        XCTAssertTrue(MusicPickBrowser.BrowseError.catalogUnavailable.message.contains("library"))
    }
}
