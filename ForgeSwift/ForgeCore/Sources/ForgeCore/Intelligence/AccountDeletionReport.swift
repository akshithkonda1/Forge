import Foundation

/// Whether the app may tell the person their account is gone.
///
/// Any remaining piece — remote ciphertext, the profile, health rows, chat,
/// cycle logs, or a saved profile blob — means the deletion is not finished.
public enum AccountDeletionReport: Sendable {
    public struct Residue: Equatable, Sendable {
        public var remoteCiphertextRemains: Bool
        public var profileRemains: Bool
        public var healthRemains: Bool
        public var chatRemains: Bool
        public var cycleRemains: Bool
        public var persistedProfileRemains: Bool

        public init(
            remoteCiphertextRemains: Bool,
            profileRemains: Bool,
            healthRemains: Bool,
            chatRemains: Bool,
            cycleRemains: Bool,
            persistedProfileRemains: Bool
        ) {
            self.remoteCiphertextRemains = remoteCiphertextRemains
            self.profileRemains = profileRemains
            self.healthRemains = healthRemains
            self.chatRemains = chatRemains
            self.cycleRemains = cycleRemains
            self.persistedProfileRemains = persistedProfileRemains
        }

        public static let clear = Residue(
            remoteCiphertextRemains: false,
            profileRemains: false,
            healthRemains: false,
            chatRemains: false,
            cycleRemains: false,
            persistedProfileRemains: false
        )
    }

    public static func mayReportErased(_ residue: Residue) -> Bool {
        residue == .clear
    }
}
