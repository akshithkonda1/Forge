import Foundation

/// On-phone continuity for health-derived state.
///
/// This stays in the app's local store. It is not a CloudKit record and it
/// is not written to iCloud. Forge servers stay compute, non-health
/// database, and AI inference only.
public struct HealthContinuityEnvelope: Equatable, Sendable, Codable {
    public static let schemaVersion = 1
    /// Health information is not stored in iCloud.
    public static let storesInICloud = false

    public var schemaVersion: Int
    public var learnerJSON: Data
    public var scoutTags: [String]
    public var updatedAt: Date

    public init(
        schemaVersion: Int = schemaVersion,
        learnerJSON: Data,
        scoutTags: [String],
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.learnerJSON = learnerJSON
        self.scoutTags = scoutTags
        self.updatedAt = updatedAt
    }

    public static func make(learner: HealthIngestLearner, scout: HealthScoutReport) -> HealthContinuityEnvelope {
        let data = (try? JSONEncoder().encode(learner)) ?? Data()
        return HealthContinuityEnvelope(learnerJSON: data, scoutTags: scout.ariaTags)
    }
}
