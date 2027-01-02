import Foundation

/// What VoiceOver says the moment ARIA's reply lands. A new bubble in a long
/// transcript is silent to a screen reader until the person swipes down to it,
/// so the reply arrives with no sign it is there. This gives the first sentence,
/// and the rest is one swipe away.
public enum AriaReplyAnnouncement {
    /// Longest spoken opening.
    public static let maxLength = 180
    /// A reply older than this is history being restored, not a reply arriving.
    public static let freshSeconds: TimeInterval = 5

    public static func text(for content: String, sentAt: Date, now: Date = Date()) -> String? {
        let age = now.timeIntervalSince(sentAt)
        guard age >= -freshSeconds, age <= freshSeconds else { return nil }
        let plain = plainText(content)
        guard !plain.isEmpty else { return nil }
        return "ARIA replied. " + opening(of: plain)
    }

    /// Markdown marks and stray whitespace removed, so they are not read aloud.
    static func plainText(_ content: String) -> String {
        let marks = CharacterSet(charactersIn: "*_#`>~|")
        let cleaned = content.unicodeScalars.filter { !marks.contains($0) }
        let text = String(String.UnicodeScalarView(cleaned))
        return text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The first sentence, or the first `maxLength` characters ending on a word.
    static func opening(of text: String) -> String {
        var end = text.endIndex
        var sentenceEnd: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            let next = text.index(after: index)
            if ".!?".contains(c), next == text.endIndex || text[next] == " " {
                sentenceEnd = next
                break
            }
            index = next
        }
        if let sentenceEnd { end = sentenceEnd }
        let sentence = String(text[text.startIndex..<end])
        guard sentence.count > maxLength else { return sentence }
        let cut = sentence.prefix(maxLength)
        if let space = cut.lastIndex(of: " ") {
            return String(cut[cut.startIndex..<space]) + "…"
        }
        return String(cut) + "…"
    }
}
