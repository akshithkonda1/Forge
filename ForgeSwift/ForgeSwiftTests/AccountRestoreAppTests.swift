import XCTest
import ForgeCore
@testable import ForgeSwift

/// App side of restoring a departure export. The capture / erase / restore
/// engine is covered in ForgeCore (`ForgeLocalDataStoreTests`); erasing here
/// would wipe the shared test host, so these stick to what doesn't write.
@MainActor
final class AccountRestoreAppTests: XCTestCase {

    private func archive(purpose: AccountExportArchive.Purpose, through day: String) -> AccountExportArchive {
        AccountExportArchive(
            purpose: purpose,
            exportedAt: Date(),
            membershipThroughDay: day,
            profileName: "Sam",
            learnings: [],
            health: .init()
        )
    }

    func testRestoreCopyOnlyForADepartureThatRunsThroughToday() {
        let today = AccountExportDay.key(for: Date())
        XCTAssertNotNil(ForgeLocalData.restoreCopy(for: archive(purpose: .departure, through: today)))
        XCTAssertNil(
            ForgeLocalData.restoreCopy(for: archive(purpose: .departure, through: "2020-01-01")),
            "An ended membership can't be cut off inside raw settings and files"
        )
        XCTAssertNil(ForgeLocalData.restoreCopy(for: archive(purpose: .transparency, through: today)))
    }

    /// The departure file, assembled the way `SealedAccountFile.make` does it,
    /// keeps its summary and restore copy through the passphrase seal.
    func testDepartureExportCarriesSummaryAndRestoreCopy() throws {
        let store = AppStore()
        var departure = AccountExportGather.archive(purpose: .departure, store: store)
        departure.summary = AccountExportSummary.make(departure)
        departure.restore = ForgeLocalData.restoreCopy(for: departure)
        XCTAssertTrue(departure.isRestorable)

        let phrase = AccountExportPassphrase.make()
        let sealed = try AccountExportCrypto.seal(departure, passphrase: phrase)
        let reread = try JSONDecoder().decode(AccountExportSealed.self, from: try sealed.encodedFile())
        let opened = try AccountExportCrypto.open(reread, passphrase: phrase)
        XCTAssertEqual(opened.summary, departure.summary)
        XCTAssertEqual(opened.restore, departure.restore)
        XCTAssertTrue(opened.summary?.hasPrefix("# Forge export") == true)
    }

    func testTheOldContextLinkIsNotHandledAnymore() {
        let store = AppStore()
        XCTAssertFalse(store.handleDeepLink(URL(string: "forge://context/import?link=https%3A%2F%2Fexample.test")!))
    }

    func testCredentialsAndServerSettingsAreNeverPortable() {
        XCTAssertTrue(ForgeLocalDataStore.isCredential("forge.aria.authToken"))
        XCTAssertTrue(ForgeLocalDataStore.isCredential("forge.aria.authSession"))
        XCTAssertTrue(ForgeLocalDataStore.isCredential("forge.auth.session.v1"))
        XCTAssertFalse(ForgeLocalDataStore.isCredential("forge.chat.session.v3"))
        XCTAssertTrue(ForgeLocalDataStore.isDeviceConfiguration("forge.api.baseURL"))
        XCTAssertTrue(ForgeLocalDataStore.isDeviceConfiguration("forge.auth.devOverride"))
        XCTAssertEqual(
            Set(ForgeLocalData.keychainServices),
            [
                "com.forge.ForgeSwift",
                "com.forge.ForgeSwift.lifeContext",
                "com.forge.ForgeSwift.cycleVault",
                "com.forge.ForgeSwift.pharmacy",
                "com.forge.ForgeSwift.people",
            ]
        )
    }
}
