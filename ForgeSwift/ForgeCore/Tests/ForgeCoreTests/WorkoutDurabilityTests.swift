import XCTest
@testable import ForgeCore

final class WorkoutDurabilityTests: XCTestCase {

    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("forge-durability-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Snapshot

    func testCardiacSessionIDSurvivesUntilCleared() {
        let defaults = UserDefaults(suiteName: "forge-cardiac-session-\(UUID().uuidString)")!
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        let id = WorkoutCardiacSession.begin(startedAt: started, defaults: defaults)
        XCTAssertEqual(id, "1800000000")
        XCTAssertEqual(WorkoutCardiacSession.current(defaults: defaults), id)
        XCTAssertEqual(WorkoutCardiacSession.startedAt(defaults: defaults), started)
        XCTAssertFalse(WorkoutCardiacSession.hasInitialized(defaults: defaults))
        WorkoutCardiacSession.markInitialized(defaults: defaults)
        XCTAssertTrue(WorkoutCardiacSession.hasInitialized(defaults: defaults))
        WorkoutCardiacSession.clear(defaults: defaults)
        XCTAssertNil(WorkoutCardiacSession.current(defaults: defaults))
        let later = Date(timeIntervalSince1970: 1_800_000_100)
        XCTAssertEqual(WorkoutCardiacSession.begin(startedAt: later, defaults: defaults), "1800000100")
    }

    func testSnapshotRoundTripAndClear() {
        let dir = tempDir()
        let started = Date()
        let snapshot = WorkoutSessionSnapshot(
            startedAt: started, workoutName: "Push", currentExerciseIndex: 2, currentSet: 3,
            setLog: [PersistedSetLog(exerciseName: "Bench", setNumber: 1, repsPerformed: 8,
                                     weightUsed: 135, rpe: 8, timestamp: started)],
            painLog: [PersistedPainEntry(location: "shoulder", severity: 4, exerciseName: "Bench")],
            totalVolume: 1080, estimatedCalories: 120)
        WorkoutSessionSnapshotStore.save(snapshot, to: dir)
        let loaded = WorkoutSessionSnapshotStore.load(from: dir)
        XCTAssertEqual(loaded?.setLog.count, 1)
        XCTAssertEqual(loaded?.currentExerciseIndex, 2)
        XCTAssertEqual(loaded?.painLog.first?.severity, 4)
        WorkoutSessionSnapshotStore.clear(from: dir)
        XCTAssertNil(WorkoutSessionSnapshotStore.load(from: dir))
    }

    func testSnapshotResumableOnlySameDayWithWork() {
        // Pin to midday: with `Date()`, a run shortly after midnight makes
        // "one hour ago" fall on the previous day and the same-day check flips.
        let calendar = Calendar.current
        let now = calendar.date(byAdding: .hour, value: 12, to: calendar.startOfDay(for: Date()))!
        let today = WorkoutSessionSnapshot(
            startedAt: now.addingTimeInterval(-3600), workoutName: "Push",
            currentExerciseIndex: 0, currentSet: 2,
            setLog: [PersistedSetLog(exerciseName: "Bench", setNumber: 1,
                                     repsPerformed: 8, weightUsed: 100, rpe: 7)],
            painLog: [], totalVolume: 800)
        XCTAssertTrue(today.isResumable(now: now))

        var empty = today
        empty.setLog = []
        XCTAssertFalse(empty.isResumable(now: now))

        var yesterday = today
        yesterday.startedAt = now.addingTimeInterval(-26 * 3600)
        XCTAssertFalse(yesterday.isResumable(now: now))
    }

    // MARK: Local archive, outbox, PRs

    func testArchiveOutboxAndPRs() {
        let dir = tempDir()
        let record = CompletedWorkoutRecord(
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            finishedAt: Date(timeIntervalSince1970: 1_700_003_600),
            name: "Push", typeRaw: "strength", durationMinutes: 60, volume: 5000,
            intensityRaw: "moderate", energyKilocalories: 300)
        LocalWorkoutStore.update(from: dir) { archive in
            archive.append(record)
            XCTAssertTrue(archive.recordPersonalRecord(exercise: "Bench", value: 135, unit: "lb"))
            XCTAssertFalse(archive.recordPersonalRecord(exercise: "Bench", value: 125, unit: "lb"))
            XCTAssertTrue(archive.recordPersonalRecord(exercise: "Bench", value: 145, unit: "lb"))
        }
        var loaded = LocalWorkoutStore.load(from: dir)
        XCTAssertEqual(loaded.pendingHealthKit.count, 1)
        XCTAssertEqual(loaded.personalRecords.first?.value, 145)
        loaded.markHealthKitSaved(id: record.id)
        XCTAssertTrue(loaded.pendingHealthKit.isEmpty)
    }

    func testPersonalRecordCandidatesTakeBestPerExercise() {
        let log = [
            PersistedSetLog(exerciseName: "Bench", setNumber: 1, repsPerformed: 8, weightUsed: 135, rpe: 7),
            PersistedSetLog(exerciseName: "Bench", setNumber: 2, repsPerformed: 6, weightUsed: 155, rpe: 9),
            PersistedSetLog(exerciseName: "Row", setNumber: 1, repsPerformed: 10, weightUsed: 0, rpe: 6),
        ]
        let candidates = LocalWorkoutArchive.personalRecordCandidates(from: log)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.exercise, "Bench")
        XCTAssertEqual(candidates.first?.value, 155)
    }

    // MARK: Clocks

    func testClockMathIsDateAnchored() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(WorkoutClockMath.elapsedSeconds(
            startedAt: start, now: start.addingTimeInterval(3661)), 3661)
        XCTAssertEqual(WorkoutClockMath.elapsedSeconds(
            startedAt: start, now: start.addingTimeInterval(-5)), 0)
        let restEnd = start.addingTimeInterval(90)
        XCTAssertEqual(WorkoutClockMath.restSecondsRemaining(
            restEndsAt: restEnd, now: start.addingTimeInterval(30)), 60)
        // Locked phone for three minutes: rest is over, not frozen at 85s.
        XCTAssertTrue(WorkoutClockMath.restIsOver(
            restEndsAt: restEnd, now: start.addingTimeInterval(180)))
        XCTAssertEqual(WorkoutClockMath.restSecondsRemaining(
            restEndsAt: restEnd, now: start.addingTimeInterval(180)), 0)
    }

    // MARK: Quarantine

    func testQuarantinePreservesUndecodableBytesAndCapsCopies() throws {
        let dir = tempDir()
        let corrupt = Data("{\"not\": \"a snapshot\"".utf8)
        for i in 0..<8 {
            let decoded = DecodeQuarantine.decode(
                WorkoutSessionSnapshot.self, from: corrupt, store: "test-store",
                directory: dir, decoder: JSONDecoder())
            XCTAssertNil(decoded)
            _ = i
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("test-store-") }
        XCTAssertEqual(files.count, DecodeQuarantine.maxCopiesPerStore)
        let kept = try Data(contentsOf: dir.appendingPathComponent(files[0]))
        XCTAssertEqual(kept, corrupt)
    }

    func testQuarantineIgnoresMissingData() {
        let dir = tempDir()
        XCTAssertNil(DecodeQuarantine.decode(
            WorkoutSessionSnapshot.self, from: nil, store: "test-store", directory: dir))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertTrue(files.isEmpty)
    }

    // MARK: Tombstones

    func testTombstonePruningCapsAndExpiresReached() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var stones: [AriaContextMemory.Tombstone] = []
        for i in 0..<2000 {
            stones.append(AriaContextMemory.Tombstone(
                id: "t\(i)", domain: .people,
                deletedAt: now.addingTimeInterval(TimeInterval(i)),
                reachedServer: i % 2 == 0, fingerprint: "fp\(i)"))
        }
        // One ancient reached-server tombstone must expire.
        stones.append(AriaContextMemory.Tombstone(
            id: "ancient", domain: .people,
            deletedAt: now.addingTimeInterval(-200 * 24 * 3600),
            reachedServer: true, fingerprint: "old"))
        let pruned = AriaContextMemory.pruneTombstones(stones, now: now)
        XCTAssertEqual(pruned.count, AriaContextMemory.tombstoneCap)
        XCTAssertFalse(pruned.contains { $0.id == "ancient" })
        // Unreached deletes are kept preferentially: all 1000 unreached
        // compete for 512 slots, so none of the kept are reached-server.
        XCTAssertTrue(pruned.allSatisfy { !$0.reachedServer })
    }

    func testFitToFileBudgetShrinksTombstonesInsteadOfFailing() {
        var snap = AriaContextMemory.Snapshot()
        for i in 0..<4000 {
            snap.tombstones.append(AriaContextMemory.Tombstone(
                id: "t\(i)", domain: .people,
                deletedAt: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(i)),
                fingerprint: String(repeating: "x", count: 80)))
        }
        let fitted = AriaContextMemoryStore.fitToFileBudget(snap, maxBytes: 16_384)
        let data = try? JSONEncoder().encode(fitted)
        XCTAssertNotNil(data)
        XCTAssertLessThanOrEqual(data?.count ?? .max, 16_384)
    }

    // MARK: Habit retention

    func testHabitPruningRetentionAndCap() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var all: [TriedHabit] = []
        for i in 0..<600 {
            all.append(TriedHabit(
                habitId: "h\(i)", breaker: "b",
                triedAt: now.addingTimeInterval(-TimeInterval(i) * 24 * 3600)))
        }
        let pruned = HabitFeedbackStore.pruned(all, now: now)
        XCTAssertLessThanOrEqual(pruned.count, HabitFeedbackStore.maxEntries)
        XCTAssertTrue(pruned.allSatisfy {
            $0.triedAt >= now.addingTimeInterval(-TimeInterval(HabitFeedbackStore.retentionDays) * 24 * 3600)
        })
    }
}
