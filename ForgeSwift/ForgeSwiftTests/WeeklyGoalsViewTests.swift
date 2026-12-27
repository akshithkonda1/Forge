import XCTest
import ForgeCore
@testable import ForgeSwift

final class WeeklyGoalsViewTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let suite = "weekly-goals-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testNothingSavedMeansNoGoals() {
        XCTAssertTrue(WeeklyGoalStore.load(from: freshDefaults()).isEmpty)
    }

    func testGoalsRoundTripThroughTheStore() {
        let defaults = freshDefaults()
        WeeklyGoalStore.save(WeeklyGoals(sessions: 3, minutes: 150), to: defaults)
        XCTAssertEqual(WeeklyGoalStore.load(from: defaults), WeeklyGoals(sessions: 3, minutes: 150))
    }

    func testOutOfRangeSavedValuesAreClampedOnLoad() throws {
        let defaults = freshDefaults()
        defaults.set(Data(#"{"sessions":99,"minutes":-5}"#.utf8), forKey: WeeklyGoalStore.key)
        XCTAssertEqual(WeeklyGoalStore.load(from: defaults), WeeklyGoals(sessions: 7, minutes: 0))
    }

    func testAnUnreadableSavedValueMeansNoGoals() {
        let defaults = freshDefaults()
        defaults.set(Data("not json".utf8), forKey: WeeklyGoalStore.key)
        XCTAssertTrue(WeeklyGoalStore.load(from: defaults).isEmpty)
    }
}
