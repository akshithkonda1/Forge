import CryptoKit
import Foundation

/// Keychain-wrapped encrypted archive for reproductive data.
///
/// The wrapping key lives in a `SecureStore` (`ThisDeviceOnly` on device).
/// Ciphertext lives in its own directory — never in `UserDefaults`, never on
/// Forge servers. Monthly boxes are a rolling 12-month clinician archive.
public enum CycleVaultError: Error, Equatable {
    case missingWrappingKey
    case cryptoFailed
    case ioFailed
    case invalidBox
}

public final class CycleVault {

    public static let wrappingKeyAccount = "forge.cycle.vault.wrappingKey.v1"
    public static let liveFileName = "live.box"
    public static let monthsDirectoryName = "months"
    public static let retainedMonths = 12
    /// AES-256-GCM. The wrapping key stays in the Keychain (`ThisDeviceOnly`).
    public static let algorithm = "AES-256-GCM"
    public static let keyBits = 256
    /// Box layout: this byte, then CryptoKit combined (12-byte nonce || ciphertext || 16-byte tag).
    public static let boxVersion: UInt8 = 1

    public let rootDirectory: URL
    private let secureStore: SecureStore
    private let fileManager: FileManager

    public init(
        secureStore: SecureStore,
        rootDirectory: URL,
        fileManager: FileManager = .default
    ) {
        self.secureStore = secureStore
        self.rootDirectory = rootDirectory
        self.fileManager = fileManager
    }

    public static func defaultRoot(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("ForgeCycleVault", isDirectory: true)
    }

    public var liveURL: URL {
        rootDirectory.appendingPathComponent(Self.liveFileName)
    }

    public var monthsDirectory: URL {
        rootDirectory.appendingPathComponent(Self.monthsDirectoryName, isDirectory: true)
    }

    public var hasLiveBox: Bool {
        fileManager.fileExists(atPath: liveURL.path)
    }

    // MARK: Live state

    public func writeLive(_ plaintext: Data) throws {
        try ensureDirectories()
        try writeProtected(try seal(plaintext), to: liveURL)
    }

    public func readLive() throws -> Data? {
        guard fileManager.fileExists(atPath: liveURL.path) else { return nil }
        let boxed = try Data(contentsOf: liveURL)
        return try open(boxed)
    }

    // MARK: Monthly archive

    public static func monthKey(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let c = calendar.dayKeyCalendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    public func writeMonth(_ monthKey: String, plaintext: Data) throws {
        try ensureDirectories()
        let url = monthURL(monthKey)
        try writeProtected(try seal(plaintext), to: url)
        try purgeExpiredMonths()
    }

    public func readMonth(_ monthKey: String) throws -> Data? {
        let url = monthURL(monthKey)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try open(try Data(contentsOf: url))
    }

    public func monthKeys() throws -> [String] {
        try ensureDirectories()
        let urls = (try? fileManager.contentsOfDirectory(
            at: monthsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        return urls
            .filter { $0.pathExtension == "box" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    public func readRecentMonths(limit: Int = CycleVault.retainedMonths) throws -> [(key: String, data: Data)] {
        let keys = try monthKeys().suffix(limit)
        var out: [(String, Data)] = []
        for key in keys {
            if let data = try readMonth(key) {
                out.append((key, data))
            }
        }
        return out
    }

    public func purgeExpiredMonths(keeping: Int = CycleVault.retainedMonths) throws {
        let keys = try monthKeys()
        guard keys.count > keeping else { return }
        for key in keys.dropLast(keeping) {
            try? fileManager.removeItem(at: monthURL(key))
        }
    }

    /// Owner wipe of the 12-month clinician pack. Live state is left intact.
    public func purgeMonths() throws {
        if fileManager.fileExists(atPath: monthsDirectory.path) {
            try fileManager.removeItem(at: monthsDirectory)
        }
        try ensureDirectories()
    }

    // MARK: Wipe

    public func wipe() throws {
        if fileManager.fileExists(atPath: rootDirectory.path) {
            try fileManager.removeItem(at: rootDirectory)
        }
        try secureStore.remove(Self.wrappingKeyAccount)
    }

    // MARK: Key

    public func wrappingKey() throws -> Data {
        if let existing = try secureStore.data(forKey: Self.wrappingKeyAccount),
           existing.count == 32 {
            return existing
        }
        let fresh = SymmetricKey(size: .bits256)
        let data = fresh.withUnsafeBytes { Data($0) }
        try secureStore.set(data, forKey: Self.wrappingKeyAccount)
        return data
    }

    // MARK: Crypto

    func seal(_ plaintext: Data) throws -> Data {
        let key = SymmetricKey(data: try wrappingKey())
        let sealed: AES.GCM.SealedBox
        do {
            sealed = try AES.GCM.seal(plaintext, using: key)
        } catch {
            throw CycleVaultError.cryptoFailed
        }
        guard let combined = sealed.combined else { throw CycleVaultError.cryptoFailed }
        var out = Data([Self.boxVersion])
        out.append(combined)
        return out
    }

    func open(_ boxed: Data) throws -> Data {
        guard boxed.count > 1, boxed[0] == Self.boxVersion else {
            throw CycleVaultError.invalidBox
        }
        let combined = boxed.dropFirst()
        let key = SymmetricKey(data: try wrappingKey())
        do {
            let box = try AES.GCM.SealedBox(combined: Data(combined))
            return try AES.GCM.open(box, using: key)
        } catch {
            throw CycleVaultError.cryptoFailed
        }
    }

    // MARK: Files

    private func monthURL(_ key: String) -> URL {
        monthsDirectory.appendingPathComponent("\(key).box")
    }

    private func ensureDirectories() throws {
        try fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: monthsDirectory, withIntermediateDirectories: true)
        // Cycle ciphertext is health information. Keep it out of iCloud backup.
        excludeFromBackup(rootDirectory)
        excludeFromBackup(monthsDirectory)
    }

    private func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var copy = url
        try? copy.setResourceValues(values)
    }

    private func writeProtected(_ data: Data, to url: URL) throws {
        #if os(iOS) || os(watchOS) || os(tvOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}

/// Wave 4. The warmest voice: handing the chart to the owner, not to a server.
public enum CycleHandoffCopy {
    public static let moveChart = "This file is your chart, locked with a passphrase only you know. Type that same passphrase on the other iPhone. We never see the file, and we never see the passphrase."
    public static let watchBleed = "Tap if you're bleeding. Your iPhone will remember it. This watch only marks bleeding."
}

/// A chart the owner carries to another iPhone. The passphrase never leaves their hands.
///
/// The wrapping key is scrypt (RFC 7914), not HKDF. scrypt mixes the passphrase
/// through a large memory buffer, so an offline guess cannot run at hash speed.
public enum CycleVaultTransfer {
    /// Distinct from the on-device vault box (`CycleVault.boxVersion` is 1).
    public static let transferVersion: UInt8 = 2
    public static let minimumPassphraseLength = 12
    /// 2^14, r=8, p=1. About 16 MiB of mixing memory.
    public static let logN = 14
    public static let blockSizeFactor = 8
    public static let parallelization = 1
    private static let saltLength = 16

    public static func wrap(_ plaintext: Data, passphrase: String) throws -> Data {
        let trimmed = try requirePassphrase(passphrase)
        var generator = SystemRandomNumberGenerator()
        let salt = Data((0..<saltLength).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let key = derivedKey(passphrase: trimmed, salt: salt, logN: logN, r: blockSizeFactor, p: parallelization)
        let sealed: AES.GCM.SealedBox
        do {
            sealed = try AES.GCM.seal(plaintext, using: key)
        } catch {
            throw CycleVaultError.cryptoFailed
        }
        guard let combined = sealed.combined else { throw CycleVaultError.cryptoFailed }
        var out = Data([transferVersion, UInt8(logN), UInt8(blockSizeFactor), UInt8(parallelization)])
        out.append(salt)
        out.append(combined)
        return out
    }

    /// A chart file. Empty plaintext is refused so a missing vault is not sealed and shared as if it were the chart.
    public static func wrapChart(_ plaintext: Data?, passphrase: String) throws -> Data {
        guard let plaintext, !plaintext.isEmpty else { throw CycleVaultError.ioFailed }
        return try wrap(plaintext, passphrase: passphrase)
    }

    public static func unwrap(_ boxed: Data, passphrase: String) throws -> Data {
        let trimmed = try requirePassphrase(passphrase)
        // Cost parameters are pinned. A file can ask for a huge scrypt buffer, and this refuses that.
        guard boxed.count > 4 + saltLength,
              boxed[0] == transferVersion,
              boxed[1] == UInt8(logN),
              boxed[2] == UInt8(blockSizeFactor),
              boxed[3] == UInt8(parallelization) else {
            throw CycleVaultError.invalidBox
        }
        let salt = boxed.subdata(in: 4..<(4 + saltLength))
        let combined = boxed.subdata(in: (4 + saltLength)..<boxed.count)
        let key = derivedKey(
            passphrase: trimmed,
            salt: salt,
            logN: logN,
            r: blockSizeFactor,
            p: parallelization
        )
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw CycleVaultError.cryptoFailed
        }
    }

    public static func writeTransferFile(_ boxed: Data, to url: URL) throws {
        #if os(iOS) || os(watchOS) || os(tvOS)
        try boxed.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try boxed.write(to: url, options: .atomic)
        #endif
    }

    public static func removeTransferFile(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// RFC 7914 scrypt. Exposed so a known-answer test can pin the KDF.
    static func scrypt(password: Data, salt: Data, logN: Int, r: Int, p: Int, length: Int) -> Data {
        let n = 1 << logN
        let blockLength = 128 * r
        var buffer = pbkdf2SHA256(password: password, salt: salt, iterations: 1, length: p * blockLength)
        for index in 0..<p {
            let start = index * blockLength
            var block = Array(buffer[start..<(start + blockLength)])
            block = romix(block, n: n, r: r)
            buffer.replaceSubrange(start..<(start + blockLength), with: block)
        }
        return pbkdf2SHA256(password: password, salt: Data(buffer), iterations: 1, length: length)
    }

    private static func requirePassphrase(_ passphrase: String) throws -> String {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumPassphraseLength else { throw CycleVaultError.cryptoFailed }
        return trimmed
    }

    private static func derivedKey(passphrase: String, salt: Data, logN: Int, r: Int, p: Int) -> SymmetricKey {
        let bytes = scrypt(
            password: Data(passphrase.utf8),
            salt: salt,
            logN: logN,
            r: r,
            p: p,
            length: 32
        )
        return SymmetricKey(data: bytes)
    }

    private static func pbkdf2SHA256(password: Data, salt: Data, iterations: Int, length: Int) -> Data {
        let key = SymmetricKey(data: password)
        let blocks = (length + 31) / 32
        var out = Data()
        out.reserveCapacity(blocks * 32)
        for block in 1...blocks {
            var material = salt
            var counter = UInt32(block).bigEndian
            withUnsafeBytes(of: &counter) { material.append(contentsOf: $0) }
            var u = Data(HMAC<SHA256>.authenticationCode(for: material, using: key))
            var t = [UInt8](u)
            if iterations > 1 {
                for _ in 1..<iterations {
                    u = Data(HMAC<SHA256>.authenticationCode(for: u, using: key))
                    for index in t.indices {
                        t[index] ^= u[index]
                    }
                }
            }
            out.append(contentsOf: t)
        }
        return out.prefix(length)
    }

    private static func romix(_ block: [UInt8], n: Int, r: Int) -> [UInt8] {
        var x = block
        var memory = [[UInt8]]()
        memory.reserveCapacity(n)
        for _ in 0..<n {
            memory.append(x)
            x = blockMix(x, r: r)
        }
        for _ in 0..<n {
            let j = integerify(x, mod: n)
            x = blockMix(xorBytes(x, memory[j]), r: r)
        }
        return x
    }

    private static func blockMix(_ block: [UInt8], r: Int) -> [UInt8] {
        let chunks = 2 * r
        var x = Array(block[(chunks - 1) * 64..<chunks * 64])
        var mixed = [[UInt8]]()
        mixed.reserveCapacity(chunks)
        for index in 0..<chunks {
            let piece = Array(block[index * 64..<(index + 1) * 64])
            x = salsa20_8(xorBytes(x, piece))
            mixed.append(x)
        }
        var out = [UInt8]()
        out.reserveCapacity(block.count)
        for index in stride(from: 0, to: chunks, by: 2) {
            out.append(contentsOf: mixed[index])
        }
        for index in stride(from: 1, to: chunks, by: 2) {
            out.append(contentsOf: mixed[index])
        }
        return out
    }

    /// Least-significant bytes of the last 64-byte chunk, as a little-endian integer, mod N.
    private static func integerify(_ block: [UInt8], mod n: Int) -> Int {
        let start = block.count - 64
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(block[start + index]) << (8 * UInt64(index))
        }
        return Int(value % UInt64(n))
    }

    private static func salsa20_8(_ input: [UInt8]) -> [UInt8] {
        var words = [UInt32](repeating: 0, count: 16)
        for index in 0..<16 {
            let offset = index * 4
            words[index] = UInt32(input[offset])
                | (UInt32(input[offset + 1]) << 8)
                | (UInt32(input[offset + 2]) << 16)
                | (UInt32(input[offset + 3]) << 24)
        }
        let original = words
        func rotl(_ value: UInt32, _ bits: UInt32) -> UInt32 {
            (value << bits) | (value >> (32 - bits))
        }
        for _ in 0..<4 {
            words[4] ^= rotl(words[0] &+ words[12], 7)
            words[8] ^= rotl(words[4] &+ words[0], 9)
            words[12] ^= rotl(words[8] &+ words[4], 13)
            words[0] ^= rotl(words[12] &+ words[8], 18)
            words[9] ^= rotl(words[5] &+ words[1], 7)
            words[13] ^= rotl(words[9] &+ words[5], 9)
            words[1] ^= rotl(words[13] &+ words[9], 13)
            words[5] ^= rotl(words[1] &+ words[13], 18)
            words[14] ^= rotl(words[10] &+ words[6], 7)
            words[2] ^= rotl(words[14] &+ words[10], 9)
            words[6] ^= rotl(words[2] &+ words[14], 13)
            words[10] ^= rotl(words[6] &+ words[2], 18)
            words[3] ^= rotl(words[15] &+ words[11], 7)
            words[7] ^= rotl(words[3] &+ words[15], 9)
            words[11] ^= rotl(words[7] &+ words[3], 13)
            words[15] ^= rotl(words[11] &+ words[7], 18)
            words[1] ^= rotl(words[0] &+ words[3], 7)
            words[2] ^= rotl(words[1] &+ words[0], 9)
            words[3] ^= rotl(words[2] &+ words[1], 13)
            words[0] ^= rotl(words[3] &+ words[2], 18)
            words[6] ^= rotl(words[5] &+ words[4], 7)
            words[7] ^= rotl(words[6] &+ words[5], 9)
            words[4] ^= rotl(words[7] &+ words[6], 13)
            words[5] ^= rotl(words[4] &+ words[7], 18)
            words[11] ^= rotl(words[10] &+ words[9], 7)
            words[8] ^= rotl(words[11] &+ words[10], 9)
            words[9] ^= rotl(words[8] &+ words[11], 13)
            words[10] ^= rotl(words[9] &+ words[8], 18)
            words[12] ^= rotl(words[15] &+ words[14], 7)
            words[13] ^= rotl(words[12] &+ words[15], 9)
            words[14] ^= rotl(words[13] &+ words[12], 13)
            words[15] ^= rotl(words[14] &+ words[13], 18)
        }
        var out = [UInt8](repeating: 0, count: 64)
        for index in 0..<16 {
            let sum = words[index] &+ original[index]
            let offset = index * 4
            out[offset] = UInt8(sum & 0xff)
            out[offset + 1] = UInt8((sum >> 8) & 0xff)
            out[offset + 2] = UInt8((sum >> 16) & 0xff)
            out[offset + 3] = UInt8((sum >> 24) & 0xff)
        }
        return out
    }

    private static func xorBytes(_ left: [UInt8], _ right: [UInt8]) -> [UInt8] {
        zip(left, right).map { $0 ^ $1 }
    }
}
