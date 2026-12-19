import Foundation

/// Human lines for the tesserae people tap: the day picture, a night's
/// stages, a month, a mark. Lifestyle coaching only. No diagnosis, and the
/// word "recovery" stays out of these sentences.
public enum SurfaceTalk: Sendable {

    public enum Place: String, Sendable, Equatable {
        case sleep
        case train
        case water
        case move
        case habits
        case chat
    }

    public struct Beat: Equatable, Sendable {
        public var line: String
        public var openTitle: String
        public var place: Place
        public var ask: String

        public init(line: String, openTitle: String, place: Place, ask: String) {
            self.line = line
            self.openTitle = openTitle
            self.place = place
            self.ask = ask
        }
    }

    public enum MonthFocus: String, Sendable, Equatable {
        case overview
        case workouts
        case marks
        case nights
    }

    public enum RangeFocus: String, Sendable, Equatable {
        case workouts
        case calories
        case minutes
    }

    public static let bannedFragments = [
        "recovery", "diagnos", "treat", "prescribe", "cure", "disorder", "clinical",
    ]

    public static func containsBanned(_ text: String) -> Bool {
        let lower = text.lowercased()
        return bannedFragments.contains { lower.contains($0) }
    }

    // MARK: - Mosaic and today

    public static func mosaic(
        track: StatsMosaic.Track,
        headline: String,
        progress: Double,
        empty: Bool
    ) -> Beat {
        let almost = !empty && HomeReadinessTokens.tileAlmostThere(progress)
        let line: String
        switch track {
        case .sleep:
            if empty {
                line = "No night in yet. This tile lights after you sleep."
            } else if almost {
                line = "\(headline) last night. Close to a full night. An earlier wind-down still fits."
            } else if progress >= 1 {
                line = "\(headline) last night. That's the night this day is built on."
            } else {
                line = "\(headline) last night. A lighter day still counts."
            }
        case .train:
            if empty {
                line = "No session this week. The week is still open."
            } else if almost {
                line = "\(headline) sessions. The next one can be the honest one."
            } else if progress >= 1 {
                line = "\(headline) sessions. The week is in. Don't add one to prove it."
            } else {
                line = "\(headline) sessions. There's room for one more if you want it."
            }
        case .water:
            if empty {
                line = "Water isn't in yet. A glass with the next thing you do counts."
            } else if almost {
                line = "\(headline) glasses. One more and the day is covered."
            } else if progress >= 1 {
                line = "\(headline) glasses. Water's in. You don't need to chase another."
            } else {
                line = "\(headline) glasses so far. Drink with the next thing you do."
            }
        case .move:
            if empty {
                line = "Steps aren't in yet. A short walk still belongs in the picture."
            } else if almost {
                line = "\(headline) steps. A walk after this still fits."
            } else if progress >= 1 {
                line = "\(headline) steps. You moved. The rest of the day can be still."
            } else {
                line = "\(headline) steps. The day is still open."
            }
        case .habits:
            if empty {
                line = "Nothing marked. One habit is enough."
            } else if almost {
                line = "\(headline) habits. Leave the last one if the day is full."
            } else if progress >= 1 {
                line = "\(headline) habits. The ones you care about are marked."
            } else {
                line = "\(headline) habits. One more if it still fits."
            }
        }
        return Beat(line: line, openTitle: openTitle(track), place: place(track), ask: ask(track))
    }

    public static func dayTrack(id: String, detail: String, done: Bool) -> Beat {
        let track = StatsMosaic.Track(rawValue: id) ?? .habits
        let line: String
        switch track {
        case .sleep:
            line = done
                ? "\(detail). Last night is in. The day can use it."
                : "Sleep isn't in yet. The tile stays dark until a night lands."
        case .train:
            line = done
                ? "\(detail). Training is part of today."
                : "Train is still open. \(detail)."
        case .water:
            line = done
                ? "\(detail). Water is in the picture."
                : "Water isn't logged. A glass with the next thing you do counts."
        case .move:
            line = done
                ? "\(detail). Movement is in."
                : "Steps aren't in yet. A short walk still counts."
        case .habits:
            line = done
                ? "\(detail). The habits you marked are part of the day."
                : "Habits are still open. One is enough."
        }
        return Beat(line: line, openTitle: openTitle(track), place: place(track), ask: ask(track))
    }

    // MARK: - Morning actions

    /// Where a morning-card action should go. Water and sleep win over the
    /// word "session", so "drink water with the session" opens water.
    public static func morningPlace(for action: String) -> Place {
        let lower = action.lowercased()
        if lower.contains("water") || lower.contains("drink") { return .water }
        if lower.contains("sleep") || lower.contains("tonight") || lower.contains("bed") {
            return .sleep
        }
        if lower.contains("habit") { return .habits }
        if lower.contains("session") || lower.contains("train") || lower.contains("written")
            || lower.contains("gear") || lower.contains("cooler") || lower.contains("gym") {
            return .train
        }
        return .chat
    }

    // MARK: - Progress

    public static func calendarLine(
        level: Int,
        isToday: Bool,
        isFuture: Bool,
        sessionName: String?
    ) -> String {
        if isFuture {
            return "This day hasn't happened. It stays open."
        }
        if let sessionName, !sessionName.isEmpty, level > 0 {
            switch level {
            case 3:
                return "\(sessionName). A heavy day. The next one can be lighter."
            case 2:
                return "\(sessionName). Enough for the day, not a max."
            default:
                return "\(sessionName). A light session. Showing up was the work."
            }
        }
        if isToday {
            return "Today is still open. A session or a rest both belong here."
        }
        return "A quiet day. It still belongs in the month."
    }

    public static func monthLine(
        focus: MonthFocus,
        workouts: String,
        marks: String,
        nights: String,
        overview: String
    ) -> String {
        switch focus {
        case .overview:
            return overview
        case .workouts:
            return "\(workouts) sessions this month. The rhythm matters more than a perfect week."
        case .marks:
            return "\(marks) new marks. They stay yours until you decide to chase them."
        case .nights:
            if nights == "—" {
                return "Readiness for the month isn't in yet. It lands after a few nights."
            }
            return "Readiness moved \(nights) this month. A guide for the next session, not a grade."
        }
    }

    public static func rangeLine(focus: RangeFocus, value: String, range: String) -> String {
        let window = range.lowercased()
        switch focus {
        case .workouts:
            if value == "0" {
                return "No sessions this \(window). The window is still open."
            }
            return "\(value) sessions this \(window). That's the work you actually did."
        case .calories:
            if value == "0" {
                return "No work logged this \(window), so the energy estimate stays quiet."
            }
            return "About \(value) calories this \(window). A rough read from the sessions, not a lab number."
        case .minutes:
            if value == "—" {
                return "No average yet. It shows up after the first session this \(window)."
            }
            return "Sessions this \(window) run about \(value) minutes. Long enough to count."
        }
    }

    public static func recordLine(exercise: String, value: String, unit: String) -> String {
        "\(exercise) is \(value) \(unit). That's the mark until you want a new one."
    }

    public static func recordAsk(exercise: String, value: String, unit: String) -> String {
        "Tell me about my \(exercise) mark of \(value) \(unit), and whether to leave it."
    }

    // MARK: - Sleep stages

    public static func sleepStage(name: String, minutes: Int) -> String {
        switch name.lowercased() {
        case "deep":
            if minutes <= 0 { return "No deep sleep showed up in this night." }
            return "Deep sleep is the heavy part of the night. \(minutes) minutes of it."
        case "rem":
            if minutes <= 0 { return "No REM showed up in this night." }
            return "REM is where the day gets filed. \(minutes) minutes."
        case "light":
            if minutes <= 0 { return "No light sleep showed up in this night." }
            return "Light sleep is the bridge. Most of a normal night lives here. \(minutes) minutes."
        case "awake":
            if minutes <= 0 { return "You stayed down. Almost no time awake." }
            return "You were up \(minutes) minutes. That's part of the night, not a problem."
        default:
            return "\(name), \(minutes) minutes."
        }
    }

    // MARK: - Places

    private static func place(_ track: StatsMosaic.Track) -> Place {
        switch track {
        case .sleep: return .sleep
        case .train: return .train
        case .water: return .water
        case .move: return .move
        case .habits: return .habits
        }
    }

    private static func openTitle(_ track: StatsMosaic.Track) -> String {
        switch track {
        case .sleep: return "Open Sleep"
        case .train: return "Open Train"
        case .water: return "Log water"
        case .move: return "Open Progress"
        case .habits: return "Open habits"
        }
    }

    private static func ask(_ track: StatsMosaic.Track) -> String {
        switch track {
        case .sleep:
            return "How did I sleep, and what should tonight look like? Lifestyle only."
        case .train:
            return "What should I train with the body I have today?"
        case .water:
            return "How is my water today, and when should I drink next?"
        case .move:
            return "How did I move today, and what’s one walk that still fits?"
        case .habits:
            return "Which habit still fits today?"
        }
    }
}
