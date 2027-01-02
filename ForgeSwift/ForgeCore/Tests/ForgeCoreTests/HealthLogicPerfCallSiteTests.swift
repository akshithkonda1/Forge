import XCTest

/// Source contracts for the #765 logic-lane performance and stability pass.
/// Each assertion fails if the matching call site is reverted.
final class HealthLogicPerfCallSiteTests: XCTestCase {

    func testStaleCacheLoadDoesNotClearANewerSave() throws {
        let source = try Self.loadAppSource("HealthTodayCache.swift")
        let load = Self.slice(source, from: "static func load(", until: "static func clear(")
        XCTAssertFalse(load.isEmpty, "HealthTodayCache.load must be readable")
        XCTAssertFalse(
            load.contains("clear(in:"),
            "A stale-day load must not call clear(), which invalidates a newer save"
        )
        XCTAssertTrue(
            source.contains("discardIfStillFromAnotherDay"),
            "Stale cleanup must re-read the file and keep a save that already landed for today"
        )
        let testURL = try Self.appSourceURL("HealthTodayCache.swift")
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwiftTests/HealthTodayCacheTests.swift")
        let test = try String(contentsOf: testURL, encoding: .utf8)
        XCTAssertTrue(test.contains("afterDecodeForTests"), "The stale-load test must land today's save after yesterday is decoded")
        XCTAssertTrue(test.contains("defer { HealthTodayCache.afterDecodeForTests = nil }"), "The test hook must be cleared with defer")
    }

    func testHealthTodayCacheWritesStayOrderedAndClearWins() throws {
        let source = try Self.loadAppSource("HealthTodayCache.swift")
        let save = Self.slice(source, from: "static func saveOffMain", until: "}")
        XCTAssertFalse(
            save.contains("Task.detached"),
            "Cache saves must not use unordered detached tasks"
        )
        XCTAssertTrue(
            source.contains("writeQueue") && save.contains("writeQueue"),
            "Cache saves must land on one serial queue so the last fetch wins"
        )
        XCTAssertTrue(
            source.contains("writeGeneration") || source.contains("isCurrent"),
            "A clear must invalidate a save that started before Health access was denied"
        )
        let clear = Self.slice(source, from: "static func clear(", until: "static func loadOffMain")
        XCTAssertTrue(
            clear.contains("writeQueue"),
            "clear() must run on the same serial queue as saves"
        )
    }

    func testAriaContextPersistFlushesBeforeSuspension() throws {
        let source = try Self.loadAppSource("Services/AriaContextStore.swift")
        XCTAssertTrue(
            source.contains("flushPendingContextWrites"),
            "A queued context write must be flushable before the process suspends"
        )
        XCTAssertTrue(
            source.contains("didEnterBackgroundNotification") || source.contains("willTerminateNotification"),
            "Background or terminate must flush the latest ARIA context write"
        )
    }

    func testAlarmAndSoulStoresReuseJSONCoders() throws {
        let alarms = try Self.loadAppSource("SleepAlarmTab.swift")
        XCTAssertFalse(
            alarms.contains("JSONEncoder().encode(alarms)"),
            "ForgeAlarmStore must not build an encoder on every alarm persist"
        )
        XCTAssertFalse(
            alarms.contains("JSONEncoder().encode(items)"),
            "ForgeAlarmStore must not build an encoder on every routine persist"
        )
        XCTAssertTrue(alarms.contains("sharedAlarmEncoder"), "ForgeAlarmStore must reuse one encoder")

        let soul = try Self.loadAppSource("ChatHeaderView.swift")
        let persist = Self.slice(soul, from: "private func persist() {", until: "}")
        XCTAssertFalse(
            persist.contains("JSONEncoder().encode(config)"),
            "AriaSoulStore must not build an encoder on every persist"
        )
        XCTAssertTrue(soul.contains("sharedSoulEncoder"), "AriaSoulStore must reuse one encoder")
    }

    func testAriaDummyAndRelationalRegexesAreCompiledOnce() throws {
        let orchestrator = try Self.loadAppSource("Services/AriaDummyOrchestrator.swift")
        XCTAssertFalse(
            orchestrator.contains("try? NSRegularExpression(pattern: #\"[^.!?]+[.!?]*\"#)"),
            "dropPushSentences must not compile its splitter on every line"
        )
        XCTAssertFalse(
            orchestrator.contains("NSRegularExpression(pattern: pattern, options: [.caseInsensitive])"),
            "replaceRegex must not compile a pattern on every call"
        )
        XCTAssertTrue(orchestrator.contains("sentenceSplitter"), "Dummy orchestrator must keep a compiled sentence splitter")

        let turn = try Self.loadAppSource("Services/AriaDummyTurn.swift")
        let firstCapture = Self.slice(turn, from: "private static func firstCapture", until: "static func interpret(")
        let hour = Self.slice(turn, from: "static func hour(in text: String)", until: "return min(23, max(0, value))")
        XCTAssertFalse(
            firstCapture.contains("NSRegularExpression(pattern: pattern"),
            "AriaDummyTurn must not compile a capture pattern on every call"
        )
        XCTAssertFalse(
            hour.contains("NSRegularExpression(pattern: pattern"),
            "AriaDummyTurn.hour must not compile its pattern on every call"
        )
        XCTAssertTrue(turn.contains("compiledCapture"), "AriaDummyTurn must cache compiled capture patterns")

        let relational = try Self.loadAppSource("Services/AriaRelationalCoach.swift")
        XCTAssertFalse(
            relational.contains("NSRegularExpression(pattern: p, options: .caseInsensitive)"),
            "AriaRelationalCoach must not compile a name pattern on every lookup"
        )
        XCTAssertTrue(relational.contains("compiledNamePattern"), "AriaRelationalCoach must cache compiled name patterns")
    }

    func testCloudAndTrainDateHelpersReuseSharedCoders() throws {
        let next = try Self.loadAppSource("Services/NextSessionFocus.swift")
        let hours = Self.slice(next, from: "static func hoursSince(last: WorkoutHistory, now: Date)", until: "static func suggest(")
        XCTAssertFalse(hours.contains("ISO8601DateFormatter()"), "NextSessionFocus must not build ISO parsers per call")
        XCTAssertFalse(hours.contains("DateFormatter()"), "NextSessionFocus must not build a day parser per call")
        XCTAssertTrue(next.contains("sharedFractionalISO") || next.contains("sharedISO"), "NextSessionFocus must keep shared parsers")

        let cross = try Self.loadAppSource("Services/CrossZoneConsistency.swift")
        XCTAssertFalse(
            cross.contains("ISO8601DateFormatter().date(from: lastWorkout.date)"),
            "CrossZoneConsistency must not build an ISO parser per snapshot"
        )
        XCTAssertTrue(cross.contains("sharedISO") || cross.contains("WorkoutHistoryWindow.parseDate"), "CrossZoneConsistency must reuse a shared parser")

        let cloud = try Self.loadAppSource("Services/ForgeCloudSync.swift")
        XCTAssertFalse(cloud.contains("let iso = ISO8601DateFormatter()"), "ForgeCloudSync must not build an ISO formatter per healthMetrics call")
        XCTAssertFalse(cloud.contains("JSONDecoder().decode"), "ForgeCloudSync must not build a decoder per request")
        XCTAssertFalse(cloud.contains("JSONEncoder().encode"), "ForgeCloudSync must not build an encoder per request")
        XCTAssertTrue(cloud.contains("sharedDecoder") && cloud.contains("sharedEncoder"), "ForgeCloudSync must reuse shared coders")
    }

    func testCycleCoachConfidenceCastsDoNotTrap() throws {
        let partner = try Self.loadAppSource("Services/PartnerSupportCoach.swift")
        let sexual = try Self.loadAppSource("Services/SexualHealthCoach.swift")
        XCTAssertFalse(
            partner.contains("Int(snapshot.confidence * 100)"),
            "PartnerSupportCoach must not trap on a non-finite confidence"
        )
        XCTAssertFalse(
            sexual.contains("Int(snapshot.confidence * 100)"),
            "SexualHealthCoach must not trap on a non-finite confidence"
        )
        XCTAssertTrue(partner.contains("forgeTruncatedInt"), "Partner confidence must use forgeTruncatedInt")
        XCTAssertTrue(sexual.contains("forgeTruncatedInt"), "Sexual-health confidence must use forgeTruncatedInt")
    }

    func testHealthKitSleepServiceFormatHourDoesNotTrap() throws {
        let source = try Self.loadAppSource("Services/HealthKitSleepService.swift")
        let body = Self.slice(source, from: "private func formatHour(_ hour: Double)", until: "}")
        XCTAssertFalse(body.isEmpty, "formatHour must be readable")
        XCTAssertFalse(body.contains("Int(norm)"), "formatHour must not trap on a non-finite hour")
        XCTAssertTrue(body.contains("forgeTruncatedInt"), "formatHour must use forgeTruncatedInt")
    }

    func testFetchLastNightSleepHandlesMissingYesterday() throws {
        let source = try Self.loadAppSource("HealthKitManager+DailyStats.swift")
        let body = Self.slice(source, from: "private func fetchLastNightSleep()", until: "private func fetchRecentWorkouts()")
        XCTAssertFalse(body.isEmpty, "fetchLastNightSleep must be readable")
        XCTAssertFalse(
            body.contains("date(byAdding: .day, value: -1, to: now)!"),
            "fetchLastNightSleep must not force-unwrap yesterday"
        )
        XCTAssertTrue(
            body.contains("guard let yesterday"),
            "A missing yesterday bound must return nil instead of trapping"
        )
    }

    func testAriaContextPersistEncodesOffMainAndKeepsWriteOrder() throws {
        let source = try Self.loadAppSource("Services/AriaContextStore.swift")
        let persist = Self.slice(source, from: "func persist() {", until: "private func persistMemory()")
        XCTAssertFalse(persist.isEmpty, "AriaContextStore.persist must be readable")
        XCTAssertTrue(
            persist.contains("contextWriteQueue"),
            "Context JSON encode and write must leave the main actor on a serial queue"
        )
        XCTAssertFalse(
            persist.contains("defaults.set(data, forKey: storageKey)"),
            "persist() must not write UserDefaults on the main actor"
        )
        XCTAssertTrue(
            source.contains("contextWriteState") && persist.contains("isCurrent(generation)"),
            "A later persist must win over an earlier encode still in flight"
        )
        let erase = Self.slice(source, from: "func eraseForAccountDeletion() {", until: "func configure(")
        XCTAssertTrue(
            erase.contains("contextWriteQueue.sync"),
            "Erase must wait for queued context writes so a late snapshot cannot restore deleted data"
        )
    }

    func testLifestyleViewModelDoesNotTrapOnProteinOrHRVCasts() throws {
        let source = try Self.loadAppSource("LifestyleViewModel.swift")
        let traps = [
            "Int(healthStats?.protein ?? 0)",
            "Int(s?.protein ?? 0)",
            "Int(s?.hrv ?? 0)",
            "Int(stats.protein)",
            "Int(stats.hrv)",
            "Int(hrv)",
        ]
        for trap in traps {
            XCTAssertFalse(
                source.contains(trap),
                "LifestyleViewModel still uses \(trap), which traps on NaN or infinity"
            )
        }
        XCTAssertTrue(
            source.contains("forgeTruncatedInt"),
            "Lifestyle protein and HRV casts must go through forgeTruncatedInt"
        )
    }

    func testHealthKitManagerInitDoesNotLoadCacheOnMain() throws {
        let source = try Self.loadAppSource("HealthKitManager.swift")
        let initBody = Self.slice(source, from: "private init() {", until: "func isHealthDataAvailable()")
        XCTAssertFalse(initBody.isEmpty, "HealthKitManager.init must be readable")
        XCTAssertFalse(
            initBody.contains("HealthTodayCache.load()"),
            "Home observes HealthKitManager.shared on first paint; cache JSON must not decode in init on the main actor"
        )
        XCTAssertFalse(
            initBody.contains("loadPersistedMeals()"),
            "Meal JSON must not decode in HealthKitManager.init on the main actor"
        )
        XCTAssertTrue(
            initBody.contains("hydratePersistedStateOffMain"),
            "Init must start an off-main hydrate and publish on the main actor"
        )
    }

    func testHealthTodayCacheCanLoadAndSaveOffMain() throws {
        let source = try Self.loadAppSource("HealthTodayCache.swift")
        XCTAssertTrue(source.contains("static func loadOffMain"), "Cache load must have an off-main API")
        XCTAssertTrue(source.contains("static func saveOffMain"), "Cache save must have an off-main API")
        XCTAssertTrue(source.contains("Task.detached"), "Off-main cache I/O must leave the calling actor")
    }

    func testConsecutiveWorkoutStreakReusesSharedDateParsers() throws {
        let source = try Self.loadAppSource("AppStore+Workout.swift")
        let body = Self.slice(
            source,
            from: "streakDayParser",
            until: "func updatePersonalRecord"
        )
        XCTAssertFalse(body.isEmpty, "consecutiveWorkoutStreak must be readable")
        let streakBody = Self.slice(body, from: "nonisolated static func consecutiveWorkoutStreak", until: "func updatePersonalRecord")
        XCTAssertFalse(
            streakBody.contains("ISO8601DateFormatter()"),
            "Train streak must not build ISO8601 parsers on every daily refresh"
        )
        XCTAssertTrue(
            body.contains("withFullDate"),
            "Train streak must keep the old .withFullDate parse: GMT midnight, then local start of day"
        )
        XCTAssertFalse(
            body.contains("WorkoutHistoryWindow.parseDate"),
            "WorkoutHistoryWindow.parseDate reads yyyy-MM-dd as local midnight and shifts the streak day"
        )
    }

    func testAriaContextStoreDoesNotTrapOnHealthIntCasts() throws {
        let source = try Self.loadAppSource("Services/AriaContextStore.swift")
        let traps = [
            "Int(snap.confidence * 100)",
            "Int(stats.protein)",
            "Int((maxH - minH) * 60)",
            "Int(HydrationEngine.glasses(",
        ]
        for trap in traps {
            XCTAssertFalse(
                source.contains(trap),
                "AriaContextStore still uses \(trap), which traps on NaN or infinity"
            )
        }
        XCTAssertTrue(
            source.contains("forgeTruncatedInt") || source.contains("forgeRoundedInt") || source.contains("forgePercent"),
            "ARIA context health numbers must use a non-trapping conversion"
        )
    }

    func testAppStoreReadinessReusesDayStampFormatter() throws {
        let source = try Self.loadAppSource("AppStore+Readiness.swift")
        XCTAssertFalse(
            source.contains("private static func isoDayStamp"),
            "isoDayStamp rebuilt a DateFormatter on every Home sleep seed"
        )
        XCTAssertTrue(
            source.contains("ForgeDates.yyyyMMdd"),
            "Home day keys must reuse ForgeDates.yyyyMMdd"
        )
        let rebuild = Self.slice(source, from: "func rebuildTodayPlanFromLife()", until: "func adoptSplitSession")
        XCTAssertFalse(
            rebuild.contains("DateFormatter()"),
            "rebuildTodayPlanFromLife must not build a DateFormatter per Train plan"
        )
        let adopt = Self.slice(source, from: "func adoptSplitSession", until: "func syncHealthBatchAndDashboard")
        XCTAssertFalse(
            adopt.contains("DateFormatter()"),
            "adoptSplitSession must not build a DateFormatter per Train plan"
        )
    }

    func testBiometricsObserveServiceReusesDateParsers() throws {
        let source = try Self.loadAppSource("Services/BiometricsObserveService.swift")
        XCTAssertFalse(
            source.contains("ISO8601DateFormatter().date(from:"),
            "ARIA ingest must not build an ISO8601DateFormatter per sleep night or sample"
        )
        XCTAssertTrue(
            source.contains("sleepIngestISO8601"),
            "Sleep ingest must reuse one cached default ISO8601DateFormatter"
        )
        XCTAssertTrue(
            source.contains("sleepIngestStart"),
            "Sleep ingest must use the shared default ISO parser and Date() fallback"
        )
        XCTAssertFalse(
            source.contains("ForgeDates.parse(night.date)") || source.contains("ForgeDates.parse($0)"),
            "A yyyy-MM-dd sleep stamp must not become local midnight; the old parser fell back to Date()"
        )
    }

    func testMealHydrationMergesAndDoesNotDeleteANewerPersist() throws {
        let manager = try Self.loadAppSource("HealthKitManager.swift")
        let hydrate = Self.slice(manager, from: "func hydratePersistedStateOffMain()", until: "func isHealthDataAvailable()")
        XCTAssertFalse(hydrate.isEmpty, "hydratePersistedStateOffMain must be readable")
        XCTAssertFalse(
            hydrate.contains("if loggedMeals.isEmpty"),
            "Hydration must merge loaded meals with meals logged during the load"
        )
        XCTAssertTrue(
            hydrate.contains("mergeMeals") || manager.contains("mergeMeals"),
            "Loaded meals and meals logged during hydration must be de-duplicated by id"
        )

        let logging = try Self.loadAppSource("HealthKitManager+Logging.swift")
        XCTAssertTrue(
            logging.contains("mealsHydrationFinished") || logging.contains("mergeMeals"),
            "persistMeals must not write only the in-memory meals before hydration finishes"
        )
        let decode = Self.slice(logging, from: "static func decodePersistedMeals", until: "func persistMeals")
        XCTAssertTrue(
            decode.contains("mealsStoreQueue") || decode.contains("stillStale") || decode.contains("observedMeals"),
            "A stale meals decode must not delete a newer persist"
        )
    }

    func testAriaFlushWaitsForMemoryWriteAndInactiveScene() throws {
        let source = try Self.loadAppSource("Services/AriaContextStore.swift")
        let flush = Self.slice(source, from: "func flushPendingContextWrites", until: "static func stableUserId()")
        XCTAssertTrue(
            flush.contains("memoryWriteQueue"),
            "Background flush must wait for the ARIA memory write as well as the context write"
        )
        XCTAssertTrue(
            source.contains("willResignActiveNotification"),
            "Scene inactive must flush ARIA writes before background"
        )
        XCTAssertTrue(
            source.contains("asyncAfter") || source.contains("debounce"),
            "Normal ARIA persists must coalesce instead of encoding every change immediately"
        )
    }

    func testAriaFlushSkipsWhenNothingIsPending() throws {
        let source = try Self.loadAppSource("Services/AriaContextStore.swift")
        XCTAssertTrue(
            source.contains("flushPendingContextWrites(onlyIfPending: true)"),
            "Resign-active and background must skip the flush write when nothing is pending"
        )
        let flush = Self.slice(source, from: "func flushPendingContextWrites", until: "static func stableUserId()")
        XCTAssertTrue(
            flush.contains("onlyIfPending"),
            "A flush with nothing pending must not rewrite the context store after an erase"
        )
    }

    func testAriaFlushKeepsPendingWriteWhenEncodingFails() throws {
        let source = try Self.loadAppSource("Services/AriaContextStore.swift")
        let flush = Self.slice(source, from: "func flushPendingContextWrites", until: "static func stableUserId()")
        XCTAssertFalse(
            flush.contains("guard let data = try? JSONEncoder().encode(snapshot) else { return }"),
            "A flush encoding failure must not silently drop the pending write"
        )
        XCTAssertTrue(
            flush.contains("lastGoodPendingContext"),
            "Flush must keep the last good pending context when encoding fails"
        )
        XCTAssertTrue(
            flush.contains("ReliabilityLog.noteFailure"),
            "A flush encoding failure must be logged without health content"
        )
    }

    func testLaunchConfigureDefersContextPersistUntilFirstFrame() throws {
        let source = try Self.loadAppSource("Services/AriaContextStore.swift")
        let configure = Self.slice(source, from: "func configure(userId:", until: "func buildARIAContext")
        XCTAssertFalse(configure.isEmpty, "AriaContextStore.configure must be readable")
        XCTAssertTrue(
            configure.contains("if launchPersistReleased") && configure.contains("deferLaunchContextPersist()"),
            "Launch configure must hold the context write until the first-frame signal"
        )
        let release = Self.slice(source, from: "func releaseLaunchPersistAfterFirstFrame()", until: "func configure(")
        XCTAssertTrue(
            release.contains("launchPersistReleased"),
            "The first-frame release must run the deferred persist only once"
        )
        XCTAssertFalse(
            release.contains("asyncAfter") || release.contains("Timer") || release.contains("Task.sleep"),
            "The deferred persist must be triggered by the first-frame signal, not a timer"
        )
        XCTAssertTrue(
            source.contains("didBecomeActiveNotification") && source.contains("releaseLaunchPersistAfterFirstFrame()"),
            "Scene activation must release the deferred launch persist"
        )
        let content = try Self.loadAppSource("ContentView.swift")
        XCTAssertTrue(
            content.contains("releaseLaunchPersistAfterFirstFrame()"),
            "The first ContentView appearance must release the deferred launch persist"
        )
    }

    func testMealHydrationTestLogsWhileLoadIsSuspended() throws {
        let manager = try Self.loadAppSource("HealthKitManager.swift")
        XCTAssertTrue(
            manager.contains("suspendHydrationForTests"),
            "Hydration must expose a test hook that suspends the load"
        )
        let test = try String(
            contentsOf: Self.appSourceURL("HealthKitManager.swift")
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("ForgeSwiftTests/HealthKitMealHydrationTests.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(
            test.contains("suspendHydrationForTests"),
            "The meal test must log while hydration is suspended mid-load"
        )
        XCTAssertTrue(
            test.contains("defer { HealthKitManager.suspendHydrationForTests = nil }"),
            "The hydration test hook must be cleared with defer"
        )
    }

    func testAppStoreReadinessDoesNotTrapOnHealthIntCasts() throws {
        let source = try Self.loadAppSource("AppStore+Readiness.swift")
        let traps = [
            "snapshot.hrv.map { Int($0) }",
            "snapshot.sleepHours.map { Int($0 * 60) }",
            "return Int(base)",
            "sleep = Int(hours * 60)",
            "hrv = Int(value)",
            "Int(min(100, max(40, hours / 8 * 100)))",
            "Int(latest.totalHours * 60)",
            "Int(sleep.totalHours * 60)",
        ]
        for trap in traps {
            XCTAssertFalse(
                source.contains(trap),
                "AppStore+Readiness still uses \(trap), which traps on NaN or infinity"
            )
        }
        XCTAssertTrue(
            source.contains("forgeTruncatedInt"),
            "Readiness health-number casts must go through forgeTruncatedInt"
        )
    }

    func testHealthKitDailyStatsDoesNotTrapOnQuantityCasts() throws {
        let source = try Self.loadAppSource("HealthKitManager+DailyStats.swift")
        let traps = [
            "Int(value)",
            "Int(calories)",
            "Int(steps)",
            "Int(activityValues.2 ?? 0)",
            "Int(nutritionValues.0 ?? 0)",
            "Int(deep / 60)",
            "Int(rem / 60)",
            "Int(light / 60)",
            "Int(awake / 60)",
        ]
        for trap in traps {
            XCTAssertFalse(
                source.contains(trap),
                "HealthKitManager+DailyStats still uses \(trap), which traps on NaN or infinity"
            )
        }
        XCTAssertTrue(
            source.contains("forgeTruncatedInt"),
            "HealthKit quantity casts must go through forgeTruncatedInt"
        )
    }

    func testFetchTodayStatsSavesCacheOffMain() throws {
        let source = try Self.loadAppSource("HealthKitManager+DailyStats.swift")
        XCTAssertTrue(
            source.contains("HealthTodayCache.saveOffMain"),
            "Today's stats JSON write must leave the main actor"
        )
        XCTAssertFalse(
            source.contains("HealthTodayCache.save(todayStats)"),
            "fetchTodayStats must not write the cache file on the main actor"
        )
    }

    // MARK: - Source loading

    static func loadAppSource(_ relative: String) throws -> String {
        let url = try appSourceURL(relative)
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func appSourceURL(_ relative: String) throws -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            let nested = directory.appendingPathComponent("ForgeSwift/\(relative)")
            if FileManager.default.fileExists(atPath: nested.path) { return nested }
            let direct = directory.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
            directory.deleteLastPathComponent()
        }
        var searchRoots = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]
        if let repo = ProcessInfo.processInfo.environment["FORGE_REPO_ROOT"], !repo.isEmpty {
            searchRoots.insert(URL(fileURLWithPath: repo), at: 0)
        }
        for root in searchRoots {
            var directory = root
            for _ in 0..<6 {
                let candidates = [
                    directory.appendingPathComponent("ForgeSwift/ForgeSwift/\(relative)"),
                    directory.appendingPathComponent("ForgeSwift/\(relative)"),
                    directory.appendingPathComponent(relative),
                ]
                if let match = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                    return match
                }
                directory.deleteLastPathComponent()
            }
        }
        throw NSError(domain: "HealthLogicPerfCallSiteTests", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Could not find \(relative)"
        ])
    }

    static func slice(_ source: String, from start: String, until end: String) -> String {
        guard let startRange = source.range(of: start) else { return "" }
        let rest = source[startRange.lowerBound...]
        if let endRange = rest.range(of: end) {
            return String(rest[..<endRange.lowerBound])
        }
        return String(rest.prefix(2_500))
    }
}
