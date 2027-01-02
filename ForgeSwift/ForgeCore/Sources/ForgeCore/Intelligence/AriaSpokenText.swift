import Foundation

/// Turns a written reply into the line ARIA actually says.
///
/// A chat reply is written for the eye: markdown marks, bullets, links, emoji,
/// "72%", "58 bpm", "7.5 h". Read to a speech engine as it stands, those come out
/// as "asterisk asterisk", an emoji's name, or a letter at a time. This
/// removes what should not be said, says the rest the way a person would, and
/// ends every line on a full stop so the voice lands its intonation.
public enum AriaSpokenText {
    /// Longest line spoken, in characters.
    public static let defaultLimit = 900

    /// The spoken line, or nil when nothing sayable is left.
    public static func prepare(_ text: String, limit: Int = defaultLimit) -> String? {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n")
        s = removeCodeBlocks(s)
        s = s.replacingOccurrences(of: "`", with: "")
        s = replaceLinks(s)
        // Stop before trailing punctuation so "see https://x.y. Then" keeps its full stop.
        s = regexReplace(s, #"https?://\S*[^\s.,;:!?)\]'"]"#, "")
        s = removeEmoji(s)
        s = joinLines(s)
        s = removeEmphasis(s)
        // "8–12 reps" is a range, not two values: say it as one before dashes become commas.
        s = regexReplace(s, #"(?<![\d,.-])(\d+(?:,\d{3})*(?:\.\d+)?)\s?[–-]\s?(\d+(?:,\d{3})*(?:\.\d+)?)(?![\d-])"#, "$1 to $2")
        s = s.replacingOccurrences(of: "—", with: ", ")
            .replacingOccurrences(of: "–", with: ", ")
            .replacingOccurrences(of: " - ", with: ", ")
        s = expandSymbols(s)
        s = expandUnits(s)
        s = tidy(s)
        guard !s.isEmpty else { return nil }
        s = clip(s, limit: limit)
        return s.isEmpty ? nil : s
    }

    // MARK: - Markup

    private static func removeCodeBlocks(_ s: String) -> String {
        regexReplace(s, "```[\\s\\S]*?```", " ")
    }

    /// [label](url) becomes label.
    private static func replaceLinks(_ s: String) -> String {
        regexReplace(s, #"\[([^\]]*)\]\([^)]*\)"#, "$1")
    }

    /// One sentence per line, with list and heading marks dropped.
    private static func joinLines(_ s: String) -> String {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: true).map { raw -> String in
            var line = raw.trimmingCharacters(in: .whitespaces)
            // Strip until stable: a quoted bullet or a bulleted heading carries two marks.
            // A number right after a heading mark is part of the heading ("## 1. Warm up"),
            // so it stays, as "1: Warm up"; a bare list number is dropped.
            var sawHeading = false
            var previous = ""
            while previous != line {
                previous = line
                if line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) != nil { sawHeading = true }
                line = regexReplace(line, #"^(#{1,6}\s+|>\s*|[-*•]\s+)"#, "")
                line = sawHeading
                    ? regexReplace(line, #"^(\d{1,2})[.)]\s+"#, "$1: ")
                    : regexReplace(line, #"^\d{1,2}[.)]\s+"#, "")
                line = line.trimmingCharacters(in: .whitespaces)
            }
            return line
        }.filter { !$0.isEmpty }
        return lines.map { line -> String in
            guard let last = line.last else { return line }
            return ".!?:;,".contains(last) ? line : line + "."
        }.joined(separator: " ")
    }

    private static func removeEmphasis(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "~~", with: "")
        out = regexReplace(out, #"(?<![A-Za-z0-9])_+|_+(?![A-Za-z0-9])"#, "")
        out = out.replacingOccurrences(of: "|", with: ", ")
        return out
    }

    private static func removeEmoji(_ s: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in s.unicodeScalars {
            let v = scalar.value
            let isPictograph = (0x1F000...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v)
                || (0x2B00...0x2BFF).contains(v) || (0x2190...0x21FF).contains(v)
            if isPictograph || v == 0xFE0F || v == 0x200D || v == 0x20E3 { continue }
            kept.append(scalar)
        }
        return String(kept)
    }

    // MARK: - Symbols and units

    private static func expandSymbols(_ s: String) -> String {
        var out = s
        out = regexReplace(out, #"~\s?(?=\d)"#, "about ")
        out = out.replacingOccurrences(of: "≈", with: "about ")
            .replacingOccurrences(of: "×", with: " times ")
            .replacingOccurrences(of: " & ", with: " and ")
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "°F", with: " degrees Fahrenheit")
            .replacingOccurrences(of: "°C", with: " degrees Celsius")
        out = regexReplace(out, #"\bvs\.?(?=\s)"#, "versus")
        out = regexReplace(out, #"\be\.g\.,?"#, "for example,")
        out = regexReplace(out, #"\bi\.e\.,?"#, "that is,")
        out = regexReplace(out, #"(\d)\s?%"#, "$1 percent")
        return out
    }

    /// (pattern after a number, singular, plural)
    private static let units: [(String, String, String)] = [
        ("bpm", "beat per minute", "beats per minute"),
        ("kcal", "calorie", "calories"),
        ("cal", "calorie", "calories"),
        ("mg/dL", "milligram per deciliter", "milligrams per deciliter"),
        ("mmHg", "millimeter of mercury", "millimeters of mercury"),
        ("hrs?|h", "hour", "hours"),
        ("mins?", "minute", "minutes"),
        ("secs?", "second", "seconds"),
        ("kg", "kilogram", "kilograms"),
        ("lbs?", "pound", "pounds"),
        ("km", "kilometer", "kilometers"),
        ("ml|mL", "milliliter", "milliliters"),
        ("oz", "ounce", "ounces"),
        ("g", "gram", "grams"),
        ("ms", "millisecond", "milliseconds"),
    ]

    /// The singular or plural word for one unit token, or nil if it is not a unit.
    private static func unitWord(_ token: String, plural: Bool) -> String? {
        for (pattern, singular, pluralWord) in units
        where token.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil {
            return plural ? pluralWord : singular
        }
        return nil
    }

    /// "2 g/kg" -> "2 grams per kilogram", "6 min/km", "10 km/h".
    private static func expandCompoundUnits(_ s: String) -> String {
        let pattern = #"(?<![A-Za-z0-9.])(\d+(?:[.,]\d+)?)\s?([A-Za-z]{1,4})\s?/\s?([A-Za-z]{1,4})(?![A-Za-z0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let number = ns.substring(with: match.range(at: 1))
            let top = ns.substring(with: match.range(at: 2))
            let bottom = ns.substring(with: match.range(at: 3))
            guard let topWord = unitWord(top, plural: number != "1"),
                  let bottomWord = unitWord(bottom, plural: false) else { continue }
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += "\(number) \(topWord) per \(bottomWord)"
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    /// "58 bpm" -> "58 beats per minute", "1 h" -> "1 hour".
    private static func expandUnits(_ s: String) -> String {
        var out = expandCompoundUnits(s)
        for (pattern, singular, plural) in units {
            let regex = try? NSRegularExpression(
                pattern: "(?<![A-Za-z0-9.])(\\d+(?:[.,]\\d+)?)\\s?(?:\(pattern))(?![A-Za-z0-9])",
                options: []
            )
            guard let regex else { continue }
            let ns = out as NSString
            var result = ""
            var cursor = 0
            for match in regex.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                let number = ns.substring(with: match.range(at: 1))
                result += number + " " + (number == "1" ? singular : plural)
                cursor = match.range.location + match.range.length
            }
            result += ns.substring(from: cursor)
            out = result
        }
        return out
    }

    // MARK: - Finish

    private static func tidy(_ s: String) -> String {
        var out = s
        out = regexReplace(out, #"\(\s*\)"#, "")
        out = regexReplace(out, #"\s+"#, " ")
        out = regexReplace(out, #"\s+([,.;:!?])"#, "$1")
        out = regexReplace(out, #"([,;:])(\s*[,;:])+"#, "$1")
        out = regexReplace(out, #",\s*\."#, ".")
        out = regexReplace(out, #"^[\s,.;:!?]+"#, "")
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = out.last else { return "" }
        if ",;:".contains(last) { out.removeLast(); out += "." }
        else if !".!?".contains(last) { out += "." }
        return out
    }

    /// Cut at the last full sentence inside `limit`, else the last word, so a
    /// long reply ends on a finished thought and not mid-word.
    private static func clip(_ s: String, limit: Int) -> String {
        guard limit > 0, s.count > limit else { return s }
        let chars = Array(s)
        var cut: Int?
        var i = min(limit, chars.count) - 1
        let closers: Set<Character> = ["\"", "'", ")", "]", "”", "’"]
        while i >= limit / 3 {
            if ".!?".contains(chars[i]) {
                // A full stop inside a number ("7.5") is not the end of a sentence; a
                // closing quote or bracket right after the stop belongs to the sentence.
                var end = i
                while end + 1 < chars.count, closers.contains(chars[end + 1]) { end += 1 }
                let next = end + 1 < chars.count ? chars[end + 1] : " "
                if next == " ", end < limit { cut = end; break }
            }
            i -= 1
        }
        if let cut { return String(chars[0...cut]) }
        let window = String(chars.prefix(limit))
        if let space = window.lastIndex(of: " ") {
            return tidy(String(window[..<space]))
        }
        return tidy(window)
    }

    private static func regexReplace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return s }
        let range = NSRange(location: 0, length: (s as NSString).length)
        return regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: template)
    }
}
