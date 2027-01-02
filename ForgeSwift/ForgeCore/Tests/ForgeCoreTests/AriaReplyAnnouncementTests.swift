import XCTest
@testable import ForgeCore

final class AriaReplyAnnouncementTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testTheFirstSentenceIsRead() {
        let text = AriaReplyAnnouncement.text(for: "Easy day today. Keep it short and walk.", sentAt: now, now: now)
        XCTAssertEqual(text, "ARIA replied. Easy day today.")
    }

    func testMarkdownMarksAreNotReadAloud() {
        let text = AriaReplyAnnouncement.text(for: "## Today\n**Sleep** was `7 h`.", sentAt: now, now: now)
        XCTAssertEqual(text, "ARIA replied. Today Sleep was 7 h.")
    }

    func testANumberWithADecimalPointDoesNotEndTheSentence() {
        let text = AriaReplyAnnouncement.text(for: "You slept 7.5 hours last night. Nice.", sentAt: now, now: now)
        XCTAssertEqual(text, "ARIA replied. You slept 7.5 hours last night.")
    }

    func testALongOpeningIsCutOnAWord() {
        let long = Array(repeating: "word", count: 100).joined(separator: " ")
        let text = AriaReplyAnnouncement.text(for: long, sentAt: now, now: now) ?? ""
        XCTAssertTrue(text.hasSuffix("…"))
        XCTAssertLessThanOrEqual(text.count, "ARIA replied. ".count + AriaReplyAnnouncement.maxLength + 1)
        XCTAssertFalse(text.dropLast().hasSuffix(" "))
    }

    func testRestoredHistoryIsNotAnnounced() {
        XCTAssertNil(AriaReplyAnnouncement.text(for: "Hello there.", sentAt: now.addingTimeInterval(-3_600), now: now))
    }

    func testAReplyTimestampedFarInTheFutureIsNotAnnounced() {
        XCTAssertNil(AriaReplyAnnouncement.text(for: "Hello there.", sentAt: now.addingTimeInterval(3_600), now: now))
    }

    func testABlankReplyIsNotAnnounced() {
        XCTAssertNil(AriaReplyAnnouncement.text(for: "   \n ", sentAt: now, now: now))
        XCTAssertNil(AriaReplyAnnouncement.text(for: "***", sentAt: now, now: now))
    }

    func testAReplyWithNoPunctuationIsReadWhole() {
        XCTAssertEqual(AriaReplyAnnouncement.text(for: "Drink some water", sentAt: now, now: now), "ARIA replied. Drink some water")
    }
}
