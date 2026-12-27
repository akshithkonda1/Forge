import Foundation

/// Plain answers for turns the offline replies would talk past. Mirrors the
/// protein and off-topic rules in `aria_core/topic_replies.py`; pain turns
/// already have their own path on the phone.
public enum AriaTopicReplies {

    public static let proteinReply = "For most people who train, a common range is 1.4 to 2 grams of protein per kilogram of body weight a day, spread over three to five meals. If you have kidney trouble or a doctor has set a limit, go with theirs."

    public static let offTopicReply = "That one is outside what I do. I'm your coach for training, sleep, recovery, and daily habits. Want to look at any of those?"

    static let proteinPattern = #"\b(?:how much|how many grams of)\b[^.?!]{0,20}\bprotein\b[^.?!]{0,40}\b(?:should|do|need)\s+i\b|\bprotein (?:target|goal|intake)\b.{0,20}\?|\bwhat should my protein\b"#

    static let offTopicPattern = #"\b(?:write|draft|compose|proofread|translate)\b[^.?!]{0,40}\b(?:e-?mail|letter|essay|resume|cover letter|poem|speech|tweet|code)\b|\b(?:write|debug|fix) (?:my |this |some )?(?:code|python|javascript)\b|\bstock (?:price|market)\b"#

    static let healthPattern = #"\b(?:sleep\w*|train\w*|workout\w*|run(?:s|ning|ner|ners)?(?!\s+(?:out|into|late)\b)|jog\w*|marathon|lift\w*|gym|recovery|protein|diet|pain|hrv|coach\w*|physio|doctor|stress\w*)\b"#

    static let ranPattern = #"\bran\b"#

    static let ranOffTopicPattern = #"\bran\s+(?:out|into|late)\b|\bran\s+a\s+(?!(?:mile|miles|race|marathon|half(?:[- ]marathon)?|laps?|sprint|\d+\s*k|5k|10k|km|kilomet(?:er|re)s?)\b)"#

    /// The direct answer for `message`, or nil for ordinary coaching.
    public static func reply(for message: String) -> String? {
        let lower = AriaSafetyTriage.normalize(message)
        if AriaSafetyTriage.matches(proteinPattern, lower) { return proteinReply }
        if AriaSafetyTriage.matches(offTopicPattern, lower),
           !isHealthTurn(lower) {
            return offTopicReply
        }
        return nil
    }

    static func isHealthTurn(_ lower: String) -> Bool {
        if AriaSafetyTriage.matches(healthPattern, lower) { return true }
        return AriaSafetyTriage.matches(ranPattern, lower)
            && !AriaSafetyTriage.matches(ranOffTopicPattern, lower)
    }
}
