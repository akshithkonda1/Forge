import Foundation

/// App Store age rating for Forge.
///
/// Cycle tracking and sexual-health education are in the binary, so the
/// store rating is 17+. The in-app birthday gate uses the same number.
/// A 13+ gate with that content is an inaccurate age rating.
public enum ForgeAgePolicy: Sendable {
    public static let minimumYears = 17
    public static let storeRating = "17+"

    public static func isAllowed(ageYears: Int) -> Bool {
        ageYears >= minimumYears
    }

    public static var minimumAgePhrase: String {
        "Must be \(minimumYears) or older"
    }

    public static var blockedMessage: String {
        "FORGE requires users to be at least \(minimumYears) years old."
    }
}
