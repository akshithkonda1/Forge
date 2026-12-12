import Foundation

/// App Store age rating for Forge.
///
/// The in-app birthday gate and the store rating use the same number.
/// The onboarding age-gate card's friendly copy lives in AriaInterviewVoice.
public enum ForgeAgePolicy: Sendable {
    public static let minimumYears = 13
    public static let storeRating = "13+"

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
