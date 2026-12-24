import Foundation

/// One-time tour of Forge. Not a scavenger hunt, and not a conversation.
/// ARIA reads a fixed line for each chapter. Skip stays available. Replay
/// lives in Settings.
public enum ForgeTutorial: Sendable {

    public static let storageKey = "forge.tutorial.tour.v4"
    public static let nailSeconds: Double = 1.8
    public static let hesitateSeconds: Double = 6.0

    public static func hesitateSeconds(for opening: Opening) -> Double {
        opening.hesitateSeconds
    }

    public enum Opening: String, Codable, CaseIterable, Sendable {
        case beginner
        case everyday
        case competitor

        public static func resolve(experience: String, goals: [String]) -> Opening {
            let exp = experience.lowercased()
            let blob = (goals.joined(separator: " ") + " " + exp).lowercased()
            if exp.contains("beginner") || exp.contains("new") {
                return .beginner
            }
            let tokens = blob.split { !$0.isLetter && !$0.isNumber }.map { String($0) }
            if exp.contains("elite") || exp.contains("advanced")
                || blob.contains("competition") || tokens.contains("pr")
                || blob.contains("personal record") || blob.contains("race")
                || blob.contains("athletic") {
                return .competitor
            }
            return .everyday
        }

        public var hesitateSeconds: Double {
            switch self {
            case .beginner: return 8.0
            case .everyday: return 6.0
            case .competitor: return 4.5
            }
        }

        public var welcome: String {
            "This is Forge. A short tour of each part of the app. Skip anytime."
        }
    }

    public enum Beat: String, Codable, CaseIterable, Sendable {
        case welcome
        case home
        case sleep
        case train
        case progress
        case lifestyle
        case hydration
        case cycle
        case aria
        case you
        case watchWidgets
        case done

        public var isOptional: Bool { false }

        public var index: Int {
            Self.teachingOrder.firstIndex(of: self) ?? Self.teachingOrder.count
        }

        public static let teachingOrder: [Beat] = [
            .welcome, .home, .sleep, .train, .progress, .lifestyle,
            .hydration, .cycle, .aria, .you, .watchWidgets, .done,
        ]

        /// Chapters a person actually reads. `done` is the close, not a page.
        public static let tourChapters: [Beat] = teachingOrder.filter { $0 != .done }

        public var chapterNumber: Int {
            (Self.tourChapters.firstIndex(of: self) ?? 0) + 1
        }

        public var chapterCount: Int { Self.tourChapters.count }

        public var eyebrow: String {
            switch self {
            case .welcome: return "TOUR"
            case .home: return "HOME"
            case .sleep: return "SLEEP"
            case .train: return "TRAIN"
            case .progress: return "PROGRESS"
            case .lifestyle: return "LIFESTYLE"
            case .hydration: return "HYDRATION"
            case .cycle: return "CYCLE"
            case .aria: return "ARIA"
            case .you: return "YOU"
            case .watchWidgets: return "WATCH"
            case .done: return "READY"
            }
        }

        public var title: String {
            switch self {
            case .welcome: return "How Forge works"
            case .home: return "Today, in one picture"
            case .sleep: return "Last night, and tonight"
            case .train: return "The session for today"
            case .progress: return "The week, and the longer view"
            case .lifestyle: return "Food, habits, and the rest of life"
            case .hydration: return "Water, logged simply"
            case .cycle: return "Private cycle context"
            case .aria: return "Ask when you want a coach"
            case .you: return "Your profile and memory"
            case .watchWidgets: return "The same day, smaller"
            case .done: return "The tour is done"
            }
        }

        public func prompt(opening: Opening = .everyday) -> String {
            switch self {
            case .welcome:
                return opening.welcome
            case .home:
                return "Home is today's picture. The ring is the day. One sentence says why. One button is the next move."
            case .sleep:
                return "Sleep is last night and the night ahead. Forge uses it to size the day, not to grade you."
            case .train:
                return "Train is today's session, written for the gear you have."
            case .progress:
                return "Progress holds the mosaic, trends, and what changed. Missing days stay blank."
            case .lifestyle:
                return "Lifestyle is food, habits, and how you actually live. Movement is one part, not the whole product."
            case .hydration:
                return "Hydration is water for today. Log a glass when you drink."
            case .cycle:
                return "Cycle Health stays private. Track yourself, or support someone who chose to share."
            case .aria:
                return "ARIA is the coach. Ask a question when you want one. She never diagnoses."
            case .you:
                return "You is profile, settings, and ARIA's memory. You can see or delete what she remembers."
            case .watchWidgets:
                return "Watch and widgets show the same day, if you use them."
            case .done:
                return "That's the tour. Home is ready when you are."
            }
        }

        public var prompt: String { prompt(opening: .everyday) }

        public var spokenLine: String {
            "\(title). \(prompt)"
        }

        public var voiceOverHint: String {
            switch self {
            case .done:
                return "Tutorial complete."
            case .watchWidgets:
                return "Last chapter. Double tap Done, or Skip."
            default:
                return "Chapter \(chapterNumber) of \(chapterCount). Double tap Next, or Skip."
            }
        }

        public var target: Target {
            self == .done ? .none : .acknowledge
        }
    }

    public enum Target: String, Sendable {
        case acknowledge
        case tabSleep
        case tabProgress
        case tabTrain
        case tabLifestyle
        case tabYou
        case mosaicTile
        case askAria
        case none
    }

    public enum Gesture: String, Sendable {
        case skip
        case acknowledge
        case openedHome
        case openedSleep
        case openedProgress
        case focusedTile
        case openedTrain
        case askedAria
        case openedHobbyFit
        case openedLifestyle
        case openedTrainingModel
        case openedSettings
        case openedWatch
        case expandedTile
        case hesitated
    }

    public struct State: Codable, Equatable, Sendable {
        public var beat: Beat
        public var nailStreak: Int
        public var hesitateStreak: Int
        public var usingDemoMosaic: Bool
        public var rehint: Bool
        public var winPulse: Int
        public var opening: Opening
        public var ariaPaused: Bool

        public var isComplete: Bool { beat == .done }

        public init(
            beat: Beat = .welcome,
            nailStreak: Int = 0,
            hesitateStreak: Int = 0,
            usingDemoMosaic: Bool = false,
            rehint: Bool = false,
            winPulse: Int = 0,
            opening: Opening = .everyday,
            ariaPaused: Bool = false
        ) {
            self.beat = beat
            self.nailStreak = nailStreak
            self.hesitateStreak = hesitateStreak
            self.usingDemoMosaic = usingDemoMosaic
            self.rehint = rehint
            self.winPulse = winPulse
            self.opening = opening
            self.ariaPaused = ariaPaused
        }
    }

    public struct Outcome: Equatable, Sendable {
        public var state: State
        public var rewarded: Bool
        public var skippedAhead: Bool
        public var rehint: Bool
    }

    public static let demoMosaicInput = StatsMosaic.Input(
        sleepHours: 7.2,
        sleepGoalHours: 8,
        sleepManual: false,
        workoutsThisWeek: 2,
        workoutGoal: 3,
        waterGlasses: 6,
        waterGoal: 8,
        waterManual: true,
        steps: 6_400,
        stepGoal: 8_000,
        stepsManual: false,
        habitsDone: 0,
        habitsGoal: 3
    )

    public static func start(
        hasRealMosaicData: Bool,
        experience: String = "",
        goals: [String] = [],
        ariaPaused: Bool = false
    ) -> State {
        State(
            usingDemoMosaic: !hasRealMosaicData,
            opening: Opening.resolve(experience: experience, goals: goals),
            ariaPaused: ariaPaused
        )
    }

    public static func hasRealMosaicData(_ snapshot: StatsMosaic.Snapshot) -> Bool {
        snapshot.tiles.contains { $0.source != .empty }
    }

    public static func apply(
        state: State,
        gesture: Gesture,
        latency: Double
    ) -> Outcome {
        var next = state
        next.rehint = false

        if next.isComplete {
            return Outcome(state: next, rewarded: false, skippedAhead: false, rehint: false)
        }

        if gesture == .skip {
            next.beat = .done
            return Outcome(state: next, rewarded: false, skippedAhead: false, rehint: false)
        }

        // The tour advances only when the person taps Next. Tab visits,
        // tile taps, and hesitation do not move the chapter.
        guard gesture == .acknowledge else {
            return Outcome(state: next, rewarded: false, skippedAhead: false, rehint: false)
        }

        next.beat = successor(after: next.beat, skipOptional: false)
        next.winPulse += 1
        _ = latency
        return Outcome(state: next, rewarded: true, skippedAhead: false, rehint: false)
    }

    public static func successor(after beat: Beat, skipOptional: Bool) -> Beat {
        let order = Beat.teachingOrder
        guard let idx = order.firstIndex(of: beat) else { return .done }
        var i = idx + 1
        while i < order.count {
            let candidate = order[i]
            if candidate == .done { return .done }
            if skipOptional && candidate.isOptional {
                i += 1
                continue
            }
            return candidate
        }
        return .done
    }

    public static func matchedBeat(for gesture: Gesture) -> Beat? {
        switch gesture {
        case .acknowledge, .skip, .hesitated,
             .openedHome, .openedSleep, .openedProgress, .focusedTile,
             .openedTrain, .askedAria, .openedHobbyFit, .openedLifestyle,
             .openedTrainingModel, .openedSettings, .openedWatch, .expandedTile:
            return nil
        }
    }

    public static func mosaic(for state: State, live: StatsMosaic.Snapshot) -> StatsMosaic.Snapshot {
        if state.usingDemoMosaic || !hasRealMosaicData(live) {
            return StatsMosaic.snapshot(demoMosaicInput)
        }
        return live
    }

    public static let pausedLine =
        "ARIA is taking a break. You can keep reading the tour, or Skip."
}
