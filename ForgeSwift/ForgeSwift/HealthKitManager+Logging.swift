import Foundation
import HealthKit
import os
import SwiftUI
import ForgeCore

extension HealthKitManager: CycleHealthKitWriting {

    func loadPersistedMeals() {
        loggedMeals = Self.decodePersistedMeals(
            mealsKey: mealsStorageKey,
            dateKey: mealsStorageDateKey
        )
    }

    /// UserDefaults + JSON decode. Safe to call off the main actor.
    nonisolated static func decodePersistedMeals(mealsKey: String, dateKey: String) -> [MealLog] {
        mealsStoreQueue.sync {
            let calendar = Calendar.current
            let savedDay = UserDefaults.standard.object(forKey: dateKey) as? Date
            let observedMeals = UserDefaults.standard.data(forKey: mealsKey)
            if let savedDay, calendar.isDateInToday(savedDay),
               let data = observedMeals,
               let meals = try? JSONDecoder().decode([MealLog].self, from: data) {
                return meals
            }
            mealsBeforeStaleDeleteForTests?()
            // A persist that landed after this read owns the store. Do not
            // delete it just because the snapshot we decoded was stale.
            let currentDay = UserDefaults.standard.object(forKey: dateKey) as? Date
            let currentMeals = UserDefaults.standard.data(forKey: mealsKey)
            let stillStale = currentDay?.timeIntervalSince1970 == savedDay?.timeIntervalSince1970
                && currentMeals == observedMeals
            guard stillStale else {
                if let currentDay, calendar.isDateInToday(currentDay),
                   let currentMeals,
                   let meals = try? JSONDecoder().decode([MealLog].self, from: currentMeals) {
                    return meals
                }
                return []
            }
            UserDefaults.standard.set(Date(), forKey: dateKey)
            UserDefaults.standard.removeObject(forKey: mealsKey)
            return []
        }
    }

    func persistMeals() {
        let key = mealsStorageKey
        let dateKey = mealsStorageDateKey
        var meals = loggedMeals
        if !mealsHydrationFinished {
            let disk = Self.readPersistedMeals(mealsKey: key, dateKey: dateKey)
            meals = Self.mergeMeals(loaded: disk, loggedDuringHydration: meals)
            loggedMeals = meals
        }
        let snapshot = meals
        Self.mealsStoreQueue.sync {
            UserDefaults.standard.set(Date(), forKey: dateKey)
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }

    /// Today's meals already on disk, without deleting a newer write.
    nonisolated static func readPersistedMeals(mealsKey: String, dateKey: String) -> [MealLog] {
        mealsStoreQueue.sync {
            let savedDay = UserDefaults.standard.object(forKey: dateKey) as? Date
            guard let savedDay, Calendar.current.isDateInToday(savedDay),
                  let data = UserDefaults.standard.data(forKey: mealsKey),
                  let meals = try? JSONDecoder().decode([MealLog].self, from: data)
            else { return [] }
            return meals
        }
    }

    func appendMealAndPersistForTests(_ meal: MealLog) {
        loggedMeals.append(meal)
        persistMeals()
    }
    
    // MARK: - Authorization

    func logMeal(_ meal: MealLog) async throws {
        guard isAuthorized else { return }
        
        loggedMeals.append(meal)
        persistMeals()
        
        // Write to HealthKit
        let now = Date()
        var samples: [HKQuantitySample] = []
        
        // Calories
        let calorieQuantity = HKQuantity(unit: .kilocalorie(), doubleValue: meal.calories)
        samples.append(HKQuantitySample(type: HKQuantityType(.dietaryEnergyConsumed), quantity: calorieQuantity, start: now, end: now))

        // Protein
        let proteinQuantity = HKQuantity(unit: .gram(), doubleValue: meal.protein)
        samples.append(HKQuantitySample(type: HKQuantityType(.dietaryProtein), quantity: proteinQuantity, start: now, end: now))

        // Carbs
        let carbQuantity = HKQuantity(unit: .gram(), doubleValue: meal.carbs)
        samples.append(HKQuantitySample(type: HKQuantityType(.dietaryCarbohydrates), quantity: carbQuantity, start: now, end: now))

        // Fat
        let fatQuantity = HKQuantity(unit: .gram(), doubleValue: meal.fat)
        samples.append(HKQuantitySample(type: HKQuantityType(.dietaryFatTotal), quantity: fatQuantity, start: now, end: now))
        
        try await healthStore.save(samples)
        
        // Refresh today's stats
        await fetchTodayStats()
    }

    func logWater(ounces: Double) async throws {
        try await logWater(milliliters: HydrationEngine.milliliters(fromFluidOunces: ounces))
    }

    func logWater(milliliters: Double) async throws {
        guard isAuthorized else { throw HealthKitError.authorizationDenied }
        guard milliliters > 0 else { return }
        let waterType = HKQuantityType(.dietaryWater)

        let now = Date()
        let quantity = HKQuantity(unit: .liter(), doubleValue: milliliters / 1_000)
        let sample = HKQuantitySample(
            type: waterType,
            quantity: quantity,
            start: now,
            end: now,
            metadata: [
                HKMetadataKeyWasUserEntered: true,
                Self.forgeWaterMetadataKey: "1",
            ]
        )
        try await healthStore.save(sample)
        await hydrationRefresh.noteWrite()
        await refreshHydration()
    }

    func deleteWaterLog(_ log: WaterLog) async throws {
        guard isAuthorized else { throw HealthKitError.authorizationDenied }
        let waterType = HKQuantityType(.dietaryWater)
        let deleted: Int
        do {
            deleted = try await healthStore.deleteObjects(
                of: waterType,
                predicate: HKQuery.predicateForObject(with: log.id)
            )
        } catch {
            throw HealthKitError.saveFailed
        }
        guard deleted > 0 else { throw HealthKitError.saveFailed }
        await hydrationRefresh.noteWrite()
        await refreshHydration()
    }

    func refreshHydration() async {
        await hydrationRefresh.run { [weak self] in
            await self?.performHydrationRefresh()
        }
    }

    private func performHydrationRefresh() async {
        await fetchTodayWaterLogs()
        await fetchWeeklyWater()
        await fetchTodayStats()
        todayWaterMilliliters = todayWaterLogs.reduce(0) { $0 + $1.milliliters }
        if todayWaterMilliliters == 0, let fromStats = todayStats {
            todayWaterMilliliters = HydrationEngine.milliliters(fromGlasses: fromStats.water)
        }
        if todayWaterMilliliters == 0, let seeded = testReadyHydrationMilliliters {
            installTestReadyHydration(milliliters: seeded)
        }
    }

    /// In-memory water for Device Hub / simulator. Not written to HealthKit.
    func installTestReadyHydration(milliliters: Double) {
        guard milliliters > 0 else { return }
        testReadyHydrationMilliliters = milliliters
        if todayWaterMilliliters == 0 {
            todayWaterMilliliters = milliliters
        }
        if todayWaterLogs.isEmpty {
            todayWaterLogs = [
                WaterLog(
                    id: UUID(uuidString: "F0A6E000-0000-4000-8000-000000000001") ?? UUID(),
                    date: Date(),
                    milliliters: milliliters,
                    sourceName: "Test-ready pack",
                    isForge: true
                )
            ]
        }
    }

    func fetchTodayWaterLogs() async {
        guard isAuthorized else {
            todayWaterLogs = []
            return
        }
        let waterType = HKQuantityType(.dietaryWater)
        let now = Date()
        let start = Calendar.current.startOfDay(for: now)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)

        let samples: [HKQuantitySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: waterType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            healthStore.execute(query)
        }

        todayWaterLogs = samples.map { sample in
            let ml = sample.quantity.doubleValue(for: .liter()) * 1_000
            let forge = (sample.metadata?[Self.forgeWaterMetadataKey] as? String) == "1"
            let source = forge ? "Forge" : (sample.sourceRevision.source.name)
            return WaterLog(
                id: sample.uuid,
                date: sample.startDate,
                milliliters: ml,
                sourceName: source,
                isForge: forge
            )
        }
        todayWaterMilliliters = todayWaterLogs.reduce(0) { $0 + $1.milliliters }
    }

    func fetchWeeklyWater() async {
        guard isAuthorized else {
            weeklyWaterMilliliters = []
            return
        }
        let calendar = Calendar.current
        let now = Date()
        let starts = HydrationWeekWindow.dayStarts(now: now, calendar: calendar)
        guard let window = WeeklyWaterQueryWindow.make(now: now, calendar: calendar),
              let query = weeklyWaterQueryFactory(now, calendar) else {
            weeklyWaterMilliliters = []
            return
        }
        // One collection query, daily buckets, same [startOfDay, nextDay)
        // windows and `.strictStartDate` predicate as the old seven queries.
        let byDay: [Date: Double] = await withCheckedContinuation { continuation in
            query.initialResultsHandler = { _, collection, _ in
                var totals: [Date: Double] = [:]
                collection?.enumerateStatistics(from: window.start, to: window.end) { statistics, _ in
                    let day = calendar.startOfDay(for: statistics.startDate)
                    let liters = statistics.sumQuantity()?.doubleValue(for: WeeklyWaterQueryFactory.quantityUnit) ?? 0
                    totals[day] = liters * 1_000
                }
                continuation.resume(returning: totals)
            }
            healthStore.execute(query)
        }
        weeklyWaterMilliliters = starts.map { start in
            DailyWaterTotal(date: start, milliliters: byDay[start] ?? 0)
        }
    }

    func fetchMindfulMinutes(from start: Date, to end: Date) async -> Double {
        guard isAuthorized else { return 0 }
        let type = HKCategoryType(.mindfulSession)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, _ in
                let minutes = (samples as? [HKCategorySample])?.reduce(0.0) { total, sample in
                    total + sample.endDate.timeIntervalSince(sample.startDate) / 60.0
                } ?? 0
                continuation.resume(returning: minutes)
            }
            healthStore.execute(query)
        }
    }

    func logMindfulSession(minutes: Double) async throws {
        guard isAuthorized, minutes > 0 else { return }
        let type = HKCategoryType(.mindfulSession)
        let end = Date()
        let start = end.addingTimeInterval(-minutes * 60)
        let sample = HKCategorySample(
            type: type,
            value: HKCategoryValue.notApplicable.rawValue,
            start: start,
            end: end
        )
        try await healthStore.save(sample)
    }

    func logSexualActivity(start: Date = Date(), end: Date = Date(), protectionUsed: Bool? = nil) async throws {
        guard isAuthorized else { return }
        
        let type = HKCategoryType(.sexualActivity)
        var metadata: [String: Any] = [:]
        if let protectionUsed {
            metadata[HKMetadataKeySexualActivityProtectionUsed] = protectionUsed
        }
        
        let sample = HKCategorySample(
            type: type,
            value: HKCategoryValue.notApplicable.rawValue,
            start: start,
            end: max(end, start),
            metadata: metadata.isEmpty ? nil : metadata
        )
        
        try await healthStore.save(sample)
        _ = await fetchCycleSummary()
    }
    
    // MARK: - Helper Methods for Specific Time Ranges

    /// Writes one day of menstrual flow to Apple Health.
    ///
    /// `isCycleStart` must be true only for the *first* bleeding day of an episode.
    /// Marking every bleeding day as a cycle start told Health that a 5-day period was
    /// five separate one-day cycles, which wrecked Health's own cycle predictions.
    func saveMenstrualFlow(dayKey: String, flow: MenstrualFlowLevel, isCycleStart: Bool = false) async {
        // Spotting is intermenstrual bleeding, never menstrual flow. Writing it
        // as `.light` used to come back as a real period and reset the cycle day.
        if flow == .spotting {
            await deleteMenstrualFlow(dayKey: dayKey)
            await saveIntermenstrualBleeding(dayKey: dayKey)
            return
        }
        if flow == .none {
            await deleteMenstrualFlow(dayKey: dayKey)
            return
        }
        guard isAuthorized,
              let dayStart = CycleDayKey.startOfDay(from: dayKey),
              let value = CycleHealthKitPolicy.menstrualFlowHealthKitValue(flow) else { return }
        let type = HKCategoryType(.menstrualFlow)
        // Samples are day-long so re-reads land on the same calendar day in any timezone.
        let end = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            .map { $0.addingTimeInterval(-1) } ?? dayStart
        let metadata: [String: Any] = [
            HKMetadataKeyMenstrualCycleStart: isCycleStart,
            HKMetadataKeySyncIdentifier: CycleHealthKitPolicy.menstrualFlowSyncIdentifier(dayKey: dayKey),
            HKMetadataKeySyncVersion: 1
        ]
        let sample = HKCategorySample(
            type: type,
            value: value.rawValue,
            start: dayStart,
            end: end,
            metadata: metadata
        )
        do {
            try await healthStore.save(sample)
        } catch {
            reportHealthWriteFailure(.cycleLog, error, context: "menstrual flow save")
        }
    }

    func deleteMenstrualFlow(dayKey: String) async {
        await deleteCycleSamples(
            identifier: .menstrualFlow,
            syncIdentifier: CycleHealthKitPolicy.menstrualFlowSyncIdentifier(dayKey: dayKey)
        )
    }

    func saveIntermenstrualBleeding(dayKey: String) async {
        guard isAuthorized,
              CycleHealthKitPolicy.intermenstrualBleedingAvailable,
              let dayStart = CycleDayKey.startOfDay(from: dayKey) else { return }
        let type = HKCategoryType(.intermenstrualBleeding)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            .map { $0.addingTimeInterval(-1) } ?? dayStart
        let sample = HKCategorySample(
            type: type,
            value: HKCategoryValue.notApplicable.rawValue,
            start: dayStart,
            end: end,
            metadata: [
                HKMetadataKeySyncIdentifier: CycleHealthKitPolicy.spottingSyncIdentifier(dayKey: dayKey),
                HKMetadataKeySyncVersion: 1
            ]
        )
        do {
            try await healthStore.save(sample)
        } catch {
            reportHealthWriteFailure(.cycleLog, error, context: "intermenstrual bleeding save")
        }
    }

    func deleteIntermenstrualBleeding(dayKey: String) async {
        guard CycleHealthKitPolicy.intermenstrualBleedingAvailable else { return }
        await deleteCycleSamples(
            identifier: .intermenstrualBleeding,
            syncIdentifier: CycleHealthKitPolicy.spottingSyncIdentifier(dayKey: dayKey)
        )
    }

    private func deleteCycleSamples(identifier: HKCategoryTypeIdentifier, syncIdentifier: String) async {
        guard isAuthorized else { return }
        let type = HKCategoryType(identifier)
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier,
            allowedValues: [syncIdentifier]
        )
        do {
            _ = try await healthStore.deleteObjects(of: type, predicate: predicate)
        } catch {
            reportHealthWriteFailure(.cycleLog, error, context: "cycle delete \(identifier.rawValue)")
        }
    }

    /// Writes one BBT reading to Apple Cycle Tracking. Sync identifier replaces the day's sample.
    func saveBasalBodyTemperature(dayKey: String, celsius: Double) async {
        guard isAuthorized,
              let dayStart = CycleDayKey.startOfDay(from: dayKey) else { return }
        let type = HKQuantityType(.basalBodyTemperature)
        let quantity = HKQuantity(unit: .degreeCelsius(), doubleValue: celsius)
        let sample = HKQuantitySample(
            type: type,
            quantity: quantity,
            start: dayStart,
            end: dayStart,
            metadata: [
                HKMetadataKeySyncIdentifier: "forge.cycle.bbt.\(dayKey)",
                HKMetadataKeySyncVersion: 1
            ]
        )
        do {
            try await healthStore.save(sample)
        } catch {
            reportHealthWriteFailure(.cycleLog, error, context: "basal temperature save")
        }
    }

    func saveOvulationTest(dayKey: String, result: OvulationTestResult) async {
        guard isAuthorized,
              let dayStart = CycleDayKey.startOfDay(from: dayKey) else { return }
        let type = HKCategoryType(.ovulationTestResult)
        let value: HKCategoryValueOvulationTestResult
        switch result {
        case .negative: value = .negative
        case .lhSurge: value = .luteinizingHormoneSurge
        case .estrogenSurge: value = .estrogenSurge
        case .positive: value = .luteinizingHormoneSurge
        case .indeterminate: value = .indeterminate
        case .unknown: return
        }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            .map { $0.addingTimeInterval(-1) } ?? dayStart
        let sample = HKCategorySample(
            type: type,
            value: value.rawValue,
            start: dayStart,
            end: end,
            metadata: [
                HKMetadataKeySyncIdentifier: "forge.cycle.opk.\(dayKey)",
                HKMetadataKeySyncVersion: 1
            ]
        )
        do {
            try await healthStore.save(sample)
        } catch {
            reportHealthWriteFailure(.cycleLog, error, context: "ovulation test save")
        }
    }

    func saveCervicalMucus(dayKey: String, quality: CervicalMucusQuality) async {
        guard isAuthorized,
              let dayStart = CycleDayKey.startOfDay(from: dayKey),
              quality != .unknown else { return }
        let type = HKCategoryType(.cervicalMucusQuality)
        let value: HKCategoryValueCervicalMucusQuality
        switch quality {
        case .dry: value = .dry
        case .sticky: value = .sticky
        case .creamy: value = .creamy
        case .watery: value = .watery
        case .eggWhite: value = .eggWhite
        case .unknown: return
        }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            .map { $0.addingTimeInterval(-1) } ?? dayStart
        let sample = HKCategorySample(
            type: type,
            value: value.rawValue,
            start: dayStart,
            end: end,
            metadata: [
                HKMetadataKeySyncIdentifier: "forge.cycle.mucus.\(dayKey)",
                HKMetadataKeySyncVersion: 1
            ]
        )
        do {
            try await healthStore.save(sample)
        } catch {
            reportHealthWriteFailure(.cycleLog, error, context: "cervical mucus save")
        }
    }

    // MARK: - Train + Sleep session I/O

    /// Recent heart-rate readings from every source Apple Health holds.
    func recentHeartReadings(since start: Date) async -> [AriaHeartReading] {
        let type = HKQuantityType(.heartRate)
        let unit = HKUnit.count().unitDivided(by: .minute())
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: HKQuery.predicateForSamples(withStart: start, end: nil),
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            ) { _, samples, _ in
                continuation.resume(returning: Self.heartReadings(from: samples ?? [], since: start, unit: unit))
            }
            healthStore.execute(query)
        }
    }

    /// Streams heart-rate samples that end at or after `start`. Without the
    /// bound, the anchored query's first batch is the whole history.
    func startLiveHeartRateUpdates(
        since start: Date,
        onReadings: @escaping @Sendable ([AriaHeartReading]) -> Void
    ) {
        stopLiveHeartRateUpdates()
        let type = HKQuantityType(.heartRate)
        let unit = HKUnit.count().unitDivided(by: .minute())
        let query = HKAnchoredObjectQuery(
            type: type,
            predicate: HKQuery.predicateForSamples(withStart: start, end: nil),
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { _, samples, _, _, _ in
            Self.emitHeartRate(samples, since: start, unit: unit, onReadings: onReadings)
        }
        query.updateHandler = { _, samples, _, _, _ in
            Self.emitHeartRate(samples, since: start, unit: unit, onReadings: onReadings)
        }
        healthStore.execute(query)
        liveHeartRateQuery = query
    }

    func stopLiveHeartRateUpdates() {
        if let liveHeartRateQuery {
            healthStore.stop(liveHeartRateQuery)
        }
        liveHeartRateQuery = nil
    }

    private nonisolated static func emitHeartRate(
        _ samples: [HKSample]?,
        since start: Date,
        unit: HKUnit,
        onReadings: @escaping @Sendable ([AriaHeartReading]) -> Void
    ) {
        // Every reading, with its device and time, so the safety checks also see
        // very low ones.
        let readings = heartReadings(from: samples ?? [], since: start, unit: unit)
        if !readings.isEmpty {
            Task { @MainActor in onReadings(readings) }
        }
    }

    nonisolated static func heartReadings(from samples: [HKSample], since start: Date, unit: HKUnit) -> [AriaHeartReading] {
        samples.compactMap { $0 as? HKQuantitySample }
            .filter { $0.endDate >= start }
            .map { sample in
                let source = sample.sourceRevision.source
                // One app can save readings from several devices, so the device
                // is part of what makes a source.
                let device = sample.device
                let identity = [
                    source.bundleIdentifier, device?.manufacturer, device?.model,
                    device?.hardwareVersion, device?.localIdentifier, device?.udiDeviceIdentifier,
                    device?.name,
                ].compactMap { $0 }.joined(separator: "|")
                var name = source.name
                if let deviceName = device?.name, deviceName != source.name {
                    name += " · \(deviceName)"
                }
                return AriaHeartReading(
                    bpm: sample.quantity.doubleValue(for: unit).forgeRoundedInt,
                    at: sample.endDate,
                    sourceID: identity,
                    sourceName: name,
                    kind: AriaSensorKind.classify(
                        sourceName: name,
                        productType: sample.sourceRevision.productType
                    )
                )
            }
    }

    /// Newest plausible bpm among `samples` that ended at or after `start`, or nil.
    /// Anything older is history, not a live workout reading.
    nonisolated static func liveHeartRateBPM(from samples: [HKSample], since start: Date, unit: HKUnit) -> Int? {
        let recent = samples.compactMap { $0 as? HKQuantitySample }.filter { $0.endDate >= start }
        guard let sample = recent.max(by: { $0.endDate < $1.endDate }) else { return nil }
        let bpm = (sample.quantity.doubleValue(for: unit)).forgeRoundedInt
        guard bpm > 30, bpm < 230 else { return nil }
        return bpm
    }

    /// Returns whether the workout landed in HealthKit. The local record
    /// is authoritative; a false here keeps the outbox entry pending for
    /// retry instead of silently dropping the mirror save.
    @discardableResult
    func saveTrainWorkout(
        startedAt: Date,
        endedAt: Date,
        name: String,
        energyKilocalories: Double
    ) async -> Bool {
        guard isHealthDataAvailable(), isAuthorized else { return false }
        let end = max(endedAt, startedAt.addingTimeInterval(60))
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: healthStore, configuration: config, device: .local())
        do {
            try await builder.beginCollection(at: startedAt)
            if energyKilocalories > 0 {
                let energy = HKQuantity(unit: .kilocalorie(), doubleValue: energyKilocalories)
                let sample = HKQuantitySample(
                    type: HKQuantityType(.activeEnergyBurned),
                    quantity: energy,
                    start: startedAt,
                    end: end,
                    metadata: [
                        HKMetadataKeyWorkoutBrandName: "Forge",
                    ]
                )
                try await builder.addSamples([sample])
            }
            try await builder.addMetadata([
                HKMetadataKeyWorkoutBrandName: "Forge",
                HKMetadataKeyIndoorWorkout: true,
            ])
            try await builder.endCollection(at: end)
            _ = try await builder.finishWorkout()
            return true
        } catch {
            reportHealthWriteFailure(.workout, error, context: "workout save")
            return false
        }
    }

    func saveInBedWindow(startedAt: Date, endedAt: Date = Date()) async {
        guard isHealthDataAvailable(), isAuthorized else { return }
        let end = max(endedAt, startedAt.addingTimeInterval(60))
        let sample = HKCategorySample(
            type: HKCategoryType(.sleepAnalysis),
            value: HKCategoryValueSleepAnalysis.inBed.rawValue,
            start: startedAt,
            end: end,
            metadata: [HKMetadataKeyWasUserEntered: true]
        )
        do {
            try await healthStore.save(sample)
        } catch {
            reportHealthWriteFailure(.sleep, error, context: "in-bed window save")
        }
    }

    /// Most recent user-entered or Watch in-bed sample in the last two days.
    /// Stages still come from `fetchRecentSleepSessions`; this is the window
    /// someone actually logged when Apple has not scored a night yet.
    func fetchLatestInBedWindow() async -> (start: Date, end: Date)? {
        guard isAuthorized else { return nil }
        let sleepType = HKCategoryType(.sleepAnalysis)
        let start = Calendar.current.date(byAdding: .day, value: -2, to: Date()) ?? Date()
        let datePredicate = HKQuery.predicateForSamples(
            withStart: start,
            end: Date(),
            options: .strictStartDate
        )
        let inBedPredicate = HKQuery.predicateForCategorySamples(
            with: .equalTo,
            value: HKCategoryValueSleepAnalysis.inBed.rawValue
        )
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, inBedPredicate])
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: sleepType,
                predicate: predicate,
                limit: 8,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            ) { _, samples, _ in
                let match = (samples as? [HKCategorySample])?.first
                guard let match else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: (match.startDate, match.endDate))
            }
            healthStore.execute(query)
        }
    }
}

// MARK: - Write failures

extension HealthKitManager {
    private static let writeLog = Logger(subsystem: "com.forge.health", category: "write")

    /// Logs a failed Apple Health write and, once per kind per launch, tells
    /// the person: a toast via `healthWriteNotice` plus a VoiceOver
    /// announcement. Forge's own copy was already saved, so nothing is lost.
    func reportHealthWriteFailure(_ kind: HealthWriteKind, _ error: Error, context: String) {
        Self.writeLog.error("\(context, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
        let denied = (error as? HKError)?.code == .errorAuthorizationDenied
        guard let notice = healthWriteGate.notice(for: kind, permissionDenied: denied) else { return }
        healthWriteNotice = notice
        AccessibilityNotification.Announcement(notice.announcement).post()
    }
}

/// Builds the one weekly-water `HKStatisticsCollectionQuery` that
/// `fetchWeeklyWater` runs. Tests call `make` and read the query back.
enum WeeklyWaterQueryFactory {
    static let quantityUnit = HKUnit.liter()
    static let options: HKStatisticsOptions = .cumulativeSum
    static let quantityType = HKQuantityType(.dietaryWater)

    static func make(now: Date, calendar: Calendar) -> HKStatisticsCollectionQuery? {
        guard let window = WeeklyWaterQueryWindow.make(now: now, calendar: calendar) else { return nil }
        let waterType = quantityType
        let predicate = HKQuery.predicateForSamples(
            withStart: window.start,
            end: window.end,
            options: .strictStartDate
        )
        return HKStatisticsCollectionQuery(
            quantityType: waterType,
            quantitySamplePredicate: predicate,
            options: options,
            anchorDate: window.anchorDate,
            intervalComponents: DateComponents(day: window.intervalDays)
        )
    }
}
