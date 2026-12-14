import XCTest
@testable import ForgeCore

final class CycleVaultTests: XCTestCase {

    private var store: InMemorySecureStore!
    private var root: URL!
    private var vault: CycleVault!

    override func setUp() {
        super.setUp()
        store = InMemorySecureStore()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ForgeCycleVault-tests-\(UUID().uuidString)", isDirectory: true)
        vault = CycleVault(secureStore: store, rootDirectory: root)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        store = nil
        vault = nil
        super.tearDown()
    }

    func testRoundTripLiveState() throws {
        let payload = Data("cycle-log-not-for-userdefaults".utf8)
        try vault.writeLive(payload)
        XCTAssertEqual(try vault.readLive(), payload)
        XCTAssertTrue(vault.hasLiveBox)
        XCTAssertTrue(store.keys.contains(CycleVault.wrappingKeyAccount))
        XCTAssertFalse(String(data: try Data(contentsOf: vault.liveURL), encoding: .utf8)?.contains("cycle-log") == true,
                       "ciphertext must not contain the plaintext")
    }

    func testWrongKeyCannotOpen() throws {
        try vault.writeLive(Data("secret-chart".utf8))
        let other = InMemorySecureStore()
        let attacker = CycleVault(secureStore: other, rootDirectory: root)
        XCTAssertThrowsError(try attacker.readLive())
    }

    func testMonthlyArchiveKeepsTwelve() throws {
        for i in 1...15 {
            let key = String(format: "2025-%02d", i)
            try vault.writeMonth(key, plaintext: Data("month-\(i)".utf8))
        }
        let keys = try vault.monthKeys()
        XCTAssertEqual(keys.count, 12)
        XCTAssertFalse(keys.contains("2025-01"))
        XCTAssertFalse(keys.contains("2025-03"))
        XCTAssertEqual(keys.last, "2025-15")
        XCTAssertEqual(try vault.readMonth("2025-15"), Data("month-15".utf8))
    }

    func testCycleDirectoryIsExcludedFromICloudBackup() throws {
        try vault.writeLive(Data("backup-me".utf8))
        let values = try vault.rootDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        if values.isExcludedFromBackup != nil {
            XCTAssertEqual(values.isExcludedFromBackup, true)
        }
    }

    func testWipeDeletesFilesAndWrappingKey() throws {
        try vault.writeLive(Data("wipe-me".utf8))
        try vault.writeMonth("2026-01", plaintext: Data("jan".utf8))
        try vault.wipe()
        XCTAssertFalse(vault.hasLiveBox)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertFalse(store.keys.contains(CycleVault.wrappingKeyAccount))
    }

    func testPurgeMonthsLeavesLiveBox() throws {
        try vault.writeLive(Data("keep-live".utf8))
        try vault.writeMonth("2026-01", plaintext: Data("jan".utf8))
        try vault.writeMonth("2026-02", plaintext: Data("feb".utf8))
        try vault.purgeMonths()
        XCTAssertEqual(try vault.readLive(), Data("keep-live".utf8))
        XCTAssertEqual(try vault.monthKeys(), [])
    }

    func testWrappingKeyIsAES256InTheKeychainStore() throws {
        let key = try vault.wrappingKey()
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(CycleVault.keyBits, 256)
        XCTAssertEqual(CycleVault.algorithm, "AES-256-GCM")
        XCTAssertEqual(try store.data(forKey: CycleVault.wrappingKeyAccount)?.count, 32)
    }

    /// Same box Python `cycle_crypto.seal` writes: version || nonce || ciphertext || tag.
    func testOpensPythonAES256GCMBox() throws {
        let key = Data((0..<32).map { UInt8($0) })
        try store.set(key, forKey: CycleVault.wrappingKeyAccount)
        let boxed = Self.hex("01303132333435363738396162517e2014330aea7ef4533696ca04f2d3fc5880db5979a5fc14c2090fc9e02c")
        try FileManager.default.createDirectory(at: vault.rootDirectory, withIntermediateDirectories: true)
        try boxed.write(to: vault.liveURL)
        XCTAssertEqual(try vault.readLive(), Data("forge-cycle-box".utf8))
        let raw = try Data(contentsOf: vault.liveURL)
        XCTAssertFalse(raw.contains(Data("forge-cycle-box".utf8)))
    }

    private static func hex(_ text: String) -> Data {
        var data = Data()
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            data.append(UInt8(text[index..<next], radix: 16)!)
            index = next
        }
        return data
    }

    func testMonthKeyFormat() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 9
        comps.day = 5
        comps.hour = 12
        let date = cal.date(from: comps)!
        XCTAssertEqual(CycleVault.monthKey(for: date, calendar: cal), "2026-09")
    }
}

final class CycleRhythmReportTests: XCTestCase {

    func testClinicianReportOmitsFertilityAndSex() {
        let months = [
            CycleMonthlyDigest(
                monthKey: "2026-08",
                daysLogged: 28,
                bleedingDays: 5,
                cycleStarts: 1,
                medianCycleDays: 28,
                medianPeriodDays: 5,
                cycleLengthMin: 26,
                cycleLengthMax: 31,
                averagePain: 4.2,
                painDays: 3,
                symptomCounts: ["cramps": 4, "fatigue": 6],
                predictionMAE: 1.1,
                predictionSamples: 8,
                highAccuracyMode: true,
                lifestyleGoal: "running"
            ),
            CycleMonthlyDigest(
                monthKey: "2026-09",
                daysLogged: 12,
                bleedingDays: 2,
                cycleStarts: 0,
                symptomCounts: ["cramps": 1]
            ),
        ]
        let text = CycleRhythmReport.clinicianText(
            months: months,
            generatedDayKey: "2026-09-05",
            typicalCycle: 28,
            typicalPeriod: 5,
            mae: 1.1,
            maeSamples: 8
        )
        XCTAssertTrue(text.contains("12-MONTH TRACKING SUMMARY"))
        XCTAssertTrue(text.contains("Apple Cycle Tracking"))
        XCTAssertTrue(text.contains("Days logged: 40"))
        XCTAssertTrue(text.contains("cramps: 5"))
        XCTAssertTrue(text.contains("2026-08"))
        XCTAssertTrue(text.contains("NOT IN THIS REPORT"))
        let lower = text.lowercased()
        for term in CycleRhythmReport.forbiddenClinicianTerms {
            XCTAssertFalse(lower.contains(term), "clinician report leaked \(term)")
        }
    }

    func testEmptyArchiveStillHonest() {
        let text = CycleRhythmReport.clinicianText(
            months: [],
            generatedDayKey: "2026-09-05",
            typicalCycle: nil,
            typicalPeriod: nil,
            mae: nil,
            maeSamples: 0
        )
        XCTAssertTrue(text.contains("No monthly archives yet"))
        XCTAssertFalse(text.lowercased().contains("fertile"))
    }

    func testThreeMonthWindowHeaderDoesNotLeakForbiddenTerms() {
        let months = (1...5).map { i in
            CycleMonthlyDigest(
                monthKey: String(format: "2026-%02d", i),
                daysLogged: 20,
                bleedingDays: 4,
                cycleStarts: 1
            )
        }
        let text = CycleRhythmReport.clinicianText(
            months: months,
            generatedDayKey: "2026-05-20",
            typicalCycle: 28,
            typicalPeriod: 5,
            mae: 1.0,
            maeSamples: 3,
            windowMonths: 3
        )
        XCTAssertTrue(text.contains("3-MONTH TRACKING SUMMARY"))
        XCTAssertTrue(text.contains("2026-05"))
        XCTAssertFalse(text.contains("2026-01"))
        let lower = text.lowercased()
        for term in CycleRhythmReport.forbiddenClinicianTerms {
            XCTAssertFalse(lower.contains(term), "3-month pack leaked \(term)")
        }
    }
}

final class CycleDiscretionPolicyTests: XCTestCase {

    func testStealthBlanksWatchFields() {
        let fields = CycleDiscretionPolicy.watchFields(
            mode: .stealth,
            phaseRaw: "menstruation",
            dayInCycle: 2,
            daysUntilNext: 26
        )
        XCTAssertNil(fields.phase)
        XCTAssertNil(fields.dayInCycle)
        XCTAssertNil(fields.daysUntilNext)
        XCTAssertNil(fields.lockLine)
    }

    func testKindNeverNamesThePhase() {
        let fields = CycleDiscretionPolicy.watchFields(
            mode: .kind,
            phaseRaw: "fertileWindow",
            dayInCycle: 14,
            daysUntilNext: 14
        )
        XCTAssertNil(fields.phase)
        XCTAssertEqual(fields.lockLine, "Take it easy")
        XCTAssertFalse(fields.lockLine?.lowercased().contains("period") == true)
        XCTAssertFalse(fields.lockLine?.lowercased().contains("fertile") == true)
    }

    func testClinicalPassesThrough() {
        let fields = CycleDiscretionPolicy.watchFields(
            mode: .clinical,
            phaseRaw: "luteal",
            dayInCycle: 22,
            daysUntilNext: 6
        )
        XCTAssertEqual(fields.phase, "luteal")
        XCTAssertEqual(fields.dayInCycle, 22)
        XCTAssertEqual(fields.daysUntilNext, 6)
    }
}

final class CycleGoalCoachTests: XCTestCase {

    func testRunningOnPeriodCapsMilesAndPromisesARebuild() {
        let rx = CycleGoalCoach.prescribe(
            goal: .running,
            phaseRaw: "menstruation",
            isBleeding: true,
            periodFinishedRecently: false,
            preferLighterTraining: true,
            recoveryBias: 0.8,
            highAccuracy: true
        )
        let blob = (rx.headline + rx.volumeLine + rx.intensityLine + rx.returnLine).lowercased()
        XCTAssertTrue(blob.contains("period") || blob.contains("bleed"))
        XCTAssertTrue(rx.volumeLine.lowercased().contains("mile"))
        XCTAssertTrue(rx.intensityLine.lowercased().contains("easy")
                      || rx.intensityLine.lowercased().contains("interval"))
        XCTAssertTrue(rx.returnLine.lowercased().contains("rebuild")
                      || rx.returnLine.lowercased().contains("usual"))
        XCTAssertFalse(blob.contains("fertile"))
        XCTAssertFalse(blob.contains("ovulat"))
    }

    func testRunningAfterPeriodRebuildsTowardNormal() {
        let rx = CycleGoalCoach.prescribe(
            goal: .running,
            phaseRaw: "follicular",
            isBleeding: false,
            periodFinishedRecently: true,
            preferLighterTraining: false,
            recoveryBias: 0.3,
            highAccuracy: false
        )
        XCTAssertTrue(rx.headline.lowercased().contains("finished")
                      || rx.volumeLine.lowercased().contains("rebuild"))
        XCTAssertTrue(rx.volumeLine.lowercased().contains("mile")
                      || rx.returnLine.lowercased().contains("mileage")
                      || rx.returnLine.lowercased().contains("balanced"))
    }

    func testPauseStyleDoesNotPrescribeMilesOnPeriod() {
        let rx = CycleGoalCoach.prescribe(
            goal: .running,
            phaseRaw: "menstruation",
            isBleeding: true,
            periodFinishedRecently: false,
            preferLighterTraining: false,
            recoveryBias: 0.2,
            highAccuracy: false,
            periodStyle: .pause
        )
        let volume = rx.volumeLine.lowercased()
        XCTAssertTrue(volume.contains("walk") || volume.contains("rest"))
        XCTAssertTrue(volume.contains("no run"))
        XCTAssertFalse(volume.contains("2–4") || volume.contains("3–5"))
        XCTAssertTrue(rx.headline.lowercased().contains("walk") || rx.headline.lowercased().contains("rest"))
    }
}

final class CycleVaultTransferTests: XCTestCase {
    func testPassphraseWrapHidesTheChart() throws {
        let plain = Data("cramps on Tuesday".utf8)
        let passphrase = "only-i-know!"
        let boxed = try CycleVaultTransfer.wrap(plain, passphrase: passphrase)
        XCTAssertEqual(boxed.first, CycleVaultTransfer.transferVersion)
        XCTAssertNil(boxed.range(of: Data("cramps".utf8)))
        XCTAssertEqual(try CycleVaultTransfer.unwrap(boxed, passphrase: passphrase), plain)
        XCTAssertThrowsError(try CycleVaultTransfer.unwrap(boxed, passphrase: "wrong-pass"))
        XCTAssertThrowsError(try CycleVaultTransfer.wrap(plain, passphrase: "short"))
        XCTAssertThrowsError(try CycleVaultTransfer.wrap(plain, passphrase: "only-i-know"))
        XCTAssertThrowsError(try CycleVaultTransfer.wrapChart(nil, passphrase: passphrase))
        XCTAssertThrowsError(try CycleVaultTransfer.wrapChart(Data(), passphrase: passphrase))
        var tampered = boxed
        tampered[1] = tampered[1] &+ 1
        XCTAssertThrowsError(try CycleVaultTransfer.unwrap(tampered, passphrase: passphrase))
        XCTAssertFalse(CycleHandoffCopy.watchBleed.localizedCaseInsensitiveContains("fertile"))
        XCTAssertFalse(CycleHandoffCopy.watchBleed.localizedCaseInsensitiveContains("ovulation"))
        XCTAssertTrue(CycleHandoffCopy.moveChart.localizedCaseInsensitiveContains("only you"))
    }

    func testScryptMatchesTheRFC7914EmptyVector() {
        let derived = CycleVaultTransfer.scrypt(
            password: Data(),
            salt: Data(),
            logN: 4,
            r: 1,
            p: 1,
            length: 64
        )
        let expected = Data([
            0x77, 0xd6, 0x57, 0x62, 0x38, 0x65, 0x7b, 0x20,
            0x3b, 0x19, 0xca, 0x42, 0xc1, 0x8a, 0x04, 0x97,
            0xf1, 0x6b, 0x48, 0x44, 0xe3, 0x07, 0x4a, 0xe8,
            0xdf, 0xdf, 0xfa, 0x3f, 0xed, 0xe2, 0x14, 0x42,
            0xfc, 0xd0, 0x06, 0x9d, 0xed, 0x09, 0x48, 0xf8,
            0x32, 0x6a, 0x75, 0x3a, 0x0f, 0xc8, 0x1f, 0x17,
            0xe8, 0xd3, 0xe0, 0xfb, 0x2e, 0x0d, 0x36, 0x28,
            0xcf, 0x35, 0xe2, 0x0c, 0x38, 0xd1, 0x89, 0x06,
        ])
        XCTAssertEqual(derived, expected)
    }

    func testScryptMatchesTheRFC7914PasswordVector() {
        let derived = CycleVaultTransfer.scrypt(
            password: Data("password".utf8),
            salt: Data("NaCl".utf8),
            logN: 10,
            r: 8,
            p: 16,
            length: 64
        )
        let expected = Data([
            0xfd, 0xba, 0xbe, 0x1c, 0x9d, 0x34, 0x72, 0x00,
            0x78, 0x56, 0xe7, 0x19, 0x0d, 0x01, 0xe9, 0xfe,
            0x7c, 0x6a, 0xd7, 0xcb, 0xc8, 0x23, 0x78, 0x30,
            0xe7, 0x73, 0x76, 0x63, 0x4b, 0x37, 0x31, 0x62,
            0x2e, 0xaf, 0x30, 0xd9, 0x2e, 0x22, 0xa3, 0x88,
            0x6f, 0xf1, 0x09, 0x27, 0x9d, 0x98, 0x30, 0xda,
            0xc7, 0x27, 0xaf, 0xb9, 0x4a, 0x83, 0xee, 0x6d,
            0x83, 0x60, 0xcb, 0xdf, 0xa2, 0xcc, 0x06, 0x40,
        ])
        XCTAssertEqual(derived, expected)
    }

    func testScryptMatchesTheHandoffParameters() {
        let derived = CycleVaultTransfer.scrypt(
            password: Data("pleaseletmein".utf8),
            salt: Data("SodiumChloride".utf8),
            logN: CycleVaultTransfer.logN,
            r: CycleVaultTransfer.blockSizeFactor,
            p: CycleVaultTransfer.parallelization,
            length: 64
        )
        let expected = Data([
            0x70, 0x23, 0xbd, 0xcb, 0x3a, 0xfd, 0x73, 0x48,
            0x46, 0x1c, 0x06, 0xcd, 0x81, 0xfd, 0x38, 0xeb,
            0xfd, 0xa8, 0xfb, 0xba, 0x90, 0x4f, 0x8e, 0x3e,
            0xa9, 0xb5, 0x43, 0xf6, 0x54, 0x5d, 0xa1, 0xf2,
            0xd5, 0x43, 0x29, 0x55, 0x61, 0x3f, 0x0f, 0xcf,
            0x62, 0xd4, 0x97, 0x05, 0x24, 0x2a, 0x9a, 0xf9,
            0xe6, 0x1e, 0x85, 0xdc, 0x0d, 0x65, 0x1e, 0x40,
            0xdf, 0xcf, 0x01, 0x7b, 0x45, 0x57, 0x58, 0x87,
        ])
        XCTAssertEqual(derived, expected)
    }
}

final class CycleInviteChannelTests: XCTestCase {

    func testFallbackBodyDoesNotCarryAShareURL() {
        let payload = PartnerInvitePayload(
            shareURL: URL(string: "https://www.icloud.com/share/0abcDEF123456789")!,
            fromDisplayName: "Sam",
            roleRaw: "romantic",
            roleLabel: "Partner",
            expiresAt: Date().addingTimeInterval(3600)
        )
        XCTAssertTrue(payload.iMessageOnly)
        XCTAssertFalse(payload.smsAccessIsValid)
        let body = payload.fallbackMessageBody.lowercased()
        XCTAssertFalse(body.contains("icloud.com"))
        XCTAssertFalse(body.contains("share/"))
        XCTAssertTrue(body.contains("imessage"))
        for term in ["cycle", "period", "menstrual", "fertile"] {
            XCTAssertFalse(body.contains(term), "SMS invalid-path copy leaked \(term)")
        }
    }
}
