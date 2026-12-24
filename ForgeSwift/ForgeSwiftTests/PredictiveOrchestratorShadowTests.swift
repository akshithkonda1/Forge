import XCTest
@testable import ForgeSwift

/// Client-side promotion safety for `/intelligence/orchestrate` shadow mode.
final class PredictiveOrchestratorShadowTests: XCTestCase {
    func testAgreesWhenScoreAndPostureStayInsideBand() throws {
        let response = try decodeResponse(
            predictedScore: 74,
            posture: "steady",
            promoted: true
        )
        XCTAssertTrue(response.agreesWithPredictiveCoach(predictedScore: 72, posture: "steady"))
        XCTAssertEqual(response.shadowComparison?.promotionDecision, "promote_candidate")
        XCTAssertEqual(response.orchestratorVersion, "1.3.0")
        XCTAssertEqual(response.homePriorityAction, "Keep the plan as written.")
    }

    func testRejectsWhenPostureDivergesFromPredictiveCoach() throws {
        let response = try decodeResponse(
            predictedScore: 74,
            posture: "push",
            promoted: true
        )
        XCTAssertFalse(response.agreesWithPredictiveCoach(predictedScore: 74, posture: "steady"))
    }

    func testRejectsWhenScoreDeltaExceedsBand() throws {
        let response = try decodeResponse(
            predictedScore: 80,
            posture: "steady",
            promoted: true
        )
        XCTAssertFalse(response.agreesWithPredictiveCoach(predictedScore: 72, posture: "steady"))
    }

    func testStoredStripShouldHideWhenForecastMovesOutsideBand() throws {
        let response = try decodeResponse(
            predictedScore: 74,
            posture: "steady",
            promoted: true
        )
        XCTAssertTrue(response.agreesWithPredictiveCoach(predictedScore: 74, posture: "steady"))
        XCTAssertFalse(response.agreesWithPredictiveCoach(predictedScore: 61, posture: "protect"))
    }

    @MainActor
    func testSourceStatusEncodesReadyAndIngestingProviders() throws {
        let status = AppStore.orchestrationSourceStatus(
            metricSources: ["apple-health"],
            landedMetricSources: ["apple-health"],
            connectedDevices: ["strava"],
            healthKitLive: true
        )
        XCTAssertEqual(status["apple-health"], "ready")
        XCTAssertEqual(status["strava"], "ingesting")
        XCTAssertEqual(AppStore.orchestrationGrantedSources(status).first, "apple-health")
        XCTAssertTrue(AppStore.orchestrationGrantedSources(status).contains("strava"))
    }

    @MainActor
    func testDashboardConnectionsStayIngestingUntilMetricsLand() throws {
        let status = AppStore.orchestrationSourceStatus(
            metricSources: ["apple-health", "strava"],
            landedMetricSources: ["apple-health"],
            connectedDevices: [],
            connectionStatuses: ["strava": "connected"],
            healthKitLive: true
        )
        XCTAssertEqual(status["apple-health"], "ready")
        XCTAssertEqual(status["strava"], "ingesting")
        XCTAssertEqual(
            AppStore.orchestrationGrantedSources(status),
            ["apple-health", "strava"]
        )
    }

    @MainActor
    func testBodySignalDoesNotInventReadyAppleHealth() throws {
        let status = AppStore.orchestrationSourceStatus(
            metricSources: ["strava"],
            landedMetricSources: [],
            connectedDevices: ["strava"],
            connectionStatuses: ["strava": "connected"],
            healthKitLive: false
        )
        XCTAssertEqual(status["strava"], "ingesting")
        XCTAssertNil(status["apple-health"])
        XCTAssertFalse(status.values.contains("ready"))
    }

    func testDecodesSurfaceDirectivesAndProactiveTasks() throws {
        let json = """
        {
          "schemaVersion": "1.3",
          "orchestratorVersion": "1.3.0",
          "modelsActive": ["logical_inference"],
          "overallConfidence": 0.61,
          "unifiedHeadline": "Tomorrow 74 · Steady",
          "prioritizedAction": "Keep the plan as written.",
          "learnerState": {
            "tdAlpha": 0.22,
            "calibration": 0.55,
            "temperature": 1.2,
            "verdict": "unjudged"
          },
          "agenticHarness": {
            "directives": {
              "home": { "priorityAction": "Keep tomorrow steady." }
            },
            "proactiveTasks": [
              {
                "id": "home.priority",
                "kind": "priority_action",
                "surface": "home",
                "agent": "readiness",
                "priority": 3,
                "action": "Keep tomorrow steady."
              }
            ]
          }
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(PredictiveOrchestrationResponse.self, from: json)
        XCTAssertEqual(response.homePriorityAction, "Keep tomorrow steady.")
        XCTAssertEqual(response.agenticHarness?.proactiveTasks?.first?.surface, "home")
    }

    func testHomeFallbackIgnoresTrainCapTask() throws {
        let json = """
        {
          "schemaVersion": "1.3",
          "modelsActive": ["logical_inference"],
          "overallConfidence": 0.61,
          "unifiedHeadline": "Tomorrow 40 · Rest",
          "prioritizedAction": "Keep tomorrow light.",
          "learnerState": {
            "tdAlpha": 0.22,
            "calibration": 0.55,
            "temperature": 1.2,
            "verdict": "unjudged"
          },
          "agenticHarness": {
            "proactiveTasks": [
              {
                "id": "train.cap.rest",
                "kind": "guardrail_cap",
                "surface": "train",
                "agent": "guardrail",
                "priority": 1,
                "action": "Don't stack a hard session."
              },
              {
                "id": "home.banner.rest",
                "kind": "readiness_banner",
                "surface": "home",
                "agent": "readiness",
                "priority": 2,
                "action": "Keep tomorrow light."
              }
            ]
          }
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(PredictiveOrchestrationResponse.self, from: json)
        XCTAssertEqual(response.homePriorityAction, "Keep tomorrow light.")
    }

    func testLegacyPayloadWithoutForecastStillDecodes() throws {
        let json = """
        {
          "schemaVersion": "1.1",
          "modelsActive": ["logical_inference"],
          "overallConfidence": 0.61,
          "unifiedHeadline": "Tomorrow 74 · Steady",
          "prioritizedAction": "Keep the plan as written.",
          "learnerState": {
            "tdAlpha": 0.22,
            "calibration": 0.55,
            "temperature": 1.2,
            "verdict": "unjudged"
          }
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(PredictiveOrchestrationResponse.self, from: json)
        XCTAssertNil(response.shadowComparison)
        XCTAssertTrue(response.agreesWithPredictiveCoach(predictedScore: 10, posture: "rest"))
    }

    private func decodeResponse(
        predictedScore: Int,
        posture: String,
        promoted: Bool
    ) throws -> PredictiveOrchestrationResponse {
        let json = """
        {
          "schemaVersion": "1.3",
          "orchestratorVersion": "1.3.0",
          "neuralWeightVersion": "mlp-8-6-3.v1",
          "executionMode": "hybrid_neural_logical",
          "modelsActive": ["logical_inference", "biometric_neural_net"],
          "overallConfidence": 0.649,
          "unifiedHeadline": "Tomorrow 74 · Steady",
          "prioritizedAction": "Keep the plan as written.",
          "learnerState": {
            "tdAlpha": 0.22,
            "calibration": 0.55,
            "temperature": 1.2,
            "verdict": "unjudged"
          },
          "readinessForecast": {
            "predictedScore": \(predictedScore),
            "confidence": "medium",
            "posture": "\(posture)"
          },
          "shadowComparison": {
            "mode": "shadow",
            "schemaVersion": "1.0",
            "agreement": \(promoted),
            "promoted": \(promoted),
            "promotionDecision": "\(promoted ? "promote_candidate" : "fallback_baseline")",
            "divergenceReasons": []
          }
        }
        """.data(using: .utf8)!
        return try JSONDecoder().decode(PredictiveOrchestrationResponse.self, from: json)
    }
}
