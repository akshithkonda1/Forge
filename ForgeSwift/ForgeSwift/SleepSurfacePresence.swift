import SwiftUI
import ForgeCore

// MARK: - Research-brief extension points
//
// Forge Sleep is a multi-source reader (Apple Health + any wearable that
// writes the night), not a single-app tracker. Do not hardcode one ring or
// band as the product. When the RISE / Pillow Deep Research brief lands,
// extend these hooks rather than rewriting SleepView.

enum SleepResearchHook: String, CaseIterable, Equatable, Sendable {
    /// Stage-map / hypnogram density — compare to Pillow-class night craft.
    case timeline
    /// How sleep debt is framed versus energy — compare to RISE-class days.
    case debt
    /// Tonight wind-down density (sound dock + ritual), not a clone.
    case windDown

    var waitsForBrief: String {
        switch self {
        case .timeline:
            return "Stage-map craft vs Rise / Pillow — waits for the brief."
        case .debt:
            return "14-day short stretch vs Rise energy — waits for the brief."
        case .windDown:
            return "Tonight wind-down density vs Rise / Pillow ritual craft — waits for the brief."
        }
    }
}

enum SleepFeedKind: Equatable, Sendable {
    case loading
    case notConnected
    case connectedEmpty
    case live
}

enum SleepLiveDot: Equatable, Sendable {
    case off, waiting, pulling, live
}

/// Calibration stage for the 2-day initial sleep ingestion window.
enum SleepLearningPhase: String, Equatable, Sendable {
    case awaitingSources
    case ingesting
    case predictionReady
}

/// Tracks multi-source sleep ingestion progress across the initial 2-day
/// calibration window before unlocking full predictive bedtime, sleep need,
/// and energy window forecasts.
struct SleepLearningStatus: Equatable, Sendable {
    static let defaultRequiredDays = 2

    var daysIngested: Int
    var requiredCalibrationDays: Int = SleepLearningStatus.defaultRequiredDays
    var ingestedSources: [String]
    var hasManualCheckIn: Bool = false

    var isPredictionReady: Bool {
        daysIngested >= requiredCalibrationDays
    }

    var remainingCalibrationDays: Int {
        max(0, requiredCalibrationDays - daysIngested)
    }

    var learningProgress: Double {
        guard requiredCalibrationDays > 0 else { return 1.0 }
        return min(1.0, max(0.0, Double(daysIngested) / Double(requiredCalibrationDays)))
    }

    var phase: SleepLearningPhase {
        if isPredictionReady { return .predictionReady }
        if daysIngested > 0 || !ingestedSources.isEmpty || hasManualCheckIn {
            return .ingesting
        }
        return .awaitingSources
    }

    var badgeLabel: String {
        if isPredictionReady {
            return "Prediction Ready"
        }
        let capped = min(daysIngested, requiredCalibrationDays)
        return "Learning · Day \(capped)/\(requiredCalibrationDays)"
    }

    var learningHeadline: String {
        if isPredictionReady {
            return "Prediction ready"
        }
        if daysIngested == 0 {
            return ingestedSources.isEmpty
                ? "Connect a sleep source to begin"
                : "Calibrating your baseline (Day 0 of \(requiredCalibrationDays))"
        }
        return "Learning your rhythm (Day \(daysIngested) of \(requiredCalibrationDays))"
    }

    var learningDetail: String {
        let sourceList = ingestedSources.isEmpty
            ? "Apple Health or a connected wearable"
            : ingestedSources.joined(separator: ", ")
        if isPredictionReady {
            return "\(daysIngested) nights ingested from \(sourceList). Bedtime, sleep need, and energy window forecasts are tailored to you."
        }
        if daysIngested == 0 {
            if ingestedSources.isEmpty {
                return "Connect Apple Health, Apple Watch, a wearable, or log an in-bed check-in. After \(requiredCalibrationDays) nights, Forge unlocks personalized bedtime and energy forecasts."
            }
            return "Listening to \(sourceList). Ingesting your first \(requiredCalibrationDays) nights before locking in bedtime and energy predictions."
        }
        let left = remainingCalibrationDays
        let nightWord = left == 1 ? "night" : "nights"
        return "\(daysIngested) night ingested from \(sourceList). \(left) more \(nightWord) to unlock full predictive bedtime, sleep need, and energy window forecasts."
    }

    static func make(
        daysIngested: Int,
        requiredCalibrationDays: Int = defaultRequiredDays,
        ingestedSources: [String],
        hasManualCheckIn: Bool = false
    ) -> SleepLearningStatus {
        SleepLearningStatus(
            daysIngested: max(0, daysIngested),
            requiredCalibrationDays: max(1, requiredCalibrationDays),
            ingestedSources: ingestedSources,
            hasManualCheckIn: hasManualCheckIn
        )
    }
}

/// Honest empty / not-connected / live presence for the Sleep tab.
struct SleepSurfacePresence: Equatable, Sendable {
    var kind: SleepFeedKind
    var sourceIDs: [String]
    var sourceLabels: [String]
    var liveDot: SleepLiveDot
    var statusCaption: String
    var emptyTitle: String
    var emptyMessage: String
    var emptyCTA: String
    var lastNightEmptyMessage: String
    var lifestyleDisclaimer: String
    var learning: SleepLearningStatus

    var daysIngested: Int { learning.daysIngested }
    var requiredCalibrationDays: Int { learning.requiredCalibrationDays }
    var isPredictionReady: Bool { learning.isPredictionReady }
    var ingestedSources: [String] { learning.ingestedSources }
    var learningProgress: Double { learning.learningProgress }
    var learningHeadline: String { learning.learningHeadline }
    var learningDetail: String { learning.learningDetail }

    var showsEmptyCard: Bool {
        kind == .notConnected || kind == .connectedEmpty
    }

    static func make(
        healthConnected: Bool,
        isLoading: Bool,
        hasScoredNight: Bool,
        metricSources: [String],
        daysIngested: Int? = nil,
        requiredCalibrationDays: Int = SleepLearningStatus.defaultRequiredDays,
        connectedDevices: [String] = [],
        healthKitSources: [String] = [],
        hasManualCheckIn: Bool = false
    ) -> SleepSurfacePresence {
        let sourceIDs: [String]
        if connectedDevices.isEmpty && healthKitSources.isEmpty && !hasManualCheckIn {
            sourceIDs = canonicalSources(
                healthConnected: healthConnected,
                metricSources: metricSources
            )
        } else {
            sourceIDs = canonicalSources(
                healthConnected: healthConnected,
                metricSources: metricSources,
                connectedDevices: connectedDevices,
                healthKitSources: healthKitSources,
                hasManualCheckIn: hasManualCheckIn
            )
        }
        let labels = sourceIDs.map(sleepSourceLabel)
        let kind: SleepFeedKind
        if hasScoredNight {
            kind = .live
        } else if isLoading {
            kind = .loading
        } else if healthConnected {
            kind = .connectedEmpty
        } else {
            kind = .notConnected
        }
        let resolvedDays = max(0, daysIngested ?? (hasScoredNight ? requiredCalibrationDays : 0))
        let learning = SleepLearningStatus.make(
            daysIngested: resolvedDays,
            requiredCalibrationDays: requiredCalibrationDays,
            ingestedSources: labels,
            hasManualCheckIn: hasManualCheckIn
        )
        let empty = emptyCopy(kind: kind)
        return SleepSurfacePresence(
            kind: kind,
            sourceIDs: sourceIDs,
            sourceLabels: labels,
            liveDot: liveDot(for: kind),
            statusCaption: statusCaption(kind: kind, labels: labels),
            emptyTitle: empty.title,
            emptyMessage: empty.message,
            emptyCTA: empty.cta,
            lastNightEmptyMessage: lastNightEmpty(kind: kind),
            lifestyleDisclaimer: SleepLifestyleCopy.disclaimer,
            learning: learning
        )
    }

    // MARK: Sources

    /// Hub first (Apple Health when connected), then every other ingest id.
    /// Unknown wearables stay in the list — never collapse to a single brand.
    static func canonicalSources(healthConnected: Bool, metricSources: [String]) -> [String] {
        var ids: [String] = []
        if healthConnected {
            ids.append("apple-health")
        }
        for raw in metricSources {
            let id = canonicalizeSource(raw)
            guard !id.isEmpty, !ids.contains(id) else { continue }
            if id == "apple-watch", ids.contains("apple-health") { continue }
            ids.append(id)
        }
        return ids
    }

    /// Multi-source aggregator combining Apple Health, backend metric sources,
    /// `UserProfile.connectedDevices` (resolved through `HealthDeviceCatalog`),
    /// discovered HealthKit writers, and manual/phone check-ins.
    static func canonicalSources(
        healthConnected: Bool,
        metricSources: [String],
        connectedDevices: [String],
        healthKitSources: [String],
        hasManualCheckIn: Bool
    ) -> [String] {
        var ids: [String] = []
        func appendIfNew(_ raw: String, allowAppleWatchWithHealth: Bool) {
            let id = canonicalizeSource(raw)
            guard !id.isEmpty, !ids.contains(id) else { return }
            if id == "apple-watch", !allowAppleWatchWithHealth, ids.contains("apple-health") { return }
            ids.append(id)
        }

        if healthConnected {
            ids.append("apple-health")
        }
        for raw in metricSources {
            appendIfNew(raw, allowAppleWatchWithHealth: false)
        }
        for raw in connectedDevices {
            guard isSleepCapableDevice(raw) else { continue }
            let resolved = resolvedDeviceSourceKey(raw)
            appendIfNew(resolved, allowAppleWatchWithHealth: true)
        }
        for raw in healthKitSources {
            guard !shouldIgnoreDiscoveredSource(raw) else { continue }
            appendIfNew(raw, allowAppleWatchWithHealth: true)
        }
        if hasManualCheckIn, !ids.contains("manual-checkin") {
            ids.append("manual-checkin")
        }
        return ids
    }

    private static func isSleepCapableDevice(_ raw: String) -> Bool {
        if let device = HealthDeviceCatalog.device(matching: raw) {
            if device.category == .sleep || device.category == .wearable { return true }
            if device.category == .apple {
                return device.id.contains("watch") || device.id == "apple-health"
            }
            return device.metrics.contains { metric in
                let lower = metric.lowercased()
                return lower.contains("sleep") || lower.contains("hrv") || lower.contains("heart")
            }
        }
        let lower = raw.lowercased()
        let nonSleepHints = ["scale", "bottle", "larq", "hidrate", "pitcher", "airpod", "bike", "dexcom", "libre", "lingo"]
        return !nonSleepHints.contains(where: { lower.contains($0) })
    }

    private static func resolvedDeviceSourceKey(_ raw: String) -> String {
        if let device = HealthDeviceCatalog.device(matching: raw) {
            if device.id.contains("apple-watch") { return "apple-watch" }
            if device.id == "apple-health" { return "apple-health" }
            return device.maker
        }
        return raw
    }

    private static func shouldIgnoreDiscoveredSource(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return true }
        let skip = ["health", "health app", "forge", "iphone", "ipad", "ipod", "clock", "sleep", "shortcuts", "siri"]
        if skip.contains(lower) { return true }
        if lower.hasPrefix("iphone") || lower.hasPrefix("ipad") || lower.contains("forge") { return true }
        return false
    }

    static func canonicalizeSource(_ raw: String) -> String {
        let key = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
            .replacingOccurrences(of: " ", with: "-")
        if key.isEmpty { return "" }
        if key.contains("healthkit") || key.contains("apple-health") || key == "health" {
            return "apple-health"
        }
        if key.contains("oura") { return "oura" }
        if key.contains("whoop") { return "whoop" }
        if key.contains("garmin") { return "garmin" }
        if key.contains("apple-watch") || (key.contains("watch") && !key.contains("pixel") && !key.contains("scanwatch")) {
            return "apple-watch"
        }
        if key.contains("eight") { return "eight-sleep" }
        if key.contains("ultrahuman") { return "ultrahuman" }
        if key.contains("fitbit") { return "fitbit" }
        if key.contains("withings") || key.contains("scanwatch") { return "withings" }
        if key.contains("polar") { return "polar" }
        if key.contains("amazfit") || key.contains("zepp") { return "amazfit" }
        if key.contains("coros") { return "coros" }
        if key.contains("ringconn") { return "ringconn" }
        if key.contains("pixel") { return "google-pixel" }
        if key.contains("manual") || key.contains("check-in") || key.contains("checkin") {
            return "manual-checkin"
        }
        return String(key.prefix(40))
    }

    /// Sleep-tab labels: Apple Health as the hub, wearables by name.
    /// Strips backend "via …" so the phone UI does not hardcode one ingest pipe.
    static func sleepSourceLabel(_ id: String) -> String {
        switch id {
        case "apple-health": return "Apple Health"
        case "apple-watch": return "Apple Watch"
        case "oura": return "Oura"
        case "whoop": return "WHOOP"
        case "garmin": return "Garmin"
        case "eight-sleep": return "Eight Sleep"
        case "ultrahuman": return "Ultrahuman"
        case "fitbit": return "Fitbit"
        case "withings": return "Withings"
        case "polar": return "Polar"
        case "amazfit": return "Amazfit"
        case "coros": return "COROS"
        case "ringconn": return "RingConn"
        case "google-pixel": return "Pixel Watch"
        case "manual-checkin": return "Phone Check-In"
        default:
            if let device = HealthDeviceCatalog.device(matching: id) {
                return device.maker
            }
            let cloud = CloudSourceLabel.displayName(for: id)
            if let range = cloud.range(of: " via ", options: .caseInsensitive) {
                return String(cloud[..<range.lowerBound])
            }
            return cloud
        }
    }

    // MARK: Copy

    static func emptyCopy(kind: SleepFeedKind) -> (title: String, message: String, cta: String) {
        switch kind {
        case .connectedEmpty, .loading, .live:
            return (
                "No scored night yet",
                "Forge reads stages from Apple Health — Watch, ring, or any wearable that writes the night. Until a night lands, log in-bed on Tonight — that's a real window, not a fake score.",
                "Refresh from Apple Health"
            )
        case .notConnected:
            return (
                "Connect Apple Health to unlock sleep",
                "Forge reads last night's stages from Apple Health. Watch, ring, or any wearable that writes the night can land here. Once a night lands, ARIA can explain last night and tonight's bedtime.",
                "Reconnect Apple Health"
            )
        }
    }

    static func lastNightEmpty(kind: SleepFeedKind) -> String {
        switch kind {
        case .notConnected:
            return "Connect Apple Health and last night will land here — stages from Watch, a ring, or any wearable that writes the night."
        case .connectedEmpty, .loading:
            return "Apple Health is connected. Last night will land here when a scored night arrives — in-bed on Tonight is a window, not a fake score."
        case .live:
            return ""
        }
    }

    static func statusCaption(kind: SleepFeedKind, labels: [String]) -> String {
        switch kind {
        case .loading:
            return "Pulling nights…"
        case .notConnected:
            return "Apple Health is off"
        case .connectedEmpty:
            return labels.isEmpty ? "Connected · still learning your rhythm" : labels.joined(separator: " · ") + " · still learning"
        case .live:
            return labels.isEmpty ? "Last night is on this phone" : labels.joined(separator: " · ")
        }
    }

    static func liveDot(for kind: SleepFeedKind) -> SleepLiveDot {
        switch kind {
        case .loading: return .pulling
        case .notConnected: return .off
        case .connectedEmpty: return .waiting
        case .live: return .live
        }
    }
}

enum SleepLifestyleCopy {
    static let disclaimer = SleepCoachCopy.disclaimer
    static let dimRoomCue = SleepCoachCopy.dimRoomCue
    static let environmentHint = SleepCoachCopy.environmentHint
    static let stillLearning = SleepCoachCopy.stillLearning
}

extension AppStore {
    var sleepSurface: SleepSurfacePresence {
        let sleepService = HealthKitSleepService.shared
        let daysIngested = HealthKitSleepService.distinctIngestedDays(
            sleepData: health.sleepData,
            inBedWindow: sleepService.lastInBedWindow
        )
        return SleepSurfacePresence.make(
            healthConnected: health.healthKitLive,
            isLoading: health.sleepData.isEmpty && (health.dataLoadState == .loading || health.isHealthKitPulling),
            hasScoredNight: !health.sleepData.isEmpty,
            metricSources: self.health.metricSources,
            daysIngested: daysIngested,
            connectedDevices: self.profile.userProfile.connectedDevices,
            healthKitSources: sleepService.discoveredSleepSources,
            hasManualCheckIn: sleepService.hasManualCheckIn
        )
    }

    var sleepLearningStatus: SleepLearningStatus {
        sleepSurface.learning
    }
}

// MARK: - Header / empty chrome

struct SleepStatusDot: View {
    let kind: SleepLiveDot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private var color: Color {
        switch kind {
        case .off: return .textTertiary
        case .waiting: return .steel
        case .pulling, .live: return .vitality
        }
    }

    private var accessibilityName: String {
        switch kind {
        case .off: return "Apple Health is off"
        case .waiting: return "Connected, waiting on a night"
        case .pulling: return "Pulling nights"
        case .live: return "Sleep data is live"
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .opacity(kind == .pulling && !reduceMotion && pulse ? 0.55 : 1)
            .task(id: kind) {
                guard kind == .pulling, !reduceMotion else {
                    pulse = false
                    return
                }
                pulse = false
                withAnimation(.easeOut(duration: 0.35)) { pulse = true }
                try? await Task.sleep(nanoseconds: 400_000_000)
                withAnimation(.easeIn(duration: 0.25)) { pulse = false }
            }
            .accessibilityLabel(accessibilityName)
    }
}

struct SleepSourceStrip: View {
    let presence: SleepSurfacePresence

    var body: some View {
        if !presence.sourceLabels.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FDS.Spacing.sm) {
                    ForEach(presence.sourceLabels, id: \.self) { label in
                        Text(label)
                            .font(FDS.TypeScale.Dynamic.micro)
                            .foregroundColor(.textSecondary)
                            .padding(.horizontal, FDS.Spacing.md)
                            .padding(.vertical, FDS.Spacing.xs)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1)
                            )
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Sleep sources: \(presence.sourceLabels.joined(separator: ", "))")
        }
    }
}

struct SleepLifestyleCaption: View {
    var text: String = SleepLifestyleCopy.disclaimer

    var body: some View {
        Text(text)
            .font(FDS.TypeScale.Dynamic.micro)
            .foregroundColor(.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(text)
    }
}
