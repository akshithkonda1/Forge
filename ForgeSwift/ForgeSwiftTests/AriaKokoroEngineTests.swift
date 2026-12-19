import XCTest
import ForgeCore
@testable import ForgeSwift

@MainActor
final class AriaKokoroEngineTests: XCTestCase {

    override func tearDown() async throws {
        AriaKokoroEngine.resetForTests()
        AriaKokoroModelStore.shared.resetForTests()
        try await super.tearDown()
    }

    func testNormalReplyReturnsNonEmptyAudioOnTheRuntimeSynthesizer() async {
        let pcm: [Float] = [0.12, -0.08, 0.05, 0.0, -0.02]
        var rendered: [Float] = []
        var played: [Float] = []
        AriaKokoroRuntimeSynthesizer.shared.installTestBackend(
            AriaKokoroEngineTestBackend(
                modelPresent: true,
                load: { true },
                render: { _, _, _ in
                    rendered = pcm
                    return pcm
                },
                play: { samples in
                    played = samples
                    return true
                }
            )
        )
        let ok = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertTrue(ok)
        XCTAssertFalse(rendered.isEmpty, "synthesis must return non-empty audio")
        XCTAssertTrue(AriaKokoroAudioPolicy.isPlayable(rendered))
        XCTAssertEqual(played, pcm)
        XCTAssertEqual(AriaKokoroRuntimeSynthesizer.shared.loadState.loadAttempts, 1)
    }

    func testEmptyAudioIsAFailedSpeakAndIsNotPlayed() async {
        var playCount = 0
        var renderCount = 0
        AriaKokoroRuntimeSynthesizer.shared.installTestBackend(
            AriaKokoroEngineTestBackend(
                modelPresent: true,
                load: { true },
                render: { _, _, _ in
                    renderCount += 1
                    return []
                },
                play: { _ in
                    playCount += 1
                    XCTFail("empty Kokoro audio must not reach the player")
                    return true
                }
            )
        )
        let ok = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertFalse(ok, "empty Kokoro audio must not count as speech")
        XCTAssertEqual(playCount, 0)
        XCTAssertEqual(renderCount, 1 + AriaKokoroAudioPolicy.synthesisRetryLimit)
        XCTAssertEqual(AriaKokoroAudioPolicy.decide([]), .silentFailure)
    }

    func testLoadAndSynthesisRetryHappenExactlyOnce() async {
        var loads = 0
        AriaKokoroRuntimeSynthesizer.shared.installTestBackend(
            AriaKokoroEngineTestBackend(
                modelPresent: true,
                load: {
                    loads += 1
                    return false
                },
                render: { _, _, _ in
                    XCTFail("synthesis must not run when load failed")
                    return []
                },
                play: { _ in
                    XCTFail("play must not run when load failed")
                    return true
                }
            )
        )
        let firstSpeak = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertFalse(firstSpeak)
        XCTAssertEqual(loads, 1)
        let blockedSpeak = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertFalse(blockedSpeak)
        XCTAssertEqual(loads, 1, "hard failure must not reload by itself")

        AriaKokoroEngine.noteRuntimeBecameAvailable()
        let retrySpeak = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertFalse(retrySpeak)
        XCTAssertEqual(loads, 2, "load retries exactly once after the runtime lands")

        AriaKokoroEngine.noteRuntimeBecameAvailable()
        let secondGrant = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertFalse(secondGrant)
        XCTAssertEqual(loads, 2, "a second grant must not load again")

        var renders = 0
        AriaKokoroEngine.resetForTests()
        AriaKokoroRuntimeSynthesizer.shared.installTestBackend(
            AriaKokoroEngineTestBackend(
                modelPresent: true,
                load: { true },
                render: { _, _, _ in
                    renders += 1
                    return []
                },
                play: { _ in false }
            )
        )
        let emptySpeak = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertFalse(emptySpeak)
        XCTAssertEqual(renders, 1 + AriaKokoroAudioPolicy.synthesisRetryLimit)
    }

    func testFirstSpeakLoadFailureThroughRegistryIsSilenceAndShownText() async {
        AriaKokoroEngine.resetForTests()
        AriaKokoroRuntimeLoader.testingBundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ForgeTests-missing-AriaKokoroRuntime.framework")
        let presence = AriaPresence.shared
        presence.resetSynthesizerStorageForTests()
        let previousMute = AriaSpokenMute.isMuted
        AriaSpokenMute.isMuted = false
        defer {
            AriaSpokenMute.isMuted = previousMute
            presence.resetSynthesizerStorageForTests()
            presence.stopSpeaking()
            AriaKokoroRuntimeLoader.resetForTests()
        }

        let line = "Hello from ARIA."
        XCTAssertEqual(AriaSpeechPrep.spokenLine(in: line), line)
        XCTAssertFalse(
            AriaPresence.appleFallbackPlaybackEnabled,
            "failed load must not hand off to Apple TTS"
        )

        let spoken = await AriaVoiceEngineRegistry.shared.speak(
            line,
            voiceID: AriaKokoroVoice.ariaPreset,
            speed: 1.0
        )
        XCTAssertFalse(spoken, "failed first speak is silence")
        XCTAssertNil(
            presence.synthesizerStorageForTests,
            "no fallback voice — AVSpeechSynthesizer stays unallocated"
        )
        XCTAssertFalse(presence.appleSynthesizerIsSpeaking)
        XCTAssertEqual(
            AriaKokoroVoice.loadFailedMessage,
            "Voice could not load. The text reply is shown."
        )

        presence.speak(line)
        let deadline = Date().addingTimeInterval(1)
        while presence.isSpeaking && Date() < deadline {
            await Task.yield()
        }
        XCTAssertFalse(presence.isSpeaking, "failed load leaves ARIA silent")
        XCTAssertNil(presence.synthesizerStorageForTests)
        XCTAssertEqual(
            AriaSpeechPrep.spokenLine(in: line),
            line,
            "the reply text stays on screen"
        )
    }

    func testSpeakFailsClosedWhenTheRuntimeIsMissing() async {
        AriaKokoroRuntimeSynthesizer.shared.installTestBackend(
            AriaKokoroEngineTestBackend(
                modelPresent: false,
                load: { true },
                render: { _, _, _ in
                    XCTFail("missing runtime must not synthesize")
                    return [0.1]
                },
                play: { _ in
                    XCTFail("missing runtime must not play")
                    return true
                }
            )
        )
        let ok = await AriaKokoroEngine.speak("Hello from ARIA.")
        XCTAssertFalse(ok)
        XCTAssertNil(AriaKokoroHostedOrigin.currentURL)
    }

    func testDownloadConsentPolicyMatchesReviewRule() {
        XCTAssertTrue(
            AriaKokoroVoicePromptPolicy.shouldPresent(
                hasLocalModel: false,
                alreadyConsented: false,
                declined: false
            )
        )
        XCTAssertTrue(AriaKokoroVoicePromptPolicy.body.contains("210 MB"))
        XCTAssertFalse(AriaKokoroVoice.usesOnDemandResources)
        XCTAssertFalse(AriaKokoroVoice.allowsNetworkAtSpeakTime)
    }

    func testDiscoverDoesNotCrashWhenBackgroundAssetsGroupIsInaccessible() async {
        // Unsigned simulator builds declare BAAppGroupID but cannot open the
        // group. discover() must return without touching AssetPackManager.
        await AriaKokoroModelStore.shared.discover()
        XCTAssertNil(AriaKokoroModelStore.shared.lastError)
    }

    func testOutputLevelStartsNilAndClampsIntoUnitInterval() {
        let presence = AriaPresence.shared
        presence.setOutputLevel(nil)
        XCTAssertNil(presence.outputLevel)

        presence.setOutputLevel(1.4)
        XCTAssertEqual(presence.outputLevel, 1)
        presence.setOutputLevel(-0.25)
        XCTAssertEqual(presence.outputLevel, 0)
        presence.setOutputLevel(0.42)
        XCTAssertEqual(presence.outputLevel ?? -1, 0.42, accuracy: 0.000_000_1)
        presence.setOutputLevel(nil)
    }

    func testZeroOutputLevelIsDistinctFromNil() {
        let presence = AriaPresence.shared
        presence.setOutputLevel(0)
        XCTAssertNotNil(presence.outputLevel)
        XCTAssertEqual(presence.outputLevel, 0)
        presence.setOutputLevel(nil)
        XCTAssertNil(presence.outputLevel)
    }

    func testStopAndFinishResetOutputLevelToNil() {
        let presence = AriaPresence.shared
        presence.setOutputLevel(0.55)
        presence.stopSpeaking()
        XCTAssertNil(presence.outputLevel)
        XCTAssertFalse(presence.isSpeaking)

        presence.setOutputLevel(0.2)
        presence.setOutputLevel(nil)
        XCTAssertNil(presence.outputLevel)

        AriaKokoroEngine.registerDefaultEngine()
        presence.setOutputLevel(0.7)
        AriaKokoroEngine.stop()
        XCTAssertNil(presence.outputLevel)
    }

    func testSynthesisProducesNonEmptyAudioWhenModelIsPresent() async throws {
        await AriaKokoroModelStore.shared.discover()
        guard AriaKokoroModelStore.shared.hasVerifiedRuntime else {
            throw XCTSkip("Kokoro-82M starter runtime is not on this CI host")
        }
        AriaKokoroEngine.resetForTests()
        guard AriaKokoroRuntimeLoader.engine() != nil else {
            throw XCTSkip("AriaKokoroRuntime image is not loadable in this test host")
        }
        let spoken = await AriaVoiceEngineRegistry.shared.speak(
            "Hello.",
            voiceID: AriaKokoroVoice.ariaPreset,
            speed: 1.0
        )
        XCTAssertTrue(spoken, "Kokoro synthesis through the loaded runtime must speak")
    }
}
