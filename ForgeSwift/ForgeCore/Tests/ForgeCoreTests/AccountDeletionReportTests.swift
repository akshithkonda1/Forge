import XCTest
@testable import ForgeCore

final class AccountDeletionReportTests: XCTestCase {

    func testAClearAccountMayBeReportedErased() {
        XCTAssertTrue(AccountDeletionReport.mayReportErased(.clear))
    }

    func testAnyRemainingPieceBlocksTheSuccessReport() {
        let flags: [(String, AccountDeletionReport.Residue)] = [
            ("remote", residue(remoteCiphertextRemains: true)),
            ("profile", residue(profileRemains: true)),
            ("health", residue(healthRemains: true)),
            ("chat", residue(chatRemains: true)),
            ("cycle", residue(cycleRemains: true)),
            ("persisted profile", residue(persistedProfileRemains: true)),
        ]
        for (name, residue) in flags {
            XCTAssertFalse(
                AccountDeletionReport.mayReportErased(residue),
                "\(name) still present must not be reported as deleted"
            )
        }
    }

    private func residue(
        remoteCiphertextRemains: Bool = false,
        profileRemains: Bool = false,
        healthRemains: Bool = false,
        chatRemains: Bool = false,
        cycleRemains: Bool = false,
        persistedProfileRemains: Bool = false
    ) -> AccountDeletionReport.Residue {
        AccountDeletionReport.Residue(
            remoteCiphertextRemains: remoteCiphertextRemains,
            profileRemains: profileRemains,
            healthRemains: healthRemains,
            chatRemains: chatRemains,
            cycleRemains: cycleRemains,
            persistedProfileRemains: persistedProfileRemains
        )
    }
}
