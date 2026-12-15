import SwiftUI
import UIKit
import ForgeCore

// MARK: - See the account without deleting it

struct AccountDataView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var cycle = MenstrualHealthStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var archive: AccountExportArchive?
    @State private var sealed: SealedAccountFile?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    if let archive {
                        Text("Through \(archive.membershipThroughDay). Saving a copy does not delete the account.")
                            .font(HomeType.body)
                            .foregroundStyle(Color.textSecondary)
                            .forgeWrapping()
                        learnings(archive)
                        health(archive)
                        saveCopy
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(HomeType.body)
                            .foregroundStyle(Color.danger)
                            .forgeWrapping()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeScreenInsets(top: FDS.Spacing.lg)
            }
            .background(Color.background)
            .navigationTitle("My data")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { archive = AccountExportGather.archive(purpose: .transparency, store: store, cycle: cycle) }
        }
    }

    private func learnings(_ archive: AccountExportArchive) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text("ARIA's learnings")
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
            if archive.learnings.isEmpty {
                Text("ARIA has not written a learning yet.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
            } else {
                ForEach(archive.learnings) { item in
                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        Text(item.dayKey)
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                        Text(item.text)
                            .font(HomeType.body)
                            .foregroundStyle(Color.textPrimary)
                            .forgeWrapping()
                    }
                }
            }
        }
    }

    private func health(_ archive: AccountExportArchive) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text("Health")
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
            if archive.health.isEmpty {
                Text("No health rows in this window.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
            } else {
                if let steps = archive.health.steps {
                    Text("Steps today \(steps)")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                }
                if let sleep = archive.health.sleepMinutes {
                    Text("Sleep today \(sleep) min")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                }
                ForEach(archive.health.nights) { night in
                    Text("\(night.dayKey) · sleep \(night.totalMinutes) min")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                }
                ForEach(archive.health.workouts) { session in
                    Text("\(session.dayKey) · \(session.name) · \(session.durationMinutes) min")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                }
                ForEach(archive.health.cycleDays) { day in
                    Text("\(day.dayKey) · \(day.flow)\(day.note.map { " · \($0)" } ?? "")")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                }
            }
        }
    }

    @ViewBuilder
    private var saveCopy: some View {
        if let sealed {
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("Passphrase")
                    .font(HomeType.status)
                Text(sealed.passphrase)
                    .font(HomeType.body)
                    .textSelection(.enabled)
                Text("This copy stays encrypted. The account stays.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                ShareLink(item: sealed.fileURL) {
                    Text("Save encrypted copy")
                }
            }
        } else {
            Button("Save an encrypted copy") {
                Task { await prepareCopy() }
            }
            .font(HomeType.body)
        }
    }

    private func prepareCopy() async {
        errorMessage = nil
        do {
            sealed = try await SealedAccountFile.make(purpose: .transparency, store: store, cycle: cycle)
        } catch {
            errorMessage = "Couldn’t seal a copy on this iPhone."
        }
    }
}

// MARK: - Export, then delete the account

struct AccountDepartureView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var cycle = MenstrualHealthStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var sealed: SealedAccountFile?
    @State private var errorMessage: String?
    @State private var deleting = false
    /// The 30-day restore copy could not be kept. Asks before erasing anyway.
    @State private var keepCopyFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    Text("The file includes ARIA’s learnings and your health data through the last day of membership, with a plain-language summary another AI model can read. It is encrypted. A link, when the account service is on, lasts up to 30 days and ends on the first download. After you save the file, Forge erases everything it keeps on this iPhone. A copy of the file stays here for 30 days, so you can restore it with the passphrase.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    if let sealed {
                        Text("Through \(sealed.throughDay)")
                            .font(HomeType.status)
                        Text("Passphrase")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                        Text(sealed.passphrase)
                            .font(HomeType.body)
                            .textSelection(.enabled)
                        if let link = sealed.remoteLink {
                            Text(link.absoluteString)
                                .font(HomeType.body)
                                .textSelection(.enabled)
                            Text("The link stops working once you confirm the download.")
                                .font(HomeType.body)
                                .foregroundStyle(Color.textSecondary)
                        } else {
                            Text("Save the file from this iPhone. That save is the download.")
                                .font(HomeType.body)
                                .foregroundStyle(Color.textSecondary)
                        }
                        ShareLink(item: sealed.fileURL) {
                            Text("Save encrypted file")
                        }
                        Button(deleting ? "Deleting…" : "I saved the file — delete my account") {
                            Task { await confirmSaved() }
                        }
                        .disabled(deleting)
                        .font(HomeType.body)
                        .foregroundStyle(Color.danger)
                    } else {
                        Button("Create encrypted export") {
                            Task { await prepare() }
                        }
                        .font(HomeType.body)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(HomeType.body)
                            .foregroundStyle(Color.danger)
                            .forgeWrapping()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeScreenInsets(top: FDS.Spacing.lg)
            }
            .background(Color.background)
            .navigationTitle("Export and delete")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .alert("No 30-day restore copy", isPresented: $keepCopyFailed) {
                Button("Erase anyway", role: .destructive) {
                    guard let sealed, !deleting else { return }
                    deleting = true
                    Task { await keepCopyThenErase(sealed, eraseWithoutCopy: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Forge couldn’t keep a restore copy on this iPhone. The file you saved is the only copy, so keep it and its passphrase safe. Erase this account anyway?")
            }
        }
    }

    private func prepare() async {
        errorMessage = nil
        do {
            sealed = try await SealedAccountFile.make(purpose: .departure, store: store, cycle: cycle)
        } catch {
            errorMessage = "Couldn’t seal the export on this iPhone."
        }
    }

    private func confirmSaved() async {
        guard let sealed, !deleting else { return }
        deleting = true
        errorMessage = nil
        if let exportId = sealed.exportId {
            do {
                let result = try await AccountExportLinkClient.consume(exportId: exportId)
                guard result.destroyed else {
                    errorMessage = "Forge still has the encrypted file. Try again."
                    deleting = false
                    return
                }
                guard AccountExportDelivery.shouldEraseAccount(purpose: .departure, fileDelivered: result.eraseAccount) else {
                    errorMessage = "This file was not a departure export."
                    deleting = false
                    return
                }
            } catch let failure as ForgeAPI.Failure {
                // 410 means the ciphertext is already gone (consumed or expired
                // after a real delete). A later try must still be allowed to
                // finish the on-phone wipe. Any other failure leaves the account.
                if case .http(let status, _) = failure, status == 410 {
                    // Remote copy is already gone. Fall through to the local wipe.
                } else {
                    errorMessage = "The link is still up. The account stays until the download is confirmed."
                    deleting = false
                    return
                }
            } catch {
                errorMessage = "The link is still up. The account stays until the download is confirmed."
                deleting = false
                return
            }
        }
        guard AccountExportDelivery.shouldEraseAccount(purpose: .departure, fileDelivered: true) else { return }
        await keepCopyThenErase(sealed, eraseWithoutCopy: false)
    }

    /// Keeps the sealed file on this iPhone for 30 days so it can be restored
    /// after the erase (it stays passphrase-protected), then erases. If the
    /// copy cannot be kept, nothing is erased until the person says so: the
    /// screen promises that copy, and deleting an account is never blocked.
    private func keepCopyThenErase(_ sealed: SealedAccountFile, eraseWithoutCopy: Bool) async {
        if !eraseWithoutCopy,
           AccountKeptCopy.keep(restorable: sealed.restorable, fileURL: sealed.fileURL) == .failed {
            keepCopyFailed = true
            deleting = false
            return
        }
        guard store.deleteLocalAccount() else {
            errorMessage = "The account is still on this iPhone. It was not deleted."
            deleting = false
            return
        }
        dismiss()
    }
}

/// What happened to the 30-day restore copy before an account is erased.
enum AccountKeptCopy: Equatable {
    /// The export carries no restore copy, so there is nothing to keep.
    case notNeeded
    case kept
    case failed

    static func keep(
        restorable: Bool,
        fileURL: URL,
        in kept: ForgeDepartureCopy = ForgeLocalData.kept,
        now: Date = Date()
    ) -> AccountKeptCopy {
        guard restorable else { return .notNeeded }
        guard let data = try? Data(contentsOf: fileURL) else { return .failed }
        do {
            try kept.save(data, createdAt: now)
            return .kept
        } catch {
            return .failed
        }
    }
}

@MainActor
struct SealedAccountFile: Equatable {
    var passphrase: String
    var fileURL: URL
    var remoteLink: URL?
    var exportId: String?
    var throughDay: String
    /// The file carries a restore copy (`AccountExportArchive.isRestorable`).
    var restorable: Bool = false

    static func make(
        purpose: AccountExportArchive.Purpose,
        store: AppStore,
        cycle: MenstrualHealthStore
    ) async throws -> SealedAccountFile {
        var archive = AccountExportGather.archive(purpose: purpose, store: store, cycle: cycle)
        archive.summary = AccountExportSummary.make(archive)
        archive.restore = ForgeLocalData.restoreCopy(for: archive)
        let passphrase = AccountExportPassphrase.make()
        let sealed = try AccountExportCrypto.seal(archive, passphrase: passphrase)
        let payload = try sealed.encodedFile()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Forge-account-\(purpose.rawValue).bin")
        try payload.write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var copy = url
        try? copy.setResourceValues(values)

        var remote: URL?
        var exportId: String?
        if AccountExportLinkClient.isConfigured {
            if let ticket = try? await AccountExportLinkClient.request(
                byteLength: payload.count,
                purpose: purpose,
                membershipThroughDay: archive.membershipThroughDay
            ) {
                do {
                    try await AccountExportLinkClient.upload(ticket: ticket, body: payload)
                    remote = ticket.getUrl
                    exportId = ticket.exportId
                } catch {
                    remote = nil
                    exportId = nil
                }
            }
        }
        return SealedAccountFile(
            passphrase: passphrase,
            fileURL: url,
            remoteLink: remote,
            exportId: exportId,
            throughDay: archive.membershipThroughDay,
            restorable: archive.isRestorable
        )
    }
}
