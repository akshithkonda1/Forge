import Foundation

// MARK: - Decisive lifestyle coach (P0)
//
// Same inputs → same primary action + because… across Day / Tonight / Wake /
// ARIA / glance copy. Lifestyle levers only — never clinical language.

public enum SleepTonightActionKind: String, Codable, Sendable, Equatable {
    case caffeineCutoff
    case earlierWindDown
    case windDown
    case protectWindow
}

/// One evening recommendation. Surfaces shrink wording; meaning must not diverge.
public struct SleepTonightDecision: Equatable, Sendable {
    public var primary: SleepTonightActionKind
    public var actionTitle: String
    public var because: String
    /// Day receipt / Tonight hero: "Action · because…"
    public var receiptLine: String
    /// Lock Screen / widget glance (shorter).
    public var glanceLine: String
    /// Chat opener sent as the person's own message (Ask / Walk it with ARIA).
    /// Written in their voice, quoting the receipt — never an instruction to
    /// ARIA, because `openChat` auto-sends it into the visible transcript.
    public var ariaLine: String
    /// Home / Watch briefing beat in ARIA's voice (decisive, lifestyle).
    public var briefingBeat: String
    /// Morning-card action chip ARIA owns.
    public var morningAction: String
    public var softerWake: Bool
    public var windDownEarlierMinutes: Double
    /// Sound dock is the only P0 evening payoff.
    public var dockPayoffHint: String
    public var quietWeek: Bool
    /// Notification ids in priority order (≤2 after policy). Empty in quiet week.
    public var preferredNudgeIds: [String]

    /// `because` as a standalone sentence ("Because you felt groggy.") for
    /// notification bodies, where it opens the text.
    public var becauseSentence: String {
        guard let first = because.first else { return "" }
        return first.uppercased() + because.dropFirst() + "."
    }

    /// Lifestyle tag for ARIA context payloads (never medical).
    public var lifestyleTag: String {
        "sleep_tonight:\(primary.rawValue)"
    }

    public static let stretchEarlierThresholdHours = 0.5

    public static func make(
        feeling: SleepFeeling? = nil,
        factors: [SleepFactor] = [],
        shortStretchHours: Double = 0,
        highCognitiveLoad: Bool = false,
        quietWeek: Bool = false,
        lowEnergyDay: Bool = false
    ) -> SleepTonightDecision {
        let factorSet = Set(factors)
        let stretch = max(0, shortStretchHours)
        let softWake = feeling?.prefersSofterWake == true
            || factorSet.contains(.lateWorkout)
            || stretch >= stretchEarlierThresholdHours

        let picked = pickPrimary(
            feeling: feeling,
            factors: factorSet,
            shortStretchHours: stretch,
            highCognitiveLoad: highCognitiveLoad,
            lowEnergyDay: lowEnergyDay
        )

        let earlierMinutes: Double = {
            if softWake || picked.kind == .earlierWindDown {
                return max(feeling?.windDownEarlierMinutes ?? 0, picked.kind == .earlierWindDown ? 15 : 0)
            }
            return feeling?.windDownEarlierMinutes ?? 0
        }()

        let receipt = "\(picked.action) · \(picked.because)"
        let glance: String = {
            if quietWeek {
                return "\(picked.action) · quiet week"
            }
            switch picked.kind {
            case .caffeineCutoff:
                return "No more caffeine · \(picked.because)"
            case .earlierWindDown, .windDown:
                return "\(picked.action) · then sound dock"
            case .protectWindow:
                return picked.action
            }
        }()

        let dock: String = {
            switch picked.kind {
            case .caffeineCutoff:
                return "After cutoff, wind-down lands in the sound dock."
            case .protectWindow:
                return "Same window — sound dock when you're ready."
            case .earlierWindDown, .windDown:
                return "Primary ask done → open the sound dock."
            }
        }()

        let briefing = "ARIA's pick tonight: \(picked.action) — \(picked.because)."
        let morning = "\(picked.action) tonight"
        let aria = [
            "Lock in tonight with me. Your pick was \u{201C}\(receipt)\u{201D}.",
            "Keep it to that one plan and walk me through it.",
            softWake ? "Soften my wake too." : nil,
            "Then point me to the sound dock.",
        ].compactMap { $0 }.joined(separator: " ")

        let nudges: [String] = {
            if quietWeek { return [] }
            switch picked.kind {
            case .caffeineCutoff:
                return [
                    SleepWindDownNotice.caffeineIdentifier,
                    SleepWindDownNotice.phoneIdentifier,
                ]
            case .earlierWindDown, .windDown, .protectWindow:
                return [
                    SleepWindDownNotice.phoneIdentifier,
                    SleepWindDownNotice.caffeineIdentifier,
                ]
            }
        }()

        return SleepTonightDecision(
            primary: picked.kind,
            actionTitle: picked.action,
            because: picked.because,
            receiptLine: receipt,
            glanceLine: glance,
            ariaLine: aria,
            briefingBeat: briefing,
            morningAction: morning,
            softerWake: softWake,
            windDownEarlierMinutes: earlierMinutes,
            dockPayoffHint: dock,
            quietWeek: quietWeek,
            preferredNudgeIds: nudges
        )
    }

    /// Shared builder from phone / Watch App Group signals.
    public static func current(
        feeling: SleepFeeling? = nil,
        shortStretchHours: Double = 0,
        lowEnergyDay: Bool = false,
        defaults: UserDefaults? = UserDefaults(suiteName: WatchSnapshotStore.appGroupID)
    ) -> SleepTonightDecision {
        make(
            feeling: feeling,
            factors: SleepFactorStore.today(defaults: defaults),
            shortStretchHours: shortStretchHours,
            highCognitiveLoad: SleepCognitiveLoad.isHighDay(defaults: defaults),
            quietWeek: SleepNudgePolicy.isQuietWeek(defaults: defaults),
            lowEnergyDay: lowEnergyDay
        )
    }

    private struct Picked {
        var kind: SleepTonightActionKind
        var action: String
        var because: String
    }

    private static func pickPrimary(
        feeling: SleepFeeling?,
        factors: Set<SleepFactor>,
        shortStretchHours: Double,
        highCognitiveLoad: Bool,
        lowEnergyDay: Bool
    ) -> Picked {
        // Caffeine is the highest-leverage early-night depth lever when logged.
        if factors.contains(.lateCaffeine) {
            return Picked(
                kind: .caffeineCutoff,
                action: "No more caffeine today",
                because: "because late caffeine was logged"
            )
        }

        if feeling == .groggy {
            return Picked(
                kind: .earlierWindDown,
                action: "Earlier wind-down",
                because: "because you felt groggy"
            )
        }

        if shortStretchHours >= stretchEarlierThresholdHours {
            let hours = String(format: "%.1f", shortStretchHours)
            return Picked(
                kind: .earlierWindDown,
                action: "Earlier wind-down",
                because: "because of a \(hours)h short stretch"
            )
        }

        if factors.contains(.alcohol) {
            return Picked(
                kind: .earlierWindDown,
                action: "Earlier wind-down",
                because: "because alcohol was logged"
            )
        }

        if factors.contains(.lateWorkout) {
            return Picked(
                kind: .earlierWindDown,
                action: "Earlier wind-down",
                because: "because of a late workout"
            )
        }

        if highCognitiveLoad {
            return Picked(
                kind: .earlierWindDown,
                action: "Earlier wind-down",
                because: "because of a heavy thinking day"
            )
        }

        if lowEnergyDay {
            return Picked(
                kind: .windDown,
                action: "Start wind-down",
                because: "because energy is low today"
            )
        }

        if feeling == .rested {
            return Picked(
                kind: .protectWindow,
                action: "Keep tonight's window",
                because: "because you felt rested"
            )
        }

        if factors.contains(.screens) {
            return Picked(
                kind: .windDown,
                action: "Start wind-down",
                because: "because screens ran late"
            )
        }

        if factors.contains(.stress) {
            return Picked(
                kind: .windDown,
                action: "Start wind-down",
                because: "because it was a stressful day"
            )
        }

        if feeling == .ok {
            return Picked(
                kind: .windDown,
                action: "One clean wind-down",
                because: "because you felt okay"
            )
        }

        return Picked(
            kind: .windDown,
            action: "Start wind-down",
            because: "because tonight protects the first sleep cycle"
        )
    }
}

/// Phone + Watch share today's factor chips via App Group (Watch writes them).
public enum SleepFactorStore: Sendable {
    public static let factorsKey = "forge.watch.context.sleepFactors"
    public static let dayKey = "forge.watch.context.sleepFactorsDay"

    public static func today(
        defaults: UserDefaults? = UserDefaults(suiteName: WatchSnapshotStore.appGroupID),
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [SleepFactor] {
        guard let defaults else { return [] }
        let today = calendar.startOfDay(for: now)
        guard
            let day = defaults.object(forKey: dayKey) as? Date,
            calendar.isDate(day, inSameDayAs: today),
            let data = defaults.data(forKey: factorsKey),
            let factors = try? JSONDecoder().decode([SleepFactor].self, from: data)
        else { return [] }
        return factors
    }
}
