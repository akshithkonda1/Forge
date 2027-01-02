import XCTest
@testable import ForgeCore

final class AriaSpokenTextTests: XCTestCase {
    private func say(_ text: String, limit: Int = AriaSpokenText.defaultLimit) -> String {
        AriaSpokenText.prepare(text, limit: limit) ?? "<nil>"
    }

    func testMarkdownMarksAreNotSpoken() {
        XCTAssertEqual(say("**Sleep** was _solid_ and `HRV` is up"), "Sleep was solid and HRV is up.")
        let heading = say("## Today\n- Squat\n- Bench\n1. Row")
        XCTAssertEqual(heading, "Today. Squat. Bench. Row.")
        let spoken = say("**a** `c` _d_ | e")
        for mark in ["*", "`", "_", "|"] {
            XCTAssertFalse(spoken.contains(mark), mark)
        }
    }

    func testLinksKeepTheirLabelAndBareURLsAreDropped() {
        XCTAssertEqual(say("See [the guide](https://example.com/x) now"), "See the guide now.")
        XCTAssertEqual(say("Read https://example.com/very/long now"), "Read now.")
    }

    func testCodeBlocksAreSkipped() {
        XCTAssertEqual(say("Try this:\n```\nlet x = 1\n```\nThen rest"), "Try this: Then rest.")
    }

    func testEmojiAreRemovedButNumbersSurvive() {
        XCTAssertEqual(say("Nice work 💪🔥 on 3 sets ✅"), "Nice work on 3 sets.")
        XCTAssertEqual(say("Day 7 of 30"), "Day 7 of 30.")
    }

    func testPercentAndUnitsAreSaidInWords() {
        XCTAssertEqual(say("Readiness is 72%"), "Readiness is 72 percent.")
        XCTAssertEqual(say("Resting 58 bpm"), "Resting 58 beats per minute.")
        XCTAssertEqual(say("You slept 7.5 h"), "You slept 7.5 hours.")
        XCTAssertEqual(say("Glucose 104 mg/dL"), "Glucose 104 milligrams per deciliter.")
        XCTAssertEqual(say("Lift 80 kg for 8 reps"), "Lift 80 kilograms for 8 reps.")
    }

    func testOneIsSingular() {
        XCTAssertEqual(say("Rest 1 min"), "Rest 1 minute.")
        XCTAssertEqual(say("Rest 2 mins"), "Rest 2 minutes.")
        XCTAssertEqual(say("Walk 1 h"), "Walk 1 hour.")
    }

    func testUnitsInsideWordsAreLeftAlone() {
        XCTAssertEqual(say("Try the 5k route"), "Try the 5k route.")
        XCTAssertEqual(say("The 2nd gym has 3 hills"), "The 2nd gym has 3 hills.")
        XCTAssertEqual(say("Version 1.5hz"), "Version 1.5hz.")
    }

    func testSymbolsBecomeWords() {
        XCTAssertEqual(say("Sleep & water"), "Sleep and water.")
        XCTAssertEqual(say("Aim for ~8 glasses"), "Aim for about 8 glasses.")
        XCTAssertEqual(say("Push vs pull"), "Push versus pull.")
        XCTAssertEqual(say("3 × 10"), "3 times 10.")
    }

    func testDashesBecomeCommasLikeBefore() {
        XCTAssertEqual(say("Easy day — keep it short"), "Easy day, keep it short.")
        XCTAssertEqual(say("Easy - keep it short"), "Easy, keep it short.")
    }

    func testEveryLineEndsOnFullStopPunctuation() {
        XCTAssertEqual(say("Drink some water"), "Drink some water.")
        XCTAssertEqual(say("Ready?"), "Ready?")
        XCTAssertEqual(say("Go,"), "Go.")
    }

    func testNothingSayableIsNil() {
        XCTAssertNil(AriaSpokenText.prepare("   \n  "))
        XCTAssertNil(AriaSpokenText.prepare("💪🔥"))
        XCTAssertNil(AriaSpokenText.prepare("```\ncode\n```"))
    }

    func testALongReplyIsCutAtASentenceNotMidWord() {
        let sentence = "This is a full sentence about sleep. "
        let text = String(repeating: sentence, count: 40)
        let spoken = say(text, limit: 200)
        XCTAssertLessThanOrEqual(spoken.count, 200)
        XCTAssertTrue(spoken.hasSuffix("."))
        XCTAssertTrue(spoken.hasSuffix("sleep."))
    }

    func testALongRunWithNoSentenceEndsIsCutOnAWord() {
        let text = Array(repeating: "word", count: 300).joined(separator: " ")
        let spoken = say(text, limit: 100)
        XCTAssertLessThanOrEqual(spoken.count, 101)
        XCTAssertFalse(spoken.contains("wor."))
        XCTAssertTrue(spoken.hasSuffix("word."))
    }

    func testPreparingTwiceChangesNothing() {
        let samples = [
            "**Readiness** is 72% — rest 1 min 💪\n- Squat 80 kg\n- Sleep 7.5 h",
            "See [guide](https://x.y) & rest ~8 h",
            "Plain sentence.",
        ]
        for sample in samples {
            let once = AriaSpokenText.prepare(sample)
            let twice = once.flatMap { AriaSpokenText.prepare($0) }
            XCTAssertEqual(once, twice, sample)
        }
    }

    func testTheSpokenLineKeepsTheFriendCoachWordsAndAddsNoneBanned() {
        let spoken = say("Easy day today, keep it short and walk.")
        XCTAssertEqual(spoken, "Easy day today, keep it short and walk.")
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(spoken))
    }
}
