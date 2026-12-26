import Foundation

/// Plain answers for turns the offline replies would talk past. Mirrors the
/// protein and off-topic rules in `aria_core/topic_replies.py`; pain turns
/// already have their own path on the phone.
public enum AriaTopicReplies {

    public static let proteinReply = "For most people who train, a common range is 1.4 to 2 grams of protein per kilogram of body weight a day, spread over three to five meals. If you have kidney trouble or a doctor has set a limit, go with theirs."

    public static let offTopicReply = "That one is outside what I do. I'm your coach for training, sleep, recovery, and daily habits. Want to look at any of those?"

    static let proteinPattern = #"\b(?:how much|how many grams of)\b[^.?!]{0,20}\bprotein\b[^.?!]{0,40}\b(?:should|do|need)\b|\bprotein (?:target|goal|intake)\b.{0,20}\?|\bwhat should my protein\b"#

    static let offTopicPattern = #"\b(?:write|draft|compose|proofread|translate)\b[^.?!]{0,40}\b(?:e-?mail|letter|essay|resume|cover letter|poem|speech|tweet|code)\b|\b(?:write|debug|fix) (?:my |this |some )?(?:code|python|javascript)\b|\bstock (?:price|market)\b"#

    static let healthPattern = #"\b(?:sleep\w*|train\w*|workout\w*|run(?:s|ning|ner|ners)?(?!\s+(?:out|into)\b)|ran(?!\s+(?:out|into|late|a)\b)|jog\w*|marathon|lift\w*|gym|recovery|protein|diet|pain|hrv|coach\w*|physio|doctor|stress\w*)\b"#

    /// The direct answer for `message`, or nil for ordinary coaching.
    public static func reply(for message: String) -> String? {
        let lower = AriaSafetyTriage.normalize(message)
        if AriaSafetyTriage.matches(proteinPattern, lower) { return proteinReply }
        if AriaSafetyTriage.matches(offTopicPattern, lower),
           !AriaSafetyTriage.matches(healthPattern, lower) {
            return offTopicReply
        }
        return nil
    }
}
