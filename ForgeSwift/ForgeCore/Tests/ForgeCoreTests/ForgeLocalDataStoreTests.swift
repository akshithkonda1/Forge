import XCTest
@testable import ForgeCore

final class ForgeLocalDataStoreTests: XCTestCase {

    private var suite: String!
    private var sharedSuite: String!
    private var defaults: UserDefaults!
    private var shared: UserDefaults!
    private var people: InMemorySecureStore!
    private var main: InMemorySecureStore!
    private var root: URL!
    private var caches: URL!

    override func setUp() {
        super.setUp()
        suite = "forge.localdata.\(UUID().uuidString)"
        sharedSuite = "forge.localdata.shared.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        shared = UserDefaults(suiteName: sharedSuite)
        defaults.removePersistentDomain(forName: suite)
        shared.removePersistentDomain(forName: sharedSuite)
        people = InMemorySecureStore()
        main = InMemorySecureStore()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("forge-localdata-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("Application Support", isDirectory: true)
        caches = base.appendingPathComponent("Caches", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        shared.removePersistentDomain(forName: sharedSuite)
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        super.tearDown()
    }

    private var locations: ForgeLocalDataLocations {
        ForgeLocalDataLocations(
            defaults: defaults,
            defaultsDomain: suite,
            sharedDefaults: shared,
            sharedDomain: sharedSuite,
            keychain: ["com.forge.ForgeSwift": main, "com.forge.ForgeSwift.people": people],
            applicationSupport: root,
            preserved: [ForgeDepartureCopy.folderName, "Kokoro82M"],
            notExported: ["Forge/Reliability", "health-device-catalog.json"],
            scratchFolders: [caches]
        )
    }

    private func write(_ text: String, _ rel: String) throws {
        let url = rel.split(separator: "/").reduce(root!) { $0.appendingPathComponent(String($1)) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ rel: String) -> String? {
        let url = rel.split(separator: "/").reduce(root!) { $0.appendingPathComponent(String($1)) }
        return (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    private func seed() throws {
        defaults.set(Data(#"{"name":"Sam"}"#.utf8), forKey: "forge.user.profile.v1")
        defaults.set(true, forKey: "forge.aria.meet.v1")
        defaults.set("weekly", forKey: "lifestyle.stressLevel")
        defaults.set("tok-123", forKey: "forge.aria.authToken")
        defaults.set(Data("pending-siri".utf8), forKey: PendingSiriRoute.key)
        defaults.set("https://evil.test", forKey: "forge.api.baseURL")
        defaults.set("en", forKey: "AppleLanguagesTest")
        shared.set(Data("widget".utf8), forKey: "forge.widget.snapshot")
        try people.set(Data(#"[{"name":"Alex"}]"#.utf8), forKey: "forge.people.v1")
        try main.set(Data("session".utf8), forKey: "forge.aria.authSession")
        try main.set(Data(#"{"step":3}"#.utf8), forKey: "forge.onboarding.draft.v2")
        try write("memory", "ForgeAriaContext/aria-context-memory.json")
        try write("sealed", "ForgeCycleVault/live.box")
        try write("logs", "Forge/Reliability/ledger.json")
        try write("cache", "health-device-catalog.json")
        try write("model", "Kokoro82M/model.bin")
        try write("kept", "\(ForgeDepartureCopy.folderName)/kept-context.json")
        try Data("tmp".utf8).write(to: caches.appendingPathComponent("scratch.bin"))
    }

    func testCaptureTakesEverythingButCredentialsServerSettingsAndPreservedFiles() throws {
        try seed()
        let restore = ForgeLocalDataStore.capture(locations)

        let settings = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: restore.defaults, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(settings["forge.aria.meet.v1"] as? Bool, true)
        XCTAssertEqual(settings["lifestyle.stressLevel"] as? String, "weekly", "Keys without the forge prefix come too")
        XCTAssertNil(settings["forge.aria.authToken"], "Credentials never leave")
        XCTAssertNil(settings[PendingSiriRoute.key], "A waiting Siri route is not exported")
        XCTAssertNil(settings["forge.api.baseURL"], "Server settings never leave")
        XCTAssertNil(settings["AppleLanguagesTest"], "Apple's own keys are left out")
        XCTAssertFalse(restore.sharedDefaults.isEmpty)

        XCTAssertEqual(restore.keychain["com.forge.ForgeSwift.people"]?["forge.people.v1"], Data(#"[{"name":"Alex"}]"#.utf8))
        XCTAssertEqual(restore.keychain["com.forge.ForgeSwift"]?.keys.sorted(), ["forge.onboarding.draft.v2"])

        XCTAssertEqual(Set(restore.files.keys), ["ForgeAriaContext/aria-context-memory.json", "ForgeCycleVault/live.box"])
    }

    func testEraseRemovesEverythingExceptPreservedFolders() throws {
        try seed()
        ForgeLocalDataStore.erase(locations)

        XCTAssertNil(defaults.persistentDomain(forName: suite)?["forge.aria.meet.v1"])
        XCTAssertNil(defaults.object(forKey: "forge.user.profile.v1"))
        XCTAssertNil(shared.object(forKey: "forge.widget.snapshot"))
        XCTAssertTrue(try people.allKeys().isEmpty)
        XCTAssertTrue(try main.allKeys().isEmpty, "Sign-in goes with the erase")
        XCTAssertNil(read("ForgeAriaContext/aria-context-memory.json"))
        XCTAssertNil(read("ForgeCycleVault/live.box"))
        XCTAssertNil(read("Forge/Reliability/ledger.json"))
        XCTAssertNil(read("health-device-catalog.json"))
        XCTAssertEqual(read("Kokoro82M/model.bin"), "model", "The voice model download stays")
        XCTAssertEqual(read("\(ForgeDepartureCopy.folderName)/kept-context.json"), "kept", "The kept copy stays")
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: caches.path)).isEmpty)
    }

    func testCaptureEraseApplyRoundTripReplacesWhatIsThere() throws {
        try seed()
        let restore = ForgeLocalDataStore.capture(locations)
        ForgeLocalDataStore.erase(locations)
        defaults.set("new", forKey: "forge.created.after.erase")
        ForgeLocalDataStore.erase(locations)
        ForgeLocalDataStore.apply(restore, to: locations)

        XCTAssertEqual(defaults.object(forKey: "forge.aria.meet.v1") as? Bool, true)
        XCTAssertEqual(defaults.data(forKey: "forge.user.profile.v1"), Data(#"{"name":"Sam"}"#.utf8))
        XCTAssertNil(defaults.object(forKey: "forge.created.after.erase"))
        XCTAssertNil(defaults.object(forKey: "forge.aria.authToken"))
        XCTAssertNil(defaults.object(forKey: PendingSiriRoute.key), "Restore must not replay a Siri route")
        XCTAssertEqual(shared.data(forKey: "forge.widget.snapshot"), Data("widget".utf8))
        XCTAssertEqual(try people.data(forKey: "forge.people.v1"), Data(#"[{"name":"Alex"}]"#.utf8))
        XCTAssertNil(try main.data(forKey: "forge.aria.authSession"))
        XCTAssertEqual(read("ForgeAriaContext/aria-context-memory.json"), "memory")
        XCTAssertEqual(read("ForgeCycleVault/live.box"), "sealed")
    }

    func testExportOmitsThePendingSiriRouteAndRestoreRejectsIt() throws {
        defaults.set(Data("pending-siri".utf8), forKey: PendingSiriRoute.key)
        defaults.set(true, forKey: "forge.aria.meet.v1")
        let captured = ForgeLocalDataStore.capture(locations)
        let exported = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: captured.defaults, options: [], format: nil) as? [String: Any]
        )
        XCTAssertNil(exported[PendingSiriRoute.key])
        XCTAssertEqual(exported["forge.aria.meet.v1"] as? Bool, true)

        let hostile = ForgeLocalDataRestore(
            defaults: try PropertyListSerialization.data(
                fromPropertyList: [
                    PendingSiriRoute.key: Data("replay-me".utf8),
                    "forge.aria.meet.v1": true,
                ],
                format: .binary,
                options: 0
            )
        )
        ForgeLocalDataStore.erase(locations)
        ForgeLocalDataStore.apply(hostile, to: locations)
        XCTAssertNil(defaults.object(forKey: PendingSiriRoute.key), "Restore must reject a planted Siri route")
        XCTAssertEqual(defaults.object(forKey: "forge.aria.meet.v1") as? Bool, true)
    }

    func testApplyRefusesUnsafePathsUnknownServicesCredentialsAndServerSettings() throws {
        let hostile = ForgeLocalDataRestore(
            defaults: try PropertyListSerialization.data(
                fromPropertyList: ["forge.api.baseURL": "https://evil.test", "forge.ok": 1],
                format: .binary,
                options: 0
            ),
            keychain: [
                "com.evil.service": ["x": Data([1])],
                "com.forge.ForgeSwift": ["forge.aria.authToken": Data([2])],
            ],
            files: [
                "../escape.txt": Data("no".utf8),
                "/etc/passwd": Data("no".utf8),
                "a/./b.txt": Data("no".utf8),
                "Kokoro82M/model.bin": Data("swapped".utf8),
                "\(ForgeDepartureCopy.folderName)/kept-context.json": Data("swapped".utf8),
                "ok/file.txt": Data("yes".utf8),
            ]
        )
        try write("model", "Kokoro82M/model.bin")
        ForgeLocalDataStore.apply(hostile, to: locations)

        XCTAssertNil(defaults.object(forKey: "forge.api.baseURL"))
        XCTAssertEqual(defaults.integer(forKey: "forge.ok"), 1)
        XCTAssertNil(try main.data(forKey: "forge.aria.authToken"))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: root.deletingLastPathComponent().appendingPathComponent("escape.txt").path))
        XCTAssertEqual(read("Kokoro82M/model.bin"), "model")
        XCTAssertNil(read("\(ForgeDepartureCopy.folderName)/kept-context.json"))
        XCTAssertNil(read("a/b.txt"))
        XCTAssertEqual(read("ok/file.txt"), "yes")
    }

    // MARK: Kept copy and launch

    func testKeptCopyExpiresAfterThirtyDays() throws {
        let kept = ForgeDepartureCopy(applicationSupport: root)
        let made = Date(timeIntervalSince1970: 1_796_860_800)
        try kept.save(Data("file".utf8), createdAt: made)
        XCTAssertEqual(kept.meta, .init(createdAt: made))
        XCTAssertEqual(kept.load(), Data("file".utf8))

        kept.purgeExpired(now: made.addingTimeInterval(29 * 86_400))
        XCTAssertNotNil(kept.load())
        kept.purgeExpired(now: made.addingTimeInterval(30 * 86_400))
        XCTAssertNil(kept.load())
        XCTAssertNil(kept.meta)
    }

    func testLaunchFinishesAPendingEraseAndKeepsTheCopy() throws {
        try seed()
        let kept = ForgeDepartureCopy(applicationSupport: root)
        try kept.save(Data("file".utf8), createdAt: Date())
        try kept.markPendingErase()

        XCTAssertEqual(ForgeLocalDataLaunch.finishPending(locations: locations, kept: kept), .erased)
        XCTAssertNil(defaults.object(forKey: "forge.aria.meet.v1"))
        XCTAssertFalse(kept.hasPendingErase)
        XCTAssertEqual(kept.load(), Data("file".utf8))
        XCTAssertEqual(ForgeLocalDataLaunch.finishPending(locations: locations, kept: kept), .nothing)
    }

    func testLaunchFinishesAStagedImportAsAReplace() throws {
        try seed()
        let restore = ForgeLocalDataStore.capture(locations)
        ForgeLocalDataStore.erase(locations)
        defaults.set("other account", forKey: "forge.user.profile.v1")
        let kept = ForgeDepartureCopy(applicationSupport: root)
        try kept.stageImport(restore)

        XCTAssertEqual(ForgeLocalDataLaunch.finishPending(locations: locations, kept: kept), .imported)
        XCTAssertEqual(defaults.data(forKey: "forge.user.profile.v1"), Data(#"{"name":"Sam"}"#.utf8))
        XCTAssertEqual(read("ForgeCycleVault/live.box"), "sealed")
        XCTAssertFalse(kept.hasStagedImport)
    }
}
