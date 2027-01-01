import Foundation

/// Today's Apple Health numbers, kept on this iPhone between launches.
///
/// Launch used to wait on ~25 HealthKit queries before Home had any numbers.
/// Now the last stats gathered today show at once, and the normal fetch
/// replaces them a moment later. Only today's stats are reused: a file from
/// an earlier day is deleted, never shown. If Health access is off, the fetch
/// still clears them to the empty default.
///
/// The file stays on this iPhone: Application Support (erased with Forge's
/// local data, never exported), excluded from iCloud backup, and readable
/// only after the phone's first unlock.
enum HealthTodayCache {
    static let folderName = "Forge/HealthCache"
    static let fileName = "today-stats.json"
    /// Serial, so overlapping fetches cannot finish their file writes out of order.
    private static let writeQueue = DispatchQueue(label: "forge.health.todayCache.write", qos: .utility)
    private static let writeState = CacheWriteState()
    /// Test hook. Nil in production. Called after `load` decodes the file and
    /// before stale cleanup, so a test can land today's save in that gap.
    nonisolated(unsafe) static var afterDecodeForTests: (() -> Void)?

    static var defaultFolder: URL {
        ForgeLocalData.applicationSupport.appendingPathComponent(folderName, isDirectory: true)
    }

    static func save(_ stats: DailyHealthStats, in folder: URL = defaultFolder) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var directory = folder
            try? directory.setResourceValues(values)
            let data = try JSONEncoder().encode(stats)
            try data.write(
                to: folder.appendingPathComponent(fileName),
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
        } catch {
            // A cache that cannot be written only means a slower next launch.
        }
    }

    /// Today's stats, or nil. A file from another day is removed.
    static func load(
        now: Date = Date(),
        calendar: Calendar = .current,
        in folder: URL = defaultFolder
    ) -> DailyHealthStats? {
        let url = folder.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let stats = try? JSONDecoder().decode(DailyHealthStats.self, from: data)
        else { return nil }
        afterDecodeForTests?()
        guard calendar.isDate(stats.date, inSameDayAs: now) else {
            // Do not call clear(): that bumps the write generation and can drop
            // today's save that landed while this load was reading yesterday.
            discardIfStillFromAnotherDay(now: now, calendar: calendar, in: folder)
            return nil
        }
        return stats
    }

    /// Delete the cache only when the file on disk is still from another day.
    /// A save that finished after this load decoded yesterday's file stays.
    private static func discardIfStillFromAnotherDay(
        now: Date,
        calendar: Calendar,
        in folder: URL
    ) {
        let url = folder.appendingPathComponent(fileName)
        writeQueue.sync {
            guard let data = try? Data(contentsOf: url),
                  let current = try? JSONDecoder().decode(DailyHealthStats.self, from: data),
                  !calendar.isDate(current.date, inSameDayAs: now)
            else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func clear(in folder: URL = defaultFolder) {
        // Invalidate saves already queued, then delete after those writes finish
        // so a denied Health fetch cannot be overwritten by an older save.
        writeState.bump()
        writeQueue.sync {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName))
        }
    }

    /// Waits until queued cache writes have finished. Tests use this after a
    /// controlled `saveOffMain` so the assertion does not race the write queue.
    static func drainWritesForTests() {
        writeQueue.sync {}
    }

    /// File read + JSON decode off the caller's actor. Home publishes the
    /// result on the main actor after `HealthKitManager` finishes hydrating.
    static func loadOffMain(
        now: Date = Date(),
        calendar: Calendar = .current,
        in folder: URL = defaultFolder
    ) async -> DailyHealthStats? {
        await Task.detached(priority: .utility) {
            load(now: now, calendar: calendar, in: folder)
        }.value
    }

    /// File write + JSON encode off the caller's actor. Later saves win, and a
    /// clear that lands after this call drops the write.
    static func saveOffMain(_ stats: DailyHealthStats, in folder: URL = defaultFolder) {
        let generation = writeState.bump()
        writeQueue.async {
            guard writeState.isCurrent(generation) else { return }
            save(stats, in: folder)
            if !writeState.isCurrent(generation) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName))
            }
        }
    }
}

/// Generation stamp for today's stats file. A clear or a newer save wins.
private final class CacheWriteState: @unchecked Sendable {
    private let lock = NSLock()
    private var writeGeneration: UInt64 = 0

    @discardableResult
    func bump() -> UInt64 {
        lock.lock()
        writeGeneration &+= 1
        let value = writeGeneration
        lock.unlock()
        return value
    }

    func isCurrent(_ value: UInt64) -> Bool {
        lock.lock()
        let current = writeGeneration == value
        lock.unlock()
        return current
    }
}
