import Foundation

/// One cycle picture from every source Forge already has.
///
/// A thick vote can place the day. A thin or missing vote is recorded and
/// cannot move that day. Workout load may rise only when the combined stream
/// is thick. iPhone, Watch, widget, and Live Activity all call this type.
public struct CycleSourceVote: Equatable, Sendable {
    public var kind: String
    public var dayInCycle: Int?
    public var confidence: Double
    public var thick: Bool
    public var placesDay: Bool
    public var pullsLoad: Bool

    public init(
        kind: String,
        dayInCycle: Int? = nil,
        confidence: Double,
        thick: Bool,
        placesDay: Bool,
        pullsLoad: Bool = false
    ) {
        self.kind = kind
        self.dayInCycle = dayInCycle
        self.confidence = confidence
        self.thick = thick
        self.placesDay = placesDay
        self.pullsLoad = pullsLoad
    }
}

public struct CycleMergedPicture: Equatable, Sendable {
    public var ovulationDay: Int?
    public var method: String
    public var confidence: Double
    public var physiologySignal: String
    public var combinedStreamThick: Bool
    public var canRaiseLoad: Bool
    public var pullsLoad: Bool
    public var used: [String]
    public var thin: [String]
    public var missing: [String]
    public var disagreed: [String]
    public var insight: String
}

public enum CyclePictureMerger {
    /// Sources the picture always accounts for. A kind with no vote is missing.
    public static let trackedSources = [
        "flow", "spotting", "lh_surge", "bbt_shift", "peak_mucus", "symptoms",
        "wrist_temperature", "skin_temperature", "resting_heart_rate", "hrv",
        "healthkit", "calendar_minus_luteal",
    ]

    public static func merge(_ votes: [CycleSourceVote]) -> CycleMergedPicture {
        let present = Set(votes.map(\.kind))
        let missing = trackedSources.filter { !present.contains($0) }
        let thin = votes.filter { !$0.thick && $0.confidence > 0 }.map(\.kind)
        let thickPlacers = votes
            .filter { $0.thick && $0.placesDay && $0.dayInCycle != nil }
            .sorted { $0.confidence > $1.confidence }
        let fallbacks = votes
            .filter { !$0.thick && $0.placesDay && $0.dayInCycle != nil }
            .sorted { $0.confidence > $1.confidence }

        var agreed: [CycleSourceVote] = []
        var disagreed: [CycleSourceVote] = []
        if let anchor = thickPlacers.first, let anchorDay = anchor.dayInCycle {
            agreed = [anchor]
            for other in thickPlacers.dropFirst() {
                let gap = abs((other.dayInCycle ?? anchorDay) - anchorDay)
                if gap <= 2 {
                    agreed.append(other)
                } else {
                    disagreed.append(other)
                }
            }
        }

        let day: Int?
        let method: String
        var confidence: Double
        if !agreed.isEmpty {
            let weight = agreed.reduce(0.0) { $0 + $1.confidence }
            let blended = agreed.reduce(0.0) { partial, vote in
                partial + Double(vote.dayInCycle ?? 0) * vote.confidence
            } / max(weight, 0.01)
            day = blended.forgeRoundedInt
            method = agreed.map(\.kind).joined(separator: "+")
            confidence = agreed.map(\.confidence).max() ?? 0
            if agreed.count > 1 {
                confidence = min(0.95, confidence + 0.03)
            }
            if !disagreed.isEmpty {
                confidence = max(0.2, confidence - 0.12)
            }
        } else if let fallback = fallbacks.first {
            day = fallback.dayInCycle
            method = fallback.kind
            confidence = fallback.confidence
        } else {
            day = nil
            method = "none"
            confidence = 0
        }

        let physiologySignal = signal(for: votes, method: method)
        let timingOrPhysiologyThick = votes.contains {
            $0.thick && ($0.placesDay || $0.pullsLoad || isPhysiology($0.kind))
        }
        let pulls = votes.contains { $0.thick && $0.pullsLoad }
        let canRaise = timingOrPhysiologyThick
            && !pulls
            && confidence >= 0.55
            && !method.contains("calendar")
            && method != "population_fallback"
            && method != "none"
        let used = votes.filter(\.thick).map(\.kind)

        return CycleMergedPicture(
            ovulationDay: day,
            method: method,
            confidence: confidence,
            physiologySignal: physiologySignal,
            combinedStreamThick: timingOrPhysiologyThick,
            canRaiseLoad: canRaise,
            pullsLoad: pulls,
            used: used,
            thin: thin,
            missing: missing,
            disagreed: disagreed.map(\.kind),
            insight: insight(signal: physiologySignal, method: method, thin: thin, disagreed: disagreed.map(\.kind))
        )
    }

    private static func isPhysiology(_ kind: String) -> Bool {
        kind == "wrist_temperature" || kind == "skin_temperature"
            || kind == "resting_heart_rate" || kind == "hrv"
    }

    private static func signal(for votes: [CycleSourceVote], method: String) -> String {
        let wristThick = votes.contains { $0.kind == "wrist_temperature" && $0.thick }
        let skinThick = votes.contains { $0.kind == "skin_temperature" && $0.thick }
        let heartThick = votes.contains { $0.kind == "resting_heart_rate" && $0.thick }
            || votes.contains { $0.kind == "hrv" && $0.thick }
        let physPresent = votes.contains { isPhysiology($0.kind) }
        if method.contains("wrist_temperature") && wristThick { return "wrist_temperature" }
        if method.contains("skin_temperature") && skinThick { return "skin_temperature" }
        if heartThick && !wristThick && !skinThick { return "heart" }
        if wristThick || skinThick || heartThick { return "thick" }
        if physPresent { return "thin" }
        return "none"
    }

    private static func insight(signal: String, method: String, thin: [String], disagreed: [String]) -> String {
        if signal == "wrist_temperature" {
            return "Your sleeping wrist temperature rose and stayed up, so we're using it with the other solid clues. It's a softer clue than a morning temperature or an ovulation test, and it is not birth control."
        }
        if signal == "skin_temperature" {
            return "Your skin temperature rose and stayed up, so we're using it, with less confidence than a morning temperature. It is not birth control."
        }
        if signal == "heart" {
            return "Your resting heart rate or HRV has shifted, so we'll ease today. That shift does not pick an ovulation day."
        }
        if signal == "thin" || !thin.isEmpty {
            return "Health doesn't have enough nights from the devices you already use. A morning temperature or an ovulation test is what would move this window."
        }
        if !disagreed.isEmpty {
            return "\(disagreed.joined(separator: ", ")) did not replace \(method). A conflicting source cannot override a thicker one."
        }
        return ""
    }
}

/// What Watch, the widget, and Live Activity may show. One policy, not three copies.
public enum CycleSurfacePolicy {
    public static let defaultDiscretion = "kind"

    public struct Presentation: Equatable, Sendable {
        public var showsDetail: Bool
        public var title: String
        public var detail: String?
        public var showsDayCount: Bool
        public var showsFertileLanguage: Bool
    }

    public static func discretion(raw: String?) -> String {
        switch raw {
        case "stealth", "kind", "clinical":
            return raw ?? defaultDiscretion
        default:
            return defaultDiscretion
        }
    }

    public static func presentation(
        discretion raw: String?,
        phase: String?,
        daysUntilPeriod: Int?,
        lifeStage: String?,
        lockSafeLine: String?
    ) -> Presentation {
        switch discretion(raw: raw) {
        case "stealth":
            return Presentation(showsDetail: false, title: "", detail: nil, showsDayCount: false, showsFertileLanguage: false)
        case "kind":
            let line = (lockSafeLine?.isEmpty == false) ? (lockSafeLine ?? "Take it easy") : "Take it easy"
            return Presentation(showsDetail: true, title: line, detail: nil, showsDayCount: false, showsFertileLanguage: false)
        default:
            let stage = lifeStage ?? "cycling"
            if stage == "noPeriodExpected" {
                return Presentation(showsDetail: true, title: "No period expected", detail: nil, showsDayCount: false, showsFertileLanguage: false)
            }
            if stage == "pregnant" || stage == "postpartum" || stage == "menopause" {
                let title = stage.prefix(1).uppercased() + stage.dropFirst()
                return Presentation(showsDetail: true, title: String(title), detail: nil, showsDayCount: false, showsFertileLanguage: false)
            }
            let detail: String? = {
                guard let days = daysUntilPeriod, (0...7).contains(days) else { return nil }
                switch days {
                case 0: return "Period may start today, by Forge's estimate."
                case 1: return "Period estimated tomorrow."
                default: return "Period estimated in about \(days) days."
                }
            }()
            return Presentation(
                showsDetail: phase != nil,
                title: phaseLabel(phase),
                detail: detail,
                showsDayCount: true,
                showsFertileLanguage: phase == "fertileWindow" || phase == "ovulation"
            )
        }
    }

    /// Life stage is a clinical detail. Kind and Stealth, and a tracker that is off, do not carry it.
    public static func sharedLifeStage(trackingEnabled: Bool, discretion raw: String?, lifeStage: String?) -> String? {
        guard trackingEnabled, discretion(raw: raw) == "clinical" else { return nil }
        return lifeStage
    }

    /// What the shared watch snapshot may keep. Kind, Stealth, and tracking-off carry none of it.
    public struct WatchCyclePublish: Equatable, Sendable {
        public var lifeStage: String?
        public var physiologySignal: String?
        public var streamThick: Bool?
        public var clearPendingBleed: Bool

        public init(
            lifeStage: String?,
            physiologySignal: String?,
            streamThick: Bool?,
            clearPendingBleed: Bool
        ) {
            self.lifeStage = lifeStage
            self.physiologySignal = physiologySignal
            self.streamThick = streamThick
            self.clearPendingBleed = clearPendingBleed
        }
    }

    public static func watchPublish(
        trackingEnabled: Bool,
        discretion raw: String?,
        lifeStage: String?,
        physiologySignal: String?,
        streamThick: Bool?
    ) -> WatchCyclePublish {
        guard trackingEnabled, discretion(raw: raw) == "clinical" else {
            return WatchCyclePublish(
                lifeStage: nil,
                physiologySignal: nil,
                streamThick: nil,
                clearPendingBleed: !trackingEnabled
            )
        }
        return WatchCyclePublish(
            lifeStage: lifeStage,
            physiologySignal: physiologySignal,
            streamThick: streamThick,
            clearPendingBleed: false
        )
    }

    /// VoiceOver for a glance. Kind and Stealth do not say "cycle".
    public static let concealedAccessibilityLabel = "Hidden"

    public static func glanceAccessibility(
        discretion raw: String?,
        title: String,
        showsDayCount: Bool,
        day: Int?,
        detail: String?
    ) -> String {
        var parts: [String] = []
        if discretion(raw: raw) == "clinical" {
            parts.append("Cycle phase \(title)")
        } else if !title.isEmpty {
            parts.append(title)
        }
        if showsDayCount, discretion(raw: raw) == "clinical", let day {
            parts.append("day \(day)")
        }
        if let detail, !detail.isEmpty, discretion(raw: raw) == "clinical" {
            parts.append(detail)
        }
        return parts.joined(separator: ", ")
    }

    /// Naming a bleed is a clinical choice. Kind says “take it easy” and does not ask.
    public static func allowsBleedMark(discretion raw: String?) -> Bool {
        discretion(raw: raw) == "clinical"
    }

    public static func allowsLiveActivity(discretion raw: String?, lifeStage: String?, phase: String?) -> Bool {
        let stage = lifeStage ?? "cycling"
        return discretion(raw: raw) == "clinical"
            && stage == "cycling"
            && (phase == "fertileWindow" || phase == "ovulation")
    }

    public static func phaseLabel(_ phase: String?) -> String {
        switch phase {
        case "menstruation": return "Period"
        case "follicular": return "Follicular"
        case "fertileWindow": return "Fertile"
        case "ovulation": return "Ovulation"
        case "luteal": return "Luteal"
        default: return "—"
        }
    }

    public static func phaseIcon(_ phase: String?) -> String {
        switch phase {
        case "menstruation": return "drop.fill"
        case "follicular": return "leaf.fill"
        case "fertileWindow": return "waveform.path.ecg"
        case "ovulation": return "circle.circle"
        case "luteal": return "moon.fill"
        default: return "circle.dashed"
        }
    }
}
