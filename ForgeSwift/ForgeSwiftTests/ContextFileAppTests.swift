import XCTest
import ForgeCore
@testable import ForgeSwift

/// App side of the context file. The capture / erase / restore engine is
/// covered in ForgeCore (`ForgeLocalDataStoreTests`); erasing here would wipe
/// the shared test host, so these stick to what doesn't touch storage.
@MainActor
final class ContextFileAppTests: XCTestCase {

    private let id = "0123456789abcdef0123456789abcdef"
    private let key = String(repeating: "ab", count: 32)
    private let nonce = String(repeating: "cd", count: 12)

    private func appLink() -> URL {
        let page = "https://api.forge.test/context/link/\(id)"
        let encoded = page.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        return URL(string: "forge://context/import?link=\(encoded)#k=\(key)&n=\(nonce)")!
    }

    func testTheLinkPageOpensTheImportSheet() {
        let store = AppStore()
        let url = appLink()
        XCTAssertTrue(store.handleDeepLink(url))
        XCTAssertEqual(store.session.pendingContextImportURL, url)
        XCTAssertNotNil(ForgeContextLink.parse(url, allowedHost: "api.forge.test"))
    }

    func testNoImportOnceAnEraseIsWaitingForRestart() {
        let store = AppStore()
        store.session.restartNotice = .erased
        XCTAssertFalse(store.handleDeepLink(appLink()))
        XCTAssertNil(store.session.pendingContextImportURL)
    }

    func testOpenReadsPlainAndPasswordProtectedFiles() throws {
        let file = ForgeContextFile(
            createdAt: Date(timeIntervalSince1970: 1_796_860_800),
            appVersion: "test",
            summary: "# Forge context",
            readable: .object([:]),
            restore: .init()
        )
        let plain = try file.encoded()
        XCTAssertEqual(try ForgeLocalData.open(plain, password: nil), file)

        let locked = try ForgeContextCrypto.lock(plain, password: "correct horse", iterations: 1_000)
        XCTAssertThrowsError(try ForgeLocalData.open(locked, password: nil)) {
            XCTAssertEqual($0 as? ForgeContextCryptoError, .locked)
        }
        XCTAssertEqual(try ForgeLocalData.open(locked, password: "correct horse"), file)
    }

    func testSummaryIsPlainLanguageWithTheConversation() {
        let store = AppStore()
        store.chat.chatMessages = [
            ChatMessage(id: UUID().uuidString, role: .user, content: "My knee hurts on stairs.", timestamp: Date()),
            ChatMessage(id: UUID().uuidString, role: .trainer, content: "Let's keep today low-impact.", timestamp: Date()),
        ]
        let summary = ForgeContextSummary.make(store: store)
        XCTAssertTrue(summary.hasPrefix("# Forge context"))
        XCTAssertTrue(summary.contains("another AI model"))
        XCTAssertTrue(summary.contains("## Latest conversation with ARIA"))
        XCTAssertTrue(summary.contains("- Person: My knee hurts on stairs."))
        XCTAssertTrue(summary.contains("- ARIA: Let's keep today low-impact."))
        XCTAssertTrue(summary.contains("## What ARIA knows"))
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
