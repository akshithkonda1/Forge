import Foundation

public extension Calendar {
    /// Gregorian, in this calendar's time zone. Build every stored or shared
    /// `yyyy-MM-dd` / `yyyy-MM` key with it. On a phone set to the Buddhist or
    /// Japanese calendar, `Calendar.current` reads today's year as 2569 or 8,
    /// so a key built from it no longer matches the Gregorian keys written
    /// elsewhere (HealthKit dates, CloudKit digests, `DateFormatter.cachedYMD`).
    /// Day arithmetic (`startOfDay`, adding days) is the same in any calendar
    /// and can stay on the caller's calendar.
    var dayKeyCalendar: Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        return gregorian
    }
}
