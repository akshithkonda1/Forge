import XCTest
@testable import ForgeCore

final class ForgePluralTests: XCTestCase {
    func testOneIsSingularEverythingElsePlural() {
        XCTAssertEqual(ForgePlural.count(1, "day"), "1 day")
        XCTAssertEqual(ForgePlural.count(0, "day"), "0 days")
        XCTAssertEqual(ForgePlural.count(2, "day"), "2 days")
    }

    func testIrregularPlural() {
        XCTAssertEqual(ForgePlural.count(1, "person", plural: "people"), "1 person")
        XCTAssertEqual(ForgePlural.count(4, "person", plural: "people"), "4 people")
    }

    func testSignIgnoredForTheForm() {
        XCTAssertEqual(ForgePlural.count(-1, "day"), "-1 day")
        XCTAssertEqual(ForgePlural.count(-3, "day"), "-3 days")
    }

    func testMultiWordNoun() {
        XCTAssertEqual(ForgePlural.count(1, "new PR"), "1 new PR")
        XCTAssertEqual(ForgePlural.count(5, "new PR"), "5 new PRs")
    }
}
