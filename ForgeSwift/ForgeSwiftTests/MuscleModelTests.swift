import XCTest
import simd
@testable import ForgeSwift

final class MuscleModelTests: XCTestCase {

    func testEveryPlaceOnTheBodyHasAShape() {
        let places = Set(TargetMuscle.allCases).subtracting([.fullBody, .cardio])
        XCTAssertEqual(BodyRig.drawnMuscles, places)
    }

    func testPrimaryBeatsSecondary() {
        let map = MuscleMap.emphasis(primary: [.chest, .triceps], secondary: [.frontDelts, .triceps])
        XCTAssertEqual(map[.chest], .primary)
        XCTAssertEqual(map[.triceps], .primary)
        XCTAssertEqual(map[.frontDelts], .secondary)
        XCTAssertNil(map[.quads])
    }

    func testFullBodyAndCardioLightTheBigMovers() {
        let full = MuscleMap.emphasis(primary: [.fullBody], secondary: [])
        for muscle: TargetMuscle in [.chest, .quads, .glutes, .lats] {
            XCTAssertEqual(full[muscle], .primary, muscle.rawValue)
        }
        XCTAssertNil(full[.fullBody], "full body is not a place to draw")
        let cardio = MuscleMap.emphasis(primary: [], secondary: [.cardio])
        XCTAssertEqual(cardio[.calves], .secondary)
        XCTAssertNil(cardio[.chest])
    }

    func testEveryCatalogExerciseLightsSomething() {
        for definition in ExerciseLibrary.all {
            let map = MuscleMap.emphasis(primary: definition.primary, secondary: definition.secondary)
            let lit = map.filter { $0.value == .primary && BodyRig.drawnMuscles.contains($0.key) }
            XCTAssertFalse(lit.isEmpty, "\(definition.name) lights no muscle")
        }
    }

    func testSpokenSummaryNamesMainThenAlso() {
        let line = MuscleMap.spokenSummary(primary: [.chest], secondary: [.triceps, .chest])
        XCTAssertTrue(line.hasPrefix("Works Chest."), line)
        XCTAssertTrue(line.contains("Also Triceps."), line)
        XCTAssertFalse(line.contains("Also Chest"), line)
    }

    func testEveryMovementPatternActuallyMoves() {
        for pattern in MovementPattern.allCases {
            let loop = MovementLibrary.loop(pattern: pattern, primary: [.biceps])
            XCTAssertNotEqual(loop.start, loop.end, pattern.rawValue)
            XCTAssertGreaterThan(loop.seconds, 0.3, pattern.rawValue)
            XCTAssertEqual(loop.still, loop.end, "Reduce Motion holds the working position")
        }
    }

    func testIsolationFollowsTheMuscle() {
        let curl = MovementLibrary.loop(pattern: .isolation, primary: [.biceps])
        XCTAssertLessThan(curl.end.angle(.elbow(.left)).x, -1.5, "a curl bends the elbow")
        let raise = MovementLibrary.loop(pattern: .isolation, primary: [.sideDelts])
        XCTAssertGreaterThan(abs(raise.end.angle(.shoulder(.left)).z), 1, "a lateral raise lifts sideways")
        let calf = MovementLibrary.loop(pattern: .isolation, primary: [.calves])
        XCTAssertGreaterThan(calf.end.pelvisShift.y, 0, "a calf raise rises")
    }

    func testBothSidesMirrorAbductionOutward() {
        var pose = BodyPose()
        pose.both(BodyJoint.shoulder, [-1, 0, 0.5])
        XCTAssertEqual(pose.angle(.shoulder(.left)), SIMD3<Float>(-1, 0, 0.5))
        XCTAssertEqual(pose.angle(.shoulder(.right)), SIMD3<Float>(-1, 0, -0.5))
    }

    func testSquatSitsBackAndDown() {
        let squat = MovementLibrary.loop(pattern: .squat, primary: [.quads])
        XCTAssertLessThan(squat.end.pelvisShift.y, -0.3)
        XCTAssertLessThan(squat.end.angle(.hip(.left)).x, -1, "hips flex forward")
        XCTAssertGreaterThan(squat.end.angle(.knee(.left)).x, 1, "knees bend back")
    }
}
