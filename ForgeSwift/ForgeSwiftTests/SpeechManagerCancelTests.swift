import XCTest
@testable import ForgeSwift

/// Cold interview `onDisappear` calls `SpeechManager.cancel()` before the
/// mic has ever started. That path must not touch `AVAudioEngine`.
@MainActor
final class SpeechManagerCancelTests: XCTestCase {

    func testCancelWithoutTapDoesNotTouchAudioEngine() {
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

        XCTAssertEqual(speech.audioEngineTeardownCount, 0)
        XCTAssertEqual(speech.voiceState, .idle)
        XCTAssertEqual(speech.recognizedText, "")
        XCTAssertEqual(speech.amplitude, 0)
        XCTAssertFalse(speech.isListening)
    }
}
