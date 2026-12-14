import Foundation

/// How to read a CloudKit zone delete without treating every error as success.
///
/// Codes are `CKError.Code` raw values. They live here so the decision can be
/// tested without a container. 11 is `unknownItem`, 26 is `zoneNotFound`, and
/// 28 is `userDeletedZone`: the card is already gone. Any other code, including
/// a partial failure whose per-item codes were not readable, is a failure.
public enum CycleZoneDelete: Sendable {
    public enum Result: Equatable, Sendable {
        case removed
        case alreadyAbsent
        case failed
    }

    public static let cloudKitErrorDomain = "CKErrorDomain"

    /// `unknownItem`, `zoneNotFound`, `userDeletedZone`.
    public static let absentCodes: Set<Int> = [11, 26, 28]

    public static func classify(domain: String, code: Int, partialCodes: [Int]) -> Result {
        guard domain == cloudKitErrorDomain else { return .failed }
        let codes = partialCodes.isEmpty ? [code] : partialCodes
        if codes.allSatisfy(absentCodes.contains) {
            return .alreadyAbsent
        }
        return .failed
    }
}
