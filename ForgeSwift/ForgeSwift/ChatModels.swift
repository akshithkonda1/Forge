import SwiftUI
import ForgeCore

enum ARIAMood: Equatable {
    case energized   // High readiness + morning
    case focused     // Medium readiness + daytime
    case calm        // Evening or low readiness
    case pushed      // User said "not feeling it"

    var displayName: String {
        switch self {
        case .energized: return "Energized"
        case .focused:   return "Focused"
        case .calm:      return "Calm"
        case .pushed:    return "Supportive"
        }
    }

    var emoji: String {
        switch self {
        case .energized: return "⚡️"
        case .focused:   return "🎯"
        case .calm:      return "🌙"
        case .pushed:    return "🤝"
        }
    }

    var accentColor: Color {
        switch self {
        case .energized: return Color.ember
        case .focused:   return Color.steel
        case .calm:      return Color.aurora
        case .pushed:    return Color.vitality
        }
    }

    var typingStyle: String {
        switch self {
        case .energized: return "Let's Go!!! Let's seize the day!!"
        case .focused:   return "Noted. Let's lock in. "
        case .calm:      return "Of course, you do you. "
        case .pushed:    return "I've got you. "
        }
    }

    static func derive(readiness: Int, sleepScore: Int? = nil) -> ARIAMood {
        let hour = Calendar.current.component(.hour, from: Date())
        // Thin sleep damps "energized" even when readiness looks high — keeps
        // mood aligned with cross-zone biometrics ARIA is about to coach on.
        let sleepDamp = (sleepScore ?? 100) < 60
        if readiness >= 80 && hour < 15 && !sleepDamp { return .energized }
        if readiness < 50 || sleepDamp && readiness < 70 { return hour >= 18 ? .calm : .pushed }
        if readiness >= 60              { return .focused }
        if hour >= 20                   { return .calm }
        return .focused
    }
}

// Both the empty state and the input area offer these, so this is not
// file-private: it maps mood and readiness onto suggested actions.
func smartQuickActions(mood: ARIAMood, readiness: Int, messageCount: Int) -> [(label: String, icon: String, color: Color)] {
    let hour = Calendar.current.component(.hour, from: Date())

    // Core actions — always present but reordered by context
    var actions: [(label: String, icon: String, color: Color)] = []

    // Time-of-day first action
    if hour < 10 {
        actions.append(("Morning brief", "sunrise.fill", mood.accentColor))
    } else if hour >= 20 {
        actions.append(("Wind down plan", "moon.zzz.fill", Color.aurora))
    } else {
        actions.append(("What now?", "arrow.forward.circle", mood.accentColor))
    }

    // Readiness-reactive
    if readiness >= 85 {
        actions.append(("I'm fired up 🔥", "bolt.fill", Color.ember))
    } else if readiness < 55 {
        actions.append(("Easy day options", "leaf.fill", Color.vitality))
    } else {
        actions.append(("Today's workout", "dumbbell.fill", Color.ember))
    }

    // Always useful
    actions.append(("How'd I sleep?", "moon.fill", Color.steel))
    actions.append(("Am I progressing?", "chart.line.uptrend.xyaxis", Color.vitality))

    if messageCount == 0 {
        actions.append(("Something hurts", "heart.text.square.fill", Color.alert))
    } else {
        actions.append(("Change my plan", "arrow.triangle.2.circlepath", Color.amber))
    }

    actions.append(("Motivate me", "flame.fill", Color.ember))

    return actions
}

enum VoiceState: Equatable {
    case idle, listening, processing, speaking
    case error(String)

    var orbState: AROrbState {
        switch self {
        case .idle:       return .idle
        case .listening:  return .listening
        case .processing: return .processing
        case .speaking:   return .speaking
        case .error:      return .idle
        }
    }

    var label: String {
        switch self {
        case .idle:           return "Tap to speak"
        case .listening:      return "Listening…"
        case .processing:     return "Thinking…"
        case .speaking:       return "ARIA speaking"
        case .error(let m):   return m
        }
    }

    var sublabel: String {
        switch self {
        case .idle:       return "Say anything to ARIA"
        case .listening:  return "Speak clearly"
        case .processing: return "Analyzing your biometrics"
        case .speaking:   return "Tap to interrupt"
        case .error:      return "Try again"
        }
    }
}

/// How the Chat transcript sits on the page. ARIA's words are the page.
/// Yours sit in one quiet well. The header names readiness; it does not
/// paint a second ring. Thinking is an event clock, not a looping label.
enum ChatTranscriptChrome {
    struct Turn: Equatable {
        var date: Date
        var isTrainer: Bool
    }

    struct RunPosition: Equatable {
        var isFirst: Bool
        var isLast: Bool
        var startsNewDay: Bool
    }

    /// Inside a same-speaker run.
    static var runGap: CGFloat { FDS.Spacing.xs }
    /// Between speakers.
    static var turnGap: CGFloat { ForgeLayout.sectionGap }

    static func runPosition(
        at index: Int,
        in turns: [Turn],
        calendar: Calendar = .current
    ) -> RunPosition {
        let current = turns[index]
        var startsNewDay = true
        var isFirst = true
        if index > 0 {
            let previous = turns[index - 1]
            startsNewDay = !calendar.isDate(previous.date, inSameDayAs: current.date)
            isFirst = startsNewDay || previous.isTrainer != current.isTrainer
        }
        var isLast = true
        if index < turns.count - 1 {
            let next = turns[index + 1]
            let nextStartsNewDay = !calendar.isDate(next.date, inSameDayAs: current.date)
            isLast = nextStartsNewDay || next.isTrainer != current.isTrainer
        }
        return RunPosition(isFirst: isFirst, isLast: isLast, startsNewDay: startsNewDay)
    }

    /// One pass over the transcript. Calling `runPosition` per row used to
    /// rebuild the turn list for every bubble, which is quadratic in a long chat.
    static func runPositions(
        in turns: [Turn],
        calendar: Calendar = .current
    ) -> [RunPosition] {
        turns.indices.map { runPosition(at: $0, in: turns, calendar: calendar) }
    }

    /// First bubble of a day sits under the date rule with no extra gap.
    static func bubbleTopGap(index: Int, position: RunPosition) -> CGFloat {
        if index == 0 || position.startsNewDay { return 0 }
        return position.isFirst ? turnGap : runGap
    }

    static func typingTopGap(lastIsTrainer: Bool?) -> CGFloat {
        guard let lastIsTrainer else { return 0 }
        return lastIsTrainer ? runGap : turnGap
    }

    /// ARIA speaks as text on the page. Your turn keeps the quiet well.
    static func usesPageText(isTrainer: Bool) -> Bool { isTrainer }

    enum HeaderReadiness {
        /// Home owns the ring-field. Chat names the band.
        static let paintsRing = false
        static let unmeasuredWord = "Not yet"
        static let unmeasuredFigure = "—"

        static func word(hasScore: Bool, score: Int) -> String {
            hasScore ? HomeReadiness.label(score) : unmeasuredWord
        }

        static func figure(hasScore: Bool, score: Int) -> String {
            hasScore ? "\(score)" : unmeasuredFigure
        }
    }

    enum Thinking {
        /// Under the 12 Hz decorative ceiling. Pauses off-screen.
        static let tickHz: Double = 5
        static let tickInterval: Double = 1.0 / tickHz
        static let line = "ARIA is thinking"

        static func isClockPaused(reduceMotion: Bool, sceneActive: Bool, onscreen: Bool) -> Bool {
            ForgeMotion.isDecorativeClockPaused(
                reduceMotion: reduceMotion,
                sceneActive: sceneActive,
                onscreen: onscreen
            )
        }

        static func status(workerLabels: [String]) -> String {
            switch workerLabels.count {
            case 0: return line
            case 1: return "ARIA is thinking with \(workerLabels[0])"
            default: return "ARIA is consulting your specialists"
            }
        }

        static func accessibilityLabel(workerLabels: [String]) -> String {
            if workerLabels.isEmpty { return "ARIA is thinking" }
            return "ARIA is thinking, consulting " + workerLabels.joined(separator: ", ")
        }
    }

    enum Chart {
        static let emptyLine = "Not enough to draw yet"
        static let minimumBar: CGFloat = 2

        /// Each value as a share of the tallest bar. Empty stays empty.
        /// A non-positive peak draws a flat floor.
        static func fractions(_ values: [Double]) -> [Double] {
            guard let peak = values.max(), peak > 0 else {
                return values.map { _ in 0 }
            }
            return values.map { value in max(0, value) / peak }
        }

        /// Unsettled bars stay at the floor. Reduce Motion counts as settled.
        static func barHeight(fraction: Double, plotHeight: CGFloat, settled: Bool) -> CGFloat {
            let shown: CGFloat = settled ? CGFloat(max(0, fraction)) : 0
            return max(minimumBar, plotHeight * shown)
        }
    }

    enum Composer {
        static let ask = "Ask ARIA anything…"
        static let replying = "ARIA is replying…"

        static func placeholder(isReplying: Bool) -> String {
            isReplying ? replying : ask
        }

        static func canSend(text: String, isReplying: Bool) -> Bool {
            !isReplying && !text.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    enum Empty {
        static let prompts: [(title: String, icon: String)] = [
            ("Who are you?", "person.crop.circle"),
            ("How did I sleep?", "moon.fill"),
            ("What should I train?", "figure.strengthtraining.traditional"),
            ("How do I show up?", "heart.fill"),
        ]

        static func greeting(mood: ARIAMood, firstName: String) -> String {
            let who = firstName.isEmpty ? "" : ", \(firstName)"
            switch mood {
            case .energized: return "The window's open\(who).\nWant to step through it?"
            case .focused:   return "I'm already listening\(who).\nYou don't have to know what to ask."
            case .calm:      return "Quiet has a shape tonight\(who).\nWe can stay inside it."
            case .pushed:    return "I felt that.\nWe don't have to name it yet."
            }
        }

        static func subtext(mood: ARIAMood, lifeStory: String?) -> String {
            if let story = lifeStory, !story.isEmpty { return story }
            switch mood {
            case .energized: return "You've got a window. We can train if you want."
            case .focused:   return "I'll use last night and how hard you've trained — just talk."
            case .calm:      return "We can keep tonight light."
            case .pushed:    return "We go at your pace. No pressure."
            }
        }
    }
}
