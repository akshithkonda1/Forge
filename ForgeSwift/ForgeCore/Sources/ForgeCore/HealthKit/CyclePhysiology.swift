import Foundation

/// One local day of signals already stored in Apple Health.
///
/// Forge does not measure these. A watch, a ring, a band, or a thermometer
/// counts when it has already written the sample, whatever the source name is.
/// Wrist temperature is a sleeping-wrist deviation (°C). Body temperature is an
/// absolute °C reading (skin or oral), not the basal-body-temperature log.
/// Resting heart rate is beats per minute. HRV is SDNN milliseconds.
/// Absence of a field means that signal was not present.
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

/// One Health sample before it is grouped by day. `sourceName` is recorded and then ignored.
public struct CyclePhysiologyReading: Equatable, Sendable {
    public var sourceName: String
    public var date: Date
    public var wristTemperatureDeltaC: Double?
    public var bodyTemperatureC: Double?
    public var restingHeartRate: Double?
    public var hrvMilliseconds: Double?

    public init(
        sourceName: String,
        date: Date,
        wristTemperatureDeltaC: Double? = nil,
        bodyTemperatureC: Double? = nil,
        restingHeartRate: Double? = nil,
        hrvMilliseconds: Double? = nil
    ) {
        self.sourceName = sourceName
        self.date = date
        self.wristTemperatureDeltaC = wristTemperatureDeltaC
        self.bodyTemperatureC = bodyTemperatureC
        self.restingHeartRate = restingHeartRate
        self.hrvMilliseconds = hrvMilliseconds
    }
}

/// The cycle physiology stream. Every source Health returns is kept.
public enum CycleHealthStream {
    public static func samples(from readings: [CyclePhysiologyReading]) -> [CyclePhysiologySample] {
        var byDay: [String: CyclePhysiologySample] = [:]
        for reading in readings.sorted(by: { $0.date < $1.date }) {
            let key = CycleDayStamp.key(for: reading.date)
            var row = byDay[key] ?? CyclePhysiologySample(dayKey: key)
            if let value = reading.wristTemperatureDeltaC { row.wristTemperatureDeltaC = value }
            if let value = reading.bodyTemperatureC { row.bodyTemperatureC = value }
            if let value = reading.restingHeartRate { row.restingHeartRate = value }
            if let value = reading.hrvMilliseconds { row.hrvMilliseconds = value }
            byDay[key] = row
        }
        return byDay.values.filter(\.hasAnySignal).sorted { $0.dayKey < $1.dayKey }
    }
}
