import Foundation

public extension Double {
    /// Rounds to the nearest whole number without ever trapping.
    ///
    /// `Int(someDouble)` crashes the app on NaN, infinity, or a value past Int's
    /// range. Health readings, averages and ratios can all reach those, for
    /// example a 0/0 average on a day with no data, so anything shown to the
    /// person goes through here instead. A non-finite value reads as 0.
    var forgeRoundedInt: Int {
        guard isFinite else { return 0 }
        let rounded = self.rounded()
        // Int.max is not exactly representable as a Double, so stay inside it.
        if rounded >= 9.0e18 { return Int.max }
        if rounded <= -9.0e18 { return Int.min }
        return Int(rounded)
    }

    /// Rounds a 0...1 fraction to a whole percent, kept within 0...100.
    var forgePercent: Int {
        guard isFinite else { return 0 }
        return min(100, max(0, (self * 100).forgeRoundedInt))
    }

    /// Truncates toward zero without ever trapping.
    ///
    /// `Int(someDouble)` crashes on NaN, infinity, or a value past Int's
    /// range. HealthKit quantities and sleep-hour products use this when the
    /// old code truncated rather than rounded.
    var forgeTruncatedInt: Int {
        guard isFinite else { return 0 }
        if self >= 9.0e18 { return Int.max }
        if self <= -9.0e18 { return Int.min }
        return Int(self)
    }
}

public extension Float {
    /// Same as `Double.forgeRoundedInt`, for values that arrive as Float.
    var forgeRoundedInt: Int { Double(self).forgeRoundedInt }

    /// Same as `Double.forgeTruncatedInt`, for values that arrive as Float.
    var forgeTruncatedInt: Int { Double(self).forgeTruncatedInt }
}

#if canImport(CoreGraphics)
import CoreGraphics

public extension CGFloat {
    /// Same as `Double.forgeRoundedInt`, for layout and geometry values.
    var forgeRoundedInt: Int { Double(self).forgeRoundedInt }
}
#endif
