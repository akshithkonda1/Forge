import XCTest
import ForgeCore
@testable import ForgeSwift

final class AccountDeparturePDFTests: XCTestCase {
    private func archive() -> AccountExportArchive {
        AccountExportArchive(
            purpose: .departure,
            exportedAt: Date(timeIntervalSince1970: 1_796_860_800),
            membershipThroughDay: "2026-12-10",
            profileName: "Sam",
            learnings: [.init(id: "1", text: "You prefer short sessions", dayKey: "2026-12-01", domain: "training")],
            health: .init(nights: [], workouts: [], cycleDays: [], steps: 8_000, sleepMinutes: 480)
        )
    }

    func testThePDFIsWrittenToDiskAndLooksLikeAPDF() throws {
        let url = try AccountDeparturePDF.write(archive: archive(), passphrase: "alpha-bravo-charlie")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try Data(contentsOf: url)
        XCTAssertTrue(data.starts(with: Data("%PDF".utf8)))
        XCTAssertEqual(url.lastPathComponent, AccountDeparturePDF.fileName)
    }

    #if canImport(UIKit)
    func testThePDFIsLockedWithThePassphrase() {
        let locked = CycleReportPDF.render(title: "t", body: "b", password: "alpha-bravo-charlie")
        let open = CycleReportPDF.render(title: "t", body: "b")
        XCTAssertNotNil(locked.range(of: Data("/Encrypt".utf8)))
        XCTAssertNil(open.range(of: Data("/Encrypt".utf8)))
    }
    #endif

    func testThePDFNoteIsHonestAndHumanSounding() {
        let note = AccountDepartureCopy.pdfNote
        XCTAssertFalse(note.lowercased().contains("export"))
        XCTAssertTrue(note.contains("same passphrase"))
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(note), note)
    }
}
