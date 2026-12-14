import CoreText
import SwiftUI
import XCTest
@testable import ForgeCore

/// Locks the bundled typefaces. `Font.custom` silently falls back to the
/// system font when a face cannot be found, so a renamed or missing TTF
/// would not fail any build — it would just quietly un-brand the app.
/// These tests fail instead: every face must exist in ForgeSwift/Fonts,
/// register process-scoped, and resolve by the exact name `Font.custom`
/// is given.
final class ForgeFontTests: XCTestCase {

    /// ForgeSwift/Fonts, located from this file (Tests/ForgeCoreTests/…).
    private static let fontsDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // ForgeCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // ForgeCore
        .deletingLastPathComponent()  // ForgeSwift
        .appendingPathComponent("Fonts", isDirectory: true)

    override class func setUp() {
        super.setUp()
        // Under `swift test` (no host app) Bundle.main has no fonts, so
        // register straight from the source tree. Inside the app-hosted run
        // they are already registered; the duplicate call is harmless.
        for face in ForgeFont.Face.allCases {
            let url = fontsDirectory.appendingPathComponent("\(face.rawValue).ttf")
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    func testEveryFaceShipsAsAResource() {
        for face in ForgeFont.Face.allCases {
            let url = Self.fontsDirectory.appendingPathComponent("\(face.rawValue).ttf")
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: url.path),
                "missing font file: \(face.rawValue).ttf in ForgeSwift/Fonts"
            )
        }
    }

    func testRegistrationResolvesEveryFaceByPostScriptName() {
        // Triggers lazy registration; the meaningful check is the name
        // resolution below — an unregistered name would fall back to a
        // system font with a different PostScript name.
        _ = ForgeFont.registerIfNeeded()
        for face in ForgeFont.Face.allCases {
            // CTFontCreateWithName falls back to a system font for an
            // unknown name, so a mismatched PostScript name fails here.
            let resolved = CTFontCreateWithName(face.rawValue as CFString, 17, nil)
            XCTAssertEqual(
                CTFontCopyPostScriptName(resolved) as String,
                face.rawValue,
                "registered face \(face.rawValue) did not resolve by that name"
            )
        }
    }

    func testSerifFacesResolveSeparately() {
        _ = ForgeFont.registerIfNeeded()
        let regular = CTFontCopyPostScriptName(
            CTFontCreateWithName("InstrumentSerif-Regular" as CFString, 17, nil)
        ) as String
        let italic = CTFontCopyPostScriptName(
            CTFontCreateWithName("InstrumentSerif-Italic" as CFString, 17, nil)
        ) as String
        XCTAssertEqual(regular, "InstrumentSerif-Regular")
        XCTAssertEqual(italic, "InstrumentSerif-Italic")
    }

    /// The Swift family constants must agree with the face names they
    /// describe: every sans face is a `Geist-*` file and every serif face
    /// an `InstrumentSerif-*` file.
    func testFamilyConstantsMatchFaceNames() {
        XCTAssertEqual(ForgeFont.sansFamily, "Geist")
        XCTAssertEqual(ForgeFont.serifFamily, "Instrument Serif")
        for face in ForgeFont.Face.allCases {
            switch face {
            case .serif, .serifItalic:
                XCTAssertTrue(face.rawValue.hasPrefix("InstrumentSerif"))
            default:
                XCTAssertTrue(face.rawValue.hasPrefix("Geist"))
            }
        }
    }

    /// Bold Text steps each Geist face one weight heavier, like system fonts;
    /// the single-weight serif stays as it is.
    func testBoldTextStepsFacesHeavier() {
        XCTAssertEqual(ForgeFont.face(for: .light, boldText: true), .medium)
        XCTAssertEqual(ForgeFont.face(for: .regular, boldText: true), .semibold)
        XCTAssertEqual(ForgeFont.face(for: .medium, boldText: true), .bold)
        XCTAssertEqual(ForgeFont.face(for: .semibold, boldText: true), .bold)
        XCTAssertEqual(ForgeFont.face(for: .bold, boldText: true), .bold)
        for weight: Font.Weight in [.light, .regular, .medium, .semibold, .bold] {
            XCTAssertEqual(ForgeFont.face(for: weight, boldText: false), ForgeFont.face(for: weight))
        }
    }

    /// The app draws San Francisco. Display roles shrink to 80% because the
    /// old serif sizes were set ~25% large for Instrument Serif's x-height.
    func testAppDrawsSanFrancisco() {
        XCTAssertTrue(ForgeFont.usesSystemFace)
        XCTAssertEqual(ForgeFont.displayScale, 0.8)
        XCTAssertEqual((34 * 1.25 * ForgeFont.displayScale).rounded(), 34)
    }

    #if canImport(UIKit) && !os(watchOS)
    /// Custom sizes scale with Dynamic Type through UIFontMetrics, never down
    /// to nothing.
    func testSystemSizesScaleFromTheirStyle() {
        for style: Font.TextStyle in [.largeTitle, .title, .headline, .body, .caption] {
            XCTAssertGreaterThan(ForgeFont.scaledSize(15, relativeTo: style), 0)
        }
    }
    #endif
}
