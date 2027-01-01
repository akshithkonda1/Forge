import XCTest
@testable import ForgeSwift

@MainActor
final class HealthKitMealHydrationTests: XCTestCase {
    private let mealsKey = "HealthKitManager.loggedMeals"
    private let dateKey = "HealthKitManager.loggedMealsDate"
    private var savedMeals: Data?
    private var savedDate: Any?
    private var savedLoggedMeals: [MealLog] = []
    private var savedHydrationFinished = false

    override func setUp() {
        super.setUp()
        savedMeals = UserDefaults.standard.data(forKey: mealsKey)
        savedDate = UserDefaults.standard.object(forKey: dateKey)
        savedLoggedMeals = HealthKitManager.shared.loggedMeals
        savedHydrationFinished = HealthKitManager.shared.mealsHydrationFinished
        UserDefaults.standard.removeObject(forKey: mealsKey)
        UserDefaults.standard.removeObject(forKey: dateKey)
        HealthKitManager.shared.loggedMeals = []
        HealthKitManager.shared.mealsHydrationFinished = false
        HealthKitManager.suspendHydrationForTests = nil
        HealthKitManager.mealsBeforeStaleDeleteForTests = nil
    }

    override func tearDown() {
        HealthKitManager.suspendHydrationForTests = nil
        HealthKitManager.mealsBeforeStaleDeleteForTests = nil
        HealthKitManager.shared.loggedMeals = savedLoggedMeals
        HealthKitManager.shared.mealsHydrationFinished = savedHydrationFinished
        if let savedMeals {
            UserDefaults.standard.set(savedMeals, forKey: mealsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: mealsKey)
        }
        if let savedDate {
            UserDefaults.standard.set(savedDate, forKey: dateKey)
        } else {
            UserDefaults.standard.removeObject(forKey: dateKey)
        }
        super.tearDown()
    }

    func testMealLoggedDuringHydrationKeepsEarlierMealsInMemoryAndOnDisk() async throws {
        let earlier = MealLog(name: "Earlier oats", calories: 300, protein: 12, carbs: 40, fat: 8)
        let during = MealLog(name: "Logged during load", calories: 200, protein: 10, carbs: 20, fat: 6)
        let encoded = try JSONEncoder().encode([earlier])
        UserDefaults.standard.set(encoded, forKey: mealsKey)
        UserDefaults.standard.set(Date(), forKey: dateKey)

        let manager = HealthKitManager.shared
        manager.loggedMeals = []
        manager.mealsHydrationFinished = false
        HealthKitManager.suspendHydrationForTests = {
            // Hydration has started and has not merged yet.
            manager.appendMealAndPersistForTests(during)
        }
        defer { HealthKitManager.suspendHydrationForTests = nil }

        await manager.hydratePersistedStateOffMain()

        XCTAssertEqual(Set(manager.loggedMeals.map(\.id)), Set([earlier.id, during.id]))
        let disk = try XCTUnwrap(UserDefaults.standard.data(forKey: mealsKey))
        let persisted = try JSONDecoder().decode([MealLog].self, from: disk)
        XCTAssertEqual(Set(persisted.map(\.id)), Set([earlier.id, during.id]))
    }

    func testStaleMealsDecodeDoesNotDeleteANewerPersist() throws {
        let stale = MealLog(name: "Yesterday", calories: 100, protein: 5, carbs: 10, fat: 2)
        let newer = MealLog(name: "Today", calories: 400, protein: 30, carbs: 35, fat: 12)
        UserDefaults.standard.set(try JSONEncoder().encode([stale]), forKey: mealsKey)
        UserDefaults.standard.set(Date().addingTimeInterval(-86_400), forKey: dateKey)

        HealthKitManager.mealsBeforeStaleDeleteForTests = {
            UserDefaults.standard.set(try! JSONEncoder().encode([newer]), forKey: self.mealsKey)
            UserDefaults.standard.set(Date(), forKey: self.dateKey)
        }
        defer { HealthKitManager.mealsBeforeStaleDeleteForTests = nil }

        _ = HealthKitManager.decodePersistedMeals(mealsKey: mealsKey, dateKey: dateKey)

        let disk = try XCTUnwrap(UserDefaults.standard.data(forKey: mealsKey))
        let persisted = try JSONDecoder().decode([MealLog].self, from: disk)
        XCTAssertEqual(persisted.map(\.id), [newer.id])
    }
}
