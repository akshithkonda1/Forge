import CloudKit
import Foundation
import ForgeCore

// ============================================================
// MARK: - Partner cycle support (this iPhone only)
// ============================================================

/// Cycle support stays on this iPhone.
///
/// An older build may already have written a cycle card into the owner's
/// private cloud zone. Stopping a share, and the first launch of this
/// build, deletes that zone. This file never saves a new record.
@MainActor
final class PartnerCycleSharing: ObservableObject {

    static let shared = PartnerCycleSharing()

    @Published private(set) var activeShares: [ShareHandle] = []
    @Published private(set) var lastPublishError: String?
    @Published private(set) var currentInvite: PartnerCycleInvite?
    @Published private(set) var receivedDigests: [ReceivedDigest] = []
    @Published private(set) var isPaused: Bool

    struct ReceivedDigest: Identifiable, Equatable {
        let id: String
        let ownerName: String
        let role: CycleSupportRole
        let digest: PartnerCycleDigest
    }

    /// No remote publish, so there is no “their view updated” timestamp.
    var lastPublishedAt: Date? { nil }

    private static let inviteKey = "forge.cycle.sharing.invite.v1"
    private static let pausedKey = "forge.cycle.sharing.paused.v1"

    var digestSource: @MainActor () -> PartnerCycleDigest? = {
        MenstrualHealthStore.shared.supporterDigest
    }

    struct ShareHandle: Identifiable, Equatable {
        let id: String
        let name: String
        let status: PartnerCycleInvite.Status
        let isOwner: Bool
    }

    enum SharingError: LocalizedError {
        case healthStaysOnDevice

        var errorDescription: String? {
            "Cycle information stays on this iPhone. Forge does not store it in iCloud."
        }
    }

    init() {
        isPaused = UserDefaults.standard.bool(forKey: Self.pausedKey)
        // A previous build may have staged a CloudKit invite. Drop it so
        // Messages cannot send a share that would put a cycle digest in iCloud.
        discardRemoteSharing()
    }

    /// Drop the local invite and delete the old cloud zone. No new record is saved.
    func discardRemoteSharing() {
        if let url = currentInvite?.shareURL {
            PartnerInviteRevocation.record(shareURL: url)
        }
        PartnerInviteHandoff.clear()
        currentInvite = nil
        activeShares = []
        receivedDigests = []
        UserDefaults.standard.removeObject(forKey: Self.inviteKey)
        PartnerSupportGlanceStore.clear()
        lastPublishError = nil
        Task { await LegacyCycleSharePurge.deleteOwnerZoneIfPresent() }
    }

    @discardableResult
    func publishIfChanged(_ digest: PartnerCycleDigest) async -> Bool {
        _ = digest
        return false
    }

    @discardableResult
    func publish(_ digest: PartnerCycleDigest) async -> Bool {
        _ = digest
        return false
    }

    @discardableResult
    func publishNow(_ digest: PartnerCycleDigest) async -> Bool {
        _ = digest
        return false
    }

    func stageSupportUpdateForMessages() {
        PartnerInviteHandoff.clear()
    }

    func setPaused(_ paused: Bool) async {
        isPaused = paused
        UserDefaults.standard.set(paused, forKey: Self.pausedKey)
    }

    func publishSupportSurfaces() {
        PartnerSupportGlanceStore.clear()
    }

    func refreshParticipants() async {
        activeShares = []
    }

    func revokeAll() async {
        discardRemoteSharing()
    }

    func revoke(participantID: String) async {
        _ = participantID
        discardRemoteSharing()
    }

    func makeInvite(
        role: CycleSupportRole,
        fromDisplayName: String,
        digest: PartnerCycleDigest
    ) async throws -> PartnerCycleInvite {
        _ = (role, fromDisplayName, digest)
        throw SharingError.healthStaysOnDevice
    }

    @discardableResult
    func fetchSharedDigest() async -> [ReceivedDigest] {
        receivedDigests = []
        return []
    }

    func applyRemotePeriodFinishedIfNeeded() async -> String? {
        nil
    }

    @discardableResult
    func reportPeriodFinishedFromSupport(ownerID: String, dayKey: String) async -> Bool {
        _ = (ownerID, dayKey)
        return false
    }

    func subscribeToUpdates() async {}
}

/// Deletes a cycle card an older Forge already stored. Never saves one.
enum LegacyCycleSharePurge {
    static let containerID = "iCloud.com.forge.ForgeSwift"
    private static let zoneName = "PartnerCycleDigest"
    private static let subscriptionID = "partner-digest-updates"

    static func deleteOwnerZoneIfPresent() async {
        // The container identifier aborts the process when the entitlement
        // is missing. Test hosts do not carry it, so they skip the delete.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let container = CKContainer(identifier: containerID)
        let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
        _ = try? await container.privateCloudDatabase.modifyRecordZones(saving: [], deleting: [zoneID])
        _ = try? await container.privateCloudDatabase.modifySubscriptions(
            saving: [],
            deleting: [subscriptionID]
        )
        _ = try? await container.sharedCloudDatabase.modifySubscriptions(
            saving: [],
            deleting: [subscriptionID]
        )
    }
}
