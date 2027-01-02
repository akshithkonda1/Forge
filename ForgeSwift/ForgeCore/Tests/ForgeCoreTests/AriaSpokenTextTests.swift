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

    func testNumberRangesAreSpokenAsRanges() {
        XCTAssertEqual(say("Do 8–12 reps"), "Do 8 to 12 reps.")
        XCTAssertEqual(say("Do 8-12 reps"), "Do 8 to 12 reps.")
        XCTAssertEqual(say("Hold 30 – 45 seconds"), "Hold 30 to 45 seconds.")
        XCTAssertEqual(say("Angle 45–60°F"), "Angle 45 to 60 degrees Fahrenheit.")
    }

    func testDatesAndNumberChainsAreNotTurnedIntoRanges() {
        XCTAssertEqual(say("Logged on 2027-01-02"), "Logged on 2027-01-02.")
        XCTAssertEqual(say("Try the 5-3-1 plan"), "Try the 5-3-1 plan.")
    }

    func testClippingNeverStopsInsideADecimal() {
        let text = "Intro sentence here. " + String(repeating: "Steady words. ", count: 3) + "You slept 7.5 hours last night and felt rested. Then more follows after that."
        // Limit lands just after the "7." of "7.5".
        let limit = (text as NSString).range(of: "7.").location + 2
        let spoken = say(text, limit: limit)
        XCTAssertFalse(spoken.hasSuffix("7."), spoken)
        XCTAssertTrue(spoken.hasSuffix("words."), spoken)
    }

    func testQuotedListsAndHeadingsLoseEveryMark() {
        XCTAssertEqual(say("> - Squat\n> 1. Bench\n- ## Row"), "Squat. Bench. Row.")
    }

    func testCompoundUnitsAreSaidWhole() {
        XCTAssertEqual(say("Aim for 2 g/kg"), "Aim for 2 grams per kilogram.")
        XCTAssertEqual(say("Pace 6 min/km"), "Pace 6 minutes per kilometer.")
        XCTAssertEqual(say("Speed 10 km/h"), "Speed 10 kilometers per hour.")
        XCTAssertEqual(say("Protein 1 g/kg"), "Protein 1 gram per kilogram.")
        XCTAssertEqual(say("Use and/or"), "Use and/or.")
    }

    func testAUrlEndingASentenceKeepsItsFullStop() {
        XCTAssertEqual(say("See https://example.com/x. Then rest"), "See. Then rest.")
        XCTAssertEqual(say("Read (https://example.com/x) now"), "Read now.")
    }

    func testLargeNumberRangesAreSpokenAsRanges() {
        XCTAssertEqual(say("Aim for 2,000–2,500 calories"), "Aim for 2,000 to 2,500 calories.")
        XCTAssertEqual(say("Walk 8000-10000 steps"), "Walk 8000 to 10000 steps.")
        XCTAssertEqual(say("Do 8-12, then rest"), "Do 8 to 12, then rest.")
    }

    func testClippingKeepsASentenceThatClosesWithAQuote() {
        let text = "Intro sentence here. She said \"keep it short.\" " + String(repeating: "More words follow without any stop ", count: 20)
        let spoken = say(text, limit: 120)
        XCTAssertTrue(spoken.hasSuffix("short.\""), spoken)
    }

    func testNumberedHeadingsKeepTheirStepNumbers() {
        XCTAssertEqual(say("## 1. Warm up\n## 2. Lift"), "1: Warm up. 2: Lift.")
        XCTAssertEqual(say("> ## 1. Warm up"), "1: Warm up.")
        XCTAssertEqual(say("1. Squat\n2. Bench"), "Squat. Bench.")
    }

    func testPreparingANumberedHeadingTwiceChangesNothing() {
        let once = AriaSpokenText.prepare("## 1. Warm up\n## 2. Lift")
        XCTAssertEqual(once.flatMap { AriaSpokenText.prepare($0) }, once)
    }
}
