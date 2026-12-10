import XCTest
@testable import ForgeCore

final class ForgeContextFileTests: XCTestCase {

    private let created = Date(timeIntervalSince1970: 1_796_860_800) // 2026-12-10T00:00:00Z

    private func sampleFile() throws -> ForgeContextFile {
        let defaults = try PropertyListSerialization.data(
            fromPropertyList: ["forge.aria.meet.v1": true, "forge.qol.persona.v1": Data(#"{"archetype":"homebody"}"#.utf8)],
            format: .binary,
            options: 0
        )
        return ForgeContextFile(
            createdAt: created,
            appVersion: "1.0 (42)",
            summary: "# About this person\n- Goal: earlier nights",
            readable: .object(["goals": .array([.string("earlier nights")]), "memoryOn": .bool(true)]),
            restore: .init(
                defaults: defaults,
                sharedDefaults: Data(),
                keychain: ["com.forge.ForgeSwift.people": ["forge.people.v1": Data([1, 2, 3])]],
                files: ["ForgeAriaContext/aria-context-memory.json": Data("{}".utf8)]
            )
        )
    }

    func testRoundTripKeepsEveryLayer() throws {
        let file = try sampleFile()
        let data = try file.encoded()
        let decoded = try ForgeContextFile.decode(data)
        XCTAssertEqual(decoded, file)
        XCTAssertEqual(decoded.format, "forge.context")
        XCTAssertEqual(decoded.version, 1)
        XCTAssertTrue(decoded.about.contains("summary"))

        // The plain-language summary is readable straight from the JSON text.
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("Goal: earlier nights"))
        XCTAssertTrue(text.contains("2026-12-10T00:00:00Z"))
    }

    func testDecodeRefusesOtherJSONAndNewerVersions() throws {
        XCTAssertThrowsError(try ForgeContextFile.decode(Data(#"{"hello":"world"}"#.utf8))) {
            XCTAssertEqual($0 as? ForgeContextCryptoError, .notAContextFile)
        }
        var newer = try JSONSerialization.jsonObject(with: try sampleFile().encoded()) as! [String: Any]
        newer["version"] = 99
        XCTAssertThrowsError(try ForgeContextFile.decode(try JSONSerialization.data(withJSONObject: newer))) {
            XCTAssertEqual($0 as? ForgeContextCryptoError, .unsupportedVersion(99))
        }
    }

    func testPasswordLockRoundTripAndWrongPassword() throws {
        let plain = try sampleFile().encoded()
        let locked = try ForgeContextCrypto.lock(plain, password: "correct horse", iterations: 1_000)
        XCTAssertTrue(ForgeContextCrypto.isLocked(locked))
        XCTAssertFalse(ForgeContextCrypto.isLocked(plain))

        let text = try XCTUnwrap(String(data: locked, encoding: .utf8))
        XCTAssertFalse(text.contains("earlier nights"), "Nothing readable leaks out of the locked file")
        XCTAssertTrue(text.contains("forge.context.locked"))

        XCTAssertEqual(try ForgeContextCrypto.unlock(locked, password: "correct horse"), plain)
        XCTAssertThrowsError(try ForgeContextCrypto.unlock(locked, password: "wrong horse")) {
            XCTAssertEqual($0 as? ForgeContextCryptoError, .wrongPasswordOrDamaged)
        }
        XCTAssertThrowsError(try ForgeContextFile.decode(locked)) {
            XCTAssertEqual($0 as? ForgeContextCryptoError, .locked)
        }
    }

    func testEmptyPasswordIsRefused() {
        XCTAssertThrowsError(try ForgeContextCrypto.lock(Data("x".utf8), password: "", iterations: 1_000)) {
            XCTAssertEqual($0 as? ForgeContextCryptoError, .emptyPassword)
        }
    }

    func testDefaultIterationsMeetOWASPFloor() {
        XCTAssertGreaterThanOrEqual(ForgeContextCrypto.defaultIterations, 600_000)
    }

    func testReadableJSONFromPropertyListValues() {
        let value = ForgeContextJSON.from([
            "flag": NSNumber(value: true),
            "count": NSNumber(value: 3),
            "name": "Sam",
            "model": Data(#"{"tone":"peer","days":[1,2]}"#.utf8),
            "blob": Data([0xFF, 0x00, 0xFE]),
        ] as [String: Any])
        guard case .object(let object) = value else { return XCTFail("Expected an object") }
        XCTAssertEqual(object["flag"], .bool(true))
        XCTAssertEqual(object["count"], .number(3))
        XCTAssertEqual(object["name"], .string("Sam"))
        XCTAssertEqual(object["model"], .object(["tone": .string("peer"), "days": .array([.number(1), .number(2)])]))
        XCTAssertEqual(object["blob"], .string("<3 bytes of binary data>"))
    }

    func testSuggestedFileNames() {
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(ForgeContextFile.suggestedFileName(createdAt: created, locked: false, timeZone: utc),
                       "Forge-context-2026-12-10.json")
        XCTAssertEqual(ForgeContextFile.suggestedFileName(createdAt: created, locked: true, timeZone: utc),
                       "Forge-context-2026-12-10-locked.json")
    }

    // MARK: Link

    private let id = "0123456789abcdef0123456789abcdef"
    private let key = String(repeating: "ab", count: 32)
    private let nonce = String(repeating: "cd", count: 12)

    func testParsesTheSharedHTTPSLink() throws {
        let url = URL(string: "https://api.forge.test/context/link/\(id)#k=\(key)&n=\(nonce)")!
        let link = try XCTUnwrap(ForgeContextLink.parse(url, allowedHost: "api.forge.test"))
        XCTAssertEqual(link.id, id)
        XCTAssertEqual(link.keyHex, key)
        XCTAssertEqual(link.nonceHex, nonce)
        XCTAssertEqual(link.pageURL.absoluteString, "https://api.forge.test/context/link/\(id)")
        XCTAssertEqual(link.fileURL.absoluteString, "https://api.forge.test/context/link/\(id)/file")
        XCTAssertEqual(link.shareURL, url)
    }

    func testParsesTheAppLinkFromTheWebPage() throws {
        let page = "https://api.forge.test/prod/context/link/\(id)"
        let encoded = page.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let url = URL(string: "forge://context/import?link=\(encoded)#k=\(key)&n=\(nonce)")!
        let link = try XCTUnwrap(ForgeContextLink.parse(url, allowedHost: "api.forge.test"))
        XCTAssertEqual(link.id, id)
        XCTAssertEqual(link.pageURL.absoluteString, page)
        XCTAssertEqual(link.keyHex, key)
    }

    func testRefusesOtherHostsMissingKeysAndBadIDs() {
        let good = "context/link/\(id)#k=\(key)&n=\(nonce)"
        XCTAssertNil(ForgeContextLink.parse(URL(string: "https://evil.test/\(good)")!, allowedHost: "api.forge.test"))
        XCTAssertNil(ForgeContextLink.parse(URL(string: "http://api.forge.test/\(good)")!, allowedHost: "api.forge.test"))
        XCTAssertNil(ForgeContextLink.parse(
            URL(string: "https://api.forge.test/context/link/\(id)#k=\(key)")!, allowedHost: "api.forge.test"))
        XCTAssertNil(ForgeContextLink.parse(
            URL(string: "https://api.forge.test/context/link/NOT-AN-ID#k=\(key)&n=\(nonce)")!, allowedHost: nil))
        XCTAssertNil(ForgeContextLink.parse(
            URL(string: "https://api.forge.test/context/link/\(id)#k=zz&n=\(nonce)")!, allowedHost: nil))
        XCTAssertNil(ForgeContextLink.parse(
            URL(string: "forge://context/import?link=https%3A%2F%2Fevil.test%2Fcontext%2Flink%2F\(id)#k=\(key)&n=\(nonce)")!,
            allowedHost: "api.forge.test"))
    }

    func testLinkEncryptionRoundTripUsesTheFragmentKey() throws {
        let plain = try sampleFile().encoded()
        let envelope = try CycleReportCrypto.encrypt(plain)
        let link = ForgeContextLink(
            id: id,
            keyHex: envelope.keyHex,
            nonceHex: envelope.nonceHex,
            pageURL: URL(string: "https://api.forge.test/context/link/\(id)")!
        )
        let parsed = try XCTUnwrap(ForgeContextLink.parse(link.shareURL, allowedHost: "api.forge.test"))
        let opened = try CycleReportCrypto.decrypt(CycleReportEnvelope(
            ciphertext: envelope.ciphertext,
            keyHex: parsed.keyHex,
            nonceHex: parsed.nonceHex
        ))
        XCTAssertEqual(opened, plain)
        XCTAssertFalse(String(decoding: envelope.ciphertext, as: UTF8.self).contains("earlier nights"))
    }
}
