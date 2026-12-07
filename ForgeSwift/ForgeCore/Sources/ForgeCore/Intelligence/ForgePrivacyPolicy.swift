import Foundation

/// Public privacy policy. The same sentences are in `public/privacy.html`.
///
/// `publicURL` is the page App Store Connect and Settings open. It is a
/// rendered HTML file on the public GitHub repo, served over HTTPS.
public enum ForgePrivacyPolicy: Sendable {
    public static let publicURL = URL(
        string: "https://cdn.jsdelivr.net/gh/akshithkonda1/Forge@main/public/privacy.html"
    )!

    public static let supportEmail = "support@forge.health"

    public struct Section: Equatable, Sendable {
        public let title: String
        public let body: String

        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    public static let sections: [Section] = [
        Section(
            title: "Who this is for",
            body: "Forge is for people 17 and older. ARIA is a lifestyle coach, not a doctor. Forge does not diagnose, treat, cure, or prescribe. For an emergency, call 911. In the US, call or text 988 if you are in crisis."
        ),
        Section(
            title: "Health data stays on this iPhone",
            body: "Health data stays on this iPhone. Apple Health, workouts, sleep, cycle logs, medicines, and clinical records you choose to read are used to coach you on this device. Forge does not store health information in iCloud. Forge does not sell health data. There is no ad SDK and no analytics on health screens."
        ),
        Section(
            title: "What can leave this iPhone",
            body: "Speech stays on this phone. A cloud coach is off until you turn it on, and even then Forge sends computed facts such as a sleep band or a readiness band, not raw samples and not condition names. Cycle support for another person is a preview on this iPhone. Forge does not publish a cycle digest to iCloud. A departure copy is encrypted. Forge holds only that ciphertext for up to 30 days and deletes it when you download it. You create a new profile to start again."
        ),
        Section(
            title: "Account and deletion",
            body: "You can use Forge with a profile that lives on this iPhone. Delete account and data on this iPhone removes the profile, chat, cycle logs, medicines, and people saved in Forge, then signs you out. Samples already in the Apple Health app stay there, because that app is Apple's, not Forge's."
        ),
        Section(
            title: "Contact",
            body: "Questions about this policy: support@forge.health."
        ),
    ]

    public static var plainText: String {
        sections.map { "\($0.title)\n\($0.body)" }.joined(separator: "\n\n")
    }
}
