import XCTest
@testable import ForgeCore

final class AriaTopicRepliesTests: XCTestCase {
    func testProteinAndOffTopicGetDirectAnswers() {
        XCTAssertEqual(AriaTopicReplies.reply(for: "how much protein should I eat?"), AriaTopicReplies.proteinReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "how much protein do I need?"), AriaTopicReplies.proteinReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "can you help me write an email to my boss?"), AriaTopicReplies.offTopicReply)
    }

    func testCoachingTurnsAreLeftAlone() {
        XCTAssertNil(AriaTopicReplies.reply(for: "should I train today?"))
        XCTAssertNil(AriaTopicReplies.reply(for: "draft an email to my physio"))
        XCTAssertNil(AriaTopicReplies.reply(for: "write a speech about running"))
        XCTAssertNil(AriaTopicReplies.reply(for: "write a letter saying I ran a mile"))
        XCTAssertNil(AriaTopicReplies.reply(for: "write a letter saying I ran a race"))
        XCTAssertNil(AriaTopicReplies.reply(for: "write a letter saying I ran a 5k"))
        XCTAssertNil(AriaTopicReplies.reply(for: "write a poem about the race I ran"))
        XCTAssertNil(AriaTopicReplies.reply(for: "how much protein do eggs have?"))
        XCTAssertNil(AriaTopicReplies.reply(for: "how many grams of protein do eggs have?"))
    }

    func testOffTopicRanPhrasesStayOffTopic() {
        XCTAssertEqual(AriaTopicReplies.reply(for: "write an email saying I ran a script"), AriaTopicReplies.offTopicReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "write an email saying I ran out"), AriaTopicReplies.offTopicReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "write an email saying I ran into my boss"), AriaTopicReplies.offTopicReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "write an email saying I ran late"), AriaTopicReplies.offTopicReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "write an email saying I am running late"), AriaTopicReplies.offTopicReply)
        XCTAssertEqual(AriaTopicReplies.reply(for: "write a letter saying the bus runs late"), AriaTopicReplies.offTopicReply)
    }
}
