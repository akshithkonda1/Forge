import XCTest
import ForgeCore
@testable import ForgeSwift

/// "Delete local data" must erase what ARIA has learned on this phone, not
/// only the chat: the saved context, the context-memory file, the knowledge
/// notes and the health-continuity copy.
@MainActor
final class AriaMemoryEraseTests: XCTestCase {

    private let contextKey = "forge.aria.userContext" // gitleaks:allow — UserDefaults key name, not a credential
    private let userIdKey = "forge.aria.userId"
    private let continuityKey = "forge.health.continuity.v1"

    /// A memory save is queued on the background write queue just before
    /// the erase. The erase must land that save first and then delete the
    /// file, or the queued write would put the old memory back.
    func testEraseMemoryClearsContextNotesAndTheQueuedMemoryFile() {
        let aria = AriaContextStore.shared
        let defaults = UserDefaults.standard
        let keys = [contextKey, userIdKey, continuityKey, AriaKnowledgeLedgerStore.defaultsKey, AriaDreamJournal.storageKey]
        let savedDefaults = Dictionary(uniqueKeysWithValues: keys.compactMap { k in
            defaults.object(forKey: k).map { (k, $0) }
        })
        let savedContext = aria.context
        let savedMemory = aria.memory
        defer {
            aria.context = savedContext
            aria.replaceMemory(savedMemory)
            for k in keys {
                if let value = savedDefaults[k] {
                    defaults.set(value, forKey: k)
                } else {
                    defaults.removeObject(forKey: k)
                }
            }
        }

        let memoryFile = AriaContextMemoryStore.defaultDirectory()
            .appendingPathComponent(AriaContextMemoryStore.fileName)
        let oldUserId = aria.context.userId

        // Saves the context and queues a memory-file write.
        aria.addInsight("My knee aches on stairs after long runs.")
        XCTAssertFalse(aria.memory.items.isEmpty, "Precondition: the insight reached ARIA's memory")
        XCTAssertNotNil(defaults.data(forKey: contextKey))
        AriaKnowledgeLedgerStore.save(AriaKnowledgeLedger(facts: [
            AriaKnowledgeFact(category: .goals, kind: "user", summary: "I want earlier nights.", source: "user"),
        ]))
        defaults.set(Data("{}".utf8), forKey: continuityKey)

        aria.eraseForAccountDeletion()

        XCTAssertFalse(FileManager.default.fileExists(atPath: memoryFile.path),
                       "The queued save ran before the delete, not after it")
        XCTAssertEqual(aria.memory, AriaContextMemory.Snapshot())
        XCTAssertTrue(aria.context.lastInsights.isEmpty)
        XCTAssertNotEqual(aria.context.userId, oldUserId, "No trace of the old account id")
        XCTAssertNil(defaults.data(forKey: contextKey))
        XCTAssertNil(defaults.data(forKey: continuityKey))
        XCTAssertTrue(AriaKnowledgeLedgerStore.load().facts.isEmpty)
        XCTAssertNil(aria.lastHealthScout)
        XCTAssertNil(aria.lastDailyStory)
        XCTAssertNil(aria.lastObservedContext)
        XCTAssertNil(aria.lastProactiveInsight)
    }
}
