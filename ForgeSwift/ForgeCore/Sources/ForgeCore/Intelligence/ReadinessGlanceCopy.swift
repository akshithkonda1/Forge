import Foundation

// ============================================================
// MARK: - Readiness glance copy
// ============================================================

/// Wrist / widget lines for today's readiness vs tomorrow's forecast.
///
/// Complications used to only show today. In the evening, tomorrow is the
/// decision that matters — and the copy has to live here so Watch views
/// and tests call the same function.
public enum ReadinessGlanceCopy {

    /// Evening starts at 18:00 local. Before that, today still wins the ring.
    public static let eveningHour = 18

    public static func isEvening(hour: Int) -> Bool {
        hour >= eveningHour || hour < 4
    }

    /// Accessory inline / rectangular headline. Evening prefers tomorrow
    /// when a forecast exists; otherwise today's score.
    public static func complicationLine(
        today: Int?,
        tomorrow: Int?,
        postureRaw: String?,
        hour: Int
    ) -> String {
        if isEvening(hour: hour), let tomorrow {
            let title = postureTitle(postureRaw)
            if let title {
                return "Tomorrow \(tomorrow) · \(title)"
            }
            return "Tomorrow \(tomorrow)"
        }
        if let today {
            return "Readiness \(today)"
        }
        return "Readiness syncing…"
    }

    /// Short Home line under today's ring. Nil when we have nothing to say.
    public static func homeTomorrowLine(score: Int?, postureRaw: String?) -> String? {
        guard let score else { return nil }
        if let title = postureTitle(postureRaw) {
            return "Tomorrow \(score) · \(title)"
        }
        return "Tomorrow \(score)"
    }

    public static func accessibilityLine(
        today: Int?,
        tomorrow: Int?,
        postureRaw: String?,
        hour: Int
    ) -> String {
        let headline = complicationLine(
            today: today,
            tomorrow: tomorrow,
            postureRaw: postureRaw,
            hour: hour
        )
        if isEvening(hour: hour), tomorrow != nil {
            return "\(headline). A guide for tomorrow, not a grade."
        }
        return headline
    }

    public static func postureTitle(_ raw: String?) -> String? {
        guard let raw, let posture = ReadinessForecastEngine.Posture(rawValue: raw) else {
            return nil
        }
        return posture.glanceTitle
    }
}

// ============================================================
// MARK: - Watch Home readiness
// ============================================================

/// Wrist Home's one readiness mark.
///
/// The score sits in `ReadinessRing`, tinted by the Peak / Good / Fair / Low
/// hex in `shared/readiness.json` (`HomeReadinessTokens`). An unmeasured
/// morning is an em dash and "Not yet", never a Low score painted in alert
/// red. The nest (and its flat ember core) stays on onboarding — one mark
/// per screen. This ring does not tick.
public enum WatchHomeReadiness {

    public static let homeLiveMark = "ReadinessRing"
    public static let onboardingLiveMark = "AriaNestMarkWatch"
    public static let nestStaysOffHome = true

    /// Between the phone compact ring (92) and the phone hero (168) so a
    /// 41mm face still has room for the greeting under it.
    public static let ringSize: Double = 108
    public static let stroke: Double = HomeReadinessTokens.compactStroke
    public static let trackOpacity: Double = 0.22
    public static let dimmedArcOpacity: Double = 0.55
    public static let scorePointSize: Double = 28
    public static let bandPointSize: Double = 11
    public static let minimumScale: Double = HomeReadinessTokens.glanceMinimumScale

    public static let emptyScore = "—"
    public static let emptyBand = "Not yet"
    public static let estimatePrefix = "~"
    /// Below this, the arc is dashed and the spoken line says "Roughly".
    public static let estimateConfidence = 0.4

    /// The readiness ring has no TimelineView. The nest clock is capped
    /// separately at `AriaNestGeometry.paintHz`.
    public static let ringClockHz: Double = 0
    public static let tickHzCeiling: Double = HomeReadinessTokens.eventHzCeiling

    public struct Glance: Equatable, Sendable {
        public var scoreText: String
        public var bandLabel: String
        /// Nil when the morning is unmeasured, so the ring does not borrow Low red.
        public var bandHex: String?
        public var displayedScore: Int?
        public var measured: Bool
        public var isEstimate: Bool
        public var spoken: String
    }

    public static func glance(score: Int?, confidence: Double) -> Glance {
        guard let score, confidence > 0 else {
            return Glance(
                scoreText: emptyScore,
                bandLabel: emptyBand,
                bandHex: nil,
                displayedScore: nil,
                measured: false,
                isEstimate: false,
                spoken: "Not yet. Wear your watch a little longer and Forge will catch up."
            )
        }
        let clamped = min(max(score, 0), 100)
        let band = ReadinessBand(score: clamped)
        let estimate = confidence < estimateConfidence
        let text = estimate ? "\(estimatePrefix)\(clamped)" : "\(clamped)"
        let prefix = estimate ? "Roughly " : ""
        return Glance(
            scoreText: text,
            bandLabel: band.label,
            bandHex: band.hex,
            displayedScore: clamped,
            measured: true,
            isEstimate: estimate,
            spoken: "\(prefix)\(clamped) out of 100. \(band.label)."
        )
    }

    /// Accessibility sizes keep the band word under the ring so it is not clipped.
    public static func showsBandInsideRing(isAccessibilitySize: Bool) -> Bool {
        HomeReadinessTokens.showsInArcMeta(isAccessibilitySize: isAccessibilitySize)
    }
}
