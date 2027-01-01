import Foundation
import ForgeCore

/// Personalized lifestyle targets derived from profile + optional user overrides.
struct LifestyleTargets: Equatable {
    let proteinGrams: Int
    let calorieTarget: Int
    let stepTarget: Int
    let sleepHoursTarget: Double
    let waterGlassesTarget: Int
    let activeCalorieTarget: Int

    var fatGrams: Int {
        max(40, (Double(calorieTarget) * 0.25 / 9.0).forgeRoundedInt)
    }

    var carbGrams: Int {
        let remaining = max(0, calorieTarget - (proteinGrams * 4) - (fatGrams * 9))
        return max(80, (Double(remaining) / 4.0).forgeRoundedInt)
    }

    static func resolve(profile: UserProfile, overrides: NutritionPreferences? = nil) -> LifestyleTargets {
        let weightKg = profile.weight ?? 75
        let computed = computedDefaults(profile: profile, weightKg: weightKg)

        return LifestyleTargets(
            proteinGrams: overrides?.proteinGrams ?? computed.proteinGrams,
            calorieTarget: overrides?.calorieTarget ?? computed.calorieTarget,
            stepTarget: overrides?.stepTarget ?? computed.stepTarget,
            sleepHoursTarget: overrides?.sleepHoursTarget ?? computed.sleepHoursTarget,
            waterGlassesTarget: waterGlasses(
                overrides: overrides,
                computed: computed.waterGlassesTarget
            ),
            activeCalorieTarget: overrides?.activeCalorieTarget ?? computed.activeCalorieTarget
        )
    }

    private static func computedDefaults(profile: UserProfile, weightKg: Double) -> LifestyleTargets {
        let bmr = mifflinStJeorBMR(weightKg: weightKg, age: profile.age ?? 30, gender: profile.gender)
        let activityMultiplier: Double = switch profile.experienceLevel {
        case .beginner: 1.45
        case .intermediate: 1.55
        case .advanced, .elite: 1.65
        }
        let goalFactor: Double = {
            if profile.fitnessGoals.contains(.loseFat) { return 0.88 }
            if profile.fitnessGoals.contains(.buildMuscle) || profile.fitnessGoals.contains(.athleticPerformance) { return 1.08 }
            return 1.0
        }()
        let calories = (bmr * activityMultiplier * goalFactor).forgeRoundedInt

        let proteinPerKg: Double = {
            if profile.fitnessGoals.contains(.buildMuscle) || profile.fitnessGoals.contains(.athleticPerformance) { return 1.0 }
            if profile.fitnessGoals.contains(.loseFat) { return 0.95 }
            return 0.8
        }()
        let protein = (weightKg * proteinPerKg).forgeRoundedInt

        let steps: Int = switch profile.experienceLevel {
        case .beginner: 8_000
        case .intermediate: 10_000
        case .advanced, .elite: 12_000
        }

        return LifestyleTargets(
            proteinGrams: max(protein, 100),
            calorieTarget: max(calories, 1_800),
            stepTarget: steps,
            sleepHoursTarget: 8.0,
            waterGlassesTarget: max(4, Int(HydrationEngine.glasses(
                fromMilliliters: HydrationEngine.targetMilliliters(weightKilograms: weightKg)
            ).rounded())),
            activeCalorieTarget: 600
        )
    }

    /// Millilitres the person asked for, else the estimated need.
    static func hydrationMilliliters(
        profile: UserProfile,
        overrides: NutritionPreferences? = nil,
        activeCalories: Double = 0,
        cycle: HydrationEngine.CycleAdjustment = .none
    ) -> Double {
        let suggested = HydrationEngine.targetMilliliters(
            weightKilograms: profile.weight,
            activeCalories: activeCalories,
            cycle: cycle
        )
        let userGoal = overrides?.hydrationTargetMl
            ?? overrides?.waterGlassesTarget.map { HydrationEngine.milliliters(fromGlasses: Double($0)) }
        return HydrationEngine.resolvedTargetMilliliters(userGoal: userGoal, suggested: suggested)
    }

    private static func waterGlasses(
        overrides: NutritionPreferences?,
        computed: Int
    ) -> Int {
        if let ml = overrides?.hydrationTargetMl {
            return max(4, (HydrationEngine.glasses(fromMilliliters: ml)).forgeRoundedInt)
        }
        return overrides?.waterGlassesTarget ?? computed
    }

    private static func mifflinStJeorBMR(weightKg: Double, age: Int, gender: Gender) -> Double {
        let base = 10 * weightKg + 6.25 * 175 - 5 * Double(age)
        switch gender {
        case .male: return base + 5
        case .female: return base - 161
        default: return base - 78
        }
    }
}

struct NutritionPreferences: Codable, Equatable {
    var proteinGrams: Int?
    var calorieTarget: Int?
    var stepTarget: Int?
    var sleepHoursTarget: Double?
    var waterGlassesTarget: Int?
    /// Daily water goal in millilitres. Wins over `waterGlassesTarget` when both are set.
    var hydrationTargetMl: Double?
    var activeCalorieTarget: Int?
}