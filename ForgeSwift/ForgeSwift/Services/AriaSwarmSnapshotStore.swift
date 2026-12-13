import Foundation
import ForgeCore

// Local testing and the Dummy both build their Swarm snapshot here. It lived
// in AriaDummyTurn.swift, so compiling the Dummy out would have taken
// LocalTestingOrchestrator's snapshot with it.
extension AriaSwarmSnapshot {
    /// Local testing / Dummy snapshot from the on-device ledger.
    @MainActor
    static func from(store: AppStore) -> AriaSwarmSnapshot {
        let night = SleepData.lastNight(in: store.health.sleepData)
        let sleepHours = night?.totalHours ?? (
            store.health.dailyMetrics.totalSleep > 0 ? Double(store.health.dailyMetrics.totalSleep) / 60.0 : nil
        )
        let hrv = store.health.dailyMetrics.hrv > 0 ? Double(store.health.dailyMetrics.hrv) : nil
        var samples: [AriaSwarmSample] = []
        if sleepHours != nil {
            samples.append(AriaSwarmSample(type: "sleep", source: "oura"))
        }
        if hrv != nil {
            samples.append(AriaSwarmSample(type: "hrv", source: "whoop"))
        }
        if store.health.dailyMetrics.steps > 0 {
            samples.append(AriaSwarmSample(type: "steps", source: "apple-watch"))
        }
        return AriaSwarmSnapshot(
            sleepHours: sleepHours,
            hrvMs: hrv,
            readiness: store.health.readiness.overall > 0 ? store.health.readiness.overall : nil,
            workoutLogged: store.workout.todayWorkout != nil,
            daysSinceWorkout: store.workout.todayWorkout != nil ? 0 : nil,
            trainingStreak: store.health.currentStreak,
            samples: samples,
            connected: store.health.metricSources
        )
    }
}
