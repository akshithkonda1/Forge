import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import ForgeCore

final class SafeRoundingTests: XCTestCase {
    func testOrdinaryValuesRoundToNearest() {
        XCTAssertEqual(7.4.forgeRoundedInt, 7)
        XCTAssertEqual(7.5.forgeRoundedInt, 8)
        XCTAssertEqual((-2.6).forgeRoundedInt, -3)
        XCTAssertEqual(0.0.forgeRoundedInt, 0)
    }

    func testNonFiniteValuesReadAsZeroInsteadOfCrashing() {
        XCTAssertEqual(Double.nan.forgeRoundedInt, 0)
        XCTAssertEqual(Double.infinity.forgeRoundedInt, 0)
        XCTAssertEqual((-Double.infinity).forgeRoundedInt, 0)
        XCTAssertEqual((0.0 / 0.0).forgeRoundedInt, 0)
    }

    func testHugeValuesAreClampedNotTrapped() {
        XCTAssertEqual(1e30.forgeRoundedInt, Int.max)
        XCTAssertEqual((-1e30).forgeRoundedInt, Int.min)
    }

    func testPercentIsKeptWithinZeroToAHundred() {
        XCTAssertEqual(0.456.forgePercent, 46)
        XCTAssertEqual(1.7.forgePercent, 100)
        XCTAssertEqual((-0.2).forgePercent, 0)
        XCTAssertEqual(Double.nan.forgePercent, 0)
    }

    func testFloatAndGeometryValuesBehaveTheSame() {
        XCTAssertEqual(Float(2.5).forgeRoundedInt, 3)
        XCTAssertEqual(Float.nan.forgeRoundedInt, 0)
        #if canImport(CoreGraphics)
        XCTAssertEqual(CGFloat(9.6).forgeRoundedInt, 10)
        XCTAssertEqual(CGFloat.infinity.forgeRoundedInt, 0)
        #endif
    }

    func testTruncationTowardZeroMatchesIntCastForOrdinaryValues() {
        XCTAssertEqual(7.9.forgeTruncatedInt, 7)
        XCTAssertEqual((-2.9).forgeTruncatedInt, -2)
        XCTAssertEqual(0.0.forgeTruncatedInt, 0)
        XCTAssertEqual(450.0.forgeTruncatedInt, 450)
    }

    func testTruncationReadsNonFiniteAsZeroInsteadOfCrashing() {
        XCTAssertEqual(Double.nan.forgeTruncatedInt, 0)
        XCTAssertEqual(Double.infinity.forgeTruncatedInt, 0)
        XCTAssertEqual((-Double.infinity).forgeTruncatedInt, 0)
        XCTAssertEqual((0.0 / 0.0).forgeTruncatedInt, 0)
    }

    func testTruncationClampsHugeValues() {
        XCTAssertEqual(1e30.forgeTruncatedInt, Int.max)
        XCTAssertEqual((-1e30).forgeTruncatedInt, Int.min)
    }
}
