import SwiftUI
import ForgeCore

/// True when last night's sleep was actually recorded. Without it,
/// `readiness.sleepQuality` is a fallback (HRV / resting HR, or the local
/// calculator's floor), not a sleep measurement, so no surface should show
/// or speak it as one.
@MainActor
func lastNightSleepMeasured(store: AppStore) -> Bool {
    SleepData.lastNight(in: store.health.sleepData) != nil || store.health.dailyMetrics.totalSleep > 0
}

@MainActor
func readinessWhyCopy(store: AppStore) -> String {
    var bits: [String] = []
    let r = store.health.readiness
    guard r.hasScore else {
        return "Nothing measured yet. Readiness needs last night's sleep, HRV or resting heart rate from Apple Health."
    }
    // With no night measured, sleepQuality falls back to the HRV / resting-HR
    // score, so a sleep sentence would describe sleep nobody recorded.
    let sleepMeasured = lastNightSleepMeasured(store: store)
    if sleepMeasured, r.sleepQuality < 55 {
        bits.append("Sleep quality is dragging the score")
    } else if sleepMeasured, r.sleepQuality >= 80 {
        bits.append("Sleep looks supportive")
    }
    if r.recoveryScore < 55 {
        bits.append("overnight markers are soft")
    } else if r.recoveryScore >= 80 {
        bits.append("overnight markers look solid")
    }
    if r.stressLevel >= 65 {
        bits.append("stress is elevated")
    }
    if r.energyBank < 50 {
        bits.append("energy bank is low")
    }
    let cycle = MenstrualHealthStore.shared
    if cycle.settings.enabled, cycle.settings.shareWithAria, cycle.snapshot.recommendRecoveryBias {
        bits.append("cycle phase suggests an easier day")
    }
    if bits.isEmpty {
        return sleepMeasured
            ? "Sleep, overnight markers, stress, and energy are in balance. This isn’t one sensor — it’s how today looks together."
            : "Overnight markers, stress, and energy are in balance. No sleep recorded for last night."
    }
    let joined = bits.joined(separator: "; ")
    return joined.prefix(1).uppercased() + joined.dropFirst() + "."
}

/// Cycle already lives on a chip. Don't repeat " · Follicular" in the title.
func displaySessionName(_ name: String) -> String {
    let suffixes = ["Menstruation", "Follicular", "Fertile", "Ovulation", "Luteal"]
    for suffix in suffixes {
        let mark = " · \(suffix)"
        if name.hasSuffix(mark) {
            return String(name.dropLast(mark.count))
        }
    }
    return name
}

/// Home's own readiness palette and vocabulary.
///
/// Cuts, hex, and Peak / Good / Fair / Low labels come from
/// `shared/readiness.json` via `HomeReadinessTokens`. ForgeCore
/// `ReadinessBand` uses the same words.
enum HomeReadiness {
    static func color(_ score: Int) -> Color {
        Color(hex: HomeReadinessTokens.hex(for: score))
    }

    static func label(_ score: Int) -> String {
        HomeReadinessTokens.label(for: score)
    }

    /// Spoken band — same cuts as `label`, written for VoiceOver.
    static func voiceOverLabel(_ score: Int) -> String {
        "Readiness \(score) out of 100, \(label(score))"
    }
}

/// Friend-coach strings for the Home primary action. Never "recovery week"
/// or "recovery-first" — those are banned product copy.
/// Identity + competence: you're someone who trains. Energy-aware when low.
enum HomeCoachCopy {
    static let easySessionTitle = "Easy session"
    static let easyDayGuidance = "Easy day — keep the structure, skip the intensity."
    static let easyDayLow = "You're running a bit low. A lighter win still counts."
    static let nextNow = "Do this now"
    static let lighterWin = "A lighter win"

    static func pulledBack(score: Int) -> String {
        "You're at \(score)%. This session is already pulled back — still a real session."
    }

    static func nextNowEyebrow(isLighter: Bool) -> String {
        isLighter ? lighterWin : nextNow
    }

    static let bannedPhrases = ["recovery-first", "recovery week", "Adaptive Recovery"]
}

/// Lifestyle deep-links Home and ARIA already send. Kept here so tests can
/// lock "At Home" / tomorrow without spinning the whole Lifestyle view.
enum LifestyleDeepLink {
    static func segment(from raw: String) -> LifestyleSegment? {
        switch raw.lowercased() {
        case "nutrition": return .nutrition
        case "restaurants", "meals", "food", "places", "map", "eatingout", "eating-out", "takeout": return .restaurants
        case "treats", "treat", "dessert", "desserts", "sweettooth", "sweet-tooth": return .treats
        case "wellbeing", "wellness": return .wellbeing
        case "ai", "aioptimization", "optimize": return .aiOptimization
        case "lifetime", "aging", "heart", "cardio", "metabolic", "glucose", "stelo":
            return .lifetime
        case "cook", "cooking", "homecooking": return .homeCooking
        case "home", "athome", "at-home", "tomorrow":
            return .wellbeing
        default: return LifestyleSegment(rawValue: Int(raw) ?? -1)
        }
    }
}

@MainActor
func homeStatusLine(store: AppStore) -> String {
    let score = store.health.readiness.overall
    guard store.health.readiness.hasScore else {
        return "No readiness score yet. It needs last night's sleep or a heart reading."
    }
    switch score {
    case 85...: return "You’re at \(score). You look ready."
    case 70..<85: return "You’re at \(score). A solid session fits."
    case 50..<70: return "You’re at \(score). Train smart, not maximal."
    default: return "You’re at \(score). A lighter win still makes you someone who showed up."
    }
}
