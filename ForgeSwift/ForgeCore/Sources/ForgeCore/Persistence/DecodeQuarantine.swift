import Foundation

/// Decode-or-empty is how months of accumulated state used to vanish: a blob
/// that failed to decode read as "empty", and the next routine save
/// overwrote the original bytes for good. Quarantine keeps a capped,
/// timestamped copy of the undecodable bytes *before* anything overwrites
/// them, so a schema mistake is recoverable instead of silent data loss.
public enum DecodeQuarantine: Sendable {
    /// Copies kept per store. Enough to survive a bad release or two,
    /// bounded so a persistently corrupt blob cannot fill the disk.
    public static let maxCopiesPerStore = 5
    public static let directoryName = "ForgeQuarantine"

    public static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    /// Decode `data`, or quarantine the raw bytes and return nil. A nil
    /// `data` (nothing stored yet) is first launch, not corruption.
    public static func decode<T: Decodable>(
        _ type: T.Type,
        from data: Data?,
        store: String,
        directory: URL? = nil,
        decoder: JSONDecoder = JSONDecoder()
    ) -> T? {
        guard let data, !data.isEmpty else { return nil }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            quarantine(data, store: store, directory: directory)
            ReliabilityLog.noteFailure(.persistence, .decodeQuarantine, error: error)
            return nil
        }
    }

    /// Preserve undecodable bytes under `<store>-<timestamp>.json`, pruning
    /// to the newest `maxCopiesPerStore` for that store. Returns the copy's
    /// URL, or nil if the write itself failed (counted, never thrown into
    /// a load path).
    @discardableResult
    public static func quarantine(
        _ data: Data,
        store: String,
        directory: URL? = nil,
        now: Date = Date()
    ) -> URL? {
        let root = directory ?? defaultDirectory()
        let fm = FileManager.default
        let safeStore = store.unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "-" }
        let prefix = String(safeStore) + "-"
        let stamp = Int(now.timeIntervalSince1970 * 1000)
        let url = root.appendingPathComponent("\(prefix)\(stamp)-\(UUID().uuidString.prefix(8)).json")
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableRoot = root
            try? mutableRoot.setResourceValues(values)
            #if canImport(Darwin)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: url, options: [.atomic])
            #endif
        } catch {
            ReliabilityLog.noteFailure(.persistence, .decodeQuarantine, error: error)
            return nil
        }
        prune(storePrefix: prefix, in: root)
        return url
    }

    static func prune(storePrefix: String, in root: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        let mine = names.filter { $0.hasPrefix(storePrefix) && $0.hasSuffix(".json") }.sorted()
        guard mine.count > maxCopiesPerStore else { return }
        for stale in mine.prefix(mine.count - maxCopiesPerStore) {
            try? fm.removeItem(at: root.appendingPathComponent(stale))
        }
    }
}
