import XCTest
@testable import ForgeCore

final class SleepTonightDecisionTests: XCTestCase {

    func testGroggyPicksEarlierWindDownWithBecause() {
        let d = SleepTonightDecision.make(feeling: .groggy)
        XCTAssertEqual(d.primary, .earlierWindDown)
        XCTAssertEqual(d.actionTitle, "Earlier wind-down")
        XCTAssertTrue(d.because.localizedCaseInsensitiveContains("groggy"), d.because)
        XCTAssertTrue(d.receiptLine.contains("·"), d.receiptLine)
        XCTAssertTrue(d.softerWake)
        XCTAssertEqual(d.windDownEarlierMinutes, 15)
        XCTAssertFalse(d.receiptLine.localizedCaseInsensitiveContains("recovery"))
        XCTAssertFalse(d.ariaLine.localizedCaseInsensitiveContains("recovery"))
    }

    func testLateCaffeineRanksAboveGroggy() {
        let d = SleepTonightDecision.make(
            feeling: .groggy,
            factors: [.lateCaffeine]
        )
        XCTAssertEqual(d.primary, .caffeineCutoff)
        XCTAssertTrue(d.because.localizedCaseInsensitiveContains("caffeine"), d.because)
        XCTAssertEqual(d.preferredNudgeIds.first, SleepWindDownNotice.caffeineIdentifier)
    }

    func testShortStretchPicksEarlierWindDown() {
        let d = SleepTonightDecision.make(shortStretchHours: 1.2)
        XCTAssertEqual(d.primary, .earlierWindDown)
        XCTAssertTrue(d.because.contains("1.2"), d.because)
        XCTAssertTrue(d.softerWake)
    }

    func testQuietWeekClearsNudgesButKeepsPrimary() {
        let d = SleepTonightDecision.make(
            feeling: .groggy,
            quietWeek: true
        )
        XCTAssertEqual(d.primary, .earlierWindDown)
        XCTAssertTrue(d.preferredNudgeIds.isEmpty)
        XCTAssertTrue(d.glanceLine.localizedCaseInsensitiveContains("quiet week"), d.glanceLine)
        XCTAssertEqual(SleepNudgePolicy.allowed(decision: d), [])
    }

    func testNudgePolicyHonorsCaffeinePrimary() {
        let d = SleepTonightDecision.make(factors: [.lateCaffeine])
        XCTAssertEqual(
            SleepNudgePolicy.allowed(decision: d),
            [
                SleepWindDownNotice.caffeineIdentifier,
                SleepWindDownNotice.phoneIdentifier,
            ]
        )
    }

    func testFeelingReceiptMatchesDecision() {
        XCTAssertEqual(
            SleepFeeling.groggy.tonightReceipt,
            SleepTonightDecision.make(feeling: .groggy).receiptLine
        )
        XCTAssertEqual(
            SleepFeeling.rested.tonightReceipt,
            SleepTonightDecision.make(feeling: .rested).receiptLine
        )
    }

    func testRestedProtectsWindow() {
        let d = SleepTonightDecision.make(feeling: .rested)
        XCTAssertEqual(d.primary, .protectWindow)
        XCTAssertFalse(d.softerWake)
    }

    func testSameInputsSameShapeAcrossCopySurfaces() {
        let d = SleepTonightDecision.make(
            feeling: .groggy,
            factors: [.alcohol],
            shortStretchHours: 0.8
        )
        // Alcohol loses to groggy only if caffeine absent — groggy still wins over alcohol.
        XCTAssertEqual(d.primary, .earlierWindDown)
        XCTAssertTrue(d.receiptLine.contains(d.actionTitle))
        XCTAssertTrue(d.receiptLine.contains(d.because))
        XCTAssertTrue(d.ariaLine.contains(d.actionTitle) || d.ariaLine.contains("Earlier"), d.ariaLine)
        XCTAssertTrue(d.briefingBeat.localizedCaseInsensitiveContains("ARIA"), d.briefingBeat)
        XCTAssertTrue(d.briefingBeat.contains(d.actionTitle), d.briefingBeat)
        XCTAssertEqual(d.lifestyleTag, "sleep_tonight:\(d.primary.rawValue)")
        XCTAssertNil(SleepCoachCopy.containsBannedPhrase(d.receiptLine), d.receiptLine)
        XCTAssertNil(SleepCoachCopy.containsBannedPhrase(d.briefingBeat), d.briefingBeat)
        XCTAssertNil(SleepCoachCopy.containsBannedPhrase(d.ariaLine), d.ariaLine)
    }

    func testAriaLineIsThePersonsOwnOneplanAsk() {
        // openChat auto-sends this as the person's message, so it must read as
        // something they would say — never a system-style instruction to ARIA.
        let d = SleepTonightDecision.make(feeling: .groggy)
        XCTAssertTrue(d.ariaLine.contains(d.receiptLine), d.ariaLine)
        XCTAssertTrue(d.ariaLine.localizedCaseInsensitiveContains("one plan"), d.ariaLine)
        XCTAssertTrue(d.ariaLine.contains("Soften my wake"), d.ariaLine)
        XCTAssertFalse(d.ariaLine.localizedCaseInsensitiveContains("You are ARIA"), d.ariaLine)
        XCTAssertFalse(d.ariaLine.localizedCaseInsensitiveContains("do not"), d.ariaLine)
        XCTAssertTrue(d.morningAction.localizedCaseInsensitiveContains("wind-down"), d.morningAction)

        let rested = SleepTonightDecision.make(feeling: .rested)
        XCTAssertFalse(rested.ariaLine.contains("Soften my wake"), rested.ariaLine)
    }

    func testCaffeineCutoffCannotReadAsHaveCaffeineNow() {
        let d = SleepTonightDecision.make(factors: [.lateCaffeine])
        XCTAssertEqual(d.actionTitle, "No more caffeine today")
        XCTAssertTrue(d.glanceLine.hasPrefix("No more caffeine"), d.glanceLine)
        XCTAssertFalse(d.receiptLine.localizedCaseInsensitiveContains("caffeine now"), d.receiptLine)
    }

    func testBecauseSentenceIsCapitalisedForNotificationBodies() {
        let d = SleepTonightDecision.make(feeling: .groggy)
        XCTAssertEqual(d.becauseSentence, "Because you felt groggy.")
        let stretch = SleepTonightDecision.make(shortStretchHours: 1.2)
        XCTAssertEqual(stretch.because, "because of a 1.2h short stretch")
    }
}
