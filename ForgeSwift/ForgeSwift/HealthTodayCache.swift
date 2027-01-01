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
        guard calendar.isDate(stats.date, inSameDayAs: now) else {
            clear(in: folder)
            return nil
        }
        return stats
    }

    static func clear(in folder: URL = defaultFolder) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName))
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

    /// File write + JSON encode off the caller's actor.
    static func saveOffMain(_ stats: DailyHealthStats, in folder: URL = defaultFolder) {
        Task.detached(priority: .utility) {
            save(stats, in: folder)
        }
    }
}
