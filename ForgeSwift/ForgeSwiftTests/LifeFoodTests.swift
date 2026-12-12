import XCTest
@testable import ForgeSwift

/// Life's food segments: Cooking, Eating out and Treats. Every option must have
/// something behind it, curated rules must hold for every recipe they admit,
/// and ARIA's pick must fit what is left today (or say plainly that nothing does).
final class LifeFoodTests: XCTestCase {

    // MARK: Treats catalog

    func testTreatsAreDessertsWithRealisticNumbers() {
        XCTAssertGreaterThanOrEqual(HomeTreats.all.count, 8)
        XCTAssertEqual(Set(HomeTreats.all.map(\.id)).count, HomeTreats.all.count, "treat ids must be unique")
        for treat in HomeTreats.all {
            XCTAssertEqual(treat.course, .dessert, treat.name)
            XCTAssertTrue(treat.id.hasPrefix("treat."), treat.name)
            XCTAssertGreaterThan(treat.calories, 50, treat.name)
            XCTAssertLessThan(treat.calories, 700, treat.name)
            XCTAssertFalse(treat.steps.isEmpty, treat.name)
            XCTAssertGreaterThan(treat.servings, 0, treat.name)
        }
        XCTAssertTrue(HomeTreats.dateNightIDs.isSubset(of: Set(HomeTreats.all.map(\.id))))
    }

    func testEveryTreatOptionHasTreats() {
        for option in TreatOption.allCases {
            XCTAssertFalse(HomeTreats.all.filter { option.matches($0) }.isEmpty, option.label)
        }
        for treat in HomeTreats.all where TreatOption.light.matches(treat) {
            XCTAssertLessThanOrEqual(treat.calories, TreatOption.lightKcal, treat.name)
        }
    }

    // MARK: Cooking

    func testDessertsStayOutOfCooking() {
        XCTAssertFalse(HomeCookedMeals.all.contains { $0.course == .dessert })
        XCTAssertFalse(MealCourse.mains.contains(.dessert))
    }

    func testEveryCookingOptionHasMeals() {
        for option in CookingOption.allCases {
            XCTAssertFalse(HomeCookedMeals.all.filter { option.matches($0) }.isEmpty, option.label)
        }
    }

    func testDateNightMainsAreOccasionDinners() {
        let dates = HomeCookedMeals.all.filter { CookingOption.dateNight.matches($0) }
        XCTAssertGreaterThan(dates.count, 20)
        for meal in dates {
            XCTAssertEqual(meal.course, .dinner, meal.name)
            XCTAssertFalse(FoodOccasions.weeknightMethods.contains(meal.method), meal.name)
            XCTAssertTrue(FoodOccasions.dateNightProteins.contains(meal.components[0].item.key), meal.name)
        }
    }

    // MARK: ARIA's pick

    func testTreatPickFitsWhatIsLeft() throws {
        let pick = try XCTUnwrap(AriaFoodPicker.pick(
            from: HomeTreats.all, kcalLeft: 250, proteinGap: 0, ranking: .lightness, dayIndex: 3
        ))
        XCTAssertLessThanOrEqual(pick.meal.calories, 250)
        XCTAssertTrue(pick.reason.contains("250"), pick.reason)
    }

    func testPickIsStableWithinADay() {
        let first = AriaFoodPicker.pick(from: HomeCookedMeals.all, kcalLeft: 800, proteinGap: 40, ranking: .protein, dayIndex: 10)
        let again = AriaFoodPicker.pick(from: HomeCookedMeals.all, kcalLeft: 800, proteinGap: 40, ranking: .protein, dayIndex: 10)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, again)
    }

    func testBigProteinGapPicksFromTheMostProtein() throws {
        let fitting = HomeCookedMeals.all.filter { $0.calories <= 900 }
        let topFive = Set(fitting.sorted { ($1.protein, $0.id) < ($0.protein, $1.id) }.prefix(5).map(\.id))
        for day in 0..<7 {
            let pick = try XCTUnwrap(AriaFoodPicker.pick(
                from: HomeCookedMeals.all, kcalLeft: 900, proteinGap: 50, ranking: .protein, dayIndex: day
            ))
            XCTAssertTrue(topFive.contains(pick.meal.id), pick.meal.name)
            XCTAssertLessThanOrEqual(pick.meal.calories, 900)
        }
    }

    func testNothingFitsSaysSoAndOffersTheLightest() throws {
        for kcalLeft in [20, 0, -150] {
            let pick = try XCTUnwrap(AriaFoodPicker.pick(
                from: HomeTreats.all, kcalLeft: kcalLeft, proteinGap: 0, ranking: .lightness, dayIndex: 0
            ))
            XCTAssertTrue(pick.reason.hasPrefix("Nothing here fits"), pick.reason)
            XCTAssertEqual(pick.meal.calories, HomeTreats.all.map(\.calories).min())
        }
    }

    func testNoBudgetStillPicksWithoutClaimingToFit() throws {
        let pick = try XCTUnwrap(AriaFoodPicker.pick(
            from: HomeTreats.all, kcalLeft: nil, proteinGap: nil, ranking: .lightness, dayIndex: 1
        ))
        XCTAssertFalse(pick.reason.contains("left"), pick.reason)
        XCTAssertNil(AriaFoodPicker.pick(from: [], kcalLeft: 500, proteinGap: 0, ranking: .protein, dayIndex: 0))
    }

    func testCourseFollowsTheClock() {
        XCTAssertEqual(AriaFoodPicker.course(forHour: 7), .breakfast)
        XCTAssertEqual(AriaFoodPicker.course(forHour: 13), .lunch)
        XCTAssertEqual(AriaFoodPicker.course(forHour: 19), .dinner)
    }

    // MARK: Segments

    func testRailShowsEverySegmentOnce() {
        XCTAssertEqual(LifestyleSegment.railOrder.count, LifestyleSegment.allCases.count)
        XCTAssertEqual(Set(LifestyleSegment.railOrder), Set(LifestyleSegment.allCases))
    }

    func testSegmentNumbersStayStableForDeepLinks() {
        XCTAssertEqual(LifestyleSegment.aiOptimization.rawValue, 0)
        XCTAssertEqual(LifestyleSegment.homeCooking.rawValue, 1)
        XCTAssertEqual(LifestyleSegment.restaurants.rawValue, 2)
        XCTAssertEqual(LifestyleSegment.wellbeing.rawValue, 5)
        XCTAssertEqual(LifestyleSegment.treats.rawValue, 6)
    }

    func testFoodDeepLinks() {
        XCTAssertEqual(LifestyleDeepLink.segment(from: "treats"), .treats)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "sweet-tooth"), .treats)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "6"), .treats)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "eatingout"), .restaurants)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "takeout"), .restaurants)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "places"), .restaurants)
        XCTAssertEqual(LifestyleDeepLink.segment(from: "cooking"), .homeCooking)
    }

    func testSegmentTitles() {
        XCTAssertEqual(LifestyleSegment.homeCooking.title, "Cooking")
        XCTAssertEqual(LifestyleSegment.restaurants.title, "Eating out")
        XCTAssertEqual(LifestyleSegment.treats.title, "Treats")
        XCTAssertEqual(LifestyleSegment.aiOptimization.title, "Optimize")
        XCTAssertEqual(LifestyleSegment.lifetime.title, "Lifetime")
    }
}
