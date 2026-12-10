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
    /// Bumps on every purge so a slower, older delete cannot clear a newer failure.
    private var purgeGeneration = 0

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
    ///
    /// A failed delete stays in `lastPublishError`. Clearing that string here
    /// would tell the screen the card was gone when iCloud still has it.
    func discardRemoteSharing() {
        clearLocalSharingState()
        schedulePurge()
    }

    private func clearLocalSharingState() {
        if let url = currentInvite?.shareURL {
            PartnerInviteRevocation.record(shareURL: url)
        }
        PartnerInviteHandoff.clear()
        currentInvite = nil
        activeShares = []
        receivedDigests = []
        UserDefaults.standard.removeObject(forKey: Self.inviteKey)
        PartnerSupportGlanceStore.clear()
    }

    private func schedulePurge() {
        purgeGeneration += 1
        let generation = purgeGeneration
        Task { await self.finishPurge(generation) }
    }

    private func finishPurge(_ generation: Int) async {
        let failure = await LegacyCycleSharePurge.deleteOwnerZoneIfPresent()
        guard generation == purgeGeneration else { return }
        lastPublishError = failure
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
        clearLocalSharingState()
        purgeGeneration += 1
        await finishPurge(purgeGeneration)
    }

    func revoke(participantID: String) async {
        _ = participantID
        await revokeAll()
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
    static let stillThereMessage = "The old cycle card is still in iCloud. Stop sharing again before you rely on it being gone."
    private static let zoneName = "PartnerCycleDigest"
    private static let subscriptionID = "partner-digest-updates"

    /// Nil when the zone and its subscriptions are gone. A message when any
    /// delete failed for a reason other than "already absent".
    static func deleteOwnerZoneIfPresent() async -> String? {
        // Hop off the main actor before CloudKit. The synchronous container
        // init used to run on the launch thread and blew the 2s main-thread
        // limit. The limit itself stays 2s.
        let work = Task.detached(priority: .utility) {
            await Self.deleteOwnerZoneOffMain()
        }
        return await work.value
    }

    private static func deleteOwnerZoneOffMain() async -> String? {
        // The container identifier aborts the process when the entitlement
        // is missing. Test hosts do not carry it, so they skip the delete.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return nil }
        let container = CKContainer(identifier: containerID)
        let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
        let zone = await deletingZones(container.privateCloudDatabase, ids: [zoneID])
        let owned = await deletingSubscriptions(container.privateCloudDatabase, ids: [subscriptionID])
        let shared = await deletingSubscriptions(container.sharedCloudDatabase, ids: [subscriptionID])
        if [zone, owned, shared].contains(.failed) {
            return stillThereMessage
        }
        return nil
    }

    private static func deletingZones(_ database: CKDatabase, ids: [CKRecordZone.ID]) async -> CycleZoneDelete.Result {
        do {
            _ = try await database.modifyRecordZones(saving: [], deleting: ids)
            return .removed
        } catch {
            return classify(error)
        }
    }

    private static func deletingSubscriptions(_ database: CKDatabase, ids: [CKSubscription.ID]) async -> CycleZoneDelete.Result {
        do {
            _ = try await database.modifySubscriptions(saving: [], deleting: ids)
            return .removed
        } catch {
            return classify(error)
        }
    }

    private static func classify(_ error: Error) -> CycleZoneDelete.Result {
        let ns = error as NSError
        var partial: [Int] = []
        if let dict = ns.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: NSError] {
            partial = dict.values.map(\.code)
        } else if let dict = ns.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error] {
            partial = dict.values.map { ($0 as NSError).code }
        }
        return CycleZoneDelete.classify(domain: ns.domain, code: ns.code, partialCodes: partial)
    }
}
