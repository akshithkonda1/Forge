#if canImport(HealthKit)
import Foundation
import HealthKit

// MARK: - Shared HealthKit query helpers (iOS + watchOS)
//
// Thin, non-UI async wrappers used by WatchHealthKitManager and available
// to the iOS HealthKitManager for gradual adoption. All queries are
// read-only except `saveMindfulSession`.

public enum ForgeHealthQueries {

    // MARK: Reads

    /// Most recent HRV (SDNN) sample in milliseconds within `hours` back.
    /// SDNN only — RMSSD is `latestHRVRMSSD`.
    public static func latestHRV(store: HKHealthStore, hoursBack: Double = 24) async -> (value: Double, date: Date)? {
        await latestHRVQuantity(store: store, type: HealthKitHRVQuantity.sdnnType, hoursBack: hoursBack)
    }

    /// Most recent HRV (RMSSD) sample when HealthKit has the type and at least
    /// one reading. Distinct from SDNN — never substituted into `latestHRV`.
    /// Returns nil if the identifier is unavailable or no samples exist.
    public static func latestHRVRMSSD(store: HKHealthStore, hoursBack: Double = 24) async -> (value: Double, date: Date)? {
        guard let type = HealthKitHRVQuantity.rmssdTypeIfAvailable else { return nil }
        return await latestHRVQuantity(store: store, type: type, hoursBack: hoursBack)
    }

    /// Simple HRV trend: mean of samples in the recent window minus mean of
    /// the window before it. Negative result = dipping. Returns nil unless
    /// both windows have data — no fabricated trends. SDNN only.
    public static func hrvTrend(store: HKHealthStore, recentHours: Double = 4) async -> Double? {
        await hrvTrendQuantity(store: store, type: HealthKitHRVQuantity.sdnnType, recentHours: recentHours)
    }

    /// RMSSD trend over the same windows as `hrvTrend`. Not comparable to SDNN.
    /// Nil when the type is unavailable or either window is empty.
    public static func hrvRMSSDTrend(store: HKHealthStore, recentHours: Double = 4) async -> Double? {
        guard let type = HealthKitHRVQuantity.rmssdTypeIfAvailable else { return nil }
        return await hrvTrendQuantity(store: store, type: type, recentHours: recentHours)
    }

    /// 30-day HRV baseline (mean of daily samples). Used by the readiness
    /// calculator; nil when history is too thin (< 5 samples). SDNN only.
    public static func hrvBaseline(store: HKHealthStore, days: Int = 30) async -> Double? {
        await hrvBaselineQuantity(store: store, type: HealthKitHRVQuantity.sdnnType, days: days)
    }

    /// 30-day RMSSD baseline. Independent of `hrvBaseline` (SDNN). Nil when
    /// the type is missing or history is thinner than 5 samples.
    public static func hrvRMSSDBaseline(store: HKHealthStore, days: Int = 30) async -> Double? {
        guard let type = HealthKitHRVQuantity.rmssdTypeIfAvailable else { return nil }
        return await hrvBaselineQuantity(store: store, type: type, days: days)
    }

    /// Pull the latest SDNN sample, and RMSSD only when HealthKit actually
    /// returns one. Does not read Apple Readiness or Health Age. A missing
    /// RMSSD reading leaves the SDNN path unchanged.
    public static func ingestHRVTruthLayer(
        store: HKHealthStore,
        defaults: UserDefaults = .standard
    ) async {
        async let sdnn = latestHRV(store: store)
        async let rmssd = latestHRVRMSSD(store: store)
        let sdnnSample = await sdnn
        let rmssdSample = await rmssd
        if let sdnnSample {
            BodyModelHRVBaselineStore.ingest(
                HRVObservation(
                    statistic: .sdnn,
                    milliseconds: sdnnSample.value,
                    timestamp: sdnnSample.date,
                    samplingDensity: .default(for: .sdnn),
                    source: "apple-health"
                ),
                defaults: defaults
            )
        }
        if let rmssdSample {
            BodyModelHRVBaselineStore.ingest(
                HRVObservation(
                    statistic: .rmssd,
                    milliseconds: rmssdSample.value,
                    timestamp: rmssdSample.date,
                    samplingDensity: .default(for: .rmssd),
                    source: "apple-health"
                ),
                defaults: defaults
            )
        }
    }

    /// Most recent on-wrist heart rate sample (background cadence, not a
    /// live stream) — used for context cross-signals like gym detection.
    public static func latestHeartRate(store: HKHealthStore, minutesBack: Double = 20) async -> Double? {
        let samples = await quantitySamples(
            store: store,
            type: HKQuantityType(.heartRate),
            start: Date().addingTimeInterval(-minutesBack * 60),
            limit: 1,
            ascending: false
        )
        return samples.first?.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
    }

    public static func latestRestingHR(store: HKHealthStore) async -> Double? {
        await latestRestingHRSample(store: store)?.value
    }

    /// Resting HR with the sample's own `endDate`. Callers that evaluate
    /// freshness must use this date — never a temperature timestamp or `Date()`.
    public static func latestRestingHRSample(store: HKHealthStore) async -> (value: Double, date: Date)? {
        let samples = await quantitySamples(
            store: store,
            type: HKQuantityType(.restingHeartRate),
            start: Calendar.current.date(byAdding: .day, value: -2, to: Date()) ?? Date(),
            limit: 1,
            ascending: false
        )
        guard let sample = samples.first else { return nil }
        return (
            sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
            sample.endDate
        )
    }

    public static func restingHRBaseline(store: HKHealthStore, days: Int = 30) async -> Double? {
        let samples = await quantitySamples(
            store: store,
            type: HKQuantityType(.restingHeartRate),
            start: Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date(),
            limit: HKObjectQueryNoLimit,
            ascending: false
        )
        guard samples.count >= 5 else { return nil }
        let unit = HKUnit.count().unitDivided(by: .minute())
        return samples.map { $0.quantity.doubleValue(for: unit) }.mean
    }

    /// Everything readiness needs from Health, read the same way on iPhone
    /// and Watch: last night's staged sleep; HRV as the mean of SDNN readings
    /// inside that sleep window (daytime readings swing with posture,
    /// caffeine, and stairs — the latest one is only the fallback); resting
    /// HR; and personal baselines over `baselineDays` that leave today out,
    /// one value per day so a day with twelve readings does not outvote a day
    /// with two.
    public static func readinessContext(
        store: HKHealthStore,
        baselineDays: Int = 60
    ) async -> ReadinessHealthContext {
        async let nightTask = lastNightSleep(store: store)
        async let hrvTask = timedSamples(
            store: store,
            type: HealthKitHRVQuantity.sdnnType,
            unit: .secondUnit(with: .milli),
            days: baselineDays
        )
        async let rhrTask = timedSamples(
            store: store,
            type: HKQuantityType(.restingHeartRate),
            unit: HKUnit.count().unitDivided(by: .minute()),
            days: baselineDays
        )
        async let rhrLatestTask = latestRestingHR(store: store)

        let night = await nightTask
        let hrvSamples = await hrvTask
        let rhrSamples = await rhrTask
        let rhrLatest = await rhrLatestTask
        let now = Date()

        var hrv: Double?
        if let start = night?.start, let end = night?.end, end > start {
            hrv = PersonalBaseline.windowMean(
                samples: hrvSamples,
                in: DateInterval(start: start, end: end),
                logScaled: true
            )
        }
        if hrv == nil {
            hrv = hrvSamples
                .filter { now.timeIntervalSince($0.date) <= 24 * 3600 }
                .max { $0.date < $1.date }?
                .value
        }

        return ReadinessHealthContext(
            night: night,
            hrvMs: hrv,
            hrvBaseline: PersonalBaseline.daily(
                samples: hrvSamples,
                logScaled: true,
                excluding: now,
                preferNight: true
            ),
            restingHR: rhrLatest,
            restingHRBaseline: PersonalBaseline.daily(
                samples: rhrSamples,
                logScaled: false,
                excluding: now
            ),
            readAt: now
        )
    }

    /// Last night's sleep (18:00 yesterday → now) with per-stage segments
    /// for the timeline visual. Aggregation lives in SleepNight (pure).
    /// Reuses the in-memory anchored cache — regroups only when samples change.
    public static func lastNightSleep(store: HKHealthStore) async -> SleepNight? {
        let calendar = Calendar.current
        let now = Date()
        guard let yesterdayEvening = calendar.date(
            bySettingHour: 18, minute: 0, second: 0,
            of: calendar.date(byAdding: .day, value: -1, to: now) ?? now
        ) else { return nil }

        _ = await refreshSleepCache(store: store)
        let cache = SleepHKCache.shared
        let (cached, segments) = cache.lock.withLock {
            (cache.lastNight, cache.segments(from: yesterdayEvening, to: now))
        }
        if let cached, let start = cached.start, start >= yesterdayEvening {
            return cached.totalMinutes > 0 ? cached : nil
        }
        guard !segments.isEmpty else { return nil }
        let night = SleepNight(segments: segments)
        return night.totalMinutes > 0 ? night : nil
    }

    /// Recent nights (for the wind-down predictor: onsets + durations).
    /// Anchored + cached: a second call with no new HealthKit samples does not regroup.
    public static func recentSleepNights(store: HKHealthStore, days: Int = 7) async -> [SleepNight] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let fingerprint = await refreshSleepCache(store: store)
        if let cached = SleepQueryCache.shared.nightsIfUnchanged(fingerprint) {
            return cached.filter { night in
                guard let end = night.end else { return false }
                return end >= start
            }
        }
        let cache = SleepHKCache.shared
        let nights = cache.lock.withLock {
            cache.lastNights.filter { night in
                guard let end = night.end else { return false }
                return end >= start
            }
        }
        return nights
    }

    /// Most recently ended staged sample. Observer queries do not include the
    /// sample — callers re-read. `inBed` is dropped by `sleepSegments`.
    public static func latestSleepSegment(
        store: HKHealthStore,
        minutesBack: Double = 45
    ) async -> SleepStageSegment? {
        let start = Date().addingTimeInterval(-minutesBack * 60)
        _ = await refreshSleepCache(store: store)
        let cache = SleepHKCache.shared
        let segments = cache.lock.withLock { cache.segments(from: start, to: Date()) }
        return segments.max(by: { $0.end < $1.end })
    }

    /// Shared iOS + Watch lookback. One anchored cache — not a 30-day iPhone
    /// window plus a 16-day Watch window. The predicate is not `.strictStartDate`,
    /// so a night that started just before the boundary still lands.
    public static let sleepCacheLookbackDays = 16

    /// One-shot anchored sleep query. Anchor lives in memory for the process so
    /// a cold start still pays one full window; later tab opens only apply deltas
    /// and skip regrouping when the fingerprint is unchanged.
    @discardableResult
    public static func refreshSleepCache(store: HKHealthStore) async -> SleepQueryFingerprint {
        // Span covers the whole refresh (anchor delta, regroup, store);
        // `defer` keeps it closed on every exit.
        let span = ForgePerf.begin("refreshSleepCache", category: .healthkit)
        defer { span.end() }
        let start = Calendar.current.date(byAdding: .day, value: -sleepCacheLookbackDays, to: Date()) ?? Date()
        let end = Date()
        let cache = SleepHKCache.shared
        let anchor = cache.lock.withLock { cache.anchor }

        let (added, deleted, newAnchor) = await anchoredSleepSamples(
            store: store, from: start, to: end, anchor: anchor
        )

        let (fingerprint, unchanged, nights, lastNight) = cache.lock.withLock {
            if let newAnchor { cache.anchor = newAnchor }
            for id in deleted { cache.samples.removeValue(forKey: id) }
            for sample in added {
                if let mapped = mapSleepSample(sample) {
                    cache.samples[sample.uuid] = mapped
                }
            }
            let ids = cache.samples.keys.map(\.uuidString).sorted()
            let latest = cache.samples.values.map(\.end).max()?.timeIntervalSince1970 ?? 0
            let fingerprint = SleepQueryFingerprint.samples(
                count: cache.samples.count,
                latestEndEpoch: latest,
                ids: ids
            )
            let unchanged = fingerprint == cache.fingerprint && !cache.lastNights.isEmpty
            if !unchanged {
                let segments = cache.segments(from: start, to: end)
                let nights = SleepNight.groupIntoNights(segments: segments)
                    .filter { $0.totalMinutes > 0 }
                cache.lastNights = nights
                cache.lastNight = nights.max(by: { ($0.end ?? .distantPast) < ($1.end ?? .distantPast) })
                cache.fingerprint = fingerprint
            }
            return (fingerprint, unchanged, cache.lastNights, cache.lastNight)
        }

        if !unchanged {
            SleepQueryCache.shared.store(
                fingerprint: fingerprint,
                nights: nights,
                lastNight: lastNight
            )
        }
        return fingerprint
    }

    private static func anchoredSleepSamples(
        store: HKHealthStore,
        from start: Date,
        to end: Date,
        anchor: HKQueryAnchor?
    ) async -> (added: [HKCategorySample], deleted: [UUID], newAnchor: HKQueryAnchor?) {
        let type = HKCategoryType(.sleepAnalysis)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return await withCheckedContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: type,
                predicate: predicate,
                anchor: anchor,
                limit: HKObjectQueryNoLimit
            ) { _, added, deleted, newAnchor, error in
                if let error {
                    print("ForgeHealthQueries sleep query failed: \(error.localizedDescription)")
                    // Kind and HealthKit error code only, never the samples.
                    ReliabilityLog.noteFailure(.healthKit, .sleepQuery, error: error)
                }
                let samples = (added as? [HKCategorySample]) ?? []
                let removed = (deleted ?? []).map(\.uuid)
                continuation.resume(returning: (samples, removed, newAnchor))
            }
            store.execute(query)
        }
    }

    private static func mapSleepSample(_ sample: HKCategorySample) -> SleepStageSegment? {
        let stage: SleepStage?
        switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
        case .asleepDeep:                     stage = .deep
        case .asleepREM:                      stage = .rem
        case .asleepCore, .asleepUnspecified: stage = .core
        case .awake:                          stage = .awake
        default:                              stage = nil
        }
        return stage.map { SleepStageSegment(start: sample.startDate, end: sample.endDate, stage: $0) }
    }

    private static func sleepSegments(store: HKHealthStore, from start: Date, to end: Date) async -> [SleepStageSegment] {
        await ForgePerf.measure("sleepSegments", category: .healthkit) {
            _ = await refreshSleepCache(store: store)
            let cache = SleepHKCache.shared
            return cache.lock.withLock { cache.segments(from: start, to: end) }
        }
    }

    public static func mindfulMinutes(store: HKHealthStore, since start: Date) async -> Double {
        let type = HKCategoryType(.mindfulSession)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, samples, _ in
                let minutes = (samples as? [HKCategorySample])?.reduce(0.0) {
                    $0 + $1.endDate.timeIntervalSince($1.startDate) / 60.0
                } ?? 0
                continuation.resume(returning: minutes)
            }
            store.execute(query)
        }
    }

    public static func lastWorkout(store: HKHealthStore, daysBack: Int = 3) async -> HKWorkout? {
        let predicate = HKQuery.predicateForSamples(
            withStart: Calendar.current.date(byAdding: .day, value: -daysBack, to: Date()),
            end: Date()
        )
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(), predicate: predicate,
                limit: 1,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            ) { _, samples, _ in
                continuation.resume(returning: samples?.first as? HKWorkout)
            }
            store.execute(query)
        }
    }

    // MARK: Writes

    /// Writes a Mindful Minutes sample. Same shape as the iOS
    /// HealthKitManager.logMindfulSession so both platforms' data merge
    /// cleanly in Health.
    /// Millilitres of water already logged today, from every source.
    ///
    /// Reads rather than tracking its own total so a glass logged on the
    /// iPhone, or by any other app writing to Health, counts on the wrist too.
    /// Two devices keeping separate tallies of the same day is how a user ends
    /// up being told they are behind on water they have already drunk.
    public static func waterToday(store: HKHealthStore, calendar: Calendar = .current) async -> Double {
        let type = HKQuantityType(.dietaryWater)
        let start = calendar.startOfDay(for: Date())
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, _ in
                let total = statistics?.sumQuantity()?.doubleValue(for: .literUnit(with: .milli)) ?? 0
                continuation.resume(returning: total)
            }
            store.execute(query)
        }
    }

    /// Writes a drink to Health, stamped at the moment it happened.
    public static func saveWater(
        store: HKHealthStore,
        milliliters: Double,
        at date: Date = Date()
    ) async throws {
        guard milliliters > 0 else { return }
        let sample = HKQuantitySample(
            type: HKQuantityType(.dietaryWater),
            quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: milliliters),
            start: date,
            end: date
        )
        try await store.save(sample)
    }

    /// Body mass in kilograms, for HydrationEngine's target. Nil when the user
    /// has never recorded a weight — the engine falls back to a default rather
    /// than inventing one.
    public static func latestBodyMassKilograms(store: HKHealthStore) async -> Double? {
        let type = HKQuantityType(.bodyMass)
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]
            ) { _, samples, _ in
                let kg = (samples?.first as? HKQuantitySample)?
                    .quantity.doubleValue(for: .gramUnit(with: .kilo))
                continuation.resume(returning: kg)
            }
            store.execute(query)
        }
    }

    public static func saveMindfulSession(store: HKHealthStore, start: Date, end: Date) async throws {
        guard end > start else { return }
        let sample = HKCategorySample(
            type: HKCategoryType(.mindfulSession),
            value: HKCategoryValue.notApplicable.rawValue,
            start: start,
            end: end
        )
        try await store.save(sample)
    }

    /// Latest logged / sensor body temperature in °F.
    public static func latestBodyTemperatureFahrenheit(
        store: HKHealthStore,
        hoursBack: Double = 24
    ) async -> (value: Double, date: Date)? {
        let samples = await quantitySamples(
            store: store,
            type: HKQuantityType(.bodyTemperature),
            start: Date().addingTimeInterval(-hoursBack * 3600),
            limit: 1,
            ascending: false
        )
        guard let sample = samples.first else { return nil }
        return (sample.quantity.doubleValue(for: .degreeFahrenheit()), sample.startDate)
    }

#if os(iOS) || os(watchOS)
    /// Apple Watch sleeping wrist temperature: deviation from baseline, °C.
    public static func latestSleepingWristTemperatureDeviationCelsius(
        store: HKHealthStore,
        hoursBack: Double = 36
    ) async -> (value: Double, date: Date)? {
        let samples = await quantitySamples(
            store: store,
            type: HKQuantityType(.appleSleepingWristTemperature),
            start: Date().addingTimeInterval(-hoursBack * 3600),
            limit: 1,
            ascending: false
        )
        guard let sample = samples.first else { return nil }
        return (sample.quantity.doubleValue(for: .degreeCelsius()), sample.startDate)
    }
#endif

    /// Wrist temperature, skin or body temperature, resting heart rate, and HRV
    /// already in Health, grouped by Gregorian day.
    ///
    /// The query has no source predicate. A sample counts whether Apple Watch,
    /// a ring, a band, or another app wrote it. Values are not logged.
    public static func recentCyclePhysiology(store: HKHealthStore, days: Int = 45) async -> [CyclePhysiologySample] {
        let start = Calendar.current.date(byAdding: .day, value: -max(1, days), to: Date()) ?? Date()
        async let body = quantitySamples(
            store: store,
            type: HKQuantityType(.bodyTemperature),
            start: start,
            limit: HKObjectQueryNoLimit,
            ascending: true
        )
        async let rhr = quantitySamples(
            store: store,
            type: HKQuantityType(.restingHeartRate),
            start: start,
            limit: HKObjectQueryNoLimit,
            ascending: true
        )
        async let hrv = quantitySamples(
            store: store,
            type: HealthKitHRVQuantity.sdnnType,
            start: start,
            limit: HKObjectQueryNoLimit,
            ascending: true
        )
        #if os(iOS) || os(watchOS)
        async let wrist = quantitySamples(
            store: store,
            type: HKQuantityType(.appleSleepingWristTemperature),
            start: start,
            limit: HKObjectQueryNoLimit,
            ascending: true
        )
        let wristSamples = await wrist
        #else
        let wristSamples: [HKQuantitySample] = []
        #endif
        let bodySamples = await body
        let rhrSamples = await rhr
        let hrvSamples = await hrv

        var readings: [CyclePhysiologyReading] = []
        for sample in wristSamples {
            readings.append(CyclePhysiologyReading(
                sourceName: sample.sourceRevision.source.name,
                date: sample.startDate,
                wristTemperatureDeltaC: sample.quantity.doubleValue(for: .degreeCelsius())
            ))
        }
        for sample in bodySamples {
            readings.append(CyclePhysiologyReading(
                sourceName: sample.sourceRevision.source.name,
                date: sample.startDate,
                bodyTemperatureC: sample.quantity.doubleValue(for: .degreeCelsius())
            ))
        }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        for sample in rhrSamples {
            readings.append(CyclePhysiologyReading(
                sourceName: sample.sourceRevision.source.name,
                date: sample.startDate,
                restingHeartRate: sample.quantity.doubleValue(for: bpm)
            ))
        }
        let milli = HKUnit.secondUnit(with: .milli)
        for sample in hrvSamples {
            readings.append(CyclePhysiologyReading(
                sourceName: sample.sourceRevision.source.name,
                date: sample.startDate,
                hrvMilliseconds: sample.quantity.doubleValue(for: milli)
            ))
        }
        return CycleHealthStream.samples(from: readings)
    }

    // MARK: Internals

    private static func latestHRVQuantity(
        store: HKHealthStore,
        type: HKQuantityType,
        hoursBack: Double
    ) async -> (value: Double, date: Date)? {
        let samples = await quantitySamples(
            store: store,
            type: type,
            start: Date().addingTimeInterval(-hoursBack * 3600),
            limit: 1,
            ascending: false
        )
        guard let sample = samples.first else { return nil }
        return (sample.quantity.doubleValue(for: .secondUnit(with: .milli)), sample.startDate)
    }

    private static func hrvTrendQuantity(
        store: HKHealthStore,
        type: HKQuantityType,
        recentHours: Double
    ) async -> Double? {
        let now = Date()
        let recent = await quantitySamples(
            store: store,
            type: type,
            start: now.addingTimeInterval(-recentHours * 3600),
            limit: HKObjectQueryNoLimit,
            ascending: false
        )
        let prior = await quantitySamples(
            store: store,
            type: type,
            start: now.addingTimeInterval(-recentHours * 2 * 3600),
            end: now.addingTimeInterval(-recentHours * 3600),
            limit: HKObjectQueryNoLimit,
            ascending: false
        )
        guard !recent.isEmpty, !prior.isEmpty else { return nil }
        let unit = HKUnit.secondUnit(with: .milli)
        let recentMean = recent.map { $0.quantity.doubleValue(for: unit) }.mean
        let priorMean = prior.map { $0.quantity.doubleValue(for: unit) }.mean
        return recentMean - priorMean
    }

    private static func hrvBaselineQuantity(
        store: HKHealthStore,
        type: HKQuantityType,
        days: Int
    ) async -> Double? {
        let samples = await quantitySamples(
            store: store,
            type: type,
            start: Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date(),
            limit: HKObjectQueryNoLimit,
            ascending: false
        )
        guard samples.count >= 5 else { return nil }
        let unit = HKUnit.secondUnit(with: .milli)
        return samples.map { $0.quantity.doubleValue(for: unit) }.mean
    }

    private static func timedSamples(
        store: HKHealthStore,
        type: HKQuantityType,
        unit: HKUnit,
        days: Int
    ) async -> [PersonalBaseline.Sample] {
        let samples = await quantitySamples(
            store: store,
            type: type,
            start: Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date(),
            limit: HKObjectQueryNoLimit,
            ascending: true
        )
        return samples.map {
            PersonalBaseline.Sample(date: $0.startDate, value: $0.quantity.doubleValue(for: unit))
        }
    }

    private static func quantitySamples(
        store: HKHealthStore,
        type: HKQuantityType,
        start: Date,
        end: Date = Date(),
        limit: Int,
        ascending: Bool
    ) async -> [HKQuantitySample] {
        // Every quantity read in Forge funnels through here, so one span
        // covers them all in Instruments. Durations only — see ForgePerf.
        await ForgePerf.measure("quantitySamples", category: .healthkit) {
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
            return await withCheckedContinuation { continuation in
                let query = HKSampleQuery(
                    sampleType: type, predicate: predicate, limit: limit,
                    sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: ascending)]
                ) { _, samples, error in
                    if let error {
                        // Kind and HealthKit error code only, never the samples.
                        ReliabilityLog.noteFailure(.healthKit, .quantityQuery, error: error)
                    }
                    continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
                }
                store.execute(query)
            }
        }
    }
}

private extension Array where Element == Double {
    var mean: Double {
        isEmpty ? 0 : reduce(0, +) / Double(count)
    }
}

/// Process-lifetime anchored sleep samples. Do not persist the HKQueryAnchor
/// without the samples — a cold start with a saved anchor would drop history.
private final class SleepHKCache: @unchecked Sendable {
    static let shared = SleepHKCache()
    let lock = NSLock()
    var anchor: HKQueryAnchor?
    var samples: [UUID: SleepStageSegment] = [:]
    var fingerprint: SleepQueryFingerprint?
    var lastNights: [SleepNight] = []
    var lastNight: SleepNight?

    func segments(from start: Date, to end: Date) -> [SleepStageSegment] {
        samples.values
            .filter { $0.end >= start && $0.start <= end }
            .sorted { $0.start < $1.start }
    }
}
#endif
