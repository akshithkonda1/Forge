import XCTest
@testable import ForgeCore

final class AppStoreReviewPolicyTests: XCTestCase {

    func testAgeGateMatchesSeventeenPlusStoreRating() {
        XCTAssertEqual(ForgeAgePolicy.minimumYears, 17)
        XCTAssertEqual(ForgeAgePolicy.storeRating, "17+")
        XCTAssertFalse(ForgeAgePolicy.isAllowed(ageYears: 16))
        XCTAssertTrue(ForgeAgePolicy.isAllowed(ageYears: 17))
        XCTAssertTrue(ForgeAgePolicy.blockedMessage.contains("17"))
    }

    func testPrivacyPolicyIsPublicHTTPSAndNamesTheHealthRules() {
        let url = ForgePrivacyPolicy.publicURL
        XCTAssertEqual(url.scheme, "https")
        XCTAssertTrue(url.absoluteString.contains("privacy.html"))
        let text = ForgePrivacyPolicy.plainText
        XCTAssertTrue(text.contains("Forge is for people 17 and older."))
        XCTAssertTrue(text.contains("ARIA is a lifestyle coach, not a doctor."))
        XCTAssertTrue(text.contains("Health data stays on this iPhone."))
        XCTAssertTrue(text.contains("Forge does not store health information in iCloud."))
        XCTAssertTrue(text.contains("Forge does not sell health data."))
        XCTAssertTrue(text.contains("Delete account and data on this iPhone removes the profile, chat, cycle logs, medicines, and people saved in Forge"))
        XCTAssertTrue(text.contains(ForgePrivacyPolicy.supportEmail))
        XCTAssertTrue(text.contains("A departure copy is encrypted. Forge holds only that ciphertext for up to 30 days and deletes it when you download it."))
    }

    func testHealthContinuityIsNotAnICloudRecord() {
        XCTAssertFalse(HealthContinuityEnvelope.storesInICloud)
    }
}
