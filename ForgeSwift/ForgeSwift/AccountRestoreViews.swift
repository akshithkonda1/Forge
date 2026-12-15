import SwiftUI
import UniformTypeIdentifiers
import ForgeCore

// MARK: - Restore

/// Restore the export made when you left Forge: the copy kept on this iPhone
/// for 30 days, or the file saved to Files. It needs the passphrase Forge
/// showed when it made the file. Restore replaces everything on this iPhone;
/// the next launch applies it before anything loads.
struct AccountRestoreSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var keptMeta = ForgeLocalData.kept.meta
    @State private var sealed: AccountExportSealed?
    @State private var passphrase = ""
    @State private var opened: AccountExportArchive?
    @State private var busy = false
    @State private var message: String?
    @State private var showImporter = false
    @State private var confirmReplace = false
    @State private var confirmDeleteKept = false

    var body: some View {
        NavigationStack {
            Form {
                if let opened {
                    openedContent(opened)
                } else if sealed != nil {
                    passphraseContent
                } else {
                    sourcesContent
                }
                if busy {
                    Section { ProgressView().accessibilityLabel("Working") }
                }
                if let message {
                    Section { Text(message).font(.footnote).foregroundColor(.textSecondary) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Color.background)
            .navigationTitle("Restore from your file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .json]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    receive(data)
                } else {
                    message = "Forge couldn't read that file."
                }
            }
            .confirmationDialog(
                "Replace everything on this iPhone?",
                isPresented: $confirmReplace,
                titleVisibility: .visible
            ) {
                Button("Replace and restore", role: .destructive) { stage() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Everything Forge keeps on this iPhone now is replaced by what’s in the file. Forge then asks you to close and reopen it to finish.")
            }
            .confirmationDialog(
                "Delete the saved copy?",
                isPresented: $confirmDeleteKept,
                titleVisibility: .visible
            ) {
                Button("Delete copy", role: .destructive) {
                    ForgeLocalData.kept.remove()
                    keptMeta = nil
                }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("This removes the copy kept on this iPhone. A file you saved elsewhere isn't affected.")
            }
        }
        .onAppear {
            ForgeLocalData.kept.purgeExpired()
            keptMeta = ForgeLocalData.kept.meta
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var sourcesContent: some View {
        Section {
            Text("Restoring replaces everything Forge keeps on this iPhone with the file you saved when you left. You need the passphrase Forge showed you then.")
                .font(.footnote)
                .foregroundColor(.textSecondary)
        }
        if let keptMeta {
            Section {
                Button("Restore the saved copy") {
                    Task {
                        let outcome = await DeviceOwnerCheck.confirm(reason: AccountDepartureCopy.restoreReason)
                        guard DeviceOwnerCheck.shouldProceed(outcome) else {
                            message = AccountDepartureCopy.restoreDeclined
                            return
                        }
                        if let data = ForgeLocalData.kept.load() { receive(data) }
                    }
                }
                Button("Delete the saved copy", role: .destructive) { confirmDeleteKept = true }
            } header: {
                Text("Saved on this iPhone")
            } footer: {
                Text("Saved \(keptMeta.createdAt.formatted(date: .abbreviated, time: .shortened)). Removed automatically \(keptMeta.expiresAt.formatted(date: .abbreviated, time: .omitted)).")
            }
        }
        Section {
            Button("Choose a file…") { showImporter = true }
        } header: {
            Text("From Files")
        } footer: {
            Text("The encrypted file you saved, from iCloud Drive, On My iPhone, Google Drive or Dropbox.")
        }
    }

    @ViewBuilder
    private var passphraseContent: some View {
        Section {
            SecureField("Passphrase", text: $passphrase)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Unlock") { unlock() }
                .disabled(passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
        } header: {
            Text("Passphrase")
        } footer: {
            Text("The passphrase Forge showed when it made the file.")
        }
    }

    @ViewBuilder
    private func openedContent(_ archive: AccountExportArchive) -> some View {
        Section {
            Text("Through \(archive.membershipThroughDay), made \(archive.exportedAt.formatted(date: .abbreviated, time: .shortened)).")
            if let summary = archive.summary {
                Text(summary)
                    .font(.footnote)
                    .foregroundColor(.textSecondary)
                    .lineLimit(12)
            }
        } header: {
            Text("Ready to restore")
        }
        if archive.isRestorable {
            Section {
                Button("Replace and restore…", role: .destructive) { confirmReplace = true }
            }
        } else {
            Section {
                Text(archive.purpose == .departure
                     ? "This file can't restore the phone. It runs only through \(archive.membershipThroughDay), the last day of membership, so it carries no restore copy."
                     : "This is a My data export. Only the file made when you leave Forge can restore the phone.")
                    .font(.footnote)
                    .foregroundColor(.textSecondary)
            }
        }
    }

    private func receive(_ data: Data) {
        message = nil
        guard let file = try? JSONDecoder().decode(AccountExportSealed.self, from: data),
              file.kind == AccountExportSealed.kind else {
            message = "That isn't a Forge file."
            return
        }
        sealed = file
        passphrase = ""
    }

    private func unlock() {
        guard let sealed else { return }
        let phrase = passphrase
        busy = true
        Task {
            defer { busy = false }
            do {
                let archive = try await Task.detached(priority: .userInitiated) {
                    try AccountExportCrypto.open(sealed, passphrase: phrase)
                }.value
                opened = archive
                self.sealed = nil
            } catch {
                message = "That passphrase didn't open the file."
            }
        }
    }

    private func stage() {
        guard let restore = opened?.restore else { return }
        do {
            try ForgeLocalData.stageRestore(restore)
            dismiss()
            store.session.restartNotice = .importStaged
        } catch {
            message = "Forge couldn't prepare the restore. Nothing was changed."
        }
    }
}

// MARK: - Close and reopen

/// Shown after the full erase, or once a restore is staged. Forge holds data
/// in memory in many places; only a fresh launch, which finishes the job
/// before anything loads, guarantees none of it shows or is saved back.
struct ForgeRestartNoticeView: View {
    let notice: ForgeRestartNotice

    var body: some View {
        ZStack {
            Color.background.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: notice == .erased ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                    // ~44 pt (largeTitle at .large scale), and grows with Dynamic Type.
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundColor(.ember)
                    .accessibilityHidden(true)
                Text(notice == .erased ? "Your data is erased" : "Ready to restore")
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(notice == .erased
                     ? "Swipe Forge away in the app switcher, then open it again to start fresh."
                     : "Swipe Forge away in the app switcher, then open it again. Forge finishes the restore before anything loads.")
                    .font(.body)
                    .foregroundColor(.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            .accessibilityElement(children: .combine)
        }
        .preferredColorScheme(.dark)
    }
}
