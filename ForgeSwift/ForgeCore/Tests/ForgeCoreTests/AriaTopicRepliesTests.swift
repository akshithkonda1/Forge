import XCTest
@testable import ForgeCore

final class AriaTopicRepliesTests: XCTestCase {
    func testProteinAndOffTopicGetDirectAnswers() {
        XCTAssertEqual(AriaTopicReplies.reply(for: "how much protein should I eat?"), AriaTopicReplies.proteinReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "can you help me write an email to my boss?"), AriaTopicReplies.offTopicReply)
    }

    func testCoachingTurnsAreLeftAlone() {
        XCTAssertNil(AriaTopicReplies.reply(for: "should I train today?"))
        XCTAssertNil(AriaTopicReplies.reply(for: "draft an email to my physio"))
        XCTAssertNil(AriaTopicReplies.reply(for: "write a speech about running"))
    }
}
