import XCTest
import ForgeCore
@testable import ForgeSwift

@MainActor
final class AriaCardiacEmergencyHandlingTests: XCTestCase {

    func testNonCardiacEmergencyDoesNotBecomeCardiacAlert() {
        let store = AppStore()
        var response = AriaResponse(message: "Call 911 now.")
        response.guidanceBand = AriaSafetyBand.emergency
        response.wantsEscalation = true
        response.clientAction = "trigger_emergency_sos"
        response.safety = AriaSafetySession(
            phase: "escalate",
            topic: "self_harm",
            subject: "self",
            voice: "on"
        )
        store.handleCardiacEmergencyResponse(response)
        XCTAssertNil(store.health.activeCardiacEmergency)
        XCTAssertEqual(AriaSafetyDialer.number(forAction: "Call 911"), "911")
    }

    func testCardiacTopicSurfacesCardiacSheet() {
        let store = AppStore()
        var response = AriaResponse(message: "Call 911 now.")
        response.guidanceBand = AriaSafetyBand.emergency
        response.wantsEscalation = true
        response.safety = AriaSafetySession(
            phase: "escalate",
            topic: "cardiac",
            subject: "self",
            voice: "on"
        )
        store.handleCardiacEmergencyResponse(response)
        XCTAssertNotNil(store.health.activeCardiacEmergency)
        XCTAssertTrue(store.health.cardiacEmergencySheetPresented)
    }

    func testOrdinaryCoachingDoesNotEscalate() {
        let store = AppStore()
        let response = AriaResponse(message: "Keep today easy.")
        store.handleCardiacEmergencyResponse(response)
        XCTAssertNil(store.health.activeCardiacEmergency)
    }

    func testActiveEmergencyForcesSafetyDecisionOnAnyChatTurn() {
        let store = AppStore()
        let event = AriaCardiacEvent(
            uuid: "chat-1",
            kind: .irregularHeartRhythmEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        let emergency = AriaCardiacEmergencyEvaluator.evaluate(event)!
        store.activateCardiacEmergency(emergency, presentSheet: false)
        let decision = AriaService.shared.safetyDecision(for: "what should I eat for dinner", store: store)
        XCTAssertEqual(decision?.band, AriaSafetyBand.emergency)
        XCTAssertTrue(decision?.wantsEscalation ?? false)
        XCTAssertTrue(decision?.suggestedActions.contains("Call 911") ?? false)
    }

    func testAcknowledgeClearsAuthoritativeState() {
        let store = AppStore()
        let event = AriaCardiacEvent(
            uuid: "ack-1",
            kind: .highHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        store.activateCardiacEmergency(AriaCardiacEmergencyEvaluator.evaluate(event)!)
        store.acknowledgeCardiacEmergency()
        XCTAssertNil(store.health.activeCardiacEmergency)
        XCTAssertFalse(store.health.cardiacEmergencySheetPresented)
        XCTAssertTrue(store.shouldTrainToday || store.health.readiness.overall < 50)
    }

    func testCountdownCancelDoesNotDial() {
        let store = AppStore()
        var dialed = false
        AriaCardiacEmergencyCountdownRunner.shared.openTel911 = { dialed = true }
        let event = AriaCardiacEvent(
            uuid: "cd-cancel",
            kind: .highHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        store.activateCardiacEmergency(AriaCardiacEmergencyEvaluator.evaluate(event)!, presentSheet: true)
        store.acknowledgeCardiacEmergency(notifyWatch: false)
        XCTAssertFalse(dialed)
        XCTAssertNil(store.health.activeCardiacEmergency)
        XCTAssertEqual(AriaCardiacEmergencyCountdownRunner.shared.state.phase, .cancelled)
    }

    func testRemoteCancelIgnoresMismatchedEmergencyID() {
        let store = AppStore()
        let event = AriaCardiacEvent(
            uuid: "keep-1",
            kind: .highHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        store.activateCardiacEmergency(AriaCardiacEmergencyEvaluator.evaluate(event)!, presentSheet: true)
        AriaCardiacEmergencyCountdownRunner.shared.handleRemoteCancel(store: store, emergencyID: "other-id")
        XCTAssertNotNil(store.health.activeCardiacEmergency)
    }

    func testRemoteExpiryAfterCancelDoesNotDial() {
        let store = AppStore()
        var dialed = false
        AriaCardiacEmergencyCountdownRunner.shared.openTel911 = { dialed = true }
        let event = AriaCardiacEvent(
            uuid: "cd-late-expire",
            kind: .highHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        let emergency = AriaCardiacEmergencyEvaluator.evaluate(event)!
        store.activateCardiacEmergency(emergency, presentSheet: true)
        store.acknowledgeCardiacEmergency(notifyWatch: false)
        AriaCardiacEmergencyCountdownRunner.shared.handleRemoteExpiry(
            store: store,
            emergency: emergency,
            emergencyID: emergency.id
        )
        XCTAssertFalse(dialed)
        XCTAssertNil(store.health.activeCardiacEmergency)
    }

    func testWorkoutLatchClearsAfterAcknowledgeFollowingWorkoutEnd() {
        let store = AppStore()
        let event = AriaCardiacEvent(
            uuid: "latch-1",
            kind: .highHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        let emergency = AriaCardiacEmergencyEvaluator.evaluate(event)!
        store.activateCardiacEmergency(emergency, presentSheet: true)
        AriaCardiacEmergencyCoordinator.resetWorkoutEmergencyLatch()
        store.acknowledgeCardiacEmergency(notifyWatch: false)
        XCTAssertEqual(AriaCardiacEmergencyCountdownRunner.shared.state.phase, .idle)
        XCTAssertNil(AriaCardiacEmergencyCountdownRunner.shared.state.emergencyID)
    }

    func testExpiredCountdownDoesNotRestartForSameEmergency() {
        let store = AppStore()
        let event = AriaCardiacEvent(
            uuid: "cd-hold-expire",
            kind: .lowHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        let emergency = AriaCardiacEmergencyEvaluator.evaluate(event)!
        store.activateCardiacEmergency(emergency, presentSheet: true, startCountdown: false)
        AriaCardiacEmergencyCountdownRunner.shared.handleRemoteExpiry(
            store: store,
            emergency: emergency,
            emergencyID: emergency.id
        )
        store.activateCardiacEmergency(emergency, presentSheet: true)
        XCTAssertEqual(AriaCardiacEmergencyCountdownRunner.shared.state.phase, .expired)
        XCTAssertEqual(AriaCardiacEmergencyCountdownRunner.shared.state.emergencyID, emergency.id)
    }

    func testCountdownExpiryOpensTel911AndLogsUnacknowledgedEscalation() {
        let store = AppStore()
        var dialed = false
        AriaCardiacEmergencyCountdownRunner.shared.openTel911 = { dialed = true }
        let event = AriaCardiacEvent(
            uuid: "cd-expire",
            kind: .lowHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        let emergency = AriaCardiacEmergencyEvaluator.evaluate(event)!
        store.activateCardiacEmergency(emergency, presentSheet: true, startCountdown: false)
        AriaCardiacEmergencyCountdownRunner.shared.handleRemoteExpiry(
            store: store,
            emergency: emergency,
            emergencyID: emergency.id
        )
        XCTAssertTrue(dialed)
        XCTAssertTrue(store.health.unacknowledgedCardiacEscalation)
        XCTAssertTrue(store.health.cardiacEmergencySheetPresented)
        XCTAssertNotNil(store.health.activeCardiacEmergency)
    }

    func testDecodeTriggerEmergencySOSFields() throws {
        let json = """
        {"message":"Call 911 now.","guidance_band":"emergency","wants_escalation":true,"client_action":"trigger_emergency_sos","emergency_escalation":true}
        """
        let reply = try JSONDecoder().decode(AriaResponse.self, from: Data(json.utf8))
        XCTAssertEqual(reply.clientAction, "trigger_emergency_sos")
        XCTAssertEqual(reply.wantsEscalation, true)
        XCTAssertEqual(reply.emergencyEscalation, true)
    }
}
