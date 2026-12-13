import Foundation

/// Training weights in the user's units. Storage stays whole pounds (plans,
/// history, PRs and the adaptive engine all speak pounds); this converts only
/// for display, VoiceOver and the stepper, so a metric user sees and steps kg.
///
/// Metric shows the nearest 0.5 kg. One pound is 0.45 kg, so rounding a stored
/// pound value back to the nearest 0.5 kg always lands on the half-kilo the
/// user stepped to: the number never drifts between taps.
enum TrainingWeight {
    static let kgPerLb = 0.45359237

    /// Stepper increment: 5 lb, or 2.5 kg.
    static let imperialStep = 5
    static let metricStepKg = 2.5

    static func unit(_ system: MeasurementSystem) -> String {
        system == .metric ? "kg" : "lb"
    }

    static func spokenUnit(_ system: MeasurementSystem) -> String {
        system == .metric ? "kilograms" : "pounds"
    }

    /// Kilograms to the nearest 0.5.
    static func kilograms(fromPounds lb: Int) -> Double {
        (Double(lb) * kgPerLb * 2).rounded() / 2
    }

    static func pounds(fromKilograms kg: Double) -> Int {
        Int((kg / kgPerLb).rounded())
    }

    /// The number alone: "135", or "61.5" / "60".
    static func value(_ lb: Int, _ system: MeasurementSystem) -> String {
        guard system == .metric else { return "\(lb)" }
        return trimmed(kilograms(fromPounds: lb))
    }

    /// Number and unit: "135 lb", "61.5 kg".
    static func label(_ lb: Int, _ system: MeasurementSystem) -> String {
        "\(value(lb, system)) \(unit(system))"
    }

    /// For VoiceOver: "135 pounds", "61.5 kilograms".
    static func spoken(_ lb: Int, _ system: MeasurementSystem) -> String {
        "\(value(lb, system)) \(spokenUnit(system))"
    }

    /// One stepper tap up (`up == true`) or down, never below zero, in pounds.
    static func stepped(_ lb: Int, up: Bool, _ system: MeasurementSystem) -> Int {
        let step = system == .metric ? metricStepKg : Double(imperialStep)
        return adjusted(lb, by: up ? step : -step, system)
    }

    /// Change by `amount` in the user's units (pounds or kilograms), never below zero.
    static func adjusted(_ lb: Int, by amount: Double, _ system: MeasurementSystem) -> Int {
        switch system {
        case .imperial:
            return max(0, lb + Int(amount.rounded()))
        case .metric:
            return pounds(fromKilograms: max(0, kilograms(fromPounds: lb) + amount))
        }
    }

    /// Fine step and quick-jump chips for the set logger, in the user's units.
    static func fineStep(_ system: MeasurementSystem) -> Double { system == .metric ? 0.5 : 1 }
    static func jumps(_ system: MeasurementSystem) -> [Double] {
        system == .metric ? [-5, -2.5, 2.5, 5] : [-10, -5, 5, 10]
    }

    /// A load change: "+5 lb", "-2.5 kg".
    static func delta(_ lb: Int, _ system: MeasurementSystem) -> String {
        let sign = lb > 0 ? "+" : (lb < 0 ? "-" : "")
        return "\(sign)\(value(abs(lb), system)) \(unit(system))"
    }

    /// Session volume (load × reps): "12.3k lb", "5.6k kg".
    static func volume(_ lbVolume: Int, _ system: MeasurementSystem) -> String {
        let amount = system == .metric ? Double(lbVolume) * kgPerLb : Double(lbVolume)
        return amount >= 1000 ? String(format: "%.1fk", amount / 1000) : "\(Int(amount.rounded()))"
    }

    private static func trimmed(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value)
    }
}
