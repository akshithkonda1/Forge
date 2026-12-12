import XCTest
import os
import Speech
@testable import ForgeSwift

/// Cold interview `onDisappear` calls `SpeechManager.cancel()` before the
/// mic has ever started. That path must not touch `AVAudioEngine`.
@MainActor
final class SpeechManagerCancelTests: XCTestCase {

    func testCancelWithoutTapDoesNotTouchAudioEngine() async {
        XCTAssertEqual(
            SpeechManager.inputTeardown(engineStarted: false, tapInstalled: false),
            .noop
        )
        XCTAssertEqual(
            SpeechManager.inputTeardown(engineStarted: true, tapInstalled: false),
            .offMain
        )
        XCTAssertEqual(
            SpeechManager.inputTeardown(engineStarted: false, tapInstalled: true),
            .offMain
        )
        XCTAssertEqual(
            SpeechManager.inputTeardown(engineStarted: true, tapInstalled: true),
            .offMain
        )

        let speech = SpeechManager()
        XCTAssertEqual(speech.audioEngineTeardownCount, 0)
        XCTAssertEqual(speech.voiceState, .idle)

        speech.cancel()
        speech.cancel()
        await speech.testing_flushEngineQueue()

        XCTAssertEqual(speech.audioEngineTeardownCount, 0)
        XCTAssertEqual(speech.voiceState, .idle)
        XCTAssertEqual(speech.recognizedText, "")
        XCTAssertEqual(speech.amplitude, 0)
        XCTAssertFalse(speech.isListening)
        XCTAssertEqual(speech.recognitionAttempts, 0)
    }

    func testHardStopDeactivatesSessionAfterEngineStop() async {
        let speech = SpeechManager()
        speech.testing_armEngineStarted()
        speech.cancel()
        await speech.testing_flushEngineQueue()

        let marks = speech.testing_teardownMarks()
        guard let stop = marks.firstIndex(of: .engineStop),
              let deactivate = marks.firstIndex(of: .sessionDeactivate) else {
            XCTFail("teardown marks \(marks) missing stop-then-deactivate")
            return
        }
        XCTAssertLessThan(stop, deactivate)
        XCTAssertEqual(speech.audioEngineTeardownCount, 1)
    }

    func testCancelDuringSpeechPermissionAwaitDoesNotStartRecognition() async throws {
        let entered = expectation(description: "permission await")
        let gate = OSAllocatedUnfairLock<CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>?>(initialState: nil)
        defer {
            SpeechManager.speechAuthorizationProvider = SpeechManager.defaultSpeechAuthorization
            let pending = gate.withLock { state -> CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>? in
                let current = state
                state = nil
                return current
            }
            pending?.resume(returning: .denied)
        }
        SpeechManager.speechAuthorizationProvider = {
            return await withCheckedContinuation { continuation in
                gate.withLock { $0 = continuation }
                entered.fulfill()
            }
        }

        let speech = SpeechManager()
        speech.startListening()
        if speech.voiceState == .error("Speech unavailable") {
            throw XCTSkip("Speech recognizer unavailable")
        }

        await fulfillment(of: [entered], timeout: 2)
        speech.cancel()
        let pending = gate.withLock { state -> CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>? in
            let current = state
            state = nil
            return current
        }
        pending?.resume(returning: .authorized)
        await speech.testing_flushEngineQueue()
        await Task.yield()

        XCTAssertEqual(speech.voiceState, .idle)
        XCTAssertEqual(speech.recognitionAttempts, 0)
        XCTAssertEqual(speech.audioEngineTeardownCount, 0)
        XCTAssertFalse(speech.authorizationDenied)
    }
}
