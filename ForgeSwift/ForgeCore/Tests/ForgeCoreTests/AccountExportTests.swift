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
}
