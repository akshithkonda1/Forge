import Foundation

/// "1 day" / "2 days" for counted text. Several screens interpolated a
/// count into a fixed plural, so a count of 1 read "1 days" or "1 people".
/// The sign is ignored when choosing the form (-1 → "day").
public enum ForgePlural {
    /// The count and the noun: `count(1, "day")` → "1 day".
    public static func count(_ n: Int, _ singular: String, plural: String? = nil) -> String {
        "\(n) \(noun(n, singular, plural: plural))"
    }

    /// The noun alone: `noun(3, "person", plural: "people")` → "people".
    public static func noun(_ n: Int, _ singular: String, plural: String? = nil) -> String {
        abs(n) == 1 ? singular : (plural ?? singular + "s")
    }
}
