import Foundation

/// The exact bytes Forge writes back when a departure export is restored:
/// Forge's settings, the settings shared with the widget and Watch, the
/// Keychain items and the Application Support files. Never sign-in
/// credentials or server settings (`ForgeLocalDataStore.isPortable`).
public struct ForgeLocalDataRestore: Codable, Equatable, Sendable {
    /// Binary property list of Forge's own settings (`UserDefaults`).
    public var defaults: Data
    /// Binary property list of the settings shared with the widget and Watch.
    public var sharedDefaults: Data
    /// Keychain service → account → value.
    public var keychain: [String: [String: Data]]
    /// Path under Application Support → file bytes.
    public var files: [String: Data]

    public init(
        defaults: Data = Data(),
        sharedDefaults: Data = Data(),
        keychain: [String: [String: Data]] = [:],
        files: [String: Data] = [:]
    ) {
        self.defaults = defaults
        self.sharedDefaults = sharedDefaults
        self.keychain = keychain
        self.files = files
    }
}

/// Where Forge keeps data on this phone. "Delete local data" erases all of
/// it, a departure export captures it, and restore writes it back.
///
/// Paths in `preserved` and `notExported` are relative to Application Support
/// and match that entry and everything under it.
public struct ForgeLocalDataLocations {
    /// Forge's own settings, and the domain they are saved under (the bundle id).
    public var defaults: UserDefaults
    public var defaultsDomain: String
    /// Settings shared with the widget and Watch (the app group), if any.
    public var sharedDefaults: UserDefaults?
    public var sharedDomain: String?
    /// Keychain service → store.
    public var keychain: [String: EnumerableSecureStore]
    public var applicationSupport: URL
    /// Never exported, erased or overwritten: the kept departure copy and
    /// the downloaded voice model, which is an app download, not personal data.
    public var preserved: Set<String>
    /// Erased but not exported: diagnostics and caches nobody needs back.
    public var notExported: Set<String>
    /// Folders whose contents are erased and never exported (Caches, tmp).
    public var scratchFolders: [URL]

    public init(
        defaults: UserDefaults,
        defaultsDomain: String,
        sharedDefaults: UserDefaults? = nil,
        sharedDomain: String? = nil,
        keychain: [String: EnumerableSecureStore],
        applicationSupport: URL,
        preserved: Set<String> = [],
        notExported: Set<String> = [],
        scratchFolders: [URL] = []
    ) {
        self.defaults = defaults
        self.defaultsDomain = defaultsDomain
        self.sharedDefaults = sharedDefaults
        self.sharedDomain = sharedDomain
        self.keychain = keychain
        self.applicationSupport = applicationSupport
        self.preserved = preserved
        self.notExported = notExported
        self.scratchFolders = scratchFolders
    }
}

public enum ForgeLocalDataStore {
    /// Larger single files are left out of the export.
    public static let maxFileBytes = 20 * 1024 * 1024

    /// Settings and Keychain names that hold sign-in credentials. Never
    /// exported and never imported: an export must not carry a session.
    public static func isCredential(_ key: String) -> Bool {
        let lower = key.lowercased()
        let markers = ["authtoken", "accesstoken", "refreshtoken", "idtoken", "authsession",
                       "auth.session", "password", "secret", "credential"]
        return markers.contains { lower.contains($0) }
    }

    /// Settings that point the app at a server. Never exported or imported, so
    /// a crafted file can't redirect where Forge sends requests.
    public static func isDeviceConfiguration(_ key: String) -> Bool {
        let lower = key.lowercased()
        return lower.contains("baseurl") || lower.contains("devoverride") || lower.contains("endpoint")
    }

    /// Keys Apple's frameworks write into the app's settings.
    public static func isSystemKey(_ key: String) -> Bool {
        ["Apple", "NS", "com.apple.", "AK", "WebKit"].contains { key.hasPrefix($0) }
    }

    static func isPortable(_ key: String) -> Bool {
        // A waiting Siri route is a one-shot hand-off, not account data.
        // Export must not carry it, and restore must not replay it.
        key != PendingSiriRoute.key
            && !isCredential(key)
            && !isDeviceConfiguration(key)
            && !isSystemKey(key)
    }

    // MARK: Capture

    public static func capture(_ locations: ForgeLocalDataLocations) -> ForgeLocalDataRestore {
        ForgeLocalDataRestore(
            defaults: plist(portable(locations.defaults.persistentDomain(forName: locations.defaultsDomain))),
            sharedDefaults: plist(portable(sharedDomain(locations))),
            keychain: captureKeychain(locations),
            files: captureFiles(locations)
        )
    }

    private static func sharedDomain(_ locations: ForgeLocalDataLocations) -> [String: Any]? {
        guard let shared = locations.sharedDefaults, let domain = locations.sharedDomain else { return nil }
        return shared.persistentDomain(forName: domain)
    }

    private static func portable(_ domain: [String: Any]?) -> [String: Any] {
        (domain ?? [:]).filter { isPortable($0.key) }
    }

    private static func plist(_ dictionary: [String: Any]) -> Data {
        guard !dictionary.isEmpty else { return Data() }
        return (try? PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)) ?? Data()
    }

    private static func dictionary(from plist: Data) -> [String: Any] {
        guard !plist.isEmpty,
              let object = try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil),
              let dictionary = object as? [String: Any] else { return [:] }
        return dictionary
    }

    private static func captureKeychain(_ locations: ForgeLocalDataLocations) -> [String: [String: Data]] {
        var out: [String: [String: Data]] = [:]
        for (service, store) in locations.keychain {
            var items: [String: Data] = [:]
            for account in (try? store.allKeys()) ?? [] where isPortable(account) {
                if let value = try? store.data(forKey: account) {
                    items[account] = value
                }
            }
            if !items.isEmpty { out[service] = items }
        }
        return out
    }

    private static func captureFiles(_ locations: ForgeLocalDataLocations) -> [String: Data] {
        let fm = FileManager.default
        let root = locations.applicationSupport.resolvingSymlinksInPath()
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        ) else { return [:] }
        var out: [String: Data] = [:]
        for case let url as URL in enumerator {
            guard let rel = relativePath(url, under: root) else { continue }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey])
            if matches(rel, locations.preserved) || matches(rel, locations.notExported) {
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard values?.isRegularFile == true,
                  (values?.fileSize ?? 0) <= maxFileBytes,
                  let data = try? Data(contentsOf: url) else { continue }
            out[rel] = data
        }
        return out
    }

    // MARK: Erase

    /// Removes every setting, Keychain item and file Forge keeps, except the
    /// `preserved` paths.
    public static func erase(_ locations: ForgeLocalDataLocations) {
        locations.defaults.removePersistentDomain(forName: locations.defaultsDomain)
        if let shared = locations.sharedDefaults, let domain = locations.sharedDomain {
            shared.removePersistentDomain(forName: domain)
        }
        for store in locations.keychain.values {
            try? store.removeAll()
        }
        removeContents(
            of: locations.applicationSupport.resolvingSymlinksInPath(),
            root: locations.applicationSupport.resolvingSymlinksInPath(),
            keeping: locations.preserved
        )
        for folder in locations.scratchFolders {
            let resolved = folder.resolvingSymlinksInPath()
            removeContents(of: resolved, root: resolved, keeping: [])
        }
    }

    private static func removeContents(of folder: URL, root: URL, keeping preserved: Set<String>) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }
        for child in children {
            guard let rel = relativePath(child, under: root) else { continue }
            if matches(rel, preserved) { continue }
            if preserved.contains(where: { $0.hasPrefix(rel + "/") }) {
                removeContents(of: child, root: root, keeping: preserved)
                continue
            }
            try? fm.removeItem(at: child)
        }
    }

    // MARK: Apply

    /// Writes a restore payload back. Call after `erase` so the result is
    /// exactly the payload's contents (restore replaces). Credentials, server
    /// settings, unknown Keychain services and unsafe paths are skipped.
    public static func apply(_ restore: ForgeLocalDataRestore, to locations: ForgeLocalDataLocations) {
        let defaults = portable(dictionary(from: restore.defaults))
        if !defaults.isEmpty {
            locations.defaults.setPersistentDomain(defaults, forName: locations.defaultsDomain)
        }
        let shared = portable(dictionary(from: restore.sharedDefaults))
        if !shared.isEmpty, let sharedDefaults = locations.sharedDefaults, let domain = locations.sharedDomain {
            sharedDefaults.setPersistentDomain(shared, forName: domain)
        }
        for (service, items) in restore.keychain {
            guard let store = locations.keychain[service] else { continue }
            for (account, value) in items where isPortable(account) {
                try? store.set(value, forKey: account)
            }
        }
        let root = locations.applicationSupport.resolvingSymlinksInPath()
        for (rel, data) in restore.files {
            guard let url = safeURL(rel, under: root, preserved: locations.preserved) else { continue }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            writeProtected(data, to: url)
        }
    }

    /// Only plain relative paths inside Application Support, never a
    /// preserved path. A crafted file can't write outside the container.
    static func safeURL(_ rel: String, under root: URL, preserved: Set<String>) -> URL? {
        let parts = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !rel.isEmpty, !rel.hasPrefix("/"),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              !matches(rel, preserved) else { return nil }
        return parts.reduce(root) { $0.appendingPathComponent($1) }
    }

    // MARK: Paths

    static func matches(_ rel: String, _ prefixes: Set<String>) -> Bool {
        prefixes.contains { rel == $0 || rel.hasPrefix($0 + "/") }
    }

    static func relativePath(_ url: URL, under root: URL) -> String? {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let rel = String(path.dropFirst(prefix.count))
        return rel.isEmpty ? nil : rel
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.dataDecodingStrategy = .base64
        return decoder
    }

    static func writeProtected(_ data: Data, to url: URL) {
        #if os(iOS) || os(watchOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: .atomic)
        #endif
    }
}

// MARK: - Kept copy and start-up work

/// The sealed departure export kept on this iPhone, plus the markers that
/// let the next launch finish an erase or a restore before any of Forge's
/// stores load. The copy stays passphrase-protected. It lives in
/// Application Support/ForgeDepartureCopy, which the erase preserves and
/// backups skip, and is removed after 30 days.
public struct ForgeDepartureCopy {
    public static let folderName = "ForgeDepartureCopy"
    public static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    public struct Meta: Codable, Equatable, Sendable {
        public var createdAt: Date

        public init(createdAt: Date) {
            self.createdAt = createdAt
        }

        public var expiresAt: Date { createdAt.addingTimeInterval(ForgeDepartureCopy.lifetime) }
    }

    public let folder: URL

    public init(applicationSupport: URL) {
        folder = applicationSupport.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    var fileURL: URL { folder.appendingPathComponent("kept-departure.json") }
    var metaURL: URL { folder.appendingPathComponent("kept-departure-meta.json") }
    var pendingEraseURL: URL { folder.appendingPathComponent("pending-erase") }
    var pendingImportURL: URL { folder.appendingPathComponent("pending-import.json") }

    // Kept copy

    public func save(_ data: Data, createdAt: Date) throws {
        try prepareFolder()
        try write(data, to: fileURL)
        try write(try ForgeLocalDataStore.encoder().encode(Meta(createdAt: createdAt)), to: metaURL)
    }

    public var meta: Meta? {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: metaURL) else { return nil }
        return try? ForgeLocalDataStore.decoder().decode(Meta.self, from: data)
    }

    public func load() -> Data? {
        guard meta != nil else { return nil }
        return try? Data(contentsOf: fileURL)
    }

    public func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: metaURL)
    }

    public func purgeExpired(now: Date = Date()) {
        if let meta, meta.expiresAt <= now {
            remove()
        } else if meta == nil {
            remove()
        }
    }

    // Start-up markers

    public func markPendingErase() throws {
        try prepareFolder()
        try write(Data(), to: pendingEraseURL)
    }

    public var hasPendingErase: Bool { FileManager.default.fileExists(atPath: pendingEraseURL.path) }

    public func clearPendingErase() {
        try? FileManager.default.removeItem(at: pendingEraseURL)
    }

    public func stageImport(_ restore: ForgeLocalDataRestore) throws {
        try prepareFolder()
        try write(try ForgeLocalDataStore.encoder().encode(restore), to: pendingImportURL)
    }

    public var hasStagedImport: Bool { FileManager.default.fileExists(atPath: pendingImportURL.path) }

    /// The staged import, if it can be read now. A file that exists but can't
    /// be read (the phone hasn't been unlocked since it started) is left for
    /// the next launch.
    public func readStagedImport() -> ForgeLocalDataRestore? {
        guard let data = try? Data(contentsOf: pendingImportURL) else { return nil }
        return try? ForgeLocalDataStore.decoder().decode(ForgeLocalDataRestore.self, from: data)
    }

    public func clearStagedImport() {
        try? FileManager.default.removeItem(at: pendingImportURL)
    }

    private func prepareFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = folder
        try? url.setResourceValues(values)
    }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS) || os(watchOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}

public enum ForgeLocalDataLaunch {
    public enum Outcome: Equatable, Sendable {
        case nothing
        case erased
        case imported
        /// A staged import exists but can't be read yet; nothing was touched.
        case waitingForUnlock
    }

    /// Run before any of Forge's stores load. Finishes an import or an erase
    /// that the last session started, then drops an expired kept copy.
    @discardableResult
    public static func finishPending(
        locations: ForgeLocalDataLocations,
        kept: ForgeDepartureCopy,
        now: Date = Date()
    ) -> Outcome {
        defer { kept.purgeExpired(now: now) }
        if kept.hasStagedImport {
            guard let restore = kept.readStagedImport() else { return .waitingForUnlock }
            ForgeLocalDataStore.erase(locations)
            ForgeLocalDataStore.apply(restore, to: locations)
            kept.clearStagedImport()
            kept.clearPendingErase()
            return .imported
        }
        if kept.hasPendingErase {
            ForgeLocalDataStore.erase(locations)
            kept.clearPendingErase()
            return .erased
        }
        return .nothing
    }
}
