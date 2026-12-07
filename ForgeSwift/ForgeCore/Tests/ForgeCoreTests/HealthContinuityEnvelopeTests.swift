import XCTest
@testable import ForgeCore

final class HealthContinuityEnvelopeTests: XCTestCase {

    func testEnvelopeStaysOnDevice() {
        var learner = HealthIngestLearner()
        learner.recordRecurringGap(source: "whoop", field: "hrv")
        let scout = HealthScout.inspect(
            samples: [],
            connectedSources: ["whoop"],
            expected: [.hrv],
            day: Date()
        )
        let envelope = HealthContinuityEnvelope.make(learner: learner, scout: scout)
        XCTAssertEqual(envelope.schemaVersion, 1)
        XCTAssertFalse(HealthContinuityEnvelope.storesInICloud)
        XCTAssertTrue(envelope.scoutTags.contains { $0.hasPrefix("scout_gap:") })
    }
}
