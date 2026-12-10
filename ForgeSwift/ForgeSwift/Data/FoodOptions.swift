import Foundation

/// One option chip on a Life food segment.
protocol FoodOption: CaseIterable, Identifiable, Hashable where AllCases: RandomAccessCollection {
    var label: String { get }
    var icon: String { get }
    func matches(_ meal: HomeMeal) -> Bool
}

/// Options on Cooking. Each is a rule over data the recipe already carries, or a
/// curated rule (`FoodOccasions`), so an option never claims a recipe it doesn't fit.
enum CookingOption: String, CaseIterable, FoodOption {
    case all, quick, dateNight, mealPrep

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All"
        case .quick: return "Quick"
        case .dateNight: return "Date night"
        case .mealPrep: return "Meal prep"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .quick: return "timer"
        case .dateNight: return "heart.fill"
        case .mealPrep: return "shippingbox.fill"
        }
    }

    func matches(_ meal: HomeMeal) -> Bool {
        switch self {
        case .all: return true
        case .quick: return meal.tags.contains(.quick)
        case .dateNight: return FoodOccasions.isDateNight(meal)
        case .mealPrep: return meal.tags.contains(.mealPrep)
        }
    }
}

/// Options on Treats.
enum TreatOption: String, CaseIterable, FoodOption {
    case all, light, noBake, dateNight

    static let lightKcal = 200

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All"
        case .light: return "Under \(Self.lightKcal) kcal"
        case .noBake: return "No-bake"
        case .dateNight: return "Date night"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .light: return "leaf.fill"
        case .noBake: return "snowflake"
        case .dateNight: return "heart.fill"
        }
    }

    func matches(_ meal: HomeMeal) -> Bool {
        switch self {
        case .all: return true
        case .light: return meal.calories <= Self.lightKcal
        case .noBake: return meal.method == .noBake
        case .dateNight: return FoodOccasions.isDateNight(meal)
        }
    }
}

/// Curated occasion rules.
enum FoodOccasions {
    /// Proteins people cook for an occasion rather than a weeknight.
    static let dateNightProteins: Set<String> = ["sirloin", "lamb", "salmon", "scallops", "shrimp", "mussels"]

    /// Weeknight formats that don't read as a date, whatever the protein.
    static let weeknightMethods: Set<CookMethod> = [.slowCooker, .chili, .congee, .porridge, .wrap, .hash, .bowl, .taco]

    static func isDateNight(_ meal: HomeMeal) -> Bool {
        if meal.course == .dessert { return HomeTreats.dateNightIDs.contains(meal.id) }
        guard meal.course == .dinner, !weeknightMethods.contains(meal.method) else { return false }
        // The protein is always the first component of a generated meal.
        guard let protein = meal.components.first?.item.key else { return false }
        return dateNightProteins.contains(protein)
    }
}

/// ARIA's one pick for a food segment, with the reason in plain words.
struct FoodPick: Equatable {
    let meal: HomeMeal
    let reason: String
}

/// Picks one recipe from what is left today: calories and protein from the
/// user's targets and intake (the same numbers ARIA coaches nutrition from).
/// Deterministic for a given day, so the pick doesn't reshuffle on every
/// render, and it changes day to day.
enum AriaFoodPicker {
    enum Ranking {
        /// Mains: the most protein that fits, or the best protein per calorie.
        case protein
        /// Treats: the lightest that fits.
        case lightness
    }

    /// The course people expect at this hour.
    static func course(forHour hour: Int) -> MealCourse {
        if hour < 11 { return .breakfast }
        if hour < 16 { return .lunch }
        return .dinner
    }

    /// Protein gap large enough to rank by grams rather than density.
    static let bigProteinGap = 20

    static func pick(
        from meals: [HomeMeal],
        kcalLeft: Int?,
        proteinGap: Int?,
        ranking: Ranking,
        dayIndex: Int
    ) -> FoodPick? {
        guard !meals.isEmpty else { return nil }
        let budget = kcalLeft.map { max($0, 0) }
        let fitting = budget.map { limit in meals.filter { $0.calories <= limit } } ?? meals

        guard !fitting.isEmpty else {
            // Nothing fits what's left: say so, and offer the lightest.
            guard let lightest = meals.min(by: { ($0.calories, $0.id) < ($1.calories, $1.id) }) else { return nil }
            return FoodPick(meal: lightest, reason: "Nothing here fits what's left today. This is the lightest, at \(lightest.calories) kcal.")
        }

        let gap = max(proteinGap ?? 0, 0)
        let ranked: [HomeMeal]
        switch ranking {
        case .lightness:
            ranked = fitting.sorted { ($0.calories, $0.id) < ($1.calories, $1.id) }
        case .protein where gap >= bigProteinGap:
            ranked = fitting.sorted { ($1.protein, $0.id) < ($0.protein, $1.id) }
        case .protein:
            ranked = fitting.sorted { ($1.proteinDensity, $0.id) < ($0.proteinDensity, $1.id) }
        }
        let shortlist = Array(ranked.prefix(5))
        let index = ((dayIndex % shortlist.count) + shortlist.count) % shortlist.count
        let meal = shortlist[index]
        return FoodPick(meal: meal, reason: reason(for: meal, kcalLeft: budget, proteinGap: gap, ranking: ranking))
    }

    static func reason(for meal: HomeMeal, kcalLeft: Int?, proteinGap: Int, ranking: Ranking) -> String {
        switch ranking {
        case .lightness:
            guard let kcalLeft else { return "\(meal.calories) kcal, made in \(meal.minutes) min." }
            return "\(meal.calories) kcal, so it fits the \(kcalLeft) kcal you have left today."
        case .protein:
            guard let kcalLeft else { return "\(meal.protein) g protein in \(meal.minutes) min." }
            if proteinGap >= bigProteinGap {
                return "Fits the \(kcalLeft) kcal you have left and adds \(meal.protein) g toward the \(proteinGap) g protein you still need."
            }
            return "Fits the \(kcalLeft) kcal you have left, with \(meal.protein) g protein."
        }
    }

    /// Today's position in the era, for a pick that's stable all day.
    static func dayIndex(for date: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.ordinality(of: .day, in: .era, for: date) ?? 0
    }
}
