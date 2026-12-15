import XCTest
@testable import ForgeCore

final class AccountExportTests: XCTestCase {

    func testThroughDayStopsAtMembershipEnd() {
        XCTAssertEqual(AccountExportDay.throughDay(membershipEndsOn: nil, today: "2026-12-06"), "2026-12-06")
        XCTAssertEqual(AccountExportDay.throughDay(membershipEndsOn: "2027-01-01", today: "2026-12-06"), "2026-12-06")
        XCTAssertEqual(AccountExportDay.throughDay(membershipEndsOn: "2026-11-01", today: "2026-12-06"), "2026-11-01")
    }

    func testArchiveKeepsRowsThroughTheLastMembershipDay() {
        let archive = AccountExportArchive(
            purpose: .departure,
            exportedAt: Date(timeIntervalSince1970: 0),
            membershipThroughDay: "2026-12-31",
            profileName: "Akshith",
            learnings: [
                .init(id: "old", text: "Mornings go better after an earlier night", dayKey: "2026-10-02", domain: "sleep"),
                .init(id: "late", text: "This is after membership", dayKey: "2026-12-01", domain: "sleep"),
            ],
            health: .init(
                nights: [
                    .init(dayKey: "2026-10-01", totalMinutes: 420),
                    .init(dayKey: "2026-12-02", totalMinutes: 300),
                ],
                workouts: [.init(id: "w", dayKey: "2026-11-02", name: "Easy run", durationMinutes: 30)],
                cycleDays: [.init(dayKey: "2026-11-03", flow: "Light", note: nil)]
            )
        )
        let cut = archive.through("2026-11-01")
        XCTAssertEqual(cut.membershipThroughDay, "2026-11-01")
        XCTAssertEqual(cut.learnings.map(\.id), ["old"])
        XCTAssertEqual(cut.health.nights.map(\.dayKey), ["2026-10-01"])
        XCTAssertTrue(cut.health.workouts.isEmpty)
        XCTAssertTrue(cut.health.cycleDays.isEmpty)
    }

    func testTransparencyDoesNotEraseAndDepartureErasesOnlyAfterDelivery() {
        XCTAssertFalse(AccountExportDelivery.shouldEraseAccount(purpose: .transparency, fileDelivered: true))
        XCTAssertFalse(AccountExportDelivery.shouldEraseAccount(purpose: .departure, fileDelivered: false))
        XCTAssertTrue(AccountExportDelivery.shouldEraseAccount(purpose: .departure, fileDelivered: true))
        XCTAssertEqual(AccountExportArchive.linkLifetimeSeconds, 30 * 24 * 60 * 60)
    }

    func testLeavingWithoutAFileIsAChoiceAndAFileThatIsNotSavedNeverErases() {
        XCTAssertFalse(AccountExportDelivery.shouldErase(way: .saveFile, fileDelivered: false))
        XCTAssertTrue(AccountExportDelivery.shouldErase(way: .saveFile, fileDelivered: true))
        XCTAssertTrue(AccountExportDelivery.shouldErase(way: .noFile, fileDelivered: false))
    }

    func testPassphraseRoundTripAndCiphertextOmitsThePhrase() throws {
        #if canImport(CryptoKit)
        let archive = AccountExportArchive(
            purpose: .transparency,
            exportedAt: Date(timeIntervalSince1970: 10),
            membershipThroughDay: "2026-12-06",
            profileName: "Sam",
            learnings: [.init(id: "1", text: "You prefer short sessions", dayKey: "2026-12-01", domain: "training")],
            health: .init(nights: [.init(dayKey: "2026-12-01", totalMinutes: 450)])
        )
        let phrase = AccountExportPassphrase.make(bytes: Data(repeating: 0xAB, count: 20))
        XCTAssertTrue(phrase.contains("-"))
        let sealed = try AccountExportCrypto.seal(archive, passphrase: phrase)
        let encoded = try sealed.encodedFile()
        XCTAssertFalse(String(data: encoded, encoding: .utf8)?.contains(phrase) == true)
        XCTAssertFalse(String(data: encoded, encoding: .utf8)?.contains("short sessions") == true)
        let opened = try AccountExportCrypto.open(sealed, passphrase: phrase)
        XCTAssertEqual(opened, archive)
        XCTAssertThrowsError(try AccountExportCrypto.open(sealed, passphrase: "wrong-phrase"))
        #else
        throw XCTSkip("CryptoKit is required for the account export seal")
        #endif
    }

    // MARK: Summary, restore and day keys

    private func departure(restore: ForgeLocalDataRestore? = nil) -> AccountExportArchive {
        AccountExportArchive(
            purpose: .departure,
            exportedAt: Date(timeIntervalSince1970: 1_796_860_800),
            membershipThroughDay: "2026-12-10",
            profileName: "Sam",
            learnings: [.init(id: "1", text: "You prefer short sessions", dayKey: "2026-12-01", domain: "training")],
            health: .init(
                nights: [.init(dayKey: "2026-12-08", totalMinutes: 420), .init(dayKey: "2026-12-09", totalMinutes: 480)],
                workouts: [.init(id: "w", dayKey: "2026-12-09", name: "Easy run", durationMinutes: 30)],
                cycleDays: [.init(dayKey: "2026-12-05", flow: "Light", note: "cramps")],
                steps: 8_000,
                sleepMinutes: 480
            ),
            restore: restore
        )
    }

    func testSummaryIsPlainLanguageBuiltFromTheArchive() {
        let summary = AccountExportSummary.make(departure())
        XCTAssertTrue(summary.hasPrefix("# Forge export"))
        XCTAssertTrue(summary.contains("another AI model"))
        XCTAssertTrue(summary.contains("Through 2026-12-10"))
        XCTAssertTrue(summary.contains("- Name: Sam"))
        XCTAssertTrue(summary.contains("- 2026-12-01 (training): You prefer short sessions"))
        XCTAssertTrue(summary.contains("Nights recorded: 2, averaging 7 h 30 min"))
        XCTAssertTrue(summary.contains("- 2026-12-09: Easy run, 30 min"))
        XCTAssertTrue(summary.contains("- 2026-12-05: Light, cramps"))
        XCTAssertTrue(summary.contains("Steps on the last day: 8000"))
    }

    func testReadableSummaryIsForAPersonNotAnAIModel() {
        let text = AccountExportSummary.readable(departure())
        XCTAssertTrue(text.hasPrefix("Through 2026-12-10."))
        XCTAssertTrue(text.contains("a doctor or another app"))
        XCTAssertFalse(text.lowercased().contains("export"))
        XCTAssertFalse(text.contains("AI model"))
        XCTAssertFalse(text.contains("#"))
        XCTAssertTrue(text.contains("\nWhat ARIA learned\n- 2026-12-01 (training): You prefer short sessions"))
        XCTAssertTrue(text.contains("- 2026-12-09: Easy run, 30 min"))
        XCTAssertTrue(text.contains("- Name: Sam"))
    }

    func testSummaryFollowsTheMembershipCutOff() {
        var archive = departure().through("2026-12-06")
        archive.summary = AccountExportSummary.make(archive)
        XCTAssertFalse(archive.summary?.contains("Easy run") == true, "Nothing after the membership end")
        XCTAssertTrue(archive.summary?.contains("Light") == true)
    }

    func testRestoreCopySurvivesSealAndOpen() throws {
        #if canImport(CryptoKit)
        let restore = ForgeLocalDataRestore(
            defaults: Data([1, 2, 3]),
            keychain: ["com.forge.ForgeSwift.people": ["forge.people.v1": Data("Alex".utf8)]],
            files: ["ForgeAriaContext/aria-context-memory.json": Data("{}".utf8)]
        )
        var archive = departure(restore: restore)
        archive.summary = AccountExportSummary.make(archive)
        XCTAssertTrue(archive.isRestorable)
        let phrase = AccountExportPassphrase.make()
        let sealed = try AccountExportCrypto.seal(archive, passphrase: phrase)
        XCTAssertFalse(String(decoding: try sealed.encodedFile(), as: UTF8.self).contains("Alex"))
        let opened = try AccountExportCrypto.open(sealed, passphrase: phrase)
        XCTAssertEqual(opened.restore, restore)
        XCTAssertEqual(opened.summary, archive.summary)
        #else
        throw XCTSkip("CryptoKit is required for the account export seal")
        #endif
    }

    func testFilesWithoutSummaryOrRestoreStillOpen() throws {
        #if canImport(CryptoKit)
        let archive = departure()
        let json = String(decoding: try JSONEncoder().encode(archive), as: UTF8.self)
        XCTAssertFalse(json.contains("\"restore\""), "Nil fields are left out, as in files made before them")
        XCTAssertFalse(json.contains("\"summary\""))
        let phrase = AccountExportPassphrase.make()
        let opened = try AccountExportCrypto.open(try AccountExportCrypto.seal(archive, passphrase: phrase), passphrase: phrase)
        XCTAssertNil(opened.restore)
        XCTAssertFalse(opened.isRestorable)
        XCTAssertFalse(AccountExportArchive(
            purpose: .transparency, exportedAt: Date(), membershipThroughDay: "2026-12-10",
            profileName: "", learnings: [], health: .init(), restore: ForgeLocalDataRestore()
        ).isRestorable, "Only a departure export restores")
        #else
        throw XCTSkip("CryptoKit is required for the account export seal")
        #endif
    }

    func testDayKeyIsGregorianOnABuddhistCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 1_796_860_800 + 12 * 3_600) // 2026-12-10 12:00 UTC
        XCTAssertEqual(AccountExportDay.key(for: noon, calendar: buddhist), "2026-12-10")
    }
}
