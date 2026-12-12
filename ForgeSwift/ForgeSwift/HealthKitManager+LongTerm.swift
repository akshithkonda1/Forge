import Foundation
import HealthKit

/// Six-month reads for Lifetime's long-term habits. Plain dates and numbers
/// out, so the view model and `LongTermHabits` never touch HealthKit types.
/// Each is one query; none of them writes to the shared 16-day sleep cache.
extension HealthKitManager {

    /// Hours asleep per night, keyed by wake day, over `days` days.
    func fetchLongTermNightlySleep(days: Int) async -> [Date: Double] {
        let calendar = Calendar.current
        let end = Date()
        guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: end)) else { return [:] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKCategoryType(.sleepAnalysis),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKCategorySample]) ?? [])
            }
            healthStore.execute(query)
        }
        let slices = samples.compactMap { sample -> LongTermHabits.SleepSlice? in
            guard asleep.contains(sample.value) else { return nil }
            return LongTermHabits.SleepSlice(
                end: sample.endDate,
                seconds: sample.endDate.timeIntervalSince(sample.startDate),
                source: sample.sourceRevision.source.bundleIdentifier
            )
        }
        return LongTermHabits.nightlyHours(from: slices, calendar: calendar)
    }

    /// Start dates of every workout over `days` days.
    func fetchLongTermWorkoutDays(days: Int) async -> [Date] {
        await fetchWorkoutsForHistory(days: days).map(\.startDate)
    }

    /// Grams of protein logged per day over `days` days. Days with nothing
    /// logged are absent rather than zero.
    func fetchLongTermDailyProtein(days: Int) async -> [Date: Double] {
        let calendar = Calendar.current
        let end = Date()
        guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: end)) else { return [:] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: HKQuantityType(.dietaryProtein),
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: start,
                intervalComponents: DateComponents(day: 1)
            )
            query.initialResultsHandler = { _, collection, _ in
                var byDay: [Date: Double] = [:]
                collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    if let grams = statistics.sumQuantity()?.doubleValue(for: .gram()), grams > 0 {
                        byDay[calendar.startOfDay(for: statistics.startDate)] = grams
                    }
                }
                continuation.resume(returning: byDay)
            }
            healthStore.execute(query)
        }
    }
}
