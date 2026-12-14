import XCTest
@testable import ForgeCore

final class CyclePictureTests: XCTestCase {

    func testThinWristCannotMoveAnLHDay() {
        let picture = CyclePictureMerger.merge([
            CycleSourceVote(kind: "lh_surge", dayInCycle: 14, confidence: 0.9, thick: true, placesDay: true),
            CycleSourceVote(kind: "wrist_temperature", dayInCycle: 20, confidence: 0.2, thick: false, placesDay: false),
            CycleSourceVote(kind: "calendar_minus_luteal", dayInCycle: 14, confidence: 0.45, thick: false, placesDay: true),
        ])
        XCTAssertEqual(picture.ovulationDay, 14)
        XCTAssertEqual(picture.method, "lh_surge")
        XCTAssertTrue(picture.thin.contains("wrist_temperature"))
        XCTAssertTrue(picture.combinedStreamThick)
        XCTAssertTrue(picture.canRaiseLoad)
    }

    func testMissingSourceDoesNotEraseAThickOne() {
        let picture = CyclePictureMerger.merge([
            CycleSourceVote(kind: "bbt_shift", dayInCycle: 15, confidence: 0.8, thick: true, placesDay: true),
        ])
        XCTAssertEqual(picture.ovulationDay, 15)
        XCTAssertEqual(picture.method, "bbt_shift")
        XCTAssertTrue(picture.missing.contains("lh_surge"))
        XCTAssertTrue(picture.missing.contains("wrist_temperature"))
        XCTAssertTrue(picture.canRaiseLoad)
    }

    func testDisagreeingThickSourceDoesNotReplaceTheStrongerDay() {
        let picture = CyclePictureMerger.merge([
            CycleSourceVote(kind: "lh_surge", dayInCycle: 14, confidence: 0.9, thick: true, placesDay: true),
            CycleSourceVote(kind: "bbt_shift", dayInCycle: 19, confidence: 0.8, thick: true, placesDay: true),
        ])
        XCTAssertEqual(picture.ovulationDay, 14)
        XCTAssertEqual(picture.method, "lh_surge")
        XCTAssertEqual(picture.disagreed, ["bbt_shift"])
        XCTAssertLessThan(picture.confidence, 0.9)
    }

    func testAgreeingThickSourcesBlend() {
        let picture = CyclePictureMerger.merge([
            CycleSourceVote(kind: "lh_surge", dayInCycle: 14, confidence: 0.9, thick: true, placesDay: true),
            CycleSourceVote(kind: "bbt_shift", dayInCycle: 15, confidence: 0.8, thick: true, placesDay: true),
        ])
        XCTAssertEqual(picture.ovulationDay, 14)
        XCTAssertEqual(picture.method, "lh_surge+bbt_shift")
        XCTAssertTrue(picture.disagreed.isEmpty)
    }

    func testThinStreamCannotRaiseLoad() {
        let picture = CyclePictureMerger.merge([
            CycleSourceVote(kind: "wrist_temperature", confidence: 0.2, thick: false, placesDay: false),
            CycleSourceVote(kind: "calendar_minus_luteal", dayInCycle: 14, confidence: 0.45, thick: false, placesDay: true),
        ])
        XCTAssertEqual(picture.method, "calendar_minus_luteal")
        XCTAssertEqual(picture.physiologySignal, "thin")
        XCTAssertFalse(picture.combinedStreamThick)
        XCTAssertFalse(picture.canRaiseLoad)
        XCTAssertTrue(picture.insight.localizedCaseInsensitiveContains("enough nights"))
    }

    func testKindIsTheDefaultSurfaceAndHidesFertileLanguage() {
        XCTAssertEqual(CycleSurfacePolicy.discretion(raw: nil), "kind")
        XCTAssertEqual(CycleSurfacePolicy.discretion(raw: ""), "kind")
        let kind = CycleSurfacePolicy.presentation(
            discretion: "kind",
            phase: "fertileWindow",
            daysUntilPeriod: 2,
            lifeStage: "cycling",
            lockSafeLine: "Take it easy"
        )
        XCTAssertEqual(kind.title, "Take it easy")
        XCTAssertFalse(kind.showsFertileLanguage)
        XCTAssertFalse(kind.showsDayCount)
        XCTAssertNil(kind.detail)
        XCTAssertFalse(CycleSurfacePolicy.allowsLiveActivity(discretion: "kind", lifeStage: "cycling", phase: "ovulation"))
        XCTAssertFalse(CycleSurfacePolicy.allowsLiveActivity(discretion: "clinical", lifeStage: "pregnant", phase: "ovulation"))
        XCTAssertTrue(CycleSurfacePolicy.allowsLiveActivity(discretion: "clinical", lifeStage: "cycling", phase: "ovulation"))
        let pregnant = CycleSurfacePolicy.presentation(
            discretion: "clinical",
            phase: "ovulation",
            daysUntilPeriod: 3,
            lifeStage: "pregnant",
            lockSafeLine: nil
        )
        XCTAssertEqual(pregnant.title, "Pregnant")
        XCTAssertFalse(pregnant.showsFertileLanguage)
        XCTAssertEqual(
            CycleSurfacePolicy.sharedLifeStage(trackingEnabled: true, discretion: "clinical", lifeStage: "pregnant"),
            "pregnant"
        )
        XCTAssertNil(CycleSurfacePolicy.sharedLifeStage(trackingEnabled: true, discretion: "kind", lifeStage: "pregnant"))
        XCTAssertNil(CycleSurfacePolicy.sharedLifeStage(trackingEnabled: true, discretion: "stealth", lifeStage: "menopause"))
        XCTAssertNil(CycleSurfacePolicy.sharedLifeStage(trackingEnabled: false, discretion: "clinical", lifeStage: "pregnant"))
        XCTAssertTrue(CycleSurfacePolicy.allowsBleedMark(discretion: "clinical"))
        XCTAssertFalse(CycleSurfacePolicy.allowsBleedMark(discretion: "kind"))
        XCTAssertFalse(CycleSurfacePolicy.allowsBleedMark(discretion: "stealth"))
    }
}
