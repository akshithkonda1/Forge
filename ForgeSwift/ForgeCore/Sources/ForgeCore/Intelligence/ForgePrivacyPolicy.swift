import Foundation

/// In-app privacy policy sections. The public policy is docs/privacy.html
/// (GitHub Pages) and docs/privacy-policy.md; the facts this file states
/// must also appear there (scripts/check-app-store-review.py).
public enum ForgePrivacyPolicy: Sendable {
    public static let publicURL = URL(
        string: "https://akshithkonda1.github.io/Forge/privacy.html"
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
            body: "Forge is for people 13 and older. ARIA is a lifestyle coach, not a doctor. Forge does not diagnose, treat, cure, or prescribe. For an emergency, call 911. In the US, call or text 988 if you are in crisis."
        ),
        Section(
            title: "Health data stays on this iPhone",
            body: "Health data stays on this iPhone. Apple Health, workouts, sleep, cycle logs, medicines, and clinical records you choose to read are used to coach you on this device. Forge does not store health information in iCloud. Forge does not sell health data. There is no ad SDK and no analytics on health screens."
        ),
        Section(
            title: "What can leave this iPhone",
            body: "Speech stays on this phone. A cloud coach is off until you turn it on, and even then Forge sends computed facts such as a sleep band or a readiness band, not raw samples and not condition names. Cycle support for another person is a preview on this iPhone. Forge does not publish a cycle digest to iCloud. Saving a departure copy is optional. If you leave without one, Forge keeps nothing. A departure copy is encrypted. Forge holds only that ciphertext for up to 30 days and deletes it when you download it. It includes a plain-language summary another AI model can read. A copy of the encrypted file also stays on this iPhone for 30 days, excluded from backups, so you can restore it with its passphrase. You can delete it sooner in Settings. Restoring replaces what Forge keeps on this iPhone with the file's contents. Departure files never include sign-in credentials. Without a restore, you create a new profile to start again."
        ),
        Section(
            title: "Account and deletion",
            body: "You can use Forge with a profile that lives on this iPhone. Delete account and data on this iPhone removes the profile, chat, cycle logs, medicines, and people saved in Forge, then signs you out. It also erases everything else Forge keeps on this iPhone, except the downloaded ARIA voice, which holds no personal data. Samples already in the Apple Health app stay there, because that app is Apple's, not Forge's."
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
