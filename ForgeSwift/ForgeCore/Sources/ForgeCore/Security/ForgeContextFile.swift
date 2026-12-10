import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(CommonCrypto)
import CommonCrypto
#endif

// MARK: - Context file

/// A portable copy of everything Forge keeps on this iPhone. "Delete local
/// data" can write one before it erases; import reads it back and replaces
/// what is on the phone.
///
/// One JSON document with three layers:
/// - `summary`: plain language any AI model can take as context about the
///   person, the way one assistant hands context to another.
/// - `readable`: the same data as structured JSON.
/// - `restore`: the exact bytes Forge writes back on import.
///
/// Sign-in credentials are never in it. It is only as private as where it is
/// kept, so `ForgeContextCrypto.lock` can password-protect it, and the 30-day
/// link always encrypts it on the phone first.
public struct ForgeContextFile: Codable, Equatable, Sendable {
    public static let formatName = "forge.context"
    public static let currentVersion = 1
    public static let aboutText =
        "Forge context file. `summary` describes this person in plain language for any AI model to use as context. "
        + "`readable` holds the same data as JSON. `restore` is for the Forge app's import and holds no sign-in credentials. "
        + "It includes health information: keep it private."

    public var format: String
    public var version: Int
    public var createdAt: Date
    public var appVersion: String
    public var about: String
    public var summary: String
    public var readable: ForgeContextJSON
    public var restore: Restore

    public struct Restore: Codable, Equatable, Sendable {
        /// Binary property list of Forge's own settings (`UserDefaults`).
        public var defaults: Data
        /// Binary property list of the settings shared with the widget and Watch.
        public var sharedDefaults: Data
        /// Keychain service → account → value. Credentials are left out.
        public var keychain: [String: [String: Data]]
        /// Path under Application Support → file bytes.
        public var files: [String: Data]

        public init(
            defaults: Data = Data(),
            sharedDefaults: Data = Data(),
            keychain: [String: [String: Data]] = [:],
            files: [String: Data] = [:]
        ) {
            self.defaults = defaults
            self.sharedDefaults = sharedDefaults
            self.keychain = keychain
            self.files = files
        }
    }

    public init(
        createdAt: Date,
        appVersion: String,
        summary: String,
        readable: ForgeContextJSON,
        restore: Restore
    ) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.about = Self.aboutText
        self.summary = summary
        self.readable = readable
        self.restore = restore
    }

    public func encoded() throws -> Data {
        try Self.encoder().encode(self)
    }

    /// Decodes a plain (unlocked) context file and checks it is one Forge can import.
    public static func decode(_ data: Data) throws -> ForgeContextFile {
        let head = try? JSONDecoder().decode(Header.self, from: data)
        guard let head, head.format == formatName else {
            if head?.format == ForgeContextLockedFile.formatName {
                throw ForgeContextCryptoError.locked
            }
            throw ForgeContextCryptoError.notAContextFile
        }
        guard head.version <= currentVersion else {
            throw ForgeContextCryptoError.unsupportedVersion(head.version)
        }
        return try decoder().decode(ForgeContextFile.self, from: data)
    }

    /// "Forge-context-2026-12-10.json", or "-locked" before the extension.
    public static func suggestedFileName(createdAt: Date, locked: Bool, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: createdAt)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "Forge-context-\(day)\(locked ? "-locked" : "").json"
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.dataDecodingStrategy = .base64
        return decoder
    }

    struct Header: Decodable {
        var format: String
        var version: Int
    }
}

// MARK: - JSON value

/// Any JSON value, for the `readable` layer.
public indirect enum ForgeContextJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ForgeContextJSON])
    case object([String: ForgeContextJSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([ForgeContextJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: ForgeContextJSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Converts a property-list or `JSONSerialization` value. `Data` that holds
    /// JSON (how most Forge stores save their models) is parsed so it reads as
    /// structure; other bytes are noted by size, since `restore` keeps them.
    public static func from(_ value: Any) -> ForgeContextJSON {
        switch value {
        case is NSNull:
            return .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.doubleValue)
        case let string as String:
            return .string(string)
        case let date as Date:
            return .string(ISO8601DateFormatter().string(from: date))
        case let data as Data:
            if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                return from(object)
            }
            if let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
               !(object is Data) {
                return from(object)
            }
            return .string("<\(data.count) bytes of binary data>")
        case let array as [Any]:
            return .array(array.map { from($0) })
        case let dictionary as [String: Any]:
            return .object(dictionary.mapValues { from($0) })
        default:
            return .string(String(describing: value))
        }
    }
}

// MARK: - Password lock

/// A password-protected context file. Still JSON, so whoever opens it can see
/// what it is, but only Forge with the password can read the contents.
public struct ForgeContextLockedFile: Codable, Equatable, Sendable {
    public static let formatName = "forge.context.locked"
    public static let currentVersion = 1
    public static let aboutText =
        "Password-protected Forge context file. Open it in Forge and enter the password to import it."

    public var format: String
    public var version: Int
    public var about: String
    public var kdf: String
    public var iterations: Int
    public var salt: Data
    public var cipher: String
    /// AES-GCM combined box: nonce, ciphertext, tag.
    public var ciphertext: Data
}

public enum ForgeContextCryptoError: Error, Equatable {
    case cryptoUnavailable
    case emptyPassword
    case wrongPasswordOrDamaged
    case notAContextFile
    case locked
    case unsupportedVersion(Int)
    case keyDerivationFailed
}

public enum ForgeContextCrypto: Sendable {
    /// OWASP's 2023 floor for PBKDF2-HMAC-SHA256.
    public static let defaultIterations = 600_000
    public static let kdfName = "PBKDF2-HMAC-SHA256"
    public static let cipherName = "AES-256-GCM"

    /// Wraps a context file (or any bytes) in a password-protected file.
    public static func lock(
        _ plaintext: Data,
        password: String,
        iterations: Int = defaultIterations
    ) throws -> Data {
        #if canImport(CryptoKit) && canImport(CommonCrypto)
        let salt = randomBytes(16)
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let sealed = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key))
        guard let combined = sealed.combined else { throw ForgeContextCryptoError.cryptoUnavailable }
        let locked = ForgeContextLockedFile(
            format: ForgeContextLockedFile.formatName,
            version: ForgeContextLockedFile.currentVersion,
            about: ForgeContextLockedFile.aboutText,
            kdf: kdfName,
            iterations: iterations,
            salt: salt,
            cipher: cipherName,
            ciphertext: combined
        )
        return try ForgeContextFile.encoder().encode(locked)
        #else
        throw ForgeContextCryptoError.cryptoUnavailable
        #endif
    }

    /// Opens a password-protected file. A wrong password and a damaged file
    /// are the same error: AES-GCM can't tell them apart, and neither should we.
    public static func unlock(_ data: Data, password: String) throws -> Data {
        #if canImport(CryptoKit) && canImport(CommonCrypto)
        guard let locked = try? ForgeContextFile.decoder().decode(ForgeContextLockedFile.self, from: data),
              locked.format == ForgeContextLockedFile.formatName else {
            throw ForgeContextCryptoError.notAContextFile
        }
        guard locked.version <= ForgeContextLockedFile.currentVersion else {
            throw ForgeContextCryptoError.unsupportedVersion(locked.version)
        }
        guard locked.kdf == kdfName, locked.cipher == cipherName, locked.iterations > 0 else {
            throw ForgeContextCryptoError.notAContextFile
        }
        let key = try deriveKey(password: password, salt: locked.salt, iterations: locked.iterations)
        do {
            let box = try AES.GCM.SealedBox(combined: locked.ciphertext)
            return try AES.GCM.open(box, using: SymmetricKey(data: key))
        } catch {
            throw ForgeContextCryptoError.wrongPasswordOrDamaged
        }
        #else
        throw ForgeContextCryptoError.cryptoUnavailable
        #endif
    }

    public static func isLocked(_ data: Data) -> Bool {
        (try? JSONDecoder().decode(ForgeContextFile.Header.self, from: data))?.format
            == ForgeContextLockedFile.formatName
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> Data {
        let normalized = Data(password.precomposedStringWithCanonicalMapping.utf8)
        guard !normalized.isEmpty else { throw ForgeContextCryptoError.emptyPassword }
        #if canImport(CommonCrypto)
        var derived = Data(count: 32)
        let status = derived.withUnsafeMutableBytes { derivedBytes in
            salt.withUnsafeBytes { saltBytes in
                normalized.withUnsafeBytes { passwordBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: CChar.self),
                        normalized.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(clamping: iterations),
                        derivedBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        32
                    )
                }
            }
        }
        guard status == Int32(kCCSuccess) else { throw ForgeContextCryptoError.keyDerivationFailed }
        return derived
        #else
        throw ForgeContextCryptoError.cryptoUnavailable
        #endif
    }

    static func randomBytes(_ count: Int) -> Data {
        #if canImport(CryptoKit)
        let key = SymmetricKey(size: SymmetricKeySize(bitCount: count * 8))
        return key.withUnsafeBytes { Data($0) }
        #else
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max) })
        #endif
    }
}

// MARK: - 30-day link

/// A 30-day context link. The file is encrypted on the phone with a random
/// key (`CycleReportCrypto`, the same scheme as the Cycle report link). The
/// key and nonce ride in the URL fragment (`#k=…&n=…`), which browsers never
/// send to a server, so Forge's backend only ever stores ciphertext.
///
/// Two shapes are accepted:
/// - `https://<api>/context/link/<id>#k=…&n=…`, the link people share;
/// - `forge://context/import?link=<https link>#k=…&n=…`, which the link's
///   web page opens so the key goes straight into the app.
public struct ForgeContextLink: Equatable, Sendable {
    public var id: String
    public var keyHex: String
    public var nonceHex: String
    /// `https://<api>/context/link/<id>`, without the fragment.
    public var pageURL: URL

    /// Where the encrypted file downloads from.
    public var fileURL: URL { pageURL.appendingPathComponent("file") }

    /// The link to show and share, with the key in the fragment.
    public var shareURL: URL {
        var parts = URLComponents(url: pageURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        parts.fragment = "k=\(keyHex)&n=\(nonceHex)"
        return parts.url ?? pageURL
    }

    public init(id: String, keyHex: String, nonceHex: String, pageURL: URL) {
        self.id = id
        self.keyHex = keyHex
        self.nonceHex = nonceHex
        self.pageURL = pageURL
    }

    /// `allowedHost`: the Forge API host. A link to any other host is refused,
    /// so a crafted link can't make the app fetch from somewhere else.
    public static func parse(_ url: URL, allowedHost: String?) -> ForgeContextLink? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let fragment = parts.fragment ?? ""
        if parts.scheme?.lowercased() == "forge" {
            guard parts.host?.lowercased() == "context", parts.path == "/import",
                  let inner = parts.queryItems?.first(where: { $0.name == "link" })?.value,
                  let innerURL = URL(string: inner),
                  var innerParts = URLComponents(url: innerURL, resolvingAgainstBaseURL: false) else {
                return nil
            }
            innerParts.fragment = fragment
            guard let rebuilt = innerParts.url else { return nil }
            return parseHTTPS(rebuilt, allowedHost: allowedHost)
        }
        return parseHTTPS(url, allowedHost: allowedHost)
    }

    private static func parseHTTPS(_ url: URL, allowedHost: String?) -> ForgeContextLink? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        if let allowedHost, host != allowedHost.lowercased() { return nil }
        let components = parts.path.split(separator: "/").map(String.init)
        guard components.count >= 3,
              components[components.count - 3] == "context",
              components[components.count - 2] == "link" else { return nil }
        let id = components[components.count - 1]
        guard isLinkID(id) else { return nil }
        var fields: [String: String] = [:]
        for pair in (parts.fragment ?? "").split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { fields[kv[0]] = kv[1] }
        }
        guard let key = fields["k"], let nonce = fields["n"],
              key.count == 64, CycleReportCrypto.unhex(key) != nil,
              nonce.count == 24, CycleReportCrypto.unhex(nonce) != nil else { return nil }
        parts.fragment = nil
        parts.query = nil
        guard let page = parts.url else { return nil }
        return ForgeContextLink(id: id, keyHex: key.lowercased(), nonceHex: nonce.lowercased(), pageURL: page)
    }

    /// 32 lowercase hex characters: the 128-bit id the backend mints.
    public static func isLinkID(_ id: String) -> Bool {
        let hex = Set("0123456789abcdef")
        return id.count == 32 && id.allSatisfy { hex.contains($0) }
    }
}
