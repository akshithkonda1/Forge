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
                    } else if errorMessage == nil {
                        ForgeSkeletonWell(message: "Gathering your snapshot…")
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
            .task { archive = AccountExportGather.archive(purpose: .transparency, store: store, cycle: cycle) }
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

    private enum Step {
        case stay, choose, saveFile
    }

    @State private var step: Step = .stay
    @State private var way: AccountDepartureWay = .saveFile
    @State private var showFinalConfirm = false
    @State private var sealed: SealedAccountFile?
    @State private var errorMessage: String?
    @State private var deleting = false
    /// The 30-day restore copy could not be kept. Asks before erasing anyway.
    @State private var keepCopyFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    switch step {
                    case .stay: stayStep
                    case .choose: chooseStep
                    case .saveFile: saveFileStep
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
            .navigationTitle("Delete account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .confirmationDialog(
                AccountDepartureCopy.confirmTitle,
                isPresented: $showFinalConfirm,
                titleVisibility: .visible
            ) {
                Button(AccountDepartureCopy.keepButton, role: .cancel) {}
                Button(AccountDepartureCopy.quietInsteadButton) { stayWithQuietMode() }
                Button(AccountDepartureCopy.deleteButton, role: .destructive) {
                    Task { await deleteConfirmed() }
                }
            } message: {
                Text(AccountDepartureCopy.confirmMessage(way: way, restorable: sealed?.restorable ?? false))
            }
            .alert(AccountDepartureCopy.noCopyTitle, isPresented: $keepCopyFailed) {
                Button(AccountDepartureCopy.deleteAnywayButton, role: .destructive) {
                    guard let sealed, !deleting else { return }
                    deleting = true
                    Task { await keepCopyThenErase(sealed, eraseWithoutCopy: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AccountDepartureCopy.noCopyMessage)
            }
        }
    }

    // MARK: Step 1: before you go

    private var stayStep: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Text(AccountDepartureCopy.stayTitle)
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(AccountDepartureCopy.stayBody)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            ForgeSecondaryButton(
                title: store.profile.quietMode ? AccountDepartureCopy.quietModeOn : AccountDepartureCopy.quietModeButton,
                icon: store.profile.quietMode ? "checkmark" : "moon",
                accent: .steel
            ) {
                turnOnQuietMode()
            }
            .disabled(store.profile.quietMode)
            if store.profile.quietMode {
                Text(AccountDepartureCopy.quietModeNote)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            DisclosureGroup(AccountDepartureCopy.factsTitle) {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    ForEach(AccountDepartureCopy.facts, id: \.self) { fact in
                        Text(fact)
                            .font(HomeType.body)
                            .foregroundStyle(Color.textSecondary)
                            .forgeWrapping()
                    }
                }
                .padding(.top, ForgeLayout.rowGap)
            }
            .font(HomeType.status)
            .tint(.steel)
            // Staying and leaving are the same size, side by side. Red waits
            // for the one button that actually erases.
            ForgePrimaryButton(title: AccountDepartureCopy.stayButton) {
                dismiss()
            }
            ForgeSecondaryButton(title: AccountDepartureCopy.leaveButton, accent: .steel) {
                step = .choose
            }
        }
    }

    // MARK: Step 2: how do you want to go

    private var chooseStep: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            Text(AccountDepartureCopy.chooseTitle)
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text(AccountDepartureCopy.saveFileBody)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                ForgeSecondaryButton(title: AccountDepartureCopy.saveFileTitle, icon: "lock.doc", accent: .steel) {
                    way = .saveFile
                    step = .saveFile
                }
            }
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text(AccountDepartureCopy.noFileBody)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                ForgeSecondaryButton(title: AccountDepartureCopy.noFileTitle, accent: .steel) {
                    way = .noFile
                    showFinalConfirm = true
                }
            }
            ForgeTextLink(title: AccountDepartureCopy.backButton, accent: .steel) {
                step = .stay
            }
        }
    }

    // MARK: Step 3: the encrypted file

    private var saveFileStep: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Text(AccountDepartureCopy.fileIntro)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            Text(AccountDepartureCopy.fileAfter)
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
                ShareLink(
                    item: AccountDepartureCopy.emailBody(passphrase: sealed.passphrase),
                    subject: Text(AccountDepartureCopy.emailSubject)
                ) {
                    Label(AccountDepartureCopy.emailButton, systemImage: "envelope")
                }
                .font(HomeType.body)
                if let link = sealed.remoteLink {
                    Text(link.absoluteString)
                        .font(HomeType.body)
                        .textSelection(.enabled)
                    Text(AccountDepartureCopy.linkNote)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                } else {
                    Text(AccountDepartureCopy.noLinkNote)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                ShareLink(item: sealed.fileURL) {
                    Text(AccountDepartureCopy.saveFileButton)
                }
                if let pdfURL = sealed.pdfURL {
                    ShareLink(item: pdfURL) {
                        Text(AccountDepartureCopy.savePDFButton)
                    }
                    Text(AccountDepartureCopy.pdfNote)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                Button(deleting ? "Deleting…" : AccountDepartureCopy.deleteAfterSavingButton) {
                    way = .saveFile
                    showFinalConfirm = true
                }
                .disabled(deleting)
                .font(HomeType.body)
                .foregroundStyle(Color.danger)
            } else {
                Button(AccountDepartureCopy.createFileButton) {
                    Task { await prepare() }
                }
                .font(HomeType.body)
            }
        }
    }

    // MARK: Actions

    private func turnOnQuietMode() {
        store.setQuietMode(true)
        ForgeHaptics.play(.success)
    }

    /// The last question's middle button: they stay, and ARIA gets quieter.
    private func stayWithQuietMode() {
        turnOnQuietMode()
        dismiss()
    }

    private func deleteConfirmed() async {
        switch way {
        case .saveFile: await confirmSaved()
        case .noFile: await deleteWithoutFile()
        }
    }

    /// Leaving with no file: nothing is made, nothing is kept, nothing can be restored.
    private func deleteWithoutFile() async {
        guard !deleting else { return }
        guard AccountExportDelivery.shouldErase(way: .noFile, fileDelivered: false) else { return }
        deleting = true
        errorMessage = nil
        guard store.deleteLocalAccount() else {
            errorMessage = "The account is still on this iPhone. It was not deleted."
            deleting = false
            return
        }
        dismiss()
    }

    private func prepare() async {
        errorMessage = nil
        do {
            sealed = try await SealedAccountFile.make(purpose: .departure, store: store, cycle: cycle)
        } catch {
            errorMessage = AccountDepartureCopy.couldNotMakeFile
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
                    errorMessage = AccountDepartureCopy.notALeavingFile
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
    /// A readable PDF locked with the same passphrase. Nil if it couldn't be made.
    var pdfURL: URL?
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

        let pdf = try? AccountDeparturePDF.write(archive: archive, passphrase: passphrase)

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
            pdfURL: pdf,
            remoteLink: remote,
            exportId: exportId,
            throughDay: archive.membershipThroughDay,
            restorable: archive.isRestorable
        )
    }
}
