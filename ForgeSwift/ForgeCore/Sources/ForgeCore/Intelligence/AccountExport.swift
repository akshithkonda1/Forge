import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A copy of the account the person can read, or take with them when they leave.
///
/// `transparency` is a view of the same facts and does not delete anything.
/// `departure` is the account-deletion export: after the file is saved, Forge
/// deletes the account. Coming back starts a new profile.
public struct AccountExportArchive: Codable, Equatable, Sendable {
    public static let schemaVersion = 1
    /// Longest a departure link may live. The first download ends it sooner.
    public static let linkLifetimeSeconds = 30 * 24 * 60 * 60

    public enum Purpose: String, Codable, Sendable {
        case transparency
        case departure
    }

    public struct Learning: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var text: String
        public var dayKey: String
        public var domain: String

        public init(id: String, text: String, dayKey: String, domain: String) {
            self.id = id
            self.text = text
            self.dayKey = dayKey
            self.domain = domain
        }
    }

    public struct Night: Codable, Equatable, Sendable, Identifiable {
        public var id: String { dayKey }
        public var dayKey: String
        public var totalMinutes: Int

        public init(dayKey: String, totalMinutes: Int) {
            self.dayKey = dayKey
            self.totalMinutes = totalMinutes
        }
    }

    public struct Workout: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var dayKey: String
        public var name: String
        public var durationMinutes: Int

        public init(id: String, dayKey: String, name: String, durationMinutes: Int) {
            self.id = id
            self.dayKey = dayKey
            self.name = name
            self.durationMinutes = durationMinutes
        }
    }

    public struct CycleDay: Codable, Equatable, Sendable, Identifiable {
        public var id: String { dayKey }
        public var dayKey: String
        public var flow: String
        public var note: String?

        public init(dayKey: String, flow: String, note: String?) {
            self.dayKey = dayKey
            self.flow = flow
            self.note = note
        }
    }

    public struct Health: Codable, Equatable, Sendable {
        public var nights: [Night]
        public var workouts: [Workout]
        public var cycleDays: [CycleDay]
        public var steps: Int?
        public var sleepMinutes: Int?

        public init(
            nights: [Night] = [],
            workouts: [Workout] = [],
            cycleDays: [CycleDay] = [],
            steps: Int? = nil,
            sleepMinutes: Int? = nil
        ) {
            self.nights = nights
            self.workouts = workouts
            self.cycleDays = cycleDays
            self.steps = steps
            self.sleepMinutes = sleepMinutes
        }

        public var isEmpty: Bool {
            nights.isEmpty && workouts.isEmpty && cycleDays.isEmpty && steps == nil && sleepMinutes == nil
        }
    }

    public var schemaVersion: Int
    public var purpose: Purpose
    public var exportedAt: Date
    /// Inclusive last day in the file. Nothing after the membership end.
    public var membershipThroughDay: String
    public var profileName: String
    public var learnings: [Learning]
    public var health: Health

    public init(
        schemaVersion: Int = AccountExportArchive.schemaVersion,
        purpose: Purpose,
        exportedAt: Date,
        membershipThroughDay: String,
        profileName: String,
        learnings: [Learning],
        health: Health
    ) {
        self.schemaVersion = schemaVersion
        self.purpose = purpose
        self.exportedAt = exportedAt
        self.membershipThroughDay = membershipThroughDay
        self.profileName = profileName
        self.learnings = learnings
        self.health = health
    }

    /// Drops learnings and health rows after `day`. Order is oldest first.
    public func through(_ day: String) -> AccountExportArchive {
        var copy = self
        copy.membershipThroughDay = day
        copy.learnings = learnings
            .filter { $0.dayKey <= day }
            .sorted { ($0.dayKey, $0.text) < ($1.dayKey, $1.text) }
        copy.health.nights = health.nights.filter { $0.dayKey <= day }.sorted { $0.dayKey < $1.dayKey }
        copy.health.workouts = health.workouts.filter { $0.dayKey <= day }.sorted { $0.dayKey < $1.dayKey }
        copy.health.cycleDays = health.cycleDays.filter { $0.dayKey <= day }.sorted { $0.dayKey < $1.dayKey }
        return copy
    }
}

public enum AccountExportDay {
    public static func key(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Last day included in the file. An open membership includes through today.
    /// An ended membership stops on its end date, even if today is later.
    public static func throughDay(membershipEndsOn: String?, today: String) -> String {
        guard let end = membershipEndsOn?.trimmingCharacters(in: .whitespacesAndNewlines),
              end.count == 10 else {
            return today
        }
        return min(today, end)
    }

    public static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let day = String(trimmed.prefix(10))
        let parts = day.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2 else {
            return nil
        }
        return day
    }
}

public enum AccountExportDelivery {
    /// The account is erased only after a departure file has actually been saved.
    public static func shouldEraseAccount(purpose: AccountExportArchive.Purpose, fileDelivered: Bool) -> Bool {
        purpose == .departure && fileDelivered
    }
}

public enum AccountExportPassphrase {
    public static func make(bytes: Data = randomBytes()) -> String {
        let hex = CycleReportCrypto.hex(bytes)
        var groups: [String] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 4, limitedBy: hex.endIndex) ?? hex.endIndex
            groups.append(String(hex[index..<next]))
            index = next
        }
        return groups.joined(separator: "-")
    }

    public static func randomBytes(count: Int = 20) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        for i in bytes.indices {
            bytes[i] = UInt8.random(in: .min ... .max)
        }
        return Data(bytes)
    }
}

public struct AccountExportSealed: Codable, Equatable, Sendable {
    public static let kind = "forge-account-export"
    public var schemaVersion: Int
    public var kind: String
    public var salt: String
    public var box: String

    public init(schemaVersion: Int = 1, kind: String = AccountExportSealed.kind, salt: String, box: String) {
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.salt = salt
        self.box = box
    }

    /// The file the person saves. An encode failure throws instead of handing
    /// back empty bytes that could be treated as a delivered export.
    public func encodedFile() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard !data.isEmpty else { throw AccountExportCryptoError.sealFailed }
        return data
    }
}

public enum AccountExportCryptoError: Error, Equatable, Sendable {
    case emptyPassphrase
    case sealFailed
    case badSeal
    case cryptoUnavailable
}

public enum AccountExportCrypto {
    public static func seal(_ archive: AccountExportArchive, passphrase: String) throws -> AccountExportSealed {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AccountExportCryptoError.emptyPassphrase }
        let plaintext = try JSONEncoder().encode(archive)
        #if canImport(CryptoKit)
        let salt = AccountExportPassphrase.randomBytes(count: 16)
        let key = deriveKey(passphrase: trimmed, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else { throw AccountExportCryptoError.sealFailed }
        return AccountExportSealed(
            salt: CycleReportCrypto.hex(salt),
            box: CycleReportCrypto.hex(combined)
        )
        #else
        throw AccountExportCryptoError.cryptoUnavailable
        #endif
    }

    public static func open(_ sealed: AccountExportSealed, passphrase: String) throws -> AccountExportArchive {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AccountExportCryptoError.emptyPassphrase }
        guard sealed.kind == AccountExportSealed.kind else { throw AccountExportCryptoError.badSeal }
        #if canImport(CryptoKit)
        guard let salt = CycleReportCrypto.unhex(sealed.salt),
              let combined = CycleReportCrypto.unhex(sealed.box) else {
            throw AccountExportCryptoError.badSeal
        }
        let key = deriveKey(passphrase: trimmed, salt: salt)
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(box, using: key)
        return try JSONDecoder().decode(AccountExportArchive.self, from: plaintext)
        #else
        throw AccountExportCryptoError.cryptoUnavailable
        #endif
    }

    #if canImport(CryptoKit)
    private static func deriveKey(passphrase: String, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(passphrase.utf8)),
            salt: salt,
            info: Data("forge.account-export.v1".utf8),
            outputByteCount: 32
        )
    }
    #endif
}
