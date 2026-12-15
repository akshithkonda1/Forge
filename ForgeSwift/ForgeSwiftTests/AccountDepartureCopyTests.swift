import XCTest
import ForgeCore
@testable import ForgeSwift

final class AccountDepartureCopyTests: XCTestCase {

    // MARK: Voice

    func testNothingOnTheLeavingScreensSaysExport() {
        // "Export" makes it sound like Forge is taking your data. It's your file.
        for line in AccountDepartureCopy.allText {
            XCTAssertFalse(line.localizedCaseInsensitiveContains("export"), line)
        }
    }

    func testNoBannedPhrasesAndNoGuilt() {
        let confirmShaming = ["no thanks", "i don't want", "i don’t want", "give up", "abandon", "regret", "you'll lose", "you’ll lose"]
        for line in AccountDepartureCopy.allText {
            XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(line), line)
            for phrase in confirmShaming {
                XCTAssertFalse(line.localizedCaseInsensitiveContains(phrase), "\(phrase) in: \(line)")
            }
        }
    }

    func testTheWayOutIsPlainAndNeverHidden() {
        // The buttons that matter say exactly what they do.
        XCTAssertEqual(AccountDepartureCopy.deleteButton, "Delete my account")
        XCTAssertEqual(AccountDepartureCopy.keepButton, "Keep my account")
        XCTAssertEqual(AccountDepartureCopy.confirmTitle, "Delete your account?")
        XCTAssertEqual(AccountDepartureCopy.leaveButton, "Still leaving")
        XCTAssertEqual(AccountDepartureCopy.noFileTitle, "Just delete")
    }

    // MARK: Honesty

    func testTheFinalMessageNeverPromisesARestoreItCannotGive() {
        let noFile = AccountDepartureCopy.confirmMessage(way: .noFile, restorable: false)
        XCTAssertTrue(noFile.contains("can’t be undone"))
        XCTAssertFalse(noFile.contains("bring it all back"))

        let kept = AccountDepartureCopy.confirmMessage(way: .saveFile, restorable: true)
        XCTAssertTrue(kept.contains("30 days"))

        let notRestorable = AccountDepartureCopy.confirmMessage(way: .saveFile, restorable: false)
        XCTAssertTrue(notRestorable.contains("can’t load back into Forge"))
        XCTAssertFalse(notRestorable.contains("bring it all back"))
    }

    func testForgeNeverClaimsToHaveSeenThePassphrase() {
        // The passphrase is made on the phone and never sent. Forge can't open the file.
        XCTAssertTrue(AccountDepartureCopy.fileIntro.contains("Forge can’t open it"))
        XCTAssertFalse(AccountDepartureCopy.fileIntro.localizedCaseInsensitiveContains("we email"))
        XCTAssertFalse(AccountDepartureCopy.fileIntro.localizedCaseInsensitiveContains("never touches"))
    }

    // MARK: The passphrase email

    func testThePassphraseEmailCarriesTheKeyAndNeverTheFile() {
        let body = AccountDepartureCopy.emailBody(passphrase: "1a2b-3c4d-5e6f")
        XCTAssertTrue(body.contains("1a2b-3c4d-5e6f"))
        XCTAssertTrue(body.contains("somewhere other than the file itself"))
        XCTAssertTrue(AccountDepartureCopy.emailSubject.contains("passphrase"))
        XCTAssertFalse(body.localizedCaseInsensitiveContains("attached"))
    }

    // MARK: Face ID

    func testFaceIDOrPasscodeIsRequiredButAPhoneWithoutOneIsNotLockedOut() {
        XCTAssertTrue(DeviceOwnerCheck.shouldProceed(.confirmed))
        XCTAssertTrue(DeviceOwnerCheck.shouldProceed(.notSetUp), "no passcode: the file's own passphrase still protects it")
        XCTAssertFalse(DeviceOwnerCheck.shouldProceed(.declined))
    }
}
