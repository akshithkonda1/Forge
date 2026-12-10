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
}
