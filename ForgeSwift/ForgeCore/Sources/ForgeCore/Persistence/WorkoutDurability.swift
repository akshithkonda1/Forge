import Foundation

/// Durability for training data. A workout used to exist only in view
/// memory until it ended, and after that only in HealthKit — so an app
/// kill mid-session, a declined HealthKit permission, or a failed save
/// erased real work. These types are the on-device record: an in-progress
/// snapshot that survives termination, and a local history + PR store
/// with a HealthKit outbox. HealthKit is a mirror, never the only copy.

// MARK: - In-progress session snapshot

public struct PersistedSetLog: Codable, Equatable, Sendable {
    public var exerciseName: String
    public var setNumber: Int
    public var repsPerformed: Int
    public var weightUsed: Int
    public var rpe: Int
    public var isPersonalRecord: Bool
    public var timestamp: Date

    public init(exerciseName: String, setNumber: Int, repsPerformed: Int,
                weightUsed: Int, rpe: Int, isPersonalRecord: Bool = false,
                timestamp: Date = Date()) {
        self.exerciseName = exerciseName
        self.setNumber = setNumber
        self.repsPerformed = repsPerformed
        self.weightUsed = weightUsed
        self.rpe = rpe
        self.isPersonalRecord = isPersonalRecord
        self.timestamp = timestamp
    }
}

public struct PersistedPainEntry: Codable, Equatable, Sendable {
    public var location: String
    public var severity: Int
    public var exerciseName: String

    public init(location: String, severity: Int, exerciseName: String) {
        self.location = location
        self.severity = severity
        self.exerciseName = exerciseName
    }
}

/// Everything needed to put a killed session back on screen exactly where
/// it stopped. Written on every logged set; cleared when the workout ends
/// or the person discards the resume offer.
public struct WorkoutSessionSnapshot: Codable, Equatable, Sendable {
    public var version: Int
    public var startedAt: Date
    public var updatedAt: Date
    public var workoutName: String
    public var currentExerciseIndex: Int
    public var currentSet: Int
    public var setLog: [PersistedSetLog]
    public var painLog: [PersistedPainEntry]
    public var totalVolume: Int
    public var estimatedCalories: Double
    public var autoRegLog: [String]
    /// TargetMuscle raw value → relative load.
    public var muscleVolume: [String: Double]

    public init(startedAt: Date, updatedAt: Date = Date(), workoutName: String,
                currentExerciseIndex: Int, currentSet: Int,
                setLog: [PersistedSetLog], painLog: [PersistedPainEntry],
                totalVolume: Int, estimatedCalories: Double = 0,
                autoRegLog: [String] = [], muscleVolume: [String: Double] = [:]) {
        self.version = 1
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.workoutName = workoutName
        self.currentExerciseIndex = currentExerciseIndex
        self.currentSet = currentSet
        self.setLog = setLog
        self.painLog = painLog
        self.totalVolume = totalVolume
        self.estimatedCalories = estimatedCalories
        self.autoRegLog = autoRegLog
        self.muscleVolume = muscleVolume
    }

    /// Offer resume only for a session from today with work in it. A
    /// snapshot from yesterday is a session the person walked away from;
    /// resurrecting it into today's plan would corrupt both days.
    public func isResumable(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        !setLog.isEmpty
            && calendar.isDate(startedAt, inSameDayAs: now)
            && now.timeIntervalSince(startedAt) < 12 * 3600
    }
}

public enum WorkoutSessionSnapshotStore: Sendable {
    public static let fileName = "workout-session-snapshot.v1.json"
    public static let directoryName = "ForgeWorkout"

    public static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    public static func save(_ snapshot: WorkoutSessionSnapshot, to directory: URL? = nil) {
        let root = directory ?? defaultDirectory()
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        write(data, to: root.appendingPathComponent(fileName), in: root)
    }

    public static func load(from directory: URL? = nil) -> WorkoutSessionSnapshot? {
        let root = directory ?? defaultDirectory()
        let data = try? Data(contentsOf: root.appendingPathComponent(fileName))
        return DecodeQuarantine.decode(
            WorkoutSessionSnapshot.self, from: data,
            store: "workout-session-snapshot", directory: quarantineDirectory(root))
    }

    public static func clear(from directory: URL? = nil) {
        let root = directory ?? defaultDirectory()
        try? FileManager.default.removeItem(at: root.appendingPathComponent(fileName))
    }

    static func quarantineDirectory(_ root: URL) -> URL {
        root.deletingLastPathComponent().appendingPathComponent(DecodeQuarantine.directoryName, isDirectory: true)
    }

    static func write(_ data: Data, to url: URL, in root: URL) {
        let fm = FileManager.default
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
        }
    }
}

// MARK: - Completed workouts, PRs, HealthKit outbox

public struct CompletedWorkoutRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var startedAt: Date
    public var finishedAt: Date
    public var name: String
    public var typeRaw: String
    public var durationMinutes: Int
    public var volume: Int
    public var intensityRaw: String
    public var energyKilocalories: Double
    /// Outbox flag: false until the HealthKit mirror save succeeds.
    /// Retried on launch/foreground; the local record is authoritative.
    public var healthKitSaved: Bool

    public init(id: String = UUID().uuidString, startedAt: Date, finishedAt: Date,
                name: String, typeRaw: String, durationMinutes: Int, volume: Int,
                intensityRaw: String, energyKilocalories: Double,
                healthKitSaved: Bool = false) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.name = name
        self.typeRaw = typeRaw
        self.durationMinutes = durationMinutes
        self.volume = volume
        self.intensityRaw = intensityRaw
        self.energyKilocalories = energyKilocalories
        self.healthKitSaved = healthKitSaved
    }
}

public struct PersistedPersonalRecord: Codable, Equatable, Sendable {
    public var exercise: String
    public var value: Double
    public var unit: String
    public var date: Date

    public init(exercise: String, value: Double, unit: String, date: Date = Date()) {
        self.exercise = exercise
        self.value = value
        self.unit = unit
        self.date = date
    }
}

public struct LocalWorkoutArchive: Codable, Equatable, Sendable {
    public var version: Int
    public var records: [CompletedWorkoutRecord]
    public var personalRecords: [PersistedPersonalRecord]

    public init(records: [CompletedWorkoutRecord] = [],
                personalRecords: [PersistedPersonalRecord] = []) {
        self.version = 1
        self.records = records
        self.personalRecords = personalRecords
    }

    /// ~3 years of daily training. History beyond this lives in HealthKit;
    /// the local archive's job is durability, not being a second HealthKit.
    public static let maxRecords = 1200

    public mutating func append(_ record: CompletedWorkoutRecord) {
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        if records.count > Self.maxRecords {
            records.removeLast(records.count - Self.maxRecords)
        }
    }

    public var pendingHealthKit: [CompletedWorkoutRecord] {
        records.filter { !$0.healthKitSaved }
    }

    public mutating func markHealthKitSaved(id: String) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        records[idx].healthKitSaved = true
    }

    /// Record a lift's best. Returns true when it is a new PR. Only ever
    /// raises a record — a lighter day never overwrites a heavier one.
    @discardableResult
    public mutating func recordPersonalRecord(
        exercise: String, value: Double, unit: String, date: Date = Date()
    ) -> Bool {
        guard value > 0 else { return false }
        if let idx = personalRecords.firstIndex(where: { $0.exercise == exercise }) {
            guard value > personalRecords[idx].value else { return false }
            personalRecords[idx] = PersistedPersonalRecord(
                exercise: exercise, value: value, unit: unit, date: date)
            return true
        }
        personalRecords.append(PersistedPersonalRecord(
            exercise: exercise, value: value, unit: unit, date: date))
        return true
    }

    /// Best weight per exercise from a finished session's set log.
    public static func personalRecordCandidates(
        from setLog: [PersistedSetLog]
    ) -> [(exercise: String, value: Double)] {
        var best: [String: Double] = [:]
        for entry in setLog where entry.weightUsed > 0 {
            best[entry.exerciseName] = max(best[entry.exerciseName] ?? 0, Double(entry.weightUsed))
        }
        return best.map { (exercise: $0.key, value: $0.value) }
            .sorted { $0.exercise < $1.exercise }
    }
}

public enum LocalWorkoutStore: Sendable {
    public static let fileName = "local-workout-archive.v1.json"

    public static func load(from directory: URL? = nil) -> LocalWorkoutArchive {
        let root = directory ?? WorkoutSessionSnapshotStore.defaultDirectory()
        let data = try? Data(contentsOf: root.appendingPathComponent(fileName))
        return DecodeQuarantine.decode(
            LocalWorkoutArchive.self, from: data,
            store: "local-workout-archive",
            directory: WorkoutSessionSnapshotStore.quarantineDirectory(root)
        ) ?? LocalWorkoutArchive()
    }

    public static func save(_ archive: LocalWorkoutArchive, to directory: URL? = nil) {
        let root = directory ?? WorkoutSessionSnapshotStore.defaultDirectory()
        guard let data = try? JSONEncoder().encode(archive) else { return }
        WorkoutSessionSnapshotStore.write(data, to: root.appendingPathComponent(fileName), in: root)
    }

    /// Read-modify-write in one place so call sites cannot forget the save.
    @discardableResult
    public static func update(
        from directory: URL? = nil,
        _ mutate: (inout LocalWorkoutArchive) -> Void
    ) -> LocalWorkoutArchive {
        var archive = load(from: directory)
        mutate(&archive)
        save(archive, to: directory)
        return archive
    }
}

// MARK: - Date-anchored workout clocks

/// Elapsed/rest used to be 1-second sleep-loop counters: backgrounding
/// froze them, so a locked phone during rest lied about the time left and
/// the saved HealthKit window undercounted the session. Anchoring to
/// dates makes every read correct regardless of suspension.
public enum WorkoutClockMath: Sendable {
    public static func elapsedSeconds(startedAt: Date, now: Date = Date()) -> Int {
        max(0, Int(now.timeIntervalSince(startedAt)))
    }

    public static func restSecondsRemaining(restEndsAt: Date, now: Date = Date()) -> Int {
        max(0, Int(restEndsAt.timeIntervalSince(now).rounded(.up)))
    }

    public static func restIsOver(restEndsAt: Date, now: Date = Date()) -> Bool {
        now >= restEndsAt
    }
}

// MARK: - History merge dedupe

/// A locally-recorded workout and its HealthKit mirror are the same
/// session with different ids. When merging HealthKit history in, a
/// workout that matches a local record's day + duration + name is the
/// mirror — keep the local record (it carries volume and the real
/// timestamps) and drop the twin.
public enum WorkoutHistoryDedupe: Sendable {
    public struct Fingerprint: Equatable, Hashable, Sendable {
        public var dayKey: String
        public var durationMinutes: Int
        public var name: String

        public init(dayKey: String, durationMinutes: Int, name: String) {
            self.dayKey = dayKey
            self.durationMinutes = durationMinutes
            self.name = name
        }
    }

    public static func fingerprint(
        for record: CompletedWorkoutRecord, calendar: Calendar = .current
    ) -> Fingerprint {
        Fingerprint(dayKey: dayKey(record.startedAt, calendar: calendar),
                    durationMinutes: record.durationMinutes,
                    name: record.name)
    }

    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
