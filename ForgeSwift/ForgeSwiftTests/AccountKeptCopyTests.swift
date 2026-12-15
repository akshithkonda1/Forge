import XCTest
import ForgeCore
@testable import ForgeSwift

final class AccountKeptCopyTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("kept-copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func sealedFile(_ text: String = "sealed export") throws -> URL {
        let url = root.appendingPathComponent("export.forge")
        try Data(text.utf8).write(to: url)
        return url
    }

    private var store: ForgeDepartureCopy {
        ForgeDepartureCopy(applicationSupport: root.appendingPathComponent("support", isDirectory: true))
    }

    func testAnExportWithoutARestoreCopyNeedsNothingKept() throws {
        let outcome = AccountKeptCopy.keep(restorable: false, fileURL: try sealedFile(), in: store)
        XCTAssertEqual(outcome, .notNeeded)
        XCTAssertNil(store.load())
    }

    func testTheSealedFileIsKeptForRestore() throws {
        let kept = store
        let outcome = AccountKeptCopy.keep(restorable: true, fileURL: try sealedFile("abc"), in: kept)
        XCTAssertEqual(outcome, .kept)
        XCTAssertEqual(kept.load(), Data("abc".utf8))
    }

    func testAMissingFileIsAFailureNotASilentSkip() {
        let missing = root.appendingPathComponent("gone.forge")
        XCTAssertEqual(AccountKeptCopy.keep(restorable: true, fileURL: missing, in: store), .failed)
    }

    func testAnUnwritableFolderIsAFailureNotASilentSkip() throws {
        // A regular file where the folder should be: the folder cannot be created.
        let blocker = root.appendingPathComponent("blocker")
        try Data("x".utf8).write(to: blocker)
        let blocked = ForgeDepartureCopy(applicationSupport: blocker)
        XCTAssertEqual(AccountKeptCopy.keep(restorable: true, fileURL: try sealedFile(), in: blocked), .failed)
    }
}
