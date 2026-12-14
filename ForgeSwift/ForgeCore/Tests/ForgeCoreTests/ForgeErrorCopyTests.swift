import XCTest
@testable import ForgeCore

final class ForgeErrorCopyTests: XCTestCase {
    private let fallback = "Couldn't save your latest cycle changes."

    func testOfflineAndTimeout() {
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertEqual(ForgeErrorCopy.message(for: offline, fallback: fallback), ForgeErrorCopy.offline)
        let slow = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertEqual(ForgeErrorCopy.message(for: slow, fallback: fallback), ForgeErrorCopy.timedOut)
    }

    func testOutOfSpace() {
        let cocoa = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        XCTAssertEqual(ForgeErrorCopy.message(for: cocoa, fallback: fallback), ForgeErrorCopy.outOfSpace)
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        XCTAssertEqual(ForgeErrorCopy.message(for: posix, fallback: fallback), ForgeErrorCopy.outOfSpace)
    }

    /// Anything else gets the screen's own words, never the system's
    /// "The operation couldn't be completed. (… error -N.)".
    func testUnknownUsesFallbackNotTheSystemText() {
        let odd = NSError(domain: "com.example", code: 42)
        let message = ForgeErrorCopy.message(for: odd, fallback: fallback)
        XCTAssertEqual(message, fallback)
        XCTAssertFalse(message.contains("operation couldn"))
    }
}
