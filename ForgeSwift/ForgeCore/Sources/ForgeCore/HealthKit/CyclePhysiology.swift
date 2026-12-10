import Foundation

/// One local day of signals HealthKit already exposes.
///
/// Wrist temperature is Apple's sleeping-wrist deviation (°C), already a delta.
/// Body temperature is an absolute °C reading (skin or oral thermometer), not a
/// basal-body-temperature log. Resting heart rate is beats per minute. HRV is
/// SDNN milliseconds. Absence of a field means that signal was not present.
public struct CyclePhysiologySample: Equatable, Sendable {
    public var dayKey: String
    public var wristTemperatureDeltaC: Double?
    public var bodyTemperatureC: Double?
    public var restingHeartRate: Double?
    public var hrvMilliseconds: Double?

    public init(
        dayKey: String,
        wristTemperatureDeltaC: Double? = nil,
        bodyTemperatureC: Double? = nil,
        restingHeartRate: Double? = nil,
        hrvMilliseconds: Double? = nil
    ) {
        self.dayKey = dayKey
        self.wristTemperatureDeltaC = wristTemperatureDeltaC
        self.bodyTemperatureC = bodyTemperatureC
        self.restingHeartRate = restingHeartRate
        self.hrvMilliseconds = hrvMilliseconds
    }

    public var hasAnySignal: Bool {
        wristTemperatureDeltaC != nil || bodyTemperatureC != nil || restingHeartRate != nil || hrvMilliseconds != nil
    }
}
