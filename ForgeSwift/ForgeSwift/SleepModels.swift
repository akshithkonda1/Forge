import SwiftUI
import ForgeCore

enum Weekday: Int, CaseIterable, Codable, Identifiable {
    case sun = 1, mon, tue, wed, thu, fri, sat
    var id: Int { rawValue }
    var short: String { ["S","M","T","W","T","F","S"][rawValue - 1] }
    var full: String  { ["Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"][rawValue - 1] }
}

enum AlarmSoundOption: String, CaseIterable, Codable {
    case gentleRise  = "Gentle Rise"
    case forestBirds = "Forest Birds"
    case oceanWaves  = "Ocean Waves"
    case windChimes  = "Wind Chimes"
    case tibetanBell = "Tibetan Bell"
    case sunriseGlow = "Sunrise Glow"
    case rainDrop    = "Rain Drop"
    case softPiano   = "Soft Piano"
    case radarSweep  = "Radar Sweep"
    case crystalRise = "Crystal Rise"
    case analogPulse = "Analog Pulse"
    case morningBells = "Morning Bells"
    case marimba     = "Marimba"
    case harpRise    = "Harp Rise"
    case songbird    = "Songbird"
    case creekside   = "Creekside"
    case classicBuzz = "Classic Buzz"
    case dawnHaze     = "Dawn Haze"
    case morningMist  = "Morning Mist"
    case softGlow     = "Soft Glow"
    case auroraDrift  = "Aurora Drift"
    case warmHorizon  = "Warm Horizon"
    case cloudFloat   = "Cloud Float"
    case meadowLark   = "Meadow Lark"
    case gentleBreeze = "Gentle Breeze"
    case cricketDawn  = "Cricket Dawn"
    case tidePool     = "Tide Pool"
    case singingBowl  = "Singing Bowl"
    case musicBox     = "Music Box"
    case glassBell    = "Glass Bell"
    case beaconPing   = "Beacon Ping"
    case digitalChirp = "Digital Chirp"
    case klaxonLite   = "Klaxon Lite"
    case risingSiren  = "Rising Siren"
    case morseBeep    = "Morse Beep"
    case doubleBeep   = "Double Beep"

    var icon: String {
        switch self {
        case .gentleRise:  return "sunrise.fill"
        case .forestBirds: return "bird.fill"
        case .oceanWaves:  return "water.waves"
        case .windChimes:  return "wind"
        case .tibetanBell: return "bell.fill"
        case .sunriseGlow: return "sun.max.fill"
        case .rainDrop:    return "cloud.drizzle.fill"
        case .softPiano:   return "music.note"
        case .radarSweep:  return "dot.radiowaves.left.and.right"
        case .crystalRise: return "waveform"
        case .analogPulse: return "waveform.path.ecg"
        case .morningBells: return "bell.and.waves.left.and.right.fill"
        case .marimba:     return "music.quarternote.3"
        case .harpRise:    return "music.note.list"
        case .songbird:    return "bird"
        case .creekside:   return "drop.fill"
        case .classicBuzz: return "alarm.fill"
        case .dawnHaze:     return "sun.haze.fill"
        case .morningMist:  return "cloud.fog.fill"
        case .softGlow:     return "lightbulb.fill"
        case .auroraDrift:  return "sparkles"
        case .warmHorizon:  return "sun.horizon.fill"
        case .cloudFloat:   return "cloud.fill"
        case .meadowLark:   return "leaf.fill"
        case .gentleBreeze: return "wind.snow"
        case .cricketDawn:  return "ant.fill"
        case .tidePool:     return "fish.fill"
        case .singingBowl:  return "circle.circle"
        case .musicBox:     return "gift.fill"
        case .glassBell:    return "wineglass.fill"
        case .beaconPing:   return "antenna.radiowaves.left.and.right"
        case .digitalChirp: return "bolt.horizontal.fill"
        case .klaxonLite:   return "megaphone.fill"
        case .risingSiren:  return "light.beacon.max.fill"
        case .morseBeep:    return "ellipsis"
        case .doubleBeep:   return "2.circle.fill"
        }
    }

    var category: String {
        switch self {
        case .gentleRise, .sunriseGlow, .crystalRise,
             .dawnHaze, .morningMist, .softGlow,
             .auroraDrift, .warmHorizon, .cloudFloat:           return "Ambient"
        case .forestBirds, .oceanWaves, .rainDrop,
             .songbird, .creekside, .meadowLark,
             .gentleBreeze, .cricketDawn, .tidePool:            return "Nature"
        case .windChimes, .tibetanBell, .softPiano,
             .morningBells, .marimba, .harpRise,
             .singingBowl, .musicBox, .glassBell:               return "Tones"
        case .radarSweep, .analogPulse, .classicBuzz,
             .beaconPing, .digitalChirp, .klaxonLite,
             .risingSiren, .morseBeep, .doubleBeep:             return "Wake"
        }
    }

    /// Frequencies the wake DSP uses so each picker option sounds different.
    var wakeFrequencies: (Double, Double) {
        switch self {
        case .gentleRise:  return (392, 523.25)
        case .sunriseGlow: return (349.23, 440)
        case .forestBirds: return (1800, 2400)
        case .oceanWaves:  return (110, 165)
        case .windChimes:  return (523.25, 783.99)
        case .tibetanBell: return (220, 330)
        case .rainDrop:    return (280, 640)
        case .softPiano:   return (261.63, 329.63)
        case .radarSweep:  return (740, 980)
        case .crystalRise: return (659.25, 987.77)
        case .analogPulse: return (180, 360)
        case .morningBells: return (659.25, 880)
        case .marimba:     return (523.25, 659.25)
        case .harpRise:    return (293.66, 440)
        case .songbird:    return (2_600, 3_300)
        case .creekside:   return (196, 293.66)
        case .classicBuzz: return (880, 1_174.66)
        case .dawnHaze:     return (311.13, 466.16)
        case .morningMist:  return (246.94, 369.99)
        case .softGlow:     return (329.63, 493.88)
        case .auroraDrift:  return (415.3, 622.25)
        case .warmHorizon:  return (277.18, 415.3)
        case .cloudFloat:   return (233.08, 349.23)
        case .meadowLark:   return (2200, 2950)
        case .gentleBreeze: return (146.83, 220)
        case .cricketDawn:  return (3100, 3400)
        case .tidePool:     return (130.81, 196)
        case .singingBowl:  return (174.61, 261.63)
        case .musicBox:     return (1046.5, 1318.51)
        case .glassBell:    return (1396.91, 2093)
        case .beaconPing:   return (1174.66, 1567.98)
        case .digitalChirp: return (2000, 2500)
        case .klaxonLite:   return (466.16, 698.46)
        case .risingSiren:  return (622.25, 830.61)
        case .morseBeep:    return (1000, 1500)
        case .doubleBeep:   return (1661.22, 1975.53)
        }
    }

    /// Envelope for the tones added after the first 17, which share one
    /// parameterised renderer in `WakeToneDSP`. nil for the hand-written 17.
    var wakeStyle: WakeToneStyle? {
        switch self {
        case .dawnHaze:     return .shimmer(rate: 0.2)
        case .morningMist:  return .swell(rate: 0.15)
        case .softGlow:     return .chord
        case .auroraDrift:  return .shimmer(rate: 0.5)
        case .warmHorizon:  return .tremolo(rate: 0.3)
        case .cloudFloat:   return .swell(rate: 0.3)
        case .meadowLark:   return .chirp
        case .gentleBreeze: return .swell(rate: 0.4)
        case .cricketDawn:  return .pulse(period: 4_410, on: 1_100)
        case .tidePool:     return .swell(rate: 0.6)
        case .singingBowl:  return .strike(every: 30_000)
        case .musicBox:     return .strike(every: 5_500)
        case .glassBell:    return .strike(every: 18_000)
        case .beaconPing:   return .pulse(period: 11_025, on: 1_800)
        case .digitalChirp: return .pulse(period: 5_512, on: 1_400)
        case .klaxonLite:   return .pulse(period: 8_820, on: 5_000)
        case .risingSiren:  return .sweep(rate: 1.1)
        case .morseBeep:    return .pulse(period: 3_300, on: 900)
        case .doubleBeep:   return .pulse(period: 7_350, on: 2_600)
        default: return nil
        }
    }

    /// Picker groups, in order. "Yours" holds songs and files people add.
    static let categories = ["Ambient", "Nature", "Tones", "Wake"]

    /// Stable file name for the rendered system-alarm copy of this tone.
    /// Bump `SleepWakeToneLibrary.renderVersion` when the DSP changes.
    var fileSlug: String {
        rawValue.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: "-")
    }
}

/// Envelope shapes for `WakeToneDSP`. Frame counts are at 22.05 kHz.
enum WakeToneStyle: Equatable, Sendable {
    /// Steady two-note chord.
    case chord
    /// Random short bird-like calls.
    case chirp
    /// Slow amplitude swell, `rate` in radians per second.
    case swell(rate: Double)
    /// A struck note every `every` frames that decays.
    case strike(every: Int)
    /// Gentle tremolo.
    case tremolo(rate: Double)
    /// Rise-and-fall sweep.
    case sweep(rate: Double)
    /// Upper note brighter than the lower, slow shimmer.
    case shimmer(rate: Double)
    /// On for `on` frames out of every `period`.
    case pulse(period: Int, on: Int)
}

/// A wake sound someone chose from their own music or files.
///
/// `file` tones are converted into `Library/Sounds`, so the system alarm can
/// ring them with Forge closed. `appleMusic` songs are copy-protected and iOS
/// will not hand them to an alarm, so they play in-app at wake when Forge is
/// running, and the built-in `ForgeAlarm.sound` rings everywhere else.
struct AlarmCustomTone: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case file
        case appleMusic
    }

    var source: Source
    var title: String
    var artist: String?
    /// File name inside `Library/Sounds` for `.file`.
    var fileName: String?
    /// Apple Music catalog id for `.appleMusic`.
    var storeID: String?
    /// A whole playlist or album for `.appleMusic`. Wins over `storeID`.
    var music: MusicPick? = nil

    var subtitle: String {
        switch source {
        case .file:
            return "Rings even when Forge is closed"
        case .appleMusic:
            return "Plays when Forge is open overnight. Otherwise your backup tone rings."
        }
    }

    var icon: String {
        if let music { return music.icon }
        return source == .appleMusic ? "music.note" : "waveform.badge.plus"
    }
}

struct ForgeAlarm: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var label: String = "Wake Up"
    var time: Date = Calendar.current.date(from: DateComponents(hour: 7, minute: 0)) ?? Date()
    var days: [Int] = [2, 3, 4, 5, 6]          // Mon–Fri
    var sound: AlarmSoundOption = .gentleRise
    /// Optional song or file. `sound` stays the backup tone. Optional, so
    /// alarms saved before this field decode unchanged.
    var customTone: AlarmCustomTone?
    var snoozeMinutes: Int = 9
    var isSmartWake: Bool = true
    var smartWakeWindow: Int = 30               // minutes before alarm
    var isEnabled: Bool = true
    var gradualVolume: Bool = true
    // Optional so alarms saved before these fields decode unchanged.
    /// Peak volume of the in-app wake, 0.3...1. nil means 1.
    var maxVolume: Double?
    /// Per-alarm ramp. nil means the Wake tab's shared volume ramp.
    var rampCurve: VolumeRampCurve?

    static let minVolume = 0.3

    /// Never below `minVolume`, so an alarm can't be set silent.
    var effectiveMaxVolume: Double {
        min(1, max(ForgeAlarm.minVolume, maxVolume ?? 1))
    }
}

/// Next fire, smart-wake lead, and notification ids — pure so tests can pin the clock.
enum SleepWakeEngine {
    static let idPrefix = "forge.wake."
    static let category = "forge.wake"
    static let actionSnooze = "forge.wake.snooze"
    static let actionUp = "forge.wake.up"
    static let maxSnoozes = 2

    static func hourMinute(of time: Date, calendar: Calendar = .current) -> (Int, Int) {
        let c = calendar.dateComponents([.hour, .minute], from: time)
        return (c.hour ?? 7, c.minute ?? 0)
    }

    /// Empty `days` means every day. Disabled alarms never fire.
    static func nextHardFire(
        alarm: ForgeAlarm,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        guard alarm.isEnabled else { return nil }
        let (hour, minute) = hourMinute(of: alarm.time, calendar: calendar)
        let days = alarm.days.isEmpty ? Array(1...7) : Array(Set(alarm.days))
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            guard days.contains(weekday) else { continue }
            var comps = calendar.dateComponents([.year, .month, .day], from: day)
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            guard let fire = calendar.date(from: comps) else { continue }
            if fire > now { return fire }
            // Keep this morning's alarm current for two minutes so the Wake tab can say "get up".
            if offset == 0, now.timeIntervalSince(fire) >= 0, now.timeIntervalSince(fire) < 120 {
                return fire
            }
        }
        return nil
    }

    static func smartWakeFire(hard: Date, windowMinutes: Int) -> Date {
        hard.addingTimeInterval(-TimeInterval(max(1, windowMinutes)) * 60)
    }

    static func nextAlarm(in alarms: [ForgeAlarm], now: Date = Date(), calendar: Calendar = .current) -> ForgeAlarm? {
        alarms
            .compactMap { alarm -> (ForgeAlarm, Date)? in
                guard let fire = nextHardFire(alarm: alarm, now: now, calendar: calendar) else { return nil }
                return (alarm, fire)
            }
            .min(by: { $0.1 < $1.1 })?
            .0
    }

    static func liveNotificationId(for alarmID: UUID, dayKey: String) -> String {
        idPrefix + "live." + alarmID.uuidString + "." + dayKey
    }

    static func hardNotificationId(for alarmID: UUID) -> String { idPrefix + "hard." + alarmID.uuidString }
    static func smartNotificationId(for alarmID: UUID) -> String { idPrefix + "smart." + alarmID.uuidString }
    static func snoozeNotificationId(for alarmID: UUID) -> String { idPrefix + "snooze." + alarmID.uuidString }
    static func failsafeNotificationId(for alarmID: UUID) -> String { idPrefix + "failsafe." + alarmID.uuidString }

    static func isWakeNotification(_ identifier: String) -> Bool {
        identifier.hasPrefix(idPrefix)
    }

    static func canSnooze(count: Int) -> Bool {
        count < maxSnoozes
    }

    /// First upcoming `weekday` at `hour`:`minute` on or after `now`'s calendar day.
    static func dateOnWeekday(
        _ weekday: Int,
        hour: Int,
        minute: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            guard calendar.component(.weekday, from: day) == weekday else { continue }
            var comps = calendar.dateComponents([.year, .month, .day], from: day)
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            return calendar.date(from: comps)
        }
        return nil
    }

    /// Smart-wake clock, including a previous-day wrap (00:15 − 30 min → 23:45 Sunday).
    static func repeatingSmartClock(
        weekday: Int,
        hour: Int,
        minute: Int,
        windowMinutes: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (weekday: Int, hour: Int, minute: Int) {
        guard let hard = dateOnWeekday(weekday, hour: hour, minute: minute, now: now, calendar: calendar) else {
            return (weekday, hour, minute)
        }
        let smart = smartWakeFire(hard: hard, windowMinutes: windowMinutes)
        return (
            calendar.component(.weekday, from: smart),
            calendar.component(.hour, from: smart),
            calendar.component(.minute, from: smart)
        )
    }

    static func minutesUntil(_ date: Date, now: Date = Date()) -> Int {
        (date.timeIntervalSince(now) / 60).forgeRoundedInt
    }

    static func countdownLabel(until date: Date, now: Date = Date()) -> String {
        let minutes = max(0, minutesUntil(date, now: now))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60
        let rem = minutes % 60
        return rem == 0 ? "in \(hours)h" : "in \(hours)h \(rem)m"
    }
}

enum SleepWakePhase: String, Equatable {
    case waiting, approaching, windowOpen, due, morning
}

/// Next alarm + copy for the Wake tab and the ringing screen.
struct SleepWakeCoach: Equatable {
    var phase: SleepWakePhase
    var alarm: ForgeAlarm?
    var hardFire: Date?
    var smartFire: Date?
    var minutesUntilHard: Int
    var headline: String
    var cue: String
    var ariaPrompt: String

    var countdownLabel: String {
        guard let hardFire else { return "no wake set" }
        if phase == .due { return "now" }
        return SleepWakeEngine.countdownLabel(until: hardFire)
    }

    static func make(
        alarms: [ForgeAlarm],
        now: Date = Date(),
        calendar: Calendar = .current,
        sleepScore: Int? = nil,
        lastNightHours: Double? = nil,
        smartWindowMinutes: Int? = nil
    ) -> SleepWakeCoach {
        let alarm = SleepWakeEngine.nextAlarm(in: alarms, now: now, calendar: calendar)
        let hard = alarm.flatMap { SleepWakeEngine.nextHardFire(alarm: $0, now: now, calendar: calendar) }
        let smart: Date? = {
            guard let alarm, let hard, alarm.isSmartWake else { return nil }
            let window = smartWindowMinutes ?? alarm.smartWakeWindow
            return SleepWakeEngine.smartWakeFire(hard: hard, windowMinutes: window)
        }()
        let until = hard.map { SleepWakeEngine.minutesUntil($0, now: now) } ?? 0
        let hour = calendar.component(.hour, from: now)

        let phase: SleepWakePhase
        if let hard, now >= hard {
            phase = .due
        } else if let smart, now >= smart {
            phase = .windowOpen
        } else if hard != nil, until <= 90 {
            phase = .approaching
        } else if hour >= 5, hour < 10, hard == nil || until > 12 * 60 {
            phase = .morning
        } else {
            phase = .waiting
        }

        let timeLabel = hard?.formatted(date: .omitted, time: .shortened) ?? "no time"
        let (headline, cue, prompt) = copy(
            phase: phase,
            timeLabel: timeLabel,
            until: max(0, until),
            sleepScore: sleepScore,
            lastNightHours: lastNightHours
        )
        return SleepWakeCoach(
            phase: phase,
            alarm: alarm,
            hardFire: hard,
            smartFire: smart,
            minutesUntilHard: until,
            headline: headline,
            cue: cue,
            ariaPrompt: prompt
        )
    }

    static func morningPrompt(sleepScore: Int?, lastNightHours: Double?) -> String {
        let night: String
        if let sleepScore {
            night = "Last night scored \(sleepScore)."
        } else if let lastNightHours {
            night = "Last night was \(String(format: "%.1f", lastNightHours)) hours."
        } else {
            night = "Last night's sleep is unavailable."
        }
        return "I just woke up. \(night) First ten minutes: light, water, no scroll. Get me moving."
    }

    private static func copy(
        phase: SleepWakePhase,
        timeLabel: String,
        until: Int,
        sleepScore: Int?,
        lastNightHours: Double?
    ) -> (String, String, String) {
        let nightBit: String
        if let sleepScore {
            nightBit = "Last night scored \(sleepScore)."
        } else if let lastNightHours {
            nightBit = "Last night was \(String(format: "%.1f", lastNightHours)) hours."
        } else {
            nightBit = "Last night's sleep is unavailable."
        }

        switch phase {
        case .waiting:
            return (
                "Next wake \(timeLabel)",
                "Hard alarm stands. Smart wake only fires earlier if you left it on.",
                "My next alarm is \(timeLabel). Help me actually get up when it rings — no snooze spiral."
            )
        case .approaching:
            return (
                "Wake in \(until) min",
                "Don't bargain with the first alarm. Water, light, stand up.",
                "Alarm is \(timeLabel). \(nightBit) Get me up on the first ring."
            )
        case .windowOpen:
            return (
                "Smart window is open",
                "If you're already light, get up now. The hard alarm still fires at \(timeLabel). Forge only knows that if Apple has delivered a sample in this window.",
                "I'm in the smart-wake window before \(timeLabel). If I'm light, get me up now."
            )
        case .due:
            return (
                "Get up",
                "The day already started. Hold I'm up — snooze is rationed.",
                morningPrompt(sleepScore: sleepScore, lastNightHours: lastNightHours)
            )
        case .morning:
            return (
                "You're up",
                "Don't sit back down. Light, water, then the first real task.",
                morningPrompt(sleepScore: sleepScore, lastNightHours: lastNightHours)
            )
        }
    }
}

enum SleepSoundKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case cafe, brown, white, pink, lofi
    case rain, ocean, forest, thunder, fan
    case fireplace, tibetan, chimes
    case binaural, hz432, deepFocus
    case creek, crickets, wind, heartbeat, cabin

    var id: String { rawValue }
    static let storageKey = "forge.sleep.sound.kind.v1"

    var displayName: String {
        switch self {
        case .cafe: return "Café"
        case .brown: return "Brown Noise"
        case .white: return "White Noise"
        case .pink: return "Pink Noise"
        case .lofi: return "Lo-Fi Beats"
        case .rain: return "Rain"
        case .ocean: return "Ocean"
        case .forest: return "Forest"
        case .thunder: return "Thunder"
        case .fan: return "Fan"
        case .fireplace: return "Fireplace"
        case .tibetan: return "Tibetan Bowl"
        case .chimes: return "Wind Chimes"
        case .binaural: return "Binaural"
        case .hz432: return "432 Hz"
        case .deepFocus: return "Deep Focus"
        case .creek: return "Creek"
        case .crickets: return "Night Crickets"
        case .wind: return "Soft Wind"
        case .heartbeat: return "Heartbeat"
        case .cabin: return "Cabin Hum"
        }
    }

    var icon: String {
        switch self {
        case .cafe: return "cup.and.saucer.fill"
        case .brown: return "waveform.path"
        case .white: return "waveform"
        case .pink: return "waveform.path.ecg"
        case .lofi: return "music.note.list"
        case .rain: return "cloud.rain.fill"
        case .ocean: return "water.waves"
        case .forest: return "tree.fill"
        case .thunder: return "cloud.bolt.rain.fill"
        case .fan: return "fan.fill"
        case .fireplace: return "flame.fill"
        case .tibetan: return "bell.fill"
        case .chimes: return "wind"
        case .binaural: return "headphones"
        case .hz432: return "tuningfork"
        case .deepFocus: return "brain.fill"
        case .creek: return "drop.fill"
        case .crickets: return "moon.stars.fill"
        case .wind: return "leaf.fill"
        case .heartbeat: return "heart.fill"
        case .cabin: return "airplane"
        }
    }

    var color: Color {
        switch self {
        case .cafe: return SleepPalette.cafe
        case .brown: return SleepPalette.cafe
        case .white: return .textTertiary
        case .pink: return SleepPalette.pink
        case .lofi: return SleepPalette.lofi
        case .rain: return .steel
        case .ocean: return SleepPalette.ocean
        case .forest: return .success
        case .thunder: return Color.indigo
        case .fan: return .textSecondary
        case .fireplace: return .ember
        case .tibetan: return Color.aurora
        case .chimes: return SleepPalette.chimes
        case .binaural: return SleepPalette.binaural
        case .hz432: return .success
        case .deepFocus: return SleepPalette.deepFocus
        case .creek: return SleepPalette.ocean
        case .crickets: return .success
        case .wind: return SleepPalette.chimes
        case .heartbeat: return SleepPalette.pink
        case .cabin: return .textSecondary
        }
    }

    var category: SleepSoundCategory {
        switch self {
        case .rain, .ocean, .forest, .thunder,
             .creek, .crickets, .wind: return .nature
        case .white, .brown, .pink, .fan, .cabin: return .noise
        case .fireplace, .cafe, .tibetan, .chimes, .heartbeat: return .ambient
        case .lofi, .binaural, .hz432, .deepFocus: return .focus
        }
    }

    var blurb: String {
        switch self {
        case .cafe: return "Muffled chatter, cups, and a warm room tone — like a quiet corner table."
        case .brown: return "Deep rumble. Masks traffic and thoughts without sounding hissy."
        case .white: return "Full-spectrum hiss. Good for blocking sharp sounds."
        case .pink: return "Softer than white, brighter than brown. Balanced mask."
        case .lofi: return "Slow kick, snare, and a dusty pad. Focus, not a playlist."
        case .rain: return "Steady rainfall on a roof. Soft drops, no storm drama."
        case .ocean: return "Slow swell and recede. Longer waves than rain."
        case .forest: return "Leaves, distant birds, and a low breeze."
        case .thunder: return "Far-off rumbles over rain. Occasional, not constant."
        case .fan: return "Oscillating air. Mechanical, even, easy to ignore."
        case .fireplace: return "Low crackle and ember hiss."
        case .tibetan: return "A long singing-bowl tone that rings out and returns."
        case .chimes: return "Sparse pentatonic notes in the wind."
        case .binaural: return "Two close tones beating slowly. Headphones help."
        case .hz432: return "A single 432 Hz tone, very quiet under a soft bed."
        case .deepFocus: return "Low pad with a slow pulse. Work, not sleep-first."
        case .creek: return "Shallow water over stones. Brighter than ocean, steadier than rain."
        case .crickets: return "A warm summer night: soft chirps over a low breeze."
        case .wind: return "Slow gusts that rise and settle. No rain, no storm."
        case .heartbeat: return "A slow, resting heartbeat. Steady and close."
        case .cabin: return "Even engine hum, like a night flight. Blocks talk and traffic."
        }
    }

    static let tonightPicks: [SleepSoundKind] = [.cafe, .brown, .white, .lofi]
}

struct SleepSoundItem: Identifiable, Hashable {
    var id: SleepSoundKind { kind }
    let kind: SleepSoundKind
    var name: String { kind.displayName }
    var icon: String { kind.icon }
    var color: Color { kind.color }
    var category: SleepSoundCategory { kind.category }
    var blurb: String { kind.blurb }
}

enum SleepSoundCategory: String, CaseIterable, Equatable, Sendable {
    case nature  = "Nature"
    case noise   = "Noise"
    case ambient = "Ambient"
    case focus   = "Focus"
}

let allSleepSounds: [SleepSoundItem] = SleepSoundKind.allCases.map { SleepSoundItem(kind: $0) }

enum SleepTab: Int, CaseIterable {
    case day, night, alarms
    var title: String {
        switch self {
        case .day: return "Day"
        case .night: return "Tonight"
        case .alarms: return "Wake"
        }
    }

    /// The page a deep link asks for. Nil leaves the current or suggested page.
    static func requested(by leaf: String?) -> SleepTab? {
        switch leaf {
        case "alarms", "wake":
            return .alarms
        case "night", "tonight", "wind-down", "winddown":
            return .night
        default:
            return nil
        }
    }

    /// Evening opens Tonight. Morning opens Wake. Midday stays on Day.
    static func suggested(hour: Int) -> SleepTab {
        if hour >= 19 || hour < 5 { return .night }
        if hour >= 5 && hour < 10 { return .alarms }
        return .day
    }
}

enum SleepBedtimePhase: String, Equatable {
    case dayplan, approaching, windDown, lightsOut, overdue
}

/// Clock + `WindDownPredictor` → what Sleep should say and do right now.
struct SleepBedtimeCoach: Equatable {
    var phase: SleepBedtimePhase
    var bedtime: Date
    var windDownStart: Date
    var minutesUntilBed: Int
    var minutesUntilWindDown: Int
    var headline: String
    var cue: String
    var ariaPrompt: String
    /// Goal-directed schedule line. `advancing()` keeps this so the Tonight
    /// hero does not drop the ratchet when it refreshes copy from the clock.
    var scheduleNote: String = ""
    var lowEnergyDay: Bool = false
    var isLearning: Bool = false

    var bedtimeLabel: String {
        bedtime.formatted(date: .omitted, time: .shortened)
    }

    var countdownLabel: String {
        if phase == .overdue || phase == .lightsOut { return "now" }
        if minutesUntilBed <= 0 { return "now" }
        if minutesUntilBed < 60 { return "\(minutesUntilBed) min" }
        let hours = minutesUntilBed / 60
        let mins = minutesUntilBed % 60
        return mins == 0 ? "\(hours)h" : "\(hours)h \(mins)m"
    }

    /// Same bedtime, fresh phase/copy from the clock — used by the Tonight hero tick.
    func advancing(now: Date = Date()) -> SleepBedtimeCoach {
        let windowEnd = bedtime.addingTimeInterval(WindDownPredictor.windowLengthMinutes * 60)
        let untilBed = (bedtime.timeIntervalSince(now) / 60).forgeRoundedInt
        let untilWind = (windDownStart.timeIntervalSince(now) / 60).forgeRoundedInt
        let next: SleepBedtimePhase
        if now >= windowEnd {
            next = .overdue
        } else if now >= bedtime {
            next = .lightsOut
        } else if now >= windDownStart {
            next = .windDown
        } else if untilWind <= 90 {
            next = .approaching
        } else {
            next = .dayplan
        }
        let bedLabel = bedtime.formatted(date: .omitted, time: .shortened)
        var (headline, cue, prompt) = Self.copy(
            phase: next,
            bedLabel: bedLabel,
            untilBed: max(0, untilBed),
            lowEnergyDay: lowEnergyDay,
            isLearning: isLearning
        )
        if !scheduleNote.isEmpty {
            cue = "\(cue) \(scheduleNote)"
        }
        return SleepBedtimeCoach(
            phase: next,
            bedtime: bedtime,
            windDownStart: windDownStart,
            minutesUntilBed: untilBed,
            minutesUntilWindDown: untilWind,
            headline: headline,
            cue: cue,
            ariaPrompt: prompt,
            scheduleNote: scheduleNote,
            lowEnergyDay: lowEnergyDay,
            isLearning: isLearning
        )
    }

    static func make(
        onsets: [Date],
        sleepMinutes: [Double],
        needMinutes: Double = 8 * 60,
        fallbackOnsetHour: Double? = nil,
        now: Date = Date(),
        calendar: Calendar = .current,
        correction: ScheduleCorrectionStep? = nil,
        savedGoal: ScheduleGoal? = nil,
        lowEnergyDay: Bool = false,
        isLearning: Bool = false
    ) -> SleepBedtimeCoach {
        var plan = WindDownPredictor.plan(
            recentOnsets: onsets,
            recentSleepMinutes: sleepMinutes,
            sleepNeedMinutes: needMinutes,
            now: now,
            calendar: calendar
        ) ?? fallbackPlan(onsetHour: fallbackOnsetHour, now: now, calendar: calendar)

        if let correction {
            let bed = dateTonight(hour: correction.recommendedOnsetHour, now: now, calendar: calendar)
            plan = WindDownPlan(
                windDownStart: bed.addingTimeInterval(-WindDownPredictor.windDownLeadMinutes * 60),
                bedtimeWindowStart: bed,
                bedtimeWindowEnd: bed.addingTimeInterval(WindDownPredictor.windowLengthMinutes * 60)
            )
        }

        let untilBed = (plan.bedtimeWindowStart.timeIntervalSince(now) / 60).forgeRoundedInt
        let untilWind = (plan.windDownStart.timeIntervalSince(now) / 60).forgeRoundedInt
        let phase: SleepBedtimePhase
        if now >= plan.bedtimeWindowEnd {
            phase = .overdue
        } else if now >= plan.bedtimeWindowStart {
            phase = .lightsOut
        } else if now >= plan.windDownStart {
            phase = .windDown
        } else if untilWind <= 90 {
            phase = .approaching
        } else {
            phase = .dayplan
        }

        let bedLabel = plan.bedtimeWindowStart.formatted(date: .omitted, time: .shortened)
        var (headline, cue, prompt) = copy(
            phase: phase,
            bedLabel: bedLabel,
            untilBed: max(0, untilBed),
            lowEnergyDay: lowEnergyDay,
            isLearning: isLearning
        )
        let scheduleNote: String
        if let correction {
            scheduleNote = correction.guidanceLine
        } else if let savedGoal {
            scheduleNote = "Wake target \(ScheduleCorrector.clockLabel(savedGoal.targetWakeHour)) is saved — a few more nights and I'll ratchet toward it."
        } else {
            scheduleNote = ""
        }
        if !scheduleNote.isEmpty {
            cue = "\(cue) \(scheduleNote)"
        }
        return SleepBedtimeCoach(
            phase: phase,
            bedtime: plan.bedtimeWindowStart,
            windDownStart: plan.windDownStart,
            minutesUntilBed: untilBed,
            minutesUntilWindDown: untilWind,
            headline: headline,
            cue: cue,
            ariaPrompt: prompt,
            scheduleNote: scheduleNote,
            lowEnergyDay: lowEnergyDay,
            isLearning: isLearning
        )
    }

    /// Sleep tab entry: WindDownPredictor plus any saved `ScheduleGoal`.
    static func make(
        from history: [SleepData],
        now: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard,
        lowEnergyDay: Bool = false
    ) -> SleepBedtimeCoach {
        let recent = Array(history.prefix(14))
        let circadian = SleepCircadianBridge.nights(from: history)
        let needHours: Double
        if let schedule = EnergySchedule.make(from: history, now: now, calendar: calendar) {
            needHours = schedule.needHours
        } else if circadian.isEmpty {
            needHours = 8
        } else {
            needHours = CircadianRhythm.sleepNeedHours(from: circadian)
        }
        let phase = CircadianRhythm.phase(from: circadian, calendar: calendar)
        let goal = ScheduleGoalStore.load(defaults: defaults)
        let correction = goal.flatMap {
            ScheduleCorrector.tonight(goal: $0, nights: circadian, now: now, calendar: calendar)
        }
        return make(
            onsets: recent.compactMap(\.onset),
            sleepMinutes: recent.map { $0.totalHours * 60 },
            needMinutes: needHours * 60,
            fallbackOnsetHour: phase?.onsetHour,
            now: now,
            calendar: calendar,
            correction: correction,
            savedGoal: correction == nil ? goal : nil,
            lowEnergyDay: lowEnergyDay,
            isLearning: recent.count < SleepCalibrationState.readyNights
        )
    }

    static func fallbackPlan(onsetHour: Double?, now: Date, calendar: Calendar) -> WindDownPlan {
        let hour = onsetHour ?? 22.5
        let bed = dateTonight(hour: hour, now: now, calendar: calendar)
        return WindDownPlan(
            windDownStart: bed.addingTimeInterval(-WindDownPredictor.windDownLeadMinutes * 60),
            bedtimeWindowStart: bed,
            bedtimeWindowEnd: bed.addingTimeInterval(WindDownPredictor.windowLengthMinutes * 60)
        )
    }

    static func dateTonight(hour: Double, now: Date, calendar: Calendar) -> Date {
        let wrapped = ((hour.truncatingRemainder(dividingBy: 24)) + 24).truncatingRemainder(dividingBy: 24)
        var whole = Int(wrapped)
        var minute = ((wrapped - Double(whole)) * 60).forgeRoundedInt
        if minute >= 60 {
            minute = 0
            whole = (whole + 1) % 24
        }
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = whole
        comps.minute = minute
        comps.second = 0
        var date = calendar.date(from: comps) ?? now
        if date < now.addingTimeInterval(-4 * 3600) {
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        }
        return date
    }

    private static func copy(
        phase: SleepBedtimePhase,
        bedLabel: String,
        untilBed: Int,
        lowEnergyDay: Bool,
        isLearning: Bool
    ) -> (String, String, String) {
        let learningCue = isLearning
            ? " ARIA is still learning your rhythm — this is a starting bedtime, not a verdict."
            : ""
        switch phase {
        case .dayplan:
            let cue = lowEnergyDay
                ? "A lighter last hour. Screens dim, room cooling — no make-up night."
                : "Protect the last hour. Screens dim, caffeine done, room cooling."
            return (
                "Tonight, lights out at \(bedLabel)",
                cue + learningCue,
                "Help me land in bed at \(bedLabel). What should I drop between now and then?"
            )
        case .approaching:
            return (
                "Wind-down in \(untilBed) min",
                "Dim the room. Start a sound. Leave the day in another room." + learningCue,
                "Wind-down starts soon and bedtime is \(bedLabel). Walk me through the next twenty minutes."
            )
        case .windDown:
            let cue = lowEnergyDay
                ? "Lights low. One sound. A short close still counts."
                : "Lights low. Phone on the table. One sound, then you are done."
            return (
                "Start winding down",
                cue + learningCue,
                "It is wind-down. Get me into bed at \(bedLabel) without a lecture."
            )
        case .lightsOut:
            return (
                "It's bedtime",
                "Lights out. Pick a sound, screen down — a short close still counts." + learningCue,
                "It is bedtime. Help me actually get into bed right now."
            )
        case .overdue:
            return (
                "You're still up",
                "The window already opened. A short wind-down still counts — go when you're ready." + learningCue,
                "I am past bedtime. Help me land a lighter close and get to sleep tonight."
            )
        }
    }
}

/// HealthKit nights → circadian engine input. History arrives newest-first;
/// every rolling window in the engine is a suffix, so we sort oldest-first.
enum SleepCircadianBridge {
    static func nights(from history: [SleepData]) -> [CircadianRhythm.Night] {
        history
            .compactMap { entry -> CircadianRhythm.Night? in
                guard let onset = entry.onset, let wake = entry.wake, wake > onset else { return nil }
                return CircadianRhythm.Night(onset: onset, wake: wake, asleepHours: entry.totalHours)
            }
            .sorted { $0.wake < $1.wake }
    }
}

enum VolumeRampCurve: String, CaseIterable, Codable {
    case instant   = "Instant"
    case gentle    = "Gentle"
    case gradual   = "Gradual"
    case deep      = "Deep"
    case superDeep = "Super-deep"

    var rampSeconds: Double {
        switch self {
        case .instant:   return 0.4
        case .gentle:    return 15
        case .gradual:   return 60
        case .deep:      return 120
        case .superDeep: return 240
        }
    }

    var description: String {
        switch self {
        case .instant:   return "Full volume immediately"
        case .gentle:    return "Ramps up over 15 seconds"
        case .gradual:   return "Slowly increases over 60 seconds"
        case .deep:      return "Quiet start, full in 2 minutes"
        case .superDeep: return "Barely there, then full in 4 minutes"
        }
    }
    var icon: String {
        switch self {
        case .instant:   return "bolt.fill"
        case .gentle:    return "chart.line.uptrend.xyaxis"
        case .gradual:   return "waveform.path"
        case .deep:      return "moon.zzz.fill"
        case .superDeep: return "bed.double.fill"
        }
    }
}

struct RoutineItem: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var icon: String
    var duration: Int        // minutes
    var isEnabled: Bool = true

    static var defaults: [RoutineItem] {[
        RoutineItem(name: "Drink Water",       icon: "drop.fill",            duration: 1),
        RoutineItem(name: "Morning Sunlight",  icon: "sun.max.fill",         duration: 10),
        RoutineItem(name: "Stretch / Mobility",icon: "figure.cooldown",      duration: 10),
        RoutineItem(name: "Cold Shower",       icon: "thermometer.snowflake", duration: 3),
        RoutineItem(name: "Journaling",        icon: "pencil.and.outline",   duration: 5),
        RoutineItem(name: "Meditation",        icon: "brain.fill",           duration: 5),
    ]}
}
