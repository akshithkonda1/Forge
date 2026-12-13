import XCTest
@testable import ForgeSwift

/// "Delete local data" must erase this account's ARIA transcript. It runs
/// `clearChatHistory()` while the storage key still names the account, then
/// signs out without saving the chat again.
@MainActor
final class ChatHistoryEraseTests: XCTestCase {

    /// A save is queued on the background chat queue, then the chat is
    /// cleared. The clear must land that save first and then remove it, or
    /// the queued write would put the transcript back after the delete.
    func testClearChatHistoryErasesThisAccountsSavedTranscript() {
        let store = AppStore()
        let key = store.chatSessionStorageKey()
        let keys = [
            key,
            AppStore.chatSessionKey,
            AppStore.chatHistoryKeyLegacyV2,
            AppStore.chatHistoryKeyLegacyV1,
            AppStore.chatXPKey,
            AppStore.chatLevelKey,
            AppStore.durableMemoryKey,
        ]
        let saved = Dictionary(uniqueKeysWithValues: keys.compactMap { k in
            UserDefaults.standard.object(forKey: k).map { (k, $0) }
        })
        defer {
            store.flushChatPersistence()
            for k in keys {
                if let value = saved[k] {
                    UserDefaults.standard.set(value, forKey: k)
                } else {
                    UserDefaults.standard.removeObject(forKey: k)
                }
            }
        }

        store.chat.chatMessages = [
            ChatMessage(id: UUID().uuidString, role: .user, content: "My knee hurts on stairs.", timestamp: Date()),
        ]
        store.chat.chatXP = 40
        store.persistChatSession()

        store.clearChatHistory()
        store.flushChatPersistence()

        XCTAssertNil(UserDefaults.standard.data(forKey: key), "The account's saved transcript is gone")
        XCTAssertNil(UserDefaults.standard.object(forKey: AppStore.chatXPKey))
        XCTAssertTrue(store.chat.chatMessages.isEmpty)
        XCTAssertEqual(store.chat.chatXP, 0)
    }

    // MARK: Failed replies ("Try again")

    private func failedTurn(question: String = "Plan my week?") -> [ChatMessage] {
        [
            ChatMessage(id: "q", role: .user, content: question, timestamp: Date()),
            ChatMessage(
                id: "failed", role: .trainer,
                content: "Forge couldn't complete that request. Try again in a moment.",
                timestamp: Date(), retryPrompt: question, retryPayload: "payload"
            ),
        ]
    }

    /// A failed reply is a prompt to retry, not something ARIA said: it must
    /// not come back after a relaunch.
    func testFailedReplyIsNeverSavedToTheTranscript() {
        let store = AppStore()
        let key = store.chatSessionStorageKey()
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            store.flushChatPersistence()
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }

        store.chat.chatMessages = failedTurn()
        store.persistChatSession()
        store.flushChatPersistence()
        store.chat.chatMessages = []
        store.restoreChatHistory()

        XCTAssertEqual(store.chat.chatMessages.map(\.id), ["q"])
        XCTAssertTrue(store.chat.chatMessages.allSatisfy { $0.retryPrompt == nil })
    }

    /// Retry removes the failure and the question it answered, so resending
    /// the question doesn't show it twice.
    func testRemovingFailedTurnDropsTheFailureAndItsQuestion() {
        let earlier = ChatMessage(id: "a", role: .trainer, content: "Morning.", timestamp: Date())
        let retry = AppStore.removingFailedTurn([earlier] + failedTurn(), failedID: "failed")
        XCTAssertEqual(retry?.messages.map(\.id), ["a"])
        XCTAssertEqual(retry?.prompt, "Plan my week?")
        XCTAssertEqual(retry?.payload, "payload")
    }

    func testRemovingFailedTurnKeepsAnUnrelatedUserTurn() {
        var messages = failedTurn()
        messages[0].content = "Something else"
        let retry = AppStore.removingFailedTurn(messages, failedID: "failed")
        XCTAssertEqual(retry?.messages.map(\.id), ["q"])
    }

    func testRemovingFailedTurnIgnoresANormalReply() {
        let reply = ChatMessage(id: "ok", role: .trainer, content: "Done.", timestamp: Date())
        XCTAssertNil(AppStore.removingFailedTurn([reply], failedID: "ok"))
        XCTAssertNil(AppStore.removingFailedTurn([reply], failedID: "missing"))
    }
}
